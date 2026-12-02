import base64
import ctypes
import fcntl
import io
import json
import os
import subprocess
import sys
import tempfile
import termios
import threading
import time
import types
import unittest
from unittest import mock

import music_lighting as music
import music_lighting_mac as mac
import numpy as np
import wooting_hid
from test_music_lighting import cover, settle, tone

RED_BLUE = base64.b64encode(cover((0.7, (200, 20, 20)), (0.3, (20, 20, 200)))).decode()
GREEN = base64.b64encode(cover((1.0, (20, 200, 20)))).decode()
RED = (255, 26, 26)
WOOTING = wooting_hid.DESCRIPTOR + bytes.fromhex("a1010901150026ff00953c7508b102c0")
TYPING = bytes.fromhex("05010906a101050719e029e71500250175019508810205")
TAP = os.environ.get("MUSIC_LIGHTING_TAP", "")


def payload(pid=4242, bundle="com.example.player", playing=True, **extra):
    return {
        "processIdentifier": pid,
        "bundleIdentifier": bundle,
        "playing": playing,
        **extra,
    }


class Sessions(unittest.TestCase):
    def test_only_a_playing_app_is_followed(self):
        self.assertIsNone(mac.session(None))
        self.assertIsNone(mac.session({}))
        self.assertIsNone(mac.session(payload(playing=False)))
        self.assertIsNone(mac.session(payload(playing=1)))
        self.assertIsNone(mac.session(payload(pid=None)))
        self.assertIsNone(mac.session(payload(pid=0)))
        self.assertEqual(mac.session(payload(bundle=None)).name, "process 4242")
        self.assertEqual(mac.session(payload()).player, (4242, "com.example.player"))

    def test_nulls_clear_artwork_and_parent(self):
        played = mac.session(
            payload(artworkData=None, parentApplicationBundleIdentifier=None)
        )
        self.assertIsNone(played.artwork)
        self.assertEqual(played.name, "com.example.player")

    def test_is_named_by_its_app_never_its_track(self):
        played = mac.session(
            payload(
                bundle="com.apple.WebKit.GPU",
                parentApplicationBundleIdentifier="com.apple.Safari",
                title="A Secret Song",
                artist="Someone",
            )
        )
        self.assertEqual(played.name, "com.apple.Safari")
        self.assertNotIn("Secret", repr(played))


def audio(pid, bundle, lineage=(), output=False):
    return {"pid": pid, "bundle": bundle, "output": output, "lineage": [pid, *lineage]}


PROCESSES = [
    audio(100, "com.electron.feishin"),
    audio(101, "com.electron.feishin.helper", [100], output=True),
    audio(102, "", [100]),
    audio(200, "com.apple.WebKit.GPU", output=True),
    audio(201, "com.apple.Safari"),
    audio(210, "com.apple.WebKit.GPU", output=True),
    audio(211, "com.kagi.kagimacOS"),
    audio(300, "com.tinyspeck.slackmacgap", output=True),
    audio(301, "com.electron.feishinly", output=True),
]
SAFARI = mac.Session(200, "com.apple.WebKit.GPU", "com.apple.Safari", None)
ORION = mac.Session(210, "com.apple.WebKit.GPU", "com.kagi.kagimacOS", None)


class Targets(unittest.TestCase):
    def test_the_player_its_helpers_and_children(self):
        feishin = mac.Session(100, "com.electron.feishin", None, None)
        self.assertEqual(mac.targets(PROCESSES, feishin), (100, 101, 102))

    def test_browsers_sharing_the_webkit_gpu_helper_hear_only_their_own(self):
        self.assertEqual(mac.targets(PROCESSES, SAFARI), (200, 201))
        self.assertEqual(mac.targets(PROCESSES, ORION), (210, 211))
        alone = mac.Session(200, "com.apple.WebKit.GPU", None, None)
        self.assertEqual(mac.targets(PROCESSES, alone), (200,))

    def test_a_player_without_a_bundle_by_its_processes(self):
        mpv = mac.Session(100, None, None, None)
        self.assertEqual(mac.targets(PROCESSES, mpv), (100, 101, 102))

    def test_a_player_with_no_process_playing_hears_all_output(self):
        other = mac.Session(999, "com.example.player", None, None)
        self.assertEqual(mac.targets(PROCESSES, other), ())
        self.assertEqual(mac.targets([{"bundle": "com.example.player"}], other), ())
        quiet = [dict(p, output=False) for p in PROCESSES]
        self.assertEqual(mac.targets(quiet, SAFARI), ())


