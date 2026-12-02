import errno
import io
import itertools
import math
import os
import sys
import tempfile
import threading
import time
import types
import unittest
import urllib.parse
from unittest import mock

import music_lighting as music
import numpy as np
import wooting_hid
from PIL import Image

HOP = music.RATE // music.FPS


def seconds(length):
    return np.arange(int(length * music.RATE)) / music.RATE


def tone(length, frequency, amplitude):
    return amplitude * np.sin(2 * np.pi * frequency * seconds(length))


def kicks(length, interval, amplitude=0.6):
    """A falling-pitch kick every `interval` seconds from 0.5 s, and the sample each starts on."""
    samples = np.zeros(int(length * music.RATE))
    t = seconds(0.15)
    kick = (
        amplitude
        * np.exp(-t / 0.05)
        * np.sin(2 * np.pi * (50 + 60 * np.exp(-t / 0.03)) * t)
    )
    onsets = list(
        range(music.RATE // 2, len(samples) - len(kick), int(interval * music.RATE))
    )
    for onset in onsets:
        samples[onset : onset + len(kick)] += kick
    return samples, onsets


def noise(length, amplitude, seed=1):
    return amplitude * np.random.default_rng(seed).standard_normal(
        int(length * music.RATE)
    )


def treble(length, amplitude, seed=1):
    """White noise with everything under 3 kHz removed."""
    spectrum = np.fft.rfft(noise(length, 1.0, seed))
    spectrum[np.fft.rfftfreq(int(length * music.RATE), 1 / music.RATE) < 3000] = 0
    samples = np.fft.irfft(spectrum, int(length * music.RATE))
    return samples * amplitude / np.std(samples)


def frames(samples, spectrum=None):
    """The spectrum after each frame's worth of samples, and the sample each ends on."""
    spectrum = spectrum or music.Spectrum()
    shown = []
    for at in range(0, len(samples) - HOP + 1, HOP):
        spectrum.push(samples[at : at + HOP])
        shown.append((at + HOP, spectrum.frame()))
    return shown


def last(samples):
    return frames(samples)[-1][1]


def centre(band):
    edges = music.Spectrum().edges
    return math.sqrt(edges[band] * edges[band + 1])


def cover(*bands, size=(120, 120), format="PNG"):
    image = Image.new("RGB", size)
    row = 0
    for share, rgb in bands:
        rows = round(size[1] * share)
        image.paste(rgb, (0, row, size[0], row + rows))
        row += rows
    data = io.BytesIO()
    image.save(data, format)
    return data.getvalue()


class Packet(unittest.TestCase):
    def test_layout(self):
        bands = bytes(range(10, 26))
        report = music.packet(True, bands, ((1, 2, 3), (250, 251, 252)))
        self.assertEqual(len(report), 60)
        self.assertEqual(report[:3], b"WML")
        self.assertEqual(report[3], 2)
        self.assertEqual(report[4], 0b11)
        self.assertEqual(report[5], 0)
        self.assertEqual(report[6:12], bytes([1, 2, 3, 250, 251, 252]))
        self.assertEqual(report[12:28], bands)
        self.assertEqual(report[28:], bytes(32))

    def test_no_palette_leaves_colours_zero(self):
        report = music.packet(True, bytes([200] * 16))
        self.assertEqual(report[4], 0b01)
        self.assertEqual(report[5:12], bytes(7))
        self.assertEqual(report[12:28], bytes([200] * 16))

    def test_silent_by_default(self):
        self.assertEqual(music.packet(True)[5:], bytes(55))

    def test_bands_are_clamped_and_counted(self):
        report = music.packet(True, [999, -4] + [0] * 14)
        self.assertEqual(report[12:14], bytes([255, 0]))
        with self.assertRaises(ValueError):
            music.packet(True, bytes(15))

    def test_stop_clears_everything_after_the_header(self):
        report = music.packet(False, bytes([180] * 16), ((9, 9, 9), (9, 9, 9)))
        self.assertEqual(report, b"WML\x02" + bytes(56))

    def test_wire_has_no_report_id_and_sixty_bytes(self):
        buffer = music.wire(music.packet(True))
        self.assertEqual(len(buffer), 61)
        self.assertEqual(buffer[0], 0)
        self.assertEqual(buffer[1:4], b"WML")
        with self.assertRaises(ValueError):
            music.wire(bytes(59))

    def test_set_feature_ioctl(self):
        self.assertEqual(music.hidiocsfeature(61), 0xC03D4806)

    def test_raw_wire_is_report_zero_and_the_first_32_bytes(self):
        report = music.packet(True, bytes(range(200, 216)), ((1, 2, 3), (4, 5, 6)))
        buffer = music.raw_wire(report)
        self.assertEqual(len(buffer), 33)
        self.assertEqual(buffer[0], 0)
        self.assertEqual(buffer[1:], report[:32])
        self.assertEqual(buffer[29:33], bytes(4))
        stop = music.raw_wire(music.packet(False))
        self.assertEqual(stop, b"\0WML\x02" + bytes(28))
        with self.assertRaises(ValueError):
            music.raw_wire(bytes(32))


class Bands(unittest.TestCase):
    def test_covers_bass_to_treble(self):
        edges = music.Spectrum().edges
        self.assertEqual(len(edges), 17)
        self.assertLessEqual(edges[0], 45)
        self.assertGreaterEqual(edges[-1], 12000)
        self.assertLess(edges[-1], music.RATE / 2)

    def test_full_scale_sine_has_unit_power(self):
        spectrum = music.Spectrum()
        for band in (0, 7, 15):
            spectrum.push(tone(0.2, centre(band), 1.0))
            power = spectrum.power()
            self.assertAlmostEqual(10 * math.log10(power[band]), 0.0, delta=1.0)
            self.assertAlmostEqual(10 * math.log10(power.sum()), 0.0, delta=0.5)

    def test_a_tone_lights_its_own_band(self):
        for band in range(16):
            with self.subTest(band=band):
                shown = last(tone(2.0, centre(band), 0.3))
                self.assertEqual(max(shown), shown[band])
                self.assertGreater(shown[band], 180)
                for other, level in enumerate(shown):
                    if abs(other - band) == 1:
                        self.assertLess(level, shown[band] - 60)
                    elif other != band:
                        self.assertEqual(level, 0)

    def test_a_sweep_climbs_through_every_band(self):
        t = seconds(6.0)
        low, high = 40.0, 13000.0
        rate = math.log(high / low) / t[-1]
        phase = 2 * np.pi * low * (np.exp(rate * t) - 1) / rate
        loudest = [
            int(np.argmax(list(shown)))
            for _, shown in frames(0.3 * np.sin(phase))
            if any(shown)
        ]
        self.assertEqual(loudest, sorted(loudest))
        self.assertEqual(set(loudest), set(range(16)))

    def test_a_chord_shows_each_note(self):
        shown = last(sum(tone(2.0, f, 0.2) for f in (262, 330, 392)))
        self.assertTrue(all(level > 150 for level in shown[4:7]), list(shown))
        self.assertEqual(shown[:3] + shown[8:], bytes(11))
        wide = last(sum(tone(2.0, f, 0.2) for f in (110, 880, 7040)))
        for band in (2, 8, 14):
            self.assertGreater(wide[band], 150, list(wide))
        for band in (0, 5, 11):
            self.assertEqual(wide[band], 0, list(wide))

    def test_treble_alone_leaves_the_bass_dark(self):
        shown = [s for _, s in frames(treble(2.0, 0.1))[30:]]
        for frame in shown:
            self.assertEqual(frame[:10], bytes(10))
            self.assertGreater(min(frame[12:]), 100)

    def test_quiet_treble_still_shows_beside_loud_bass(self):
        shown = last(tone(3.0, 60, 0.5) + treble(3.0, 0.01))
        self.assertGreater(shown[0], 200)
        self.assertGreater(min(shown[12:]), 60, list(shown))

    def test_a_louder_note_is_brighter(self):
        pad = tone(3.0, 800, 0.1)
        soft = last(pad + tone(3.0, 3000, 0.01))
        loud = last(pad + tone(3.0, 3000, 0.04))
        self.assertGreater(loud[11], soft[11] + 30)
        self.assertAlmostEqual(loud[8], soft[8], delta=10)

    def test_quiet_music_is_still_visible(self):
        for amplitude in (0.3, 0.01, 0.001):
            with self.subTest(amplitude=amplitude):
                shown = last(tone(8.0, 440, amplitude) + tone(8.0, 3000, amplitude / 3))
                self.assertGreater(shown[6], 100)
                self.assertGreater(shown[11], 40)

    def test_kicks_are_crisp_and_do_not_pump_the_rest(self):
        samples, onsets = kicks(5.0, 0.5)
        samples += tone(5.0, 800, 0.05)
        shown = frames(samples)
        for onset in onsets[2:]:
            after = [s for end, s in shown if onset < end <= onset + 2 * HOP]
            self.assertTrue(any(s[0] >= 200 for s in after), after)
            before = [s for end, s in shown if onset - 3 * HOP < end <= onset]
            self.assertTrue(all(s[0] < 160 for s in before), before)
        pad = [s[8] for end, s in shown if end > 2 * music.RATE]
        self.assertLess(max(pad) - min(pad), 20, pad)

    def test_a_kick_from_silence_is_strong(self):
        samples, _ = kicks(1.0, 1.0)
        self.assertGreaterEqual(max(s[0] for _, s in frames(samples)), 220)

    def test_silence_and_the_noise_floor_are_dark(self):
        self.assertEqual(last(np.zeros(music.RATE)), bytes(16))
        self.assertEqual(last(noise(3.0, 3e-5)), bytes(16))
        self.assertEqual(last(tone(3.0, 440, 1e-4)), bytes(16))

    def test_falls_to_dark_soon_after_the_music_stops(self):
        spectrum = music.Spectrum()
        frames(tone(1.0, 440, 0.3) + noise(1.0, 0.05), spectrum)
        after = [s for _, s in frames(np.zeros(music.RATE), spectrum)]
        self.assertGreater(after[0][6], 150)
        dark = next(i for i, s in enumerate(after) if s == bytes(16))
        self.assertLess(dark, music.FPS)

    def test_reset_forgets_what_was_heard(self):
        spectrum = music.Spectrum()
        frames(tone(1.0, 440, 0.3), spectrum)
        spectrum.reset()
        self.assertEqual(spectrum.frame(), bytes(16))

    def test_chunking_does_not_change_the_result(self):
        samples = kicks(2.0, 0.5)[0] + noise(2.0, 0.02)
        whole = [s for _, s in frames(samples)]
        spectrum = music.Spectrum()
        pieces = []
        for at in range(0, len(samples) - HOP + 1, HOP):
            for piece in range(at, at + HOP, 37):
                spectrum.push(samples[piece : min(piece + 37, at + HOP)])
            pieces.append(spectrum.frame())
        self.assertEqual(whole, pieces)

    def test_garbage_samples_do_not_break_it(self):
        spectrum = music.Spectrum()
        spectrum.push(np.array([np.nan, np.inf, -np.inf, 0.5], dtype=np.float32))
        self.assertEqual(len(spectrum.frame()), 16)


class Cadence(unittest.TestCase):
    def play(self, visualizer, until, now=0.0, feed=True, colors=None):
        sent = []
        while True:
            now = max(now, visualizer.due())
            if now >= until:
                return sent, now
            if feed:
                visualizer.feed(tone(music.FRAME_S, 440, 0.3), now)
            report = visualizer.tick(now, colors)
            if report is not None:
                sent.append((now, report))

    def test_frames_flow_while_there_is_sound(self):
        visualizer = music.Visualizer()
        sent, _ = self.play(visualizer, 2.0)
        self.assertAlmostEqual(len(sent), 2 * music.FPS, delta=2)
        self.assertTrue(all(r[12 + 6] > 100 for _, r in sent[5:]))
        gaps = [b - a for (a, _), (b, _) in itertools.pairwise(sent)]
        self.assertAlmostEqual(max(gaps), music.FRAME_S, delta=1e-6)

    def test_a_backlog_is_shown_once(self):
        visualizer = music.Visualizer()
        visualizer.feed(tone(3.0, 440, 0.3), 0.0)
        self.assertIsNotNone(visualizer.tick(0.0))
        self.assertAlmostEqual(visualizer.due(), music.FRAME_S)
        visualizer.feed(tone(3.0, 440, 0.3), 5.0)
        self.assertIsNotNone(visualizer.tick(5.0))
        self.assertAlmostEqual(visualizer.due(), 5.0 + music.FRAME_S)

    def test_a_late_frame_does_not_bring_the_next_one_forward(self):
        visualizer = music.Visualizer()
        visualizer.feed(tone(0.1, 440, 0.3), 0.0)
        visualizer.tick(0.0)
        visualizer.feed(tone(0.1, 440, 0.3), 0.06)
        self.assertIsNotNone(visualizer.tick(0.06))
        self.assertAlmostEqual(visualizer.due(), 0.06 + music.FRAME_S)
        visualizer.tick(visualizer.due() + 0.001)
        self.assertAlmostEqual(visualizer.due(), 0.06 + 2 * music.FRAME_S)

    def test_stale_audio_is_cleared_then_only_heartbeats(self):
        visualizer = music.Visualizer()
        _, now = self.play(visualizer, 1.0)
        sent, _ = self.play(visualizer, now + 2.0, now, feed=False)
        heard = now - music.FRAME_S
        lit = [t for t, r in sent if any(r[12:28])]
        self.assertTrue(all(t <= heard + music.STALE_S for t in lit), lit)
        dark = [(t, r) for t, r in sent if not any(r[12:28])]
        self.assertLessEqual(dark[0][0], heard + music.STALE_S + music.FRAME_S)
        gaps = [b - a for (a, _), (b, _) in itertools.pairwise(dark)]
        self.assertTrue(all(abs(g - music.HEARTBEAT_S) < 1e-6 for g in gaps), gaps)
        self.assertTrue(all(r[4] == music.PLAYING for _, r in dark))

    def test_silence_sends_heartbeats_with_colours(self):
        visualizer = music.Visualizer()
        colours = ((1, 2, 3), (4, 5, 6))
        sent, _ = self.play(visualizer, 1.0, feed=False, colors=colours)
        self.assertEqual([t for t, _ in sent], [0.0, 0.25, 0.5, 0.75])
        self.assertTrue(all(r == music.packet(True, colors=colours) for _, r in sent))

    def test_digital_silence_settles_to_heartbeats(self):
        visualizer = music.Visualizer()
        _, now = self.play(visualizer, 1.0)
        sent = []
        while now < 3.0:
            now = visualizer.due()
            visualizer.feed(np.zeros(HOP), now)
            report = visualizer.tick(now)
            if report is not None:
                sent.append((now, report))
        quiet = [t for t, r in sent if t > 2.0]
        self.assertLessEqual(len(quiet), 5)
        self.assertTrue(all(not any(r[12:28]) for t, r in sent if t > 2.0))


class FakeCapture(music.Capture):
    def __init__(self, target):
        self.target = target
        self.fd, self.writer = os.pipe()
        os.set_blocking(self.fd, False)
        self.process = types.SimpleNamespace(pid=1)
        self.verified = False
        self.rest = b""
        FakeCapture.latest = self

    def close(self):
        os.close(self.fd)
        os.close(self.writer)


class FakePlayers:
    NAME = music.MPRIS + "test"

    def __init__(self, start, until):
        self.start = start
        self.until = until
        self.idle = 0

    def active(self, prefer):
        if time.monotonic() - self.start < self.until:
            return self.NAME
        self.idle += 1
        if self.idle > 2:
            raise KeyboardInterrupt
        return None

    def describe(self, name):
        return "Test", None

    def art_url(self, name):
        return None


class Recorder:
    def __init__(self, start):
        self.start = start
        self.sent = []

    def send(self, report):
        self.sent.append((time.monotonic() - self.start, report))


@unittest.skipIf(sys.platform == "darwin", "the PipeWire and MPRIS loop is Linux only")
class Loop(unittest.TestCase):
    def test_streams_frames_then_heartbeats_then_stops(self):
        start = time.monotonic()
        keyboard = Recorder(start)
        audio = tone(1.2, 440, 0.3).astype("<f4").tobytes()
        backlog = int(0.4 * music.RATE) * 4
        chunk = int(0.01 * music.RATE) * 4

        def write():
            while getattr(FakeCapture, "latest", None) is None:
                time.sleep(0.01)
            writer = FakeCapture.latest.writer
            time.sleep(0.3)
            os.write(writer, audio[:backlog])
            for at in range(backlog, len(audio), chunk):
                os.write(writer, audio[at : at + chunk])
                time.sleep(0.01)
            FakeCapture.wrote = time.monotonic() - start

        FakeCapture.latest = None
        writer = threading.Thread(target=write, daemon=True)
        with (
            mock.patch.object(music, "Players", lambda: FakePlayers(start, 2.4)),
            mock.patch.object(music, "pipewire_graph", list),
            mock.patch.object(music, "capture_sources", lambda *_: {"Audio/Sink"}),
            mock.patch.object(music, "Capture", FakeCapture),
        ):
            writer.start()
            with self.assertRaises(KeyboardInterrupt):
                music.run(keyboard, music.Status(io.StringIO()))
        writer.join(1)
        sent = keyboard.sent
        self.assertTrue(all(len(r) == 60 and r[:4] == b"WML\x02" for _, r in sent))
        lit = [t for t, r in sent if r[12 + 6] > 100]
        self.assertTrue(lit)
        streaming = [t for t in lit if 0.5 < t < FakeCapture.wrote - 0.1]
        rate = (len(streaming) - 1) / (streaming[-1] - streaming[0])
        self.assertAlmostEqual(rate, music.FPS, delta=4)
        gaps = [b - a for a, b in itertools.pairwise(lit)]
        self.assertGreater(min(gaps), music.FRAME_S / 2, gaps)
        dark = [
            t
            for t, r in sent
            if r[4] & music.PLAYING and not any(r[12:28]) and t > lit[-1]
        ]
        self.assertLess(lit[-1], FakeCapture.wrote + music.STALE_S + 0.1)
        gaps = [b - a for a, b in itertools.pairwise(dark)]
        self.assertTrue(gaps)
        self.assertTrue(all(abs(g - music.HEARTBEAT_S) < 0.05 for g in gaps), gaps)
        self.assertEqual(sent[-1][1], b"WML\x02" + bytes(56))
        self.assertEqual(sum(1 for _, r in sent if not r[4]), 1)


class AlbumColours(unittest.TestCase):
    def test_dominant_colour_and_a_contrasting_one(self):
        a, b = music.album_colors(
            cover((0.7, (30, 60, 200)), (0.25, (200, 30, 30)), (0.05, (128, 128, 128)))
        )
        self.assertEqual(max(a), 255)
        self.assertEqual(a.index(255), 2)
        self.assertEqual(b.index(255), 0)

    def test_vivid_beats_a_larger_grey(self):
        a, b = music.album_colors(cover((0.6, (90, 90, 90)), (0.4, (20, 180, 40))))
        self.assertEqual(a.index(255), 1)
        self.assertEqual(b[0], b[1])

    def test_dark_cover_is_brightened(self):
        a, b = music.album_colors(cover((1.0, (40, 10, 5)), format="JPEG"))
        self.assertEqual(a[0], 255)
        self.assertLess(a[1], 100)
        self.assertEqual(a, b)

    def test_black_cover_does_not_go_dark(self):
        self.assertEqual(music.album_colors(cover((1.0, (0, 0, 0)))), ((255,) * 3,) * 2)

    def test_unreadable_art_has_no_colours(self):
        self.assertIsNone(music.album_colors(None))
        self.assertIsNone(music.album_colors(b""))
        self.assertIsNone(music.album_colors(b"not an image at all"))
        self.assertIsNone(music.album_colors(cover((1.0, (1, 2, 3)))[:40]))

    def test_oversized_image_is_refused(self):
        image = Image.new("1", (5000, 4000))
        data = io.BytesIO()
        image.save(data, "PNG")
        self.assertIsNone(music.album_colors(data.getvalue()))


class Art(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)

    def url(self, name, data=None):
        path = os.path.join(self.dir.name, name)
        if data is not None:
            with open(path, "wb") as file:
                file.write(data)
        return "file://" + urllib.parse.quote(path)

    def test_reads_a_file_url(self):
        self.assertEqual(music.read_art(self.url("cover art.jpg", b"jpeg")), b"jpeg")

    def test_refuses_files_over_the_limit(self):
        self.assertIsNone(music.read_art(self.url("big", bytes(11)), limit=10))
        self.assertEqual(
            music.read_art(self.url("fits", bytes(10)), limit=10), bytes(10)
        )

    def test_refuses_what_is_not_a_regular_file(self):
        fifo = os.path.join(self.dir.name, "fifo")
        os.mkfifo(fifo)
        self.assertIsNone(music.read_art("file://" + fifo))
        self.assertIsNone(music.read_art("file://" + self.dir.name))
        self.assertIsNone(music.read_art(self.url("missing")))

    def test_refuses_other_schemes_and_hosts(self):
        self.assertIsNone(music.read_art("data:image/png;base64,AAAA"))
        self.assertIsNone(music.read_art("ftp://example.invalid/cover.jpg"))
        self.assertIsNone(music.read_art("file://elsewhere/etc/hostname"))
        self.assertIsNone(music.read_art("not a url"))

    def test_unreachable_http_is_none(self):
        self.assertIsNone(music.read_art("http://127.0.0.1:9/cover.jpg", timeout=1))


class ArtworkState(unittest.TestCase):
    def test_keeps_colours_until_the_new_cover_loads(self):
        release = threading.Event()
        loads = []

        def load(url):
            loads.append(url)
            if url == "slow":
                release.wait(5)
            return ((1, 1, 1), (2, 2, 2)) if url == "one" else ((3, 3, 3), (4, 4, 4))

        artwork = music.Artwork(load)
        artwork.want("one")
        for _ in range(100):
            if artwork.current():
                break
            threading.Event().wait(0.01)
        self.assertEqual(artwork.current(), ((1, 1, 1), (2, 2, 2)))
        artwork.want("one")
        artwork.want("slow")
        self.assertEqual(artwork.current(), ((1, 1, 1), (2, 2, 2)))
        release.set()
        for _ in range(100):
            if artwork.current() != ((1, 1, 1), (2, 2, 2)):
                break
            threading.Event().wait(0.01)
        self.assertEqual(artwork.current(), ((3, 3, 3), (4, 4, 4)))
        self.assertEqual(loads, ["one", "slow"])
        artwork.want(None)
        self.assertIsNone(artwork.current())


def node(id, media_class, serial, pid=None, name=None, state="running"):
    props = {"media.class": media_class, "object.serial": serial}
    if pid is not None:
        props["application.process.id"] = pid
    if name is not None:
        props["application.name"] = name
    return {
        "id": id,
        "type": "PipeWire:Interface:Node",
        "info": {"state": state, "props": props},
    }


def link(output, input):
    return {
        "id": 1000 + output * 10 + input,
        "type": "PipeWire:Interface:Link",
        "info": {"output-node-id": output, "input-node-id": input},
    }


GRAPH = [
    node(45, "Audio/Source", 570, name="microphone"),
    node(46, "Audio/Sink", 569),
    node(92, "Stream/Output/Audio", 3378, pid=9293, name="Ardia"),
    node(103, "Stream/Output/Audio", 3371, pid=927807, name="feishin"),
    node(104, "Stream/Output/Audio", 3380, pid=927807, name="feishin", state="idle"),
    node(110, "Stream/Input/Audio", 3390, pid=4242, name="music-lighting"),
]
PARENTS = {927807: 926989, 926989: 3834, 3834: 1, 9293: 1}


def lineage(pid):
    chain = []
    while pid > 1:
        chain.append(pid)
        pid = PARENTS.get(pid, 1)
    return chain


class Streams(unittest.TestCase):
    def test_player_stream_from_a_child_process(self):
        self.assertEqual(music.player_stream(GRAPH, 926989, "Something", lineage), 3371)

    def test_player_stream_by_application_name(self):
        self.assertEqual(music.player_stream(GRAPH, None, "ARDIA", lineage), 3378)

    def test_unmatched_player_falls_back_to_default_output(self):
        self.assertIsNone(music.player_stream(GRAPH, 555, "Spotify", lineage))

    def test_never_picks_a_source(self):
        self.assertIsNone(music.player_stream(GRAPH, None, "microphone", lineage))

    def test_capture_sources(self):
        self.assertEqual(
            music.capture_sources([*GRAPH, link(103, 110)], 4242),
            {"Stream/Output/Audio"},
        )
        self.assertEqual(
            music.capture_sources([*GRAPH, link(46, 110)], 4242), {"Audio/Sink"}
        )
        sources = music.capture_sources([*GRAPH, link(46, 110), link(45, 110)], 4242)
        self.assertFalse(sources <= music.ALLOWED_SOURCES)
        self.assertEqual(music.capture_sources(GRAPH, 4242), set())

    def test_capture_found_through_its_client(self):
        native = node(111, "Stream/Input/Audio", 3391, name="music-lighting")
        native["info"]["props"]["client.id"] = 77
        client = {
            "id": 77,
            "type": "PipeWire:Interface:Client",
            "info": {"props": {"application.process.id": 5151}},
        }
        graph = [*GRAPH, native, client, link(45, 111)]
        self.assertEqual(music.capture_sources(graph, 5151), {"Audio/Source"})
        self.assertEqual(music.capture_sources(graph, 4242), set())

    def test_ancestors_reads_proc(self):
        with tempfile.TemporaryDirectory() as proc:
            for pid, parent in {30: 20, 20: 10, 10: 1}.items():
                os.mkdir(os.path.join(proc, str(pid)))
                with open(os.path.join(proc, str(pid), "stat"), "w") as file:
                    file.write(f"{pid} (a (weird) name) S {parent} 0 0\n")
            self.assertEqual(music.ancestors(30, proc), [30, 20, 10])
            self.assertEqual(music.ancestors(99, proc), [99])


WOOTING_ID = "0003:0000FEED:000060E2"
CORNE_ID = "0003:00004653:00000004"
LULU_ID = "0003:00004273:00007685"
KEYBOARD = bytes.fromhex("05010906a101")
QMK_DEFAULT_RAW = bytes.fromhex(
    "0660ff0961a1010962150026ff009520750881020963150026ff00952075089102c0"
)


def hidraw(root, name, hid_id, descriptor, interface="01"):
    os.makedirs(os.path.join(root, name, "device"))
    with open(os.path.join(root, name, "bInterfaceNumber"), "w") as file:
        file.write(interface + "\n")
    with open(os.path.join(root, name, "device", "uevent"), "w") as file:
        file.write(f"DRIVER=hid-generic\nHID_ID={hid_id}\nHID_NAME=x\n")
    with open(os.path.join(root, name, "device", "report_descriptor"), "wb") as file:
        file.write(descriptor)


class Detection(unittest.TestCase):
    def test_finds_only_the_vendor_interface(self):
        with tempfile.TemporaryDirectory() as root:
            hidraw(root, "hidraw0", WOOTING_ID, KEYBOARD, "00")
            hidraw(root, "hidraw1", "0003:000031E3:00001312", wooting_hid.DESCRIPTOR)
            self.assertIsNone(wooting_hid.find(root))
            hidraw(root, "hidraw2", WOOTING_ID, bytes.fromhex("0657ff0901a101"))
            self.assertEqual(wooting_hid.find(root), "/dev/hidraw2")

    def test_find_is_only_the_wooting(self):
        with tempfile.TemporaryDirectory() as root:
            hidraw(root, "hidraw0", CORNE_ID, wooting_hid.RAW_DESCRIPTOR)
            self.assertIsNone(wooting_hid.find(root))

    def test_the_raw_descriptor_is_qmks_on_0xff57_usage_2(self):
        self.assertEqual(wooting_hid.RAW_DESCRIPTOR[:5], bytes.fromhex("0657ff0902"))
        self.assertEqual(QMK_DEFAULT_RAW[5:], wooting_hid.RAW_DESCRIPTOR[5:])

    def test_finds_every_board(self):
        with tempfile.TemporaryDirectory() as root:
            hidraw(root, "hidraw0", CORNE_ID, KEYBOARD, "00")
            hidraw(root, "hidraw1", CORNE_ID, wooting_hid.RAW_DESCRIPTOR)
            hidraw(root, "hidraw2", WOOTING_ID, bytes.fromhex("0657ff0901a101"))
            hidraw(root, "hidraw3", LULU_ID, wooting_hid.RAW_DESCRIPTOR)
            found = wooting_hid.find_all(root)
        self.assertEqual(
            [(path, board.name) for _, path, board in found],
            [
                ("/dev/hidraw1", "Corne v4.1"),
                ("/dev/hidraw2", "Wooting 60HE v2"),
                ("/dev/hidraw3", "Lulu RP2040"),
            ],
        )
        self.assertEqual(len({key for key, _, _ in found}), 3)
        self.assertEqual([board.raw for _, _, board in found], [True, False, True])

    def test_raw_boards_need_their_ids_interface_and_exact_descriptor(self):
        cases = {
            "the keyboard interface": (CORNE_ID, KEYBOARD, "00"),
            "the raw descriptor on another interface": (
                CORNE_ID,
                wooting_hid.RAW_DESCRIPTOR,
                "02",
            ),
            "QMK's default usage page": (LULU_ID, QMK_DEFAULT_RAW, "01"),
            "usage 1": (
                LULU_ID,
                bytes.fromhex("0657ff0901") + wooting_hid.RAW_DESCRIPTOR[5:],
                "01",
            ),
            "more than the raw collection": (
                CORNE_ID,
                wooting_hid.RAW_DESCRIPTOR + KEYBOARD,
                "01",
            ),
            "another product": (
                "0003:00004653:00000104",
                wooting_hid.RAW_DESCRIPTOR,
                "01",
            ),
            "Bluetooth": (
                "0005:00004653:00000004",
                wooting_hid.RAW_DESCRIPTOR,
                "01",
            ),
        }
        for case, (hid_id, descriptor, interface) in cases.items():
            with self.subTest(case), tempfile.TemporaryDirectory() as root:
                hidraw(root, "hidraw0", hid_id, descriptor, interface)
                self.assertEqual(wooting_hid.find_all(root), [])

    def test_a_board_unplugged_while_looked_at_is_skipped(self):
        with tempfile.TemporaryDirectory() as root:
            hidraw(root, "hidraw0", CORNE_ID, wooting_hid.RAW_DESCRIPTOR)
            os.remove(os.path.join(root, "hidraw0", "bInterfaceNumber"))
            self.assertEqual(wooting_hid.find_all(root), [])


class FakeOutput:
    def __init__(self, path, board, status, refuse=None):
        if refuse:
            raise refuse
        self.path = path
        self.board = board
        self.sent = []
        self.alive = True
        self.closed = False
        self.thread = threading.Thread()
        self.thread.start()

    def put(self, report):
        self.sent.append(report)

    def close(self):
        self.closed = True


class Boards:
    """A stand-in for find_all, and the outputs Keyboards opened, by key."""

    def __init__(self):
        self.present = {}
        self.refuse = {}
        self.opened = {}

    def plug(self, key, path, board):
        self.present[key] = (path, board)

    def locate(self):
        return [(key, path, board) for key, (path, board) in self.present.items()]

    def output(self, path, board, status):
        key = next(k for k, (p, _) in self.present.items() if p == path)
        output = FakeOutput(path, board, status, self.refuse.get(key))
        self.opened.setdefault(key, []).append(output)
        return output


class Hotplug(unittest.TestCase):
    def setUp(self):
        self.clock = [100.0]
        patcher = mock.patch.object(music.time, "monotonic", lambda: self.clock[0])
        patcher.start()
        self.addCleanup(patcher.stop)
        self.out = io.StringIO()
        self.boards = Boards()
        self.keyboards = music.Keyboards(
            music.Status(self.out), self.boards.locate, self.boards.output
        )

    def send(self, report, after=music.SEARCH_S):
        self.clock[0] += after
        self.keyboards.send(report)

    def test_every_board_gets_the_same_report(self):
        self.boards.plug("w", "/dev/hidraw8", wooting_hid.WOOTING)
        self.boards.plug("c", "/dev/hidraw9", wooting_hid.CORNE)
        self.boards.plug("l", "/dev/hidraw10", wooting_hid.LULU)
        frame = music.packet(True, bytes([90] * 16))
        self.send(frame)
        self.assertEqual(
            {k: [o.sent for o in v] for k, v in self.boards.opened.items()},
            {"w": [[frame]], "c": [[frame]], "l": [[frame]]},
        )
        self.assertIn("sending to /dev/hidraw9, the Corne v4.1", self.out.getvalue())

    def test_boards_come_and_go_on_their_own(self):
        self.boards.plug("w", "/dev/hidraw8", wooting_hid.WOOTING)
        self.boards.plug("c", "/dev/hidraw9", wooting_hid.CORNE)
        one, two, three = (music.packet(True, bytes([n] * 16)) for n in (1, 2, 3))
        self.send(one)
        corne = self.boards.opened["c"][0]
        del self.boards.present["c"]
        self.send(two, after=music.SEARCH_S / 2)
        self.assertEqual(corne.sent, [one, two])
        self.send(two)
        self.assertTrue(corne.closed)
        self.boards.plug("l", "/dev/hidraw9", wooting_hid.LULU)
        self.send(three)
        wooting = self.boards.opened["w"]
        self.assertEqual(len(wooting), 1)
        self.assertEqual(wooting[0].sent, [one, two, two, three])
        self.assertFalse(wooting[0].closed)
        self.assertEqual(self.boards.opened["l"][0].sent, [three])
        self.assertEqual(corne.sent, [one, two])

    def test_a_replug_on_the_same_node_is_a_new_board(self):
        self.boards.plug("c.0007", "/dev/hidraw9", wooting_hid.CORNE)
        self.send(music.packet(True))
        old = self.boards.opened["c.0007"][0]
        del self.boards.present["c.0007"]
        self.boards.plug("c.0008", "/dev/hidraw9", wooting_hid.CORNE)
        self.send(music.packet(False))
        self.assertTrue(old.closed)
        self.assertEqual(self.boards.opened["c.0008"][0].sent, [music.packet(False)])
        self.assertEqual(
            self.out.getvalue().splitlines(),
            [
                "sending to /dev/hidraw9, the Corne v4.1",
                "the Corne v4.1 at /dev/hidraw9 disconnected; waiting for it",
                "sending to /dev/hidraw9, the Corne v4.1",
            ],
        )

    def test_a_board_that_went_away_is_reopened(self):
        self.boards.plug("w", "/dev/hidraw8", wooting_hid.WOOTING)
        self.send(music.packet(True))
        self.boards.opened["w"][0].alive = False
        self.send(music.packet(True))
        first, second = self.boards.opened["w"]
        self.assertTrue(first.closed)
        self.assertEqual(second.sent, [music.packet(True)])

    def test_one_refused_board_does_not_stop_the_others(self):
        self.boards.plug("w", "/dev/hidraw8", wooting_hid.WOOTING)
        self.boards.plug("l", "/dev/hidraw9", wooting_hid.LULU)
        self.boards.plug("c", "/dev/hidraw10", wooting_hid.CORNE)
        self.boards.refuse["l"] = PermissionError(errno.EACCES, "Permission denied")
        self.boards.refuse["c"] = OSError(errno.ENODEV, "No such device")
        self.send(music.packet(True))
        self.assertNotIn("permission denied", self.out.getvalue())
        for _ in range(3):
            self.send(music.packet(True))
        self.assertEqual(self.out.getvalue().count("permission denied"), 1)
        self.assertIn(
            "cannot open /dev/hidraw9, the Lulu RP2040: permission denied. "
            "keyboards/wooting-60he-v2/host/70-gaming.rules",
            self.out.getvalue(),
        )
        self.assertNotIn("hidraw10", self.out.getvalue())
        self.assertEqual(len(self.boards.opened["w"][0].sent), 4)
        del self.boards.refuse["l"]
        self.send(music.packet(True))
        self.assertEqual(self.boards.opened["l"][-1].sent, [music.packet(True)])

    def test_missing_boards_are_reported_once(self):
        for _ in range(3):
            self.send(music.packet(True))
        self.assertEqual(len(self.out.getvalue().splitlines()), 1)
        self.assertIn(
            "no Wooting 60HE v2, Corne v4.1 or Lulu RP2040", self.out.getvalue()
        )

    def test_looks_for_boards_at_most_every_search_interval(self):
        calls = []
        self.keyboards.locate = lambda: calls.append(1) or []
        for _ in range(10):
            self.send(music.packet(True), after=music.SEARCH_S / 5)
        self.assertEqual(len(calls), 2)

    def test_close_closes_every_board(self):
        self.boards.plug("w", "/dev/hidraw8", wooting_hid.WOOTING)
        self.boards.plug("c", "/dev/hidraw9", wooting_hid.CORNE)
        self.send(music.packet(False))
        self.keyboards.close()
        self.assertTrue(all(v[0].closed for v in self.boards.opened.values()))


class Writer(music.Output):
    """An Output to a file, whose writes wait for `gate` and can fail."""

    def __init__(self, path, board, status, gate=None, failures=()):
        self.gate = gate
        self.failures = list(failures)
        self.written = []
        super().__init__(path, board, status)

    def write(self, report):
        if self.gate is not None:
            self.gate.wait(5)
        if self.failures:
            raise OSError(self.failures.pop(0), os.strerror(errno.EPIPE))
        self.written.append(report)
        super().write(report)


def settle(condition):
    for _ in range(500):
        if condition():
            return True
        time.sleep(0.01)
    return False


class Outputs(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.out = io.StringIO()
        self.status = music.Status(self.out)

    def device(self, name):
        path = os.path.join(self.dir.name, name)
        open(path, "wb").close()
        return path

    def test_raw_boards_get_report_zero_and_32_bytes(self):
        path = self.device("corne")
        output = music.Output(path, wooting_hid.CORNE, self.status)
        frame = music.packet(True, bytes(range(16)), ((9, 8, 7), (6, 5, 4)))
        output.put(frame)
        output.close()
        output.thread.join(5)
        with open(path, "rb") as file:
            self.assertEqual(file.read(), b"\0" + frame[:32])
        self.assertFalse(output.alive)

    def test_a_slow_board_holds_up_no_other_and_gets_only_the_latest(self):
        gate = threading.Event()
        slow = Writer(self.device("slow"), wooting_hid.LULU, self.status, gate)
        fast = Writer(self.device("fast"), wooting_hid.CORNE, self.status)
        frames = [music.packet(True, bytes([n] * 16)) for n in range(1, 6)]
        for frame in frames:
            slow.put(frame)
            fast.put(frame)
            settle(lambda f=frame: f in fast.written)
        self.assertEqual(fast.written, frames)
        self.assertEqual(slow.written, [])
        gate.set()
        slow.close()
        fast.close()
        slow.thread.join(5)
        self.assertEqual(slow.written, [frames[0], frames[-1]])

    def test_stop_is_sent_before_closing(self):
        gate = threading.Event()
        output = Writer(self.device("lulu"), wooting_hid.LULU, self.status, gate)
        output.put(music.packet(True))
        output.put(music.packet(False))
        output.close()
        gate.set()
        output.thread.join(5)
        self.assertEqual(output.written[-1], music.packet(False))

    def test_a_transient_failure_is_retried(self):
        output = Writer(
            self.device("lulu"),
            wooting_hid.LULU,
            self.status,
            failures=[errno.EPIPE, errno.ETIMEDOUT],
        )
        output.put(music.packet(False))
        output.close()
        output.thread.join(5)
        self.assertEqual(output.written, [music.packet(False)])
        self.assertIn("did not take a report", self.out.getvalue())

    def test_a_board_that_left_ends_its_output(self):
        output = Writer(
            self.device("lulu"), wooting_hid.LULU, self.status, failures=[errno.ENODEV]
        )
        output.put(music.packet(True))
        self.assertTrue(settle(lambda: not output.alive))
        self.assertIn("the Lulu RP2040 at", self.out.getvalue())
        self.assertIn("disconnected", self.out.getvalue())

    def test_keyboards_close_waits_for_the_stop(self):
        gate = threading.Event()
        path = self.device("corne")
        keyboards = music.Keyboards(
            self.status,
            lambda: [("c", path, wooting_hid.CORNE)],
            lambda p, b, s: Writer(p, b, s, gate),
        )
        keyboards.send(music.packet(True))
        keyboards.send(music.packet(False))
        threading.Timer(0.1, gate.set).start()
        keyboards.close()
        with open(path, "rb") as file:
            data = file.read()
        self.assertEqual(data[-33:], b"\0WML\x02" + bytes(28))


class Output(unittest.TestCase):
    def test_dry_run_prints_changes_spectrum_and_silence(self):
        out = io.StringIO()
        clock = [0.0]
        printer = music.Printer(out, lambda: clock[0])
        colours = ((255, 0, 16), (0, 32, 255))
        printer.send(music.packet(True))
        printer.send(music.packet(True))
        printer.send(music.packet(True, [0, 32, 64, 255] + [0] * 12))
        clock[0] = 0.05
        printer.send(music.packet(True, [255] * 16))
        clock[0] = 0.1
        printer.send(music.packet(True, [1] * 16, colours))
        printer.send(music.packet(True, colors=colours))
        printer.send(music.packet(True, colors=colours))
        printer.send(music.packet(False))
        lines = out.getvalue().splitlines()
        self.assertEqual(
            lines,
            [
                "playing, no album colours",
                "silence",
                "spectrum | ▁▂█            |   0  32  64 255" + "   0" * 12,
                "playing, colours #ff0010 #0020ff",
                "spectrum |▁▁▁▁▁▁▁▁▁▁▁▁▁▁▁▁| " + " ".join(["  1"] * 16),
                "silence",
                "stopped",
            ],
        )

    def test_permission_error_points_at_the_rules(self):
        with tempfile.NamedTemporaryFile() as file:
            os.chmod(file.name, 0)
            if os.access(file.name, os.W_OK):
                self.skipTest("running as root")
            out = io.StringIO()
            keyboards = music.Keyboards(
                music.Status(out), lambda: [("k", file.name, wooting_hid.WOOTING)]
            )
            for _ in range(2):
                keyboards.next_search = 0.0
                with mock.patch.object(music, "ACL_GRACE_S", 0.0):
                    keyboards.send(music.packet(True))
            self.assertIn("70-gaming.rules", out.getvalue())
            self.assertEqual(keyboards.outputs, {})


if __name__ == "__main__":
    unittest.main()
