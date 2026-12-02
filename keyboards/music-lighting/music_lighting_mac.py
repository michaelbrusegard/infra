"""Lights the same keyboards on macOS with the music the Now Playing app is playing.

Now Playing comes from the private MediaRemote framework through
mediaremote-adapter, which only Apple's /usr/bin/perl may load. The audio
comes from a Core Audio process tap on that app's processes, made by
music-lighting-tap inside Music Lighting.app, the bundle macOS asks for System
Audio Recording. Process taps only hear playback, and the tap's aggregate
device leaves out an output device that also records. The keyboards are written through IOKit, to the same vendor interfaces Linux uses.
"""

import base64
import binascii
import ctypes
import ctypes.util
import errno
import functools
import json
import os
import select
import subprocess
import threading
import time
from typing import NamedTuple

import music_lighting as music
from wooting_hid import BOARDS

PERL = "/usr/bin/perl"
ADAPTER = os.environ.get("MUSIC_LIGHTING_ADAPTER", "")
TAP = os.environ.get("MUSIC_LIGHTING_TAP", "")
LINE_BYTES = 16 << 20
RESTART_S = 5.0
PIN_S = 1.0
PIN_TIMEOUT_S = 3.0
DENIED_S = 10.0
ALLOWED = 0
EX_NOINPUT = 66
EX_TEMPFAIL = 75
EX_NOPERM = 77
SETTINGS = "System Settings > Privacy & Security > Screen & System Audio Recording"
WAITING = "waiting for an app in macOS Now Playing"
SHARED = ("com.apple.WebKit.",)
DENIED = (
    "macOS refused it. Allow the program that started music-lighting in "
    "System Settings > Privacy & Security > Input Monitoring, then restart it"
)
USB = 3
FEATURE = 2
OUTPUT = 1
IO_RETURN = {
    0xE00002C0: errno.ENODEV,
    0xE00002D9: errno.ENODEV,
    0xE00002D7: errno.ENODEV,
    0xE00002ED: errno.ENODEV,
    0xE00002C1: errno.EACCES,
    0xE00002E2: errno.EACCES,
    0xE00002C5: errno.EBUSY,
    0xE00002D6: errno.ETIMEDOUT,
    0xE00002D5: errno.EPIPE,
}


class Session(NamedTuple):
    """A Now Playing app that is playing, named only by its bundle identifiers or pid."""

    pid: int
    bundle: str | None
    parent: str | None
    artwork: str | None

    @property
    def name(self):
        return self.parent or self.bundle or f"process {self.pid}"

    @property
    def player(self):
        return self.pid, self.bundle


def session(payload):
    """The playing session in an adapter payload, or None when nothing plays."""
    if not isinstance(payload, dict) or payload.get("playing") is not True:
        return None
    pid = payload.get("processIdentifier")
    bundle = payload.get("bundleIdentifier")
    if not isinstance(pid, int) or pid <= 0:
        return None
    parent = payload.get("parentApplicationBundleIdentifier")
    artwork = payload.get("artworkData")
    return Session(
        pid,
        bundle if isinstance(bundle, str) and bundle else None,
        parent if isinstance(parent, str) and parent else None,
        artwork if isinstance(artwork, str) and artwork else None,
    )


def art_colors(artwork):
    """Album colours for base64 cover bytes, or None."""
    if len(artwork) > (music.ART_BYTES + 2) // 3 * 4:
        return None
    try:
        data = base64.b64decode(artwork, validate=True)
    except (binascii.Error, ValueError):
        return None
    return music.album_colors(data)


def targets(processes, player):
    """The pids of the player's Core Audio processes while one of them plays, otherwise () to hear all system output.

    A process is the player's when it is the player, descends from it, or
    carries the app's own bundle identifier. A helper that many apps share,
    like WebKit's GPU process, counts only as the player itself.
    """
    app = player.parent or player.bundle
    if app and app.startswith(SHARED):
        app = None
    found = []
    playing = False
    for process in processes:
        pid = process.get("pid")
        bundle = process.get("bundle") or ""
        lineage = process.get("lineage") or []
        named = app is not None and (bundle == app or bundle.startswith(app + "."))
        if isinstance(pid, int) and (
            pid == player.pid or player.pid in lineage or named
        ):
            found.append(pid)
            playing = playing or process.get("output") is True
    return tuple(sorted(found)) if playing else ()