class Art(unittest.TestCase):
    def test_cover_bytes_give_its_colours(self):
        self.assertEqual(mac.art_colors(RED_BLUE)[0], RED)

    def test_garbage_and_oversized_art_have_no_colours(self):
        self.assertIsNone(mac.art_colors("not base64!"))
        with mock.patch.object(music, "album_colors") as colours:
            self.assertIsNone(mac.art_colors("A" * (music.ART_BYTES // 3 * 4 + 8)))
        colours.assert_not_called()


class Lines(unittest.TestCase):
    def test_overlong_and_unfinished_lines_stand_as_none(self):
        stream = io.BytesIO(b"one\n" + b"x" * 40 + b"\ntwo\n" + b"y" * 16 + b"\nthr")
        self.assertEqual(
            list(mac.Lines(stream, limit=16)),
            [b"one\n", None, b"two\n", b"y" * 16 + b"\n", None],
        )

    def test_unreadable_reports_have_no_payload(self):
        self.assertIsNone(mac.parsed(None))
        self.assertIsNone(mac.parsed(b"{not json\n"))
        self.assertIsNone(mac.parsed(b'{"type": "data", "payload": []}\n'))
        self.assertEqual(
            mac.parsed(b'{"payload": {"playing": true}}\n'), {"playing": True}
        )


FAKE_ADAPTER = """
import json, os, sys, time
state = os.path.join(sys.argv[1].rsplit("/", 1)[0], "state")
if sys.argv[3] == "get":
    with open(state + ".get") as file:
        answer = file.read()
    if answer == "hang":
        time.sleep(30)
    print(answer)
    sys.exit(0)
last = None
while True:
    with open(state) as file:
        now = file.read()
    if now == "exit":
        sys.exit(3)
    if now != last:
        last = now
        if now.startswith("raw:"):
            print(now[4:], flush=True)
        else:
            print(json.dumps({"type": "data", "diff": False, "payload": json.loads(now)}), flush=True)
    time.sleep(0.01)
"""


class NowPlaying(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        perl = os.path.join(self.dir.name, "perl")
        with open(perl, "w") as file:
            file.write(f"#!{sys.executable}\n" + FAKE_ADAPTER)
        os.chmod(perl, 0o755)
        self.state(payload(4242, "com.a"))
        self.state([], ".get")
        self.now_playing = mac.NowPlaying(self.dir.name, perl)
        self.addCleanup(self.now_playing.close)

    def state(self, value, suffix=""):
        path = os.path.join(self.dir.name, "state" + suffix)
        with open(path + ".new", "w") as file:
            file.write(value if isinstance(value, str) else json.dumps(value))
        os.replace(path + ".new", path)

    def until(self, prefer, want):
        found = []
        settle(
            lambda: found.append(self.now_playing.current(prefer)) or found[-1] == want
        )
        return found[-1]

    def test_follows_play_pause_and_loss(self):
        a = mac.Session(4242, "com.a", None, None)
        self.assertEqual(self.until(None, a), a)
        self.state(payload(4242, "com.a", playing=False))
        self.assertIsNone(self.until(a, None))
        self.state(payload(4242, "com.a"))
        self.assertEqual(self.until(None, a), a)
        self.state({})
        self.assertIsNone(self.until(a, None))

    def test_keeps_a_player_that_still_plays_when_another_takes_over(self):
        a = mac.Session(4242, "com.a", None, None)
        b = mac.Session(77, "com.b", None, None)
        self.assertEqual(self.until(None, a), a)
        self.state([payload(4242, "com.a")], ".get")
        self.state(payload(77, "com.b"))
        settle(lambda: mac.session(self.now_playing.payload) == b)
        with mock.patch.object(mac, "PIN_S", 0.05):
            for _ in range(10):
                self.assertEqual(self.now_playing.current(a), a)
                time.sleep(0.03)
            self.state([payload(4242, "com.a", playing=False)], ".get")
            kept = self.until(a, None)
        self.assertIsNone(kept)
        self.assertEqual(self.now_playing.current(None), b)

    def test_an_unreadable_report_after_playing_is_not_playing(self):
        a = mac.Session(4242, "com.a", None, None)
        self.state([payload(4242, "com.a")], ".get")
        oversized = payload(4242, "com.a", playing=False, artworkData="A" * 4096)
        cut = json.dumps({"payload": payload(4242, "com.a", playing=False)})[:-9]
        with mock.patch.object(mac, "LINE_BYTES", 1024):
            for broken in (oversized, "raw:" + cut):
                self.state(payload(4242, "com.a"))
                self.assertEqual(self.until(None, a), a)
                self.state(broken)
                self.assertTrue(settle(lambda: self.now_playing.payload is None))
                self.assertIsNone(self.now_playing.current(a))

    def test_an_adapter_that_dies_stops_even_while_a_pin_query_runs(self):
        a = mac.Session(4242, "com.a", None, None)
        self.assertEqual(self.until(None, a), a)
        self.state("hang", ".get")
        self.state(payload(77, "com.b"))
        self.assertTrue(
            settle(
                lambda: (self.now_playing.payload or {}).get("processIdentifier") == 77
            )
        )
        self.assertEqual(self.now_playing.current(a), a)
        self.assertTrue(self.now_playing.asking)
        self.state("exit")
        self.assertTrue(settle(lambda: self.now_playing.process is None))
        self.assertTrue(self.now_playing.asking)
        self.assertIsNone(self.now_playing.current(a))

    def test_a_failing_start_is_reported_and_kept_through_retries(self):
        missing = mac.NowPlaying(self.dir.name, os.path.join(self.dir.name, "missing"))
        self.assertIsNone(missing.current())
        self.assertIn("cannot start", missing.problem())
        self.state("exit")
        with mock.patch.object(mac, "RESTART_S", 0.02):
            self.assertIsNone(self.until(None, None))
            self.assertTrue(
                settle(
                    lambda: (
                        self.now_playing.current() is None
                        and self.now_playing.problem()
                    )
                )
            )
            seen = set()
            end = time.monotonic() + 0.5
            while time.monotonic() < end:
                self.assertIsNone(self.now_playing.current())
                seen.add(self.now_playing.problem())
                time.sleep(0.01)
        self.assertEqual(len(seen), 1)
        self.assertIn("exited with 3", seen.pop())

    def test_an_adapter_that_dies_is_reported_and_restarted(self):
        a = mac.Session(4242, "com.a", None, None)
        self.assertEqual(self.until(None, a), a)
        self.state("exit")
        self.assertIsNone(self.until(a, None))
        self.assertIn("exited with 3", self.now_playing.problem())
        self.state(payload(4242, "com.a"))
        with mock.patch.object(mac, "RESTART_S", 0.05):
            self.now_playing.next_start = 0.0
            self.assertEqual(self.until(None, a), a)
        self.assertIsNone(self.now_playing.problem())


class Detection(unittest.TestCase):
    def test_only_the_vendor_interfaces_match(self):
        corne = 0x4653, 0x0004
        self.assertTrue(mac.matches(0xFEED, 0x60E2, 2, WOOTING, wooting_hid.WOOTING))
        self.assertFalse(mac.matches(0xFEED, 0x60E2, 0, TYPING, wooting_hid.WOOTING))
        self.assertFalse(mac.matches(0xFEED, 0x60E2, 2, None, wooting_hid.WOOTING))
        self.assertTrue(
            mac.matches(*corne, 1, wooting_hid.RAW_DESCRIPTOR, wooting_hid.CORNE)
        )
        self.assertFalse(
            mac.matches(*corne, 0, wooting_hid.RAW_DESCRIPTOR, wooting_hid.CORNE)
        )
        self.assertFalse(mac.matches(*corne, 1, TYPING, wooting_hid.CORNE))
        self.assertFalse(
            mac.matches(
                *corne, 1, wooting_hid.RAW_DESCRIPTOR + b"\0", wooting_hid.CORNE
            )
        )
        self.assertFalse(
            mac.matches(*corne, 1, wooting_hid.RAW_DESCRIPTOR, wooting_hid.LULU)
        )

    def test_finds_every_board_by_registry_entry(self):
        services = [
            (0x10, 0xFEED, 0x60E2, 0, TYPING),
            (0x11, 0xFEED, 0x60E2, 2, WOOTING),
            (0x20, 0x4653, 0x0004, 0, TYPING),
            (0x21, 0x4653, 0x0004, 1, wooting_hid.RAW_DESCRIPTOR),
            (0x30, 0x4273, 0x7685, 1, wooting_hid.RAW_DESCRIPTOR),
            (0x40, 0x05AC, 0x0342, 0, TYPING),
        ]
        self.assertEqual(
            mac.find_all(services),
            [
                (0x11, "IOHIDDevice 0x11", wooting_hid.WOOTING),
                (0x21, "IOHIDDevice 0x21", wooting_hid.CORNE),
                (0x30, "IOHIDDevice 0x30", wooting_hid.LULU),
            ],
        )

    def test_io_errors_become_errnos_the_writer_knows(self):
        gone = mac.failure(0xE00002D9 - (1 << 32), "x")
        self.assertIn(gone.errno, wooting_hid.GONE)
        self.assertIsInstance(mac.failure(0xE00002E2, "x"), PermissionError)
        self.assertIn(mac.failure(0xE00002EB, "x").errno, music.TRANSIENT)


class FakeCF(types.SimpleNamespace):
    """IOKit as far as Output uses it, for an existing device."""

    def __init__(self, open_result=0, results=()):
        results = list(results)
        super().__init__(reports=[], closed=[], entries=[])
        calls = {
            "IORegistryEntryIDMatching": lambda entry: (
                self.entries.append(entry) or entry
            ),
            "IOServiceGetMatchingService": lambda port, matching: matching,
            "IOHIDDeviceCreate": lambda allocator, service: 7,
            "IOObjectRelease": lambda service: None,
            "IOHIDDeviceOpen": lambda device, options: open_result,
            "IOHIDDeviceSetReport": lambda device, kind, number, data, length: (
                self.reports.append((kind, number, bytes(data), length))
                or (results.pop(0) if results else 0)
            ),
            "IOHIDDeviceClose": lambda device, options: self.closed.append(device),
            "CFRelease": lambda ref: None,
        }
        for name, call in calls.items():
            setattr(self, name, call)


class Outputs(unittest.TestCase):
    def setUp(self):
        self.out = io.StringIO()
        self.status = music.Status(self.out)

    def write(self, board, fake, report):
        with mock.patch.object(mac, "cf", lambda: fake):
            output = mac.Output("IOHIDDevice 0x2a", board, self.status)
            output.put(report)
            output.close()
            output.thread.join(5)
        return output

    def test_the_wooting_gets_a_sixty_byte_feature_report_without_its_number(self):
        fake = FakeCF()
        frame = music.packet(True, bytes(range(16)), ((1, 2, 3), (4, 5, 6)))
        self.write(wooting_hid.WOOTING, fake, frame)
        self.assertEqual(fake.entries, [0x2A])
        self.assertEqual(fake.reports, [(mac.FEATURE, 0, frame, 60)])
        self.assertEqual(fake.closed, [7])

    def test_a_split_gets_a_32_byte_output_report(self):
        fake = FakeCF()
        frame = music.packet(True, bytes(range(16)))
        self.write(wooting_hid.CORNE, fake, frame)
        self.assertEqual(fake.reports, [(mac.OUTPUT, 0, frame[:32], 32)])

    def test_an_unplugged_board_ends_its_output(self):
        fake = FakeCF(results=[0xE00002D9 - (1 << 32)])
        output = self.write(wooting_hid.LULU, fake, music.packet(True))
        self.assertFalse(output.alive)
        self.assertIn("disconnected", self.out.getvalue())

    def test_a_refused_open_points_at_input_monitoring(self):
        fake = FakeCF(open_result=0xE00002E2)
        keyboards = mac.keyboards(self.status)
        keyboards.locate = lambda: [(1, "IOHIDDevice 0x1", wooting_hid.WOOTING)]
        with (
            mock.patch.object(mac, "cf", lambda: fake),
            mock.patch.object(music, "ACL_GRACE_S", 0.0),
        ):
            for _ in range(2):
                keyboards.next_search = 0.0
                keyboards.send(music.packet(True))
        self.assertIn("Input Monitoring", self.out.getvalue())
        self.assertEqual(keyboards.outputs, {})


TAPS = []


class Tap(music.Capture):
    """A stand-in for music-lighting-tap: `audio` written as it plays, then `code` once it ends."""

    def __init__(self, target, audio=None, delay=0.0, code=0, ends=False):
        self.target = target
        self.fd, self.writer = os.pipe()
        os.set_blocking(self.fd, False)
        self.code = code
        self.process = types.SimpleNamespace(wait=lambda *_: self.code)
        self.verified = True
        self.rest = b""
        self.closed = False
        self.lock = threading.Lock()
        TAPS.append(self)
        if ends:
            self.end()
        elif audio is not None:
            threading.Thread(target=self.play, args=(audio, delay), daemon=True).start()

    def end(self):
        with self.lock:
            if self.writer is not None:
                os.close(self.writer)
                self.writer = None

    def play(self, audio, delay):
        time.sleep(delay)
        begun = time.monotonic()
        at = 0
        while True:
            due = int((time.monotonic() - begun) * music.RATE)
            part = np.take(audio, range(at, due), mode="wrap")
            with self.lock:
                if self.closed or self.writer is None:
                    return
                os.write(self.writer, part.astype("<f4").tobytes())
            at = due
            time.sleep(0.005)

    def close(self):
        with self.lock:
            self.closed = True
            if self.writer is not None:
                os.close(self.writer)
                self.writer = None
            os.close(self.fd)


class Script:
    """Now Playing that follows (seconds, session) steps, then interrupts the loop."""

    def __init__(self, start, steps, problem=None):
        self.start = start
        self.steps = steps
        self.problem_text = problem
        self.closed = False

    def current(self, prefer):
        elapsed = time.monotonic() - self.start
        if elapsed > self.steps[-1][0]:
            raise KeyboardInterrupt
        return next(s for until, s in self.steps if elapsed < until)

    def problem(self):
        return self.problem_text

    def close(self):
        self.closed = True


class Recorder:
    def __init__(self, start):
        self.start = start
        self.sent = []

    def send(self, report):
        self.sent.append((time.monotonic() - self.start, report))


A = mac.Session(100, "com.electron.feishin", None, RED_BLUE)
B = mac.Session(200, "com.apple.WebKit.GPU", "com.apple.Safari", GREEN)


@unittest.skipIf(
    sys.platform == "darwin" and "NIX_BUILD_TOP" in os.environ,
    "the Darwin nix builder runs in the background, where a 20 ms wait takes 140",
)
class Loop(unittest.TestCase):
    def setUp(self):
        TAPS.clear()
        self.start = time.monotonic()
        self.keyboard = Recorder(self.start)
        self.out = io.StringIO()

    def run_loop(self, steps, capture, listed=PROCESSES, problem=None):
        now_playing = Script(self.start, steps, problem)
        with self.assertRaises(KeyboardInterrupt):
            mac.run(
                self.keyboard,
                music.Status(self.out),
                now_playing,
                listed if callable(listed) else lambda: listed,
                capture,
            )
        self.assertTrue(now_playing.closed)
        self.assertTrue(all(t.closed for t in TAPS))
        return self.keyboard.sent

    def test_switching_players_shows_neither_old_audio_nor_old_cover(self):
        loud = tone(0.4, 440, 0.3)
        quiet = np.zeros(int(1.6 * music.RATE))

        def capture(target):
            if target == (100, 101, 102):
                return Tap(target, np.concatenate([loud, quiet]))
            return Tap(target, loud, delay=0.3)

        def slowly(artwork):
            if artwork == GREEN:
                time.sleep(0.4)
            return mac.art_colors(artwork)

        artwork = music.Artwork
        with mock.patch.object(music, "Artwork", lambda _: artwork(slowly)):
            sent = self.run_loop(
                [(2.3, A), (3.3, B), (3.9, None), (4.1, None)], capture
            )
        self.assertEqual([t.target for t in TAPS], [(100, 101, 102), (200, 201)])
        self.assertTrue(all(len(r) == 60 and r[:4] == b"WML\x02" for _, r in sent))
        a = [(t, r) for t, r in sent if t < 2.3]
        self.assertTrue(all(tuple(r[6:9]) == RED for t, r in a if t > 0.3))
        self.assertTrue(any(r[18] > 100 for _, r in a))
        passage = [r for t, r in a if 1.5 < t < 2.0]
        self.assertTrue(passage)
        self.assertTrue(
            all(r[4] & music.PLAYING and not any(r[12:28]) for r in passage)
        )
        self.assertTrue(any(r[18] > 100 for t, r in a if t > 2.1))
        switched = next(t for t, r in sent if t > 2.3 and not r[4] & music.PALETTE)
        self.assertLess(switched, 2.3 + music.POLL_S + 0.1)
        b = [(t, r) for t, r in sent if switched <= t < 3.3]
        self.assertFalse(any(tuple(r[6:9]) == RED for _, r in b))
        self.assertFalse(any(r[4] & music.PALETTE for t, r in b if t < switched + 0.3))
        self.assertTrue(all(r[7] == 255 for t, r in b if t > switched + 0.6))
        self.assertFalse(any(any(r[12:28]) for t, r in b if t < switched + 0.25))
        self.assertTrue(any(r[18] > 100 for t, r in b if t > switched + 0.4))
        streaming = [t for t, r in b if t > switched + 0.5 and r[18] > 100]
        rate = (len(streaming) - 1) / (streaming[-1] - streaming[0])
        self.assertAlmostEqual(rate, music.FPS, delta=4)
        stops = [t for t, r in sent if not r[4]]
        self.assertEqual(len(stops), 1)
        self.assertAlmostEqual(stops[0], 3.3, delta=0.35)
        self.assertEqual(sent[-1][1], music.packet(False))
        log = self.out.getvalue()
        self.assertIn("com.electron.feishin is playing; listening to its audio", log)
        self.assertIn("com.apple.Safari is playing", log)
        self.assertNotIn(RED_BLUE[:16], log)

    def test_denied_permission_is_explained_and_retried_slowly(self):
        def capture(target):
            return Tap(target, code=mac.EX_NOPERM, ends=True)

        with (
            mock.patch.object(mac, "DENIED_S", 0.4),
            mock.patch.object(music, "REFRESH_S", 0.1),
        ):
            sent = self.run_loop([(1.0, A), (1.1, None)], capture)
        self.assertIn("System Audio Recording", self.out.getvalue())
        self.assertIn(len(TAPS), (2, 3))
        self.assertTrue(any(r[4] & music.PLAYING for _, r in sent))
        self.assertEqual(sent[-1][1], music.packet(False))

    def test_a_changed_device_or_new_permission_restarts_the_tap_at_once(self):
        calls = []

        def capture(target):
            calls.append(time.monotonic() - self.start)
            if len(calls) == 1:
                return Tap(target, code=mac.EX_TEMPFAIL, ends=True)
            return Tap(target, tone(0.2, 440, 0.3))

        self.run_loop([(0.6, A), (0.7, None)], capture)
        self.assertEqual(len(calls), 2)
        self.assertLess(calls[1] - calls[0], 0.3)

    def test_a_player_not_yet_playing_audio_falls_back_to_all_output(self):
        quiet = [dict(p, output=False) for p in PROCESSES]
        self.run_loop(
            [(0.4, A), (0.5, None)],
            lambda target: Tap(target, np.zeros(10)),
            listed=quiet,
        )
        self.assertEqual(TAPS[0].target, ())
        self.assertIn("listening to all system output", self.out.getvalue())

    def test_an_unreadable_process_list_never_widens_the_tap(self):
        lists = iter([PROCESSES])
        with mock.patch.object(music, "REFRESH_S", 0.1):
            self.run_loop(
                [(0.6, A), (0.7, None)],
                lambda target: Tap(target, np.zeros(10)),
                listed=lambda: next(lists, None),
            )
        self.assertEqual([t.target for t in TAPS], [(100, 101, 102)])

    def test_nothing_is_tapped_until_the_processes_can_be_listed(self):
        self.run_loop(
            [(0.4, A), (0.5, None)],
            lambda target: Tap(target, np.zeros(10)),
            listed=None,
        )
        self.assertEqual(TAPS, [])
        self.assertIn("cannot list Core Audio's processes", self.out.getvalue())

    def test_a_now_playing_that_never_starts_says_why_once(self):
        problem = "cannot start /usr/bin/perl: No such file or directory"
        sent = self.run_loop([(0.6, None)], Tap, problem=problem)
        self.assertEqual(sent, [])
        self.assertEqual(self.out.getvalue().count(problem), 1)

    def test_losing_now_playing_stops_and_says_why(self):
        sent = self.run_loop(
            [(0.4, A), (0.8, None)],
            lambda target: Tap(target, np.zeros(10)),
            problem="the Now Playing adapter exited with 1",
        )
        self.assertEqual(sum(1 for _, r in sent if not r[4]), 1)
        self.assertIn("the Now Playing adapter exited with 1", self.out.getvalue())


@unittest.skipUnless(TAP, "needs the built music-lighting-tap")
class Resampling(unittest.TestCase):
    def convert(self, samples, rate, channels=1):
        played = np.repeat(samples[:, None], channels, axis=1).astype("<f4")
        out = subprocess.run(
            [TAP, "convert", str(rate), str(channels)],
            input=played.tobytes(),
            capture_output=True,
            check=True,
        ).stdout
        return np.frombuffer(out, "<f4")

    def test_every_rate_shows_the_same_spectrum_as_native_audio(self):
        native = music.Spectrum()
        native.push(tone(0.5, 1000, 0.25))
        expected = np.frombuffer(native.frame(), np.uint8).astype(int)
        for rate, channels in ((44100, 2), (48000, 2), (96000, 6), (32000, 1)):
            t = np.arange(rate // 2) / rate
            out = self.convert(0.25 * np.sin(2 * np.pi * 1000 * t), rate, channels)
            self.assertAlmostEqual(len(out), music.RATE // 2, delta=64)
            spectrum = music.Spectrum()
            spectrum.push(out)
            shown = np.frombuffer(spectrum.frame(), np.uint8).astype(int)
            self.assertLessEqual(np.abs(shown - expected).max(), 3, (rate, shown))

    def test_lists_audio_processes(self):
        listed = json.loads(
            subprocess.run([TAP, "processes"], capture_output=True, check=True).stdout
        )
        self.assertIsInstance(listed, list)
        for process in listed:
            self.assertIsInstance(process["pid"], int)
            self.assertEqual(process["lineage"][0], process["pid"])


def children(pid):
    found = (ctypes.c_int * 64)()
    count = ctypes.CDLL(None).proc_listchildpids(pid, found, ctypes.sizeof(found))
    return list(found[:count])


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    return True


@unittest.skipUnless(TAP, "needs the built music-lighting-tap")
class Shutdown(unittest.TestCase):
    """The tap's output pipe filled by a reader that stopped reading, through `convert`, which shares capture's output, wrapper and signals."""

    def full(self):
        zero = os.open("/dev/zero", os.O_RDONLY)
        self.addCleanup(os.close, zero)
        process = subprocess.Popen(
            [TAP, "convert", "48000", "2"], stdin=zero, stdout=subprocess.PIPE
        )
        self.addCleanup(lambda: process.poll() is None and process.kill())
        waiting = ctypes.c_int()

        def stalled():
            before = waiting.value
            fcntl.ioctl(process.stdout.fileno(), termios.FIONREAD, waiting)
            time.sleep(0.05)
            return waiting.value >= 8192 and waiting.value == before

        self.assertTrue(settle(stalled))
        return process, children(process.pid)

    def test_a_full_pipe_does_not_hold_up_a_stop(self):
        process, _ = self.full()
        process.terminate()
        self.assertEqual(process.wait(music.CLOSE_S), 0)
        process.stdout.close()

    def test_closing_ends_the_tap_and_its_child_without_a_kill(self):
        process, wrapped = self.full()
        capture = mac.Capture.__new__(mac.Capture)
        capture.process = process
        with mock.patch.object(process, "kill", side_effect=AssertionError("killed")):
            capture.close()
        self.assertEqual(process.returncode, 0)
        self.assertFalse([pid for pid in wrapped if alive(pid)])


@unittest.skipUnless(sys.platform == "darwin", "needs IOKit")
class IOKit(unittest.TestCase):
    def test_reads_hid_devices_and_matches_none_but_the_boards(self):
        services = mac.cf().services()
        self.assertIsInstance(services, list)
        found = mac.find_all(services)
        for entry, _, board in found:
            self.assertIn(board, wooting_hid.BOARDS)
            self.assertIsInstance(entry, int)

    def test_a_missing_entry_cannot_be_opened(self):
        with self.assertRaises(OSError) as raised:
            mac.Output(
                "IOHIDDevice 0x1", wooting_hid.WOOTING, music.Status(io.StringIO())
            )
        self.assertIn(raised.exception.errno, wooting_hid.GONE)


if __name__ == "__main__":
    unittest.main()
