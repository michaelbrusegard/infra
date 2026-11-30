"""Lights the Wooting 60HE v2, Corne v4.1 and Lulu RP2040 with the music an MPRIS player is playing.

It listens to that player's PipeWire stream, or the default output's monitor
when no stream can be tied to the player, and never to a capture device. It
keeps nothing on disk and prints no track metadata.
"""

import argparse
import colorsys
import errno
import fcntl
import http.client
import io
import json
import math
import os
import select
import signal
import stat
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
import warnings

import numpy as np
from wooting_hid import GONE, RULES, find_all

SIZE = 60
RAW_SIZE = 32
MAGIC = b"WML"
VERSION = 2
PLAYING = 1
PALETTE = 2
BANDS = 16
BANDS_AT = 12
HEARTBEAT_S = 0.25
POLL_S = 0.25
REFRESH_S = 2.0
VERIFY_S = 0.25
SEARCH_S = 1.0
ACL_GRACE_S = 1.0
RETRIES = 5
RETRY_S = 0.02
CLOSE_S = 1.0
RATE = 32000
FPS = 30
FRAME_S = 1 / FPS
STALE_S = 0.2
PRINT_S = 0.1
ART_BYTES = 8 << 20
ART_PIXELS = 16_000_000
ART_TIMEOUT_S = 3.0
ALLOWED_SOURCES = frozenset({"Stream/Output/Audio", "Audio/Sink"})
MPRIS = "org.mpris.MediaPlayer2."
MPRIS_PATH = "/org/mpris/MediaPlayer2"
TRANSIENT = {
    errno.EPROTO,
    errno.EILSEQ,
    errno.ETIME,
    errno.ETIMEDOUT,
    errno.EPIPE,
    errno.EIO,
}
SILENT = bytes(BANDS)
DENIED = f"{RULES} gives the logged-in user access; check it is installed, then replug the keyboard"


def hidiocsfeature(length):
    return (3 << 30) | (length << 16) | (ord("H") << 8) | 0x06


def packet(playing, bands=SILENT, colors=None):
    report = bytearray(SIZE)
    report[0:3] = MAGIC
    report[3] = VERSION
    if playing:
        report[4] = PLAYING | (PALETTE if colors else 0)
        if colors:
            report[6:9] = bytes(colors[0])
            report[9:12] = bytes(colors[1])
        if len(bands) != BANDS:
            raise ValueError(f"a spectrum has {BANDS} bands, not {len(bands)}")
        report[BANDS_AT : BANDS_AT + BANDS] = bytes(
            max(0, min(255, round(b))) for b in bands
        )
    return bytes(report)


def wire(report):
    if len(report) != SIZE:
        raise ValueError(f"a music report is {SIZE} bytes, not {len(report)}")
    return bytearray(1) + report


def raw_wire(report):
    """Report number 0 and the report's first RAW_SIZE bytes, which hold all of it, for a raw HID board."""
    if len(report) != SIZE:
        raise ValueError(f"a music report is {SIZE} bytes, not {len(report)}")
    return bytes(1) + bytes(report[:RAW_SIZE])