class Lines:
    """Whole lines from a pipe, and None for one longer than `limit` or cut off, which is skipped rather than held."""

    def __init__(self, stream, limit=LINE_BYTES):
        self.stream = stream
        self.limit = limit

    def __iter__(self):
        while line := self.stream.readline(self.limit + 1):
            if line.endswith(b"\n"):
                yield line
                continue
            yield None
            while line and not line.endswith(b"\n"):
                line = self.stream.readline(self.limit + 1)


def parsed(line):
    """The payload of one adapter line, or None when it cannot be read."""
    try:
        event = json.loads(line) if line is not None else None
    except ValueError:
        return None
    payload = event.get("payload") if isinstance(event, dict) else None
    return payload if isinstance(payload, dict) else None


class NowPlaying:
    """macOS Now Playing, streamed by the adapter in one /usr/bin/perl process.

    A player that is still playing keeps being followed when another app
    takes over Now Playing, as on Linux, by asking the adapter for it by its
    bundle identifier every PIN_S. A report that cannot be read counts as
    nothing playing, and so does an adapter that has exited, until its
    restart reports again.
    """

    def __init__(self, adapter=ADAPTER, perl=PERL):
        self.command = [
            perl,
            os.path.join(adapter, "mediaremote-adapter.pl"),
            os.path.join(adapter, "MediaRemoteAdapter.framework"),
        ]
        self.lock = threading.Lock()
        self.process = None
        self.payload = None
        self.failure = None
        self.next_start = 0.0
        self.pin = None
        self.kept = None
        self.asking = False
        self.asked = -PIN_S

    def start(self):
        try:
            process = subprocess.Popen(
                [
                    *self.command,
                    "stream",
                    "--no-diff",
                    "--debounce=100",
                    "--allow-missing-title",
                ],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
            )
        except OSError as error:
            with self.lock:
                self.failure = f"cannot start {self.command[0]}: {error.strerror}"
            return
        with self.lock:
            self.process = process
            self.payload = None
        threading.Thread(target=self.read, args=(process,), daemon=True).start()

    def read(self, process):
        for line in Lines(process.stdout, LINE_BYTES):
            payload = parsed(line)
            with self.lock:
                if self.process is process:
                    self.payload = payload
                    if payload is not None:
                        self.failure = None
        code = process.wait()
        process.stdout.close()
        with self.lock:
            if self.process is process:
                self.process = None
                self.payload = None
                self.failure = f"the Now Playing adapter exited with {code}; MediaRemote may have changed in this macOS"

    def problem(self):
        """Why Now Playing cannot be read, kept through restarts until the adapter reports again."""
        with self.lock:
            return self.failure

    def current(self, prefer=None):
        """The session to follow: `prefer`'s while it plays and another app holds Now Playing, otherwise Now Playing's own if it plays."""
        now = time.monotonic()
        with self.lock:
            process, payload = self.process, self.payload
            if process is None:
                self.pin = None
        if process is None:
            if now >= self.next_start:
                self.next_start = now + RESTART_S
                self.start()
            return None
        live = session(payload)
        other = payload.get("processIdentifier") if payload else None
        if (
            prefer is None
            or prefer.bundle is None
            or not isinstance(other, int)
            or other == prefer.pid
        ):
            with self.lock:
                self.pin = None
            return live
        return self.pinned(prefer)

    def pinned(self, prefer):
        """`prefer` while the adapter has not yet said whether it still plays, then what it said."""
        now = time.monotonic()
        with self.lock:
            if self.pin != prefer.player:
                self.pin, self.kept = prefer.player, prefer
            due = not self.asking and now - self.asked >= PIN_S
            if due:
                self.asking, self.asked = True, now
            kept = self.kept
        if due:
            threading.Thread(target=self.ask, args=(prefer,), daemon=True).start()
        return kept

    def ask(self, prefer):
        try:
            out = subprocess.run(
                [
                    *self.command,
                    "get",
                    f"--bundle-id={prefer.parent or prefer.bundle}",
                    "--allow-missing-title",
                ],
                stdin=subprocess.DEVNULL,
                capture_output=True,
                timeout=PIN_TIMEOUT_S,
                check=False,
            ).stdout
            entries = json.loads(out)
        except (OSError, subprocess.SubprocessError, ValueError):
            entries = None
        found = [session(e) for e in entries] if isinstance(entries, list) else []
        kept = next(
            (s for s in found if s is not None and s.player == prefer.player), None
        )
        with self.lock:
            self.asking = False
            if self.pin == prefer.player:
                self.kept = kept

    def close(self):
        with self.lock:
            process, self.process = self.process, None
        if process is not None:
            process.terminate()
            try:
                process.wait(1)
            except subprocess.TimeoutExpired:
                process.kill()


def processes(tap=TAP):
    """Core Audio's client processes, each with its pid, bundle and parent pids."""
    try:
        out = subprocess.run(
            [tap, "processes"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            timeout=2,
            check=True,
        ).stdout
        listed = json.loads(out)
    except (OSError, subprocess.SubprocessError, ValueError):
        return None
    return listed if isinstance(listed, list) else None


class Capture(music.Capture):
    """music-lighting-tap on `target`'s processes, or all system output when it is ()."""

    def __init__(self, target, tap=TAP):
        self.target = target
        self.process = subprocess.Popen(
            [tap, "capture", *map(str, target)],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
        )
        self.fd = self.process.stdout.fileno()
        os.set_blocking(self.fd, False)
        self.verified = True
        self.rest = b""


class CF:
    """The few CoreFoundation and IOKit calls the keyboards need."""

    def __init__(self):
        cf = ctypes.CDLL(ctypes.util.find_library("CoreFoundation"))
        io = ctypes.CDLL(ctypes.util.find_library("IOKit"))
        p, u32, i32, u64 = (
            ctypes.c_void_p,
            ctypes.c_uint32,
            ctypes.c_int32,
            ctypes.c_uint64,
        )
        index = ctypes.c_long
        for lib, name, result, args in (
            (cf, "CFRelease", None, [p]),
            (cf, "CFGetTypeID", ctypes.c_ulong, [p]),
            (cf, "CFNumberGetTypeID", ctypes.c_ulong, []),
            (cf, "CFDataGetTypeID", ctypes.c_ulong, []),
            (cf, "CFNumberGetValue", ctypes.c_bool, [p, index, p]),
            (cf, "CFDataGetLength", index, [p]),
            (cf, "CFDataGetBytePtr", p, [p]),
            (cf, "CFStringCreateWithCString", p, [p, ctypes.c_char_p, u32]),
            (io, "IOServiceMatching", p, [ctypes.c_char_p]),
            (io, "IORegistryEntryIDMatching", p, [u64]),
            (io, "IOServiceGetMatchingServices", i32, [u32, p, ctypes.POINTER(u32)]),
            (io, "IOServiceGetMatchingService", u32, [u32, p]),
            (io, "IOIteratorNext", u32, [u32]),
            (io, "IOObjectRelease", i32, [u32]),
            (io, "IORegistryEntryGetRegistryEntryID", i32, [u32, ctypes.POINTER(u64)]),
            (io, "IORegistryEntryCreateCFProperty", p, [u32, p, p, u32]),
            (
                io,
                "IORegistryEntrySearchCFProperty",
                p,
                [u32, ctypes.c_char_p, p, p, u32],
            ),
            (io, "IOHIDDeviceCreate", p, [p, u32]),
            (io, "IOHIDDeviceOpen", i32, [p, u32]),
            (io, "IOHIDDeviceClose", i32, [p, u32]),
            (io, "IOHIDDeviceSetReport", i32, [p, ctypes.c_int, index, p, index]),
        ):
            function = getattr(lib, name)
            function.restype = result
            function.argtypes = args
            setattr(self, name, function)
        self.number_type = self.CFNumberGetTypeID()
        self.data_type = self.CFDataGetTypeID()
        self.keys = {}

    def key(self, name):
        if name not in self.keys:
            self.keys[name] = self.CFStringCreateWithCString(
                None, name.encode(), 0x08000100
            )
        return self.keys[name]

    def value(self, ref):
        if not ref:
            return None
        try:
            kind = self.CFGetTypeID(ref)
            if kind == self.number_type:
                number = ctypes.c_int64()
                self.CFNumberGetValue(ref, 4, ctypes.byref(number))
                return number.value
            if kind == self.data_type:
                return ctypes.string_at(
                    self.CFDataGetBytePtr(ref), self.CFDataGetLength(ref)
                )
            return None
        finally:
            self.CFRelease(ref)

    def property(self, service, name):
        return self.value(
            self.IORegistryEntryCreateCFProperty(service, self.key(name), None, 0)
        )

    def search(self, service, name):
        return self.value(
            self.IORegistryEntrySearchCFProperty(
                service, b"IOService", self.key(name), None, 3
            )
        )

    def services(self):
        """(registry id, VendorID, ProductID, interface number, report descriptor) for every HID device."""
        iterator = ctypes.c_uint32()
        if self.IOServiceGetMatchingServices(
            0, self.IOServiceMatching(b"IOHIDDevice"), ctypes.byref(iterator)
        ):
            return []
        found = []
        try:
            while service := self.IOIteratorNext(iterator):
                try:
                    entry = ctypes.c_uint64()
                    self.IORegistryEntryGetRegistryEntryID(service, ctypes.byref(entry))
                    found.append(
                        (
                            entry.value,
                            self.property(service, "VendorID"),
                            self.property(service, "ProductID"),
                            self.search(service, "bInterfaceNumber"),
                            self.property(service, "ReportDescriptor"),
                        )
                    )
                finally:
                    self.IOObjectRelease(service)
        finally:
            self.IOObjectRelease(iterator)
        return found


@functools.cache
def cf():
    return CF()


def ids(board):
    _, bus, vendor, product = board.hid_id.replace("=", ":").split(":")
    return int(bus, 16), int(vendor, 16), int(product, 16)


def matches(vendor, product, interface, descriptor, board):
    """The same test as wooting_hid.matches, on what IOKit says about a HID interface."""
    if ids(board)[1:] != (vendor, product) or not isinstance(descriptor, bytes):
        return False
    if board.raw:
        return interface == int(board.interface) and descriptor == board.descriptor
    return descriptor.startswith(board.descriptor)


def path(entry):
    return f"IOHIDDevice {entry:#x}"


def find_all(services=None):
    """(key, path, board) for every board's music interface. The registry entry id names it, and a replug renews it."""
    found = []
    for entry, vendor, product, interface, descriptor in (
        cf().services() if services is None else services
    ):
        for board in BOARDS:
            if ids(board)[0] == USB and matches(
                vendor, product, interface, descriptor, board
            ):
                found.append((entry, path(entry), board))
                break
    return found


def failure(code, what):
    code &= 0xFFFFFFFF
    number = IO_RETURN.get(code, errno.EIO)
    error = PermissionError if number == errno.EACCES else OSError
    return error(number, f"{what} failed with IOReturn {code:#x}")


class Output(music.Output):
    """music.Output through IOHIDDeviceSetReport, which takes the report without its leading report number 0."""

    def open(self):
        lib = cf()
        service = lib.IOServiceGetMatchingService(
            0, lib.IORegistryEntryIDMatching(int(self.path.split()[-1], 16))
        )
        if not service:
            raise OSError(errno.ENODEV, "gone")
        try:
            self.device = lib.IOHIDDeviceCreate(None, service)
        finally:
            lib.IOObjectRelease(service)
        if not self.device:
            raise OSError(errno.ENODEV, "gone")
        result = lib.IOHIDDeviceOpen(self.device, 0)
        if result:
            lib.CFRelease(self.device)
            raise failure(result, "IOHIDDeviceOpen")

    def release(self):
        cf().IOHIDDeviceClose(self.device, 0)
        cf().CFRelease(self.device)

    def write(self, report):
        if self.board.raw:
            kind, data = OUTPUT, music.raw_wire(report)[1:]
        else:
            kind, data = FEATURE, bytes(music.wire(report)[1:])
        result = cf().IOHIDDeviceSetReport(self.device, kind, 0, data, len(data))
        if result:
            raise failure(result, "IOHIDDeviceSetReport")


def keyboards(status):
    return music.Keyboards(status, find_all, Output, DENIED)


def run(keyboard, status, now_playing=None, list_processes=processes, capture=Capture):
    now_playing = now_playing or NowPlaying()
    status(WAITING)
    artwork = music.Artwork(art_colors)
    visualizer = music.Visualizer()
    tap = None
    player = None
    playing = False
    next_poll = next_refresh = 0.0

    def stop_capture():
        nonlocal tap
        if tap is not None:
            tap.close()
            tap = None
        visualizer.reset()

    def ended(code):
        if code == EX_NOPERM:
            status(
                f"macOS does not allow Music Lighting to record system audio; allow it in {SETTINGS}, under System Audio Recording Only"
            )
            return DENIED_S
        if code == EX_TEMPFAIL:
            return 0.0
        if code != EX_NOINPUT:
            status(f"the audio tap stopped with {code}; trying again")
        return music.REFRESH_S

    try:
        while True:
            now = time.monotonic()
            if now >= next_poll:
                next_poll = now + music.POLL_S
                current = now_playing.current(player)
                if (current and current.player) != (player and player.player):
                    stop_capture()
                    artwork.want(None)
                    next_refresh = now
                    if current:
                        status(f"{current.name} is playing")
                player = current
                if player:
                    artwork.want(player.artwork)
                    if not playing:
                        playing = True
                        visualizer.reset()
                elif playing:
                    playing = False
                    stop_capture()
                    keyboard.send(music.packet(False))
                if not playing:
                    status(now_playing.problem() or WAITING)
            if playing and now >= next_refresh:
                next_refresh = now + music.REFRESH_S
                listed = list_processes()
                if listed is None:
                    if tap is None:
                        status("cannot list Core Audio's processes; trying again")
                    target = tap.target if tap else None
                else:
                    target = targets(listed, player)
                if tap is not None and tap.target != target:
                    stop_capture()
                if tap is None and target is not None:
                    try:
                        tap = capture(target)
                    except OSError as error:
                        status(f"cannot start music-lighting-tap: {error.strerror}")
                    else:
                        status(
                            f"{player.name} is playing; listening to "
                            + (
                                "its audio"
                                if target
                                else "all system output until it plays audio of its own"
                            )
                        )
            wait = next_poll - now
            if playing:
                wait = min(wait, visualizer.due() - now)
            ready, _, _ = select.select([tap.fd] if tap else [], [], [], max(0.0, wait))
            if ready:
                samples = tap.read()
                if samples is None:
                    code = tap.process.wait()
                    stop_capture()
                    next_refresh = time.monotonic() + ended(code)
                else:
                    visualizer.feed(samples, time.monotonic())
            now = time.monotonic()
            if playing and now >= visualizer.due():
                report = visualizer.tick(now, artwork.current())
                if report is not None:
                    keyboard.send(report)
    finally:
        stop_capture()
        now_playing.close()
        if playing:
            keyboard.send(music.packet(False))


def main(argv=None):
    music.main(argv, run, keyboards, "the app in macOS Now Playing")


if __name__ == "__main__":
    main()