class Spectrum:
    """The loudness of BANDS log-spaced bands of mono float samples at RATE, each 0 to 255.

    Bands below SPLIT_HZ come from a LONG Hann window, which bass needs to be
    told apart, and the rest from a SHORT one, which keeps hits crisp; SHORT
    is twice a frame, so no sample falls between frames. A band's level is
    its power in dB, lifted TILT_DB an octave above TILT_HZ because music
    thins out towards the treble. Levels rise at once and fall RELEASE_DB a
    second. The RANGE_DB shown follows the music's loudness slowly, so it
    reads at any volume without the bands pumping on each kick, and a band
    under GATE_DB, the noise floor, is dark however quiet the music is.
    """

    LOW_HZ = 45.0
    HIGH_HZ = 14000.0
    SPLIT_HZ = 130.0
    LONG = 4096
    SHORT = 2048
    GATE_DB = -80.0
    TILT_HZ = 1000.0
    TILT_DB = 4.5
    RANGE_DB = 50.0
    HEADROOM_DB = 6.0
    REFERENCE_DB = -18.0
    QUIETEST_DB = -45.0
    RISE_S = 0.5
    FALL_DB = 4.0
    RELEASE_DB = 72.0
    FLOOR_DB = -200.0

    def __init__(self, rate=RATE):
        self.edges = np.geomspace(self.LOW_HZ, self.HIGH_HZ, BANDS + 1)
        centers = np.sqrt(self.edges[:-1] * self.edges[1:])
        self.tilt = self.TILT_DB * np.maximum(0.0, np.log2(centers / self.TILT_HZ))
        self.windows = []
        for size in (self.LONG, self.SHORT):
            window = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(size) / size)
            width = rate / size
            bins = np.arange(size // 2 + 1) * width
            overlap = np.clip(
                np.minimum(bins + width / 2, self.edges[1:, None])
                - np.maximum(bins - width / 2, self.edges[:-1, None]),
                0.0,
                None,
            )
            uses = (self.edges[:-1] < self.SPLIT_HZ) == (size == self.LONG)
            weights = overlap / width * uses[:, None]
            scale = 4 / (size * np.sum(window**2))
            self.windows.append((size, window, weights * scale))
        self.buffer = np.zeros(self.LONG)
        self.reference = self.REFERENCE_DB
        self.reset()

    def reset(self):
        """Forget the audio heard, keeping how loud the music has been."""
        self.buffer[:] = 0.0
        self.held = np.full(BANDS, self.FLOOR_DB)

    def push(self, samples):
        samples = np.nan_to_num(
            np.asarray(samples, dtype=np.float64)[-self.LONG :],
            nan=0.0,
            posinf=0.0,
            neginf=0.0,
        )
        self.buffer = np.roll(self.buffer, -len(samples))
        self.buffer[len(self.buffer) - len(samples) :] = samples

    def power(self):
        """Each band's power, full scale sine being 1."""
        total = np.zeros(BANDS)
        for size, window, weights in self.windows:
            bins = np.fft.rfft(self.buffer[-size:] * window)
            total += weights @ (bins.real**2 + bins.imag**2)
        return total

    def frame(self, dt=FRAME_S):
        power = self.power()
        audible = power > 10 ** (self.GATE_DB / 10)
        level = np.where(
            audible,
            10 * np.log10(np.maximum(power, 1e-30)) + self.tilt,
            self.FLOOR_DB,
        )
        if audible.any():
            loudest = level.max()
            if loudest > self.reference:
                self.reference += (loudest - self.reference) * (
                    1 - math.exp(-dt / self.RISE_S)
                )
            else:
                self.reference = max(loudest, self.reference - self.FALL_DB * dt)
            self.reference = min(0.0, max(self.QUIETEST_DB, self.reference))
        self.held = np.maximum(
            level, np.maximum(self.FLOOR_DB, self.held - self.RELEASE_DB * dt)
        )
        top = self.reference + self.HEADROOM_DB
        shown = np.clip((self.held - (top - self.RANGE_DB)) / self.RANGE_DB, 0.0, 1.0)
        return bytes(np.rint(shown * 255).astype(np.uint8))


class Visualizer:
    """The reports to send while a player plays: FPS a second while there is
    something to show, and a silent one every HEARTBEAT_S otherwise.

    Only the latest samples are shown, however many queued up, and none once
    STALE_S passes without any.
    """

    def __init__(self, spectrum=None):
        self.spectrum = spectrum or Spectrum()
        self.reset()

    def reset(self):
        self.spectrum.reset()
        self.heard = None
        self.bands = SILENT
        self.next_frame = 0.0
        self.sent = -math.inf

    def feed(self, samples, now):
        if len(samples):
            self.spectrum.push(samples)
            self.heard = now

    def due(self):
        if self.heard is not None or self.bands != SILENT:
            return self.next_frame
        return self.sent + HEARTBEAT_S

    def tick(self, now, colors=None):
        """The report to send now, or None."""
        if self.heard is not None and now - self.heard > STALE_S:
            self.spectrum.reset()
            self.heard = None
        bands = SILENT if self.heard is None else self.spectrum.frame()
        self.next_frame += FRAME_S
        if self.next_frame < now + FRAME_S / 2:
            self.next_frame = now + FRAME_S
        changed = bands != SILENT or self.bands != SILENT
        self.bands = bands
        if not changed and now < self.sent + HEARTBEAT_S:
            return None
        self.sent = now
        return packet(True, bands, colors)


def read_art(url, limit=ART_BYTES, timeout=ART_TIMEOUT_S):
    """The bytes behind a file or HTTP(S) art URL, or None if they cannot be had within the limits."""
    try:
        parts = urllib.parse.urlsplit(url)
        if parts.scheme == "file":
            if parts.netloc not in ("", "localhost"):
                return None
            fd = os.open(
                urllib.parse.unquote(parts.path),
                os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC,
            )
            with os.fdopen(fd, "rb") as file:
                if not stat.S_ISREG(os.fstat(file.fileno()).st_mode):
                    return None
                data = file.read(limit + 1)
        elif parts.scheme in ("http", "https"):
            deadline = time.monotonic() + timeout
            request = urllib.request.Request(
                url, headers={"User-Agent": "wooting-music"}
            )
            chunks = []
            size = 0
            with urllib.request.urlopen(request, timeout=timeout) as response:
                while size <= limit:
                    if time.monotonic() > deadline:
                        return None
                    chunk = response.read(65536)
                    if not chunk:
                        break
                    chunks.append(chunk)
                    size += len(chunk)
            data = b"".join(chunks)
        else:
            return None
    except (OSError, ValueError, http.client.HTTPException):
        return None
    return data if len(data) <= limit else None


def vivid(rgb):
    top = max(rgb)
    if top == 0:
        return (255, 255, 255)
    return tuple(round(channel * 255 / top) for channel in rgb)


def album_colors(data):
    """Two colours for the cover: the most prominent vivid one, and the one that best stands apart from it."""
    from PIL import Image

    if not data:
        return None
    Image.MAX_IMAGE_PIXELS = ART_PIXELS
    try:
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(io.BytesIO(data)) as image:
                image.draft("RGB", (64, 64))
                small = image.convert("RGB")
        small.thumbnail((64, 64))
        paletted = small.quantize(colors=8, method=Image.Quantize.MEDIANCUT)
        palette = paletted.getpalette()
        counts = paletted.getcolors()
    except Exception:
        return None
    if not counts or not palette:
        return None
    clusters = [(count, tuple(palette[3 * i : 3 * i + 3])) for count, i in counts]

    def score(cluster):
        count, rgb = cluster
        _, saturation, value = colorsys.rgb_to_hsv(*(c / 255 for c in rgb))
        return count * (0.15 + saturation) * (0.15 + value)

    def distance(x, y):
        return math.dist(x, y) / math.dist((0, 0, 0), (255, 255, 255))

    first = max(clusters, key=score)
    others = [c for c in clusters if distance(c[1], first[1]) >= 0.15]
    second = (
        max(others, key=lambda c: score(c) * distance(c[1], first[1]))
        if others
        else first
    )
    return vivid(first[1]), vivid(second[1])


class Artwork:
    """Album colours for the latest art URL, loaded off the main loop and kept only in memory."""

    def __init__(self, load=None):
        self.load = load or (lambda url: album_colors(read_art(url)))
        self.lock = threading.Lock()
        self.url = None
        self.colors = None

    def want(self, url):
        with self.lock:
            if url == self.url:
                return
            self.url = url
            if not url:
                self.colors = None
                return
        threading.Thread(target=self.fetch, args=(url,), daemon=True).start()

    def fetch(self, url):
        colors = self.load(url)
        with self.lock:
            if self.url == url:
                self.colors = colors

    def current(self):
        with self.lock:
            return self.colors


def ancestors(pid, proc="/proc"):
    seen = []
    while pid > 1 and pid not in seen and len(seen) < 32:
        seen.append(pid)
        try:
            with open(os.path.join(proc, str(pid), "stat")) as file:
                pid = int(file.read().rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            break
    return seen


def nodes(objects):
    return {
        o["id"]: (o["info"].get("props", {}), o["info"].get("state"))
        for o in objects
        if o.get("type") == "PipeWire:Interface:Node" and o.get("info")
    }


def links(objects):
    return [
        (o["info"]["output-node-id"], o["info"]["input-node-id"])
        for o in objects
        if o.get("type") == "PipeWire:Interface:Link" and o.get("info")
    ]


def player_stream(objects, pid, identity, lineage=ancestors):
    """The serial of the player's output stream, or None to fall back to the default output's monitor."""
    candidates = []
    for props, state in nodes(objects).values():
        if props.get("media.class") != "Stream/Output/Audio":
            continue
        stream_pid = props.get("application.process.id")
        related = (
            bool(pid) and isinstance(stream_pid, int) and pid in lineage(stream_pid)
        )
        named = bool(identity) and (
            str(props.get("application.name", "")).casefold() == identity.casefold()
        )
        serial = props.get("object.serial")
        if (related or named) and serial is not None:
            candidates.append((state == "running", related, serial))
    return max(candidates)[2] if candidates else None


def capture_sources(objects, capture_pid):
    """The media classes of the nodes linked into the capture's own node."""
    graph = nodes(objects)
    clients = {
        o["id"]
        for o in objects
        if o.get("type") == "PipeWire:Interface:Client"
        and (o.get("info") or {}).get("props", {}).get("application.process.id")
        == capture_pid
    }
    ours = {
        node
        for node, (props, _) in graph.items()
        if props.get("client.id") in clients
        or props.get("application.process.id") == capture_pid
    }
    return {
        graph.get(output, ({}, None))[0].get("media.class")
        for output, node in links(objects)
        if node in ours
    }


def pipewire_graph():
    try:
        out = subprocess.run(
            ["pw-dump"], capture_output=True, timeout=2, check=True
        ).stdout
        return json.loads(out)
    except (OSError, subprocess.SubprocessError, ValueError):
        return None


class Capture:
    """pw-record on the player's stream, or on the default output's monitor when target is None."""

    def __init__(self, target):
        self.target = target
        props = [
            "stream.capture.sink = true",
            "node.passive = true",
            "node.name = wooting-music",
            'media.name = "Wooting music lighting"',
        ]
        if target is not None:
            props.append("node.dont-reconnect = true")
        command = [
            "pw-record",
            "--rate",
            str(RATE),
            "--channels",
            "1",
            "--format",
            "f32",
            "--latency",
            "10ms",
            "-P",
            "{ " + " ".join(props) + " }",
        ]
        if target is not None:
            command += ["--target", str(target)]
        command.append("-")
        self.process = subprocess.Popen(
            command,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
        )
        self.fd = self.process.stdout.fileno()
        os.set_blocking(self.fd, False)
        self.verified = False
        self.rest = b""

    def read(self):
        """All the samples waiting, or None once pw-record has gone."""
        chunks = [self.rest]
        while True:
            try:
                data = os.read(self.fd, 1 << 16)
            except BlockingIOError:
                break
            if not data:
                return None
            chunks.append(data)
        data = b"".join(chunks)
        whole = len(data) - len(data) % 4
        self.rest = data[whole:]
        return np.frombuffer(data[:whole], dtype="<f4")

    def close(self):
        self.process.terminate()
        try:
            self.process.wait(1)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
        self.process.stdout.close()


class Players:
    """The session's MPRIS players, over D-Bus."""

    def __init__(self):
        from jeepney.io.blocking import open_dbus_connection

        self.connection = open_dbus_connection(bus="SESSION")

    def call(self, message):
        from jeepney.wrappers import unwrap_msg

        return unwrap_msg(self.connection.send_and_get_reply(message, timeout=0.5))

    def property(self, name, interface, key):
        from jeepney import DBusAddress, Properties

        address = DBusAddress(MPRIS_PATH, name, interface)
        return self.call(Properties(address).get(key))[0][1]

    def safely(self, function, *args):
        from jeepney.wrappers import DBusErrorResponse

        try:
            return function(*args)
        except (DBusErrorResponse, TimeoutError):
            return None

    def active(self, prefer):
        """The bus name of a playing player, keeping `prefer` while it plays."""
        from jeepney.bus_messages import message_bus

        names = sorted(
            n for n in self.call(message_bus.ListNames())[0] if n.startswith(MPRIS)
        )
        playing = [
            n
            for n in names
            if self.safely(self.property, n, MPRIS + "Player", "PlaybackStatus")
            == "Playing"
        ]
        if prefer in playing:
            return prefer
        return playing[0] if playing else None

    def describe(self, name):
        from jeepney.bus_messages import message_bus

        identity = self.safely(
            self.property, name, "org.mpris.MediaPlayer2", "Identity"
        )
        reply = self.safely(self.call, message_bus.GetConnectionUnixProcessID(name))
        return identity or name[len(MPRIS) :], reply[0] if reply else None

    def art_url(self, name):
        metadata = self.safely(self.property, name, MPRIS + "Player", "Metadata")
        art = (metadata or {}).get("mpris:artUrl")
        return art[1] if art and art[0] == "s" and art[1] else None


class Status:
    def __init__(self, out=sys.stdout):
        self.out = out
        self.last = None
        self.lock = threading.Lock()

    def __call__(self, message):
        with self.lock:
            if message != self.last:
                print(message, file=self.out, flush=True)
                self.last = message


class Output:
    """One board's interface, sent the latest report by a thread of its own, so a
    board that is slow to answer holds up no other and only ever falls behind
    to the newest report. Closing sends what is still waiting first."""

    def __init__(self, path, board, status):
        self.path = path
        self.board = board
        self.status = status
        self.open()
        self.condition = threading.Condition()
        self.pending = None
        self.closing = False
        self.alive = True
        self.thread = threading.Thread(target=self.run, daemon=True)
        self.thread.start()

    def open(self):
        flags = os.O_WRONLY if self.board.raw else os.O_RDWR
        self.fd = os.open(self.path, flags | os.O_CLOEXEC)

    def release(self):
        os.close(self.fd)

    def put(self, report):
        with self.condition:
            self.pending = report
            self.condition.notify()

    def write(self, report):
        if self.board.raw:
            os.write(self.fd, raw_wire(report))
        else:
            fcntl.ioctl(self.fd, hidiocsfeature(SIZE + 1), wire(report))

    def deliver(self, report):
        """Whether the board is still there after sending it `report`, or a newer one."""
        for _ in range(RETRIES):
            try:
                self.write(report)
                return True
            except OSError as error:
                if error.errno in GONE:
                    self.status(
                        f"the {self.board.name} at {self.path} disconnected; waiting for it"
                    )
                    return False
                if error.errno not in TRANSIENT:
                    self.status(
                        f"the {self.board.name} at {self.path} failed: {error.strerror}"
                    )
                    return False
                self.status(
                    f"the {self.board.name} at {self.path} did not take a report: {error.strerror}"
                )
            with self.condition:
                self.condition.wait_for(lambda: self.pending is not None, RETRY_S)
                if self.pending is not None:
                    return True
        return True

    def run(self):
        try:
            while True:
                with self.condition:
                    self.condition.wait_for(
                        lambda: self.pending is not None or self.closing
                    )
                    report, self.pending = self.pending, None
                if report is None or not self.deliver(report):
                    return
        finally:
            self.alive = False
            self.release()

    def close(self):
        with self.condition:
            self.closing = True
            self.condition.notify()


class Keyboards:
    """Every connected board that shows music, each sent the same latest report.

    Boards are looked for at most every SEARCH_S while reports are sent, so
    one coming, going or coming back touches no other.
    """

    def __init__(self, status, locate=find_all, output=Output, denied=DENIED):
        self.status = status
        self.denied = denied
        self.locate = locate
        self.output = output
        self.outputs = {}
        self.seen = {}
        self.notes = {}
        self.next_search = 0.0

    def note(self, key, message):
        if self.notes.get(key) != message:
            self.notes[key] = message
            self.status(message)

    def search(self):
        now = time.monotonic()
        if now < self.next_search:
            return
        self.next_search = now + SEARCH_S
        found = {key: (path, board) for key, path, board in self.locate()}
        for key in list(self.outputs):
            output = self.outputs[key]
            if key in found and output.alive:
                continue
            del self.outputs[key]
            output.close()
            self.notes.pop(key, None)
            if output.alive:
                self.status(
                    f"the {output.board.name} at {output.path} disconnected; waiting for it"
                )
        for key in list(self.seen):
            if key not in found:
                del self.seen[key]
                self.notes.pop(key, None)
        for key, (path, board) in found.items():
            if key in self.outputs:
                continue
            self.seen.setdefault(key, now)
            try:
                self.outputs[key] = self.output(path, board, self.status)
            except PermissionError:
                if now - self.seen[key] >= ACL_GRACE_S:
                    self.note(
                        key,
                        f"cannot open {path}, the {board.name}: permission denied. {self.denied}",
                    )
                continue
            except OSError as error:
                if error.errno not in GONE:
                    self.note(
                        key, f"cannot open {path}, the {board.name}: {error.strerror}"
                    )
                continue
            self.note(key, f"sending to {path}, the {board.name}")
        if not found:
            self.status(
                "no Wooting 60HE v2, Corne v4.1 or Lulu RP2040 with the QMK firmware is connected; waiting for one"
            )

    def send(self, report):
        self.search()
        for output in self.outputs.values():
            output.put(report)

    def close(self):
        outputs, self.outputs = list(self.outputs.values()), {}
        for output in outputs:
            output.close()
        deadline = time.monotonic() + CLOSE_S
        for output in outputs:
            output.thread.join(max(0.0, deadline - time.monotonic()))


class Printer:
    """Stands in for the keyboard with --dry-run, printing each change of state
    and the spectrum at most every PRINT_S, and once when it falls silent."""

    LEVELS = " ▁▂▃▄▅▆▇█"

    def __init__(self, out=sys.stdout, clock=time.monotonic):
        self.out = out
        self.clock = clock
        self.state = None
        self.silent = None
        self.next_print = -math.inf

    def print(self, line):
        print(line, file=self.out, flush=True)

    def send(self, report):
        if not report[4] & PLAYING:
            state = "stopped"
        elif report[4] & PALETTE:
            state = f"playing, colours #{report[6:9].hex()} #{report[9:12].hex()}"
        else:
            state = "playing, no album colours"
        if state != self.state:
            self.state = state
            self.print(state)
        if not report[4] & PLAYING:
            self.silent = None
            return
        bands = report[BANDS_AT : BANDS_AT + BANDS]
        if not any(bands):
            if not self.silent:
                self.silent = True
                self.print("silence")
            return
        self.silent = False
        now = self.clock()
        if now < self.next_print:
            return
        self.next_print = now + PRINT_S
        bars = "".join(
            self.LEVELS[max(1, round(b * 8 / 255)) if b else 0] for b in bands
        )
        self.print(f"spectrum |{bars}| " + " ".join(f"{b:3}" for b in bands))

    def close(self):
        pass


def run(keyboard, status):
    try:
        players = Players()
    except (OSError, KeyError, ValueError) as error:
        sys.exit(f"cannot reach the D-Bus session bus for MPRIS players: {error}")
    status("waiting for an MPRIS player")
    artwork = Artwork()
    visualizer = Visualizer()
    capture = None
    refused = ()
    player = None
    identity = pid = None
    playing = False
    next_poll = next_refresh = 0.0

    def stop_capture():
        nonlocal capture
        if capture is not None:
            capture.close()
            capture = None
        visualizer.reset()

    try:
        while True:
            now = time.monotonic()
            if now >= next_poll:
                next_poll = now + POLL_S
                current = players.active(player)
                if current != player:
                    player = current
                    stop_capture()
                    refused = ()
                    next_refresh = now
                    if player:
                        identity, pid = players.describe(player)
                        status(f"{identity} is playing")
                if player:
                    artwork.want(players.art_url(player))
                    if not playing:
                        playing = True
                        visualizer.reset()
                elif playing:
                    playing = False
                    keyboard.send(packet(False))
                    status("nothing is playing; waiting for an MPRIS player")
            if playing and now >= next_refresh:
                next_refresh = now + REFRESH_S
                objects = pipewire_graph()
                if objects is None:
                    stop_capture()
                    status("PipeWire is not reachable; sending no spectrum")
                else:
                    target = player_stream(objects, pid, identity)
                    if capture is not None and capture.target != target:
                        stop_capture()
                    if capture is None and target not in refused:
                        try:
                            capture = Capture(target)
                        except OSError as error:
                            status(f"cannot start pw-record: {error.strerror}")
                        else:
                            next_refresh = now + VERIFY_S
                    elif capture is not None:
                        sources = capture_sources(objects, capture.process.pid)
                        if not sources:
                            capture.verified = False
                            next_refresh = now + VERIFY_S
                        elif sources <= ALLOWED_SOURCES:
                            if not capture.verified:
                                status(
                                    f"{identity} is playing; listening to "
                                    + (
                                        "its stream"
                                        if target is not None
                                        else "the default output"
                                    )
                                )
                            capture.verified = True
                        else:
                            stop_capture()
                            refused = (target,)
                            status(
                                "PipeWire linked the capture to something other than playback; not listening"
                            )
            wait = next_poll - now
            if playing:
                wait = min(wait, visualizer.due() - now)
            ready, _, _ = select.select(
                [capture.fd] if capture else [], [], [], max(0.0, wait)
            )
            if ready:
                samples = capture.read()
                if samples is None:
                    stop_capture()
                    next_refresh = time.monotonic() + VERIFY_S
                elif capture.verified:
                    visualizer.feed(samples, time.monotonic())
            now = time.monotonic()
            if playing and now >= visualizer.due():
                report = visualizer.tick(now, artwork.current())
                if report is not None:
                    keyboard.send(report)
    finally:
        stop_capture()
        if playing:
            keyboard.send(packet(False))


def main(argv=None, run=run, keyboards=Keyboards, player="the playing MPRIS player"):
    parser = argparse.ArgumentParser(
        prog="wooting-music",
        description=f"Show the spectrum of what {player} plays on the Wooting 60HE v2, Corne v4.1 and Lulu RP2040, in its album's colours.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="print the spectrum and state changes instead of sending them to the keyboards",
    )
    args = parser.parse_args(argv)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    status = Status()
    keyboard = Printer() if args.dry_run else keyboards(status)
    try:
        run(keyboard, status)
    except KeyboardInterrupt:
        pass
    except OSError as error:
        sys.exit(f"wooting-music stopped: {error}")
    finally:
        keyboard.close()


if __name__ == "__main__":
    main()
