#!/usr/bin/env python3
"""Write QMK to slot B of the ProArt P16's keyboard controller, an ITE IT8252,
through its factory recovery (ISP) device 048d:89db, or hand control back to
the stock firmware in slot A.

The ISP code checks no address, so this tool does: it only erases or programs
slot B (0x20000-0x317ff) and the selector sector 0x31800. The bytes ASUS owns
there, slot B's header after its checksum, the vector page's signature and
the selector sector, are read from the chip and kept in STATE, so a write cut
short after an erase can still be finished.
"""

import argparse
import os
import re
import struct
import subprocess
import sys
import time
from pathlib import Path

PRODUCT = "ProArt P16 H7606WW_H7606WW"
USB_PORT = "3-4"
ISP_ID = (0x048D, 0x89DB)
STOCK_ID = (0x0B05, 0x19B6)
QMK_ID = (0xFEED, 0x1606)
STATE = Path("/var/lib/flash-forte-keyboard/asus.bin")

SECTOR = 0x400
BLOCK = 56
B_START, B_END = 0x20000, 0x31800
B_SECTORS = list(range(B_START, B_END, SECTOR))
SELECTOR = 0x31800
PREFERENCE = 0x48
CHIP_ID = 0x4A
REGION_END = SELECTOR + SECTOR
WRITABLE = frozenset([*B_SECTORS, SELECTOR])
B_CODE = (0x20400, 0x31400)
B_VECTORS = (0x31400, 0x31480)
B_FIRST_VECTOR = bytes.fromhex("48010200")
B_ENTRY = 0x20400
EM_NDS32 = 167
ASUS = ((0x20002, 0x20400), (0x31480, 0x31800), (SELECTOR, REGION_END))
ERASED = 0xFF
SELECTOR_WINDOW = 300
STOCK_BUILD = re.compile(rb"FGA[A-Z0-9]{5}\.[A-Z0-9]{7}\.[0-9]{3}")
STOCK_REPORT = 63
NAMES = {
    None: "nothing",
    STOCK_ID: "stock keyboard 0b05:19b6",
    ISP_ID: "factory recovery 048d:89db",
    QMK_ID: "QMK keyboard feed:1606",
}


def say(*a):
    print(*a, flush=True)


class RefusedError(Exception):
    pass


def erased(data):
    return data == bytes([ERASED]) * len(data)


class Region:
    """Slot B and the selector sector, 0x20000-0x31bff, as bytes."""

    def __init__(self, data):
        if len(data) != REGION_END - B_START:
            raise ValueError(f"region is {len(data)} bytes")
        self.data = bytearray(data)

    def get(self, lo, hi):
        return bytes(self.data[lo - B_START : hi - B_START])

    def put(self, lo, data):
        self.data[lo - B_START : lo - B_START + len(data)] = data

    def sector(self, s):
        return self.get(s, s + SECTOR)

    def checksum(self):
        return (-sum(self.get(B_START + 2, B_END))) & 0xFFFF

    def b_valid(self):
        return self.get(B_START, B_START + 2) == self.checksum().to_bytes(2, "big")

    def selector_ok(self):
        return selector_ok(self.sector(SELECTOR))

    def prefers_b(self):
        return self.sector(SELECTOR)[PREFERENCE] & 1 == 1

    def starts(self):
        if not self.selector_ok():
            return "recovery"
        if self.prefers_b() and self.b_valid():
            return "B (QMK)"
        return "A (stock)"


def selector_ok(sector):
    return struct.unpack_from("<H", sector, CHIP_ID)[0] == 0x8252


def elf_segments(data):
    if data[:4] != b"\x7fELF" or data[4] != 1 or data[5] != 1:
        raise RefusedError("not a little-endian ELF32")
    machine, _, entry, phoff = struct.unpack_from("<HIII", data, 18)
    if machine != EM_NDS32 or entry != B_ENTRY:
        raise RefusedError(f"not an NDS32 image entered at {B_ENTRY:#x}")
    phentsize, phnum = struct.unpack_from("<HH", data, 42)
    segments = []
    for i in range(phnum):
        p_type, off, _, paddr, filesz, _, _, _ = struct.unpack_from(
            "<8I", data, phoff + i * phentsize
        )
        if p_type != 1 or not filesz:
            continue
        end = paddr + filesz
        if not any(lo <= paddr and end <= hi for lo, hi in (B_CODE, B_VECTORS)):
            raise RefusedError(
                f"the ELF loads {paddr:#x}-{end:#x}, outside slot B's code and vectors"
            )
        segments.append((paddr, data[off : off + filesz]))
    return segments


def load_saved():
    if not STATE.exists():
        return None
    data = STATE.read_bytes()
    sizes = [hi - lo for lo, hi in ASUS]
    if len(data) != sum(sizes):
        raise RefusedError(f"{STATE} is {len(data)} bytes, want {sum(sizes)}")
    parts, at = [], 0
    for n in sizes:
        parts.append(data[at : at + n])
        at += n
    return parts


def save(parts):
    STATE.parent.mkdir(parents=True, exist_ok=True)
    tmp = STATE.with_suffix(".tmp")
    tmp.write_bytes(b"".join(parts))
    os.replace(tmp, STATE)


def asus_bytes(cur, saved):
    """The ASUS-owned ranges for a target: the chip's where they are intact,
    the saved copy where a write cut short erased them."""
    parts = []
    for n, (lo, hi) in enumerate(ASUS):
        now = cur.get(lo, hi)
        kept = saved[n] if saved else None
        intact = cur.selector_ok() if lo == SELECTOR else cur.b_valid()
        if now == kept or (intact and not erased(now)):
            parts.append(now)
        elif kept is not None and erased(now):
            parts.append(kept)
        else:
            missing = "" if saved else f", and {STATE} has no saved copy"
            raise RefusedError(
                f"the chip's {lo:#x}-{hi - 1:#x} is neither intact nor erased{missing}; nothing written"
            )
    return parts


def target_for(cur, segments, parts):
    t = Region(cur.data)
    t.put(B_START, bytes([ERASED]) * (B_END - B_START))
    for (lo, _), part in zip(ASUS, parts, strict=True):
        t.put(lo, part)
    for lma, chunk in segments:
        t.put(lma, chunk)
    if t.get(*B_VECTORS)[:4] != B_FIRST_VECTOR:
        raise RefusedError("slot B's first vector is not stock B's j 0x20400")
    t.put(B_START, t.checksum().to_bytes(2, "big"))
    if not t.prefers_b():
        t.put(SELECTOR + PREFERENCE, b"\x01")
    return t


class Hidraw:
    def __init__(self):
        import fcntl

        self.fcntl = fcntl
        nodes = list(
            Path(f"/sys/bus/usb/devices/{USB_PORT}/{USB_PORT}:1.0").glob(
                "*/hidraw/hidraw*"
            )
        )
        if len(nodes) != 1:
            raise RefusedError(f"no single hidraw node on USB port {USB_PORT}")
        self.fd = os.open(f"/dev/{nodes[0].name}", os.O_RDWR)
        info = fcntl.ioctl(
            self.fd, (2 << 30) | (8 << 16) | (ord("H") << 8) | 3, bytes(8)
        )
        _, vid, pid = struct.unpack("=IHH", info)
        if (vid, pid) != ISP_ID:
            os.close(self.fd)
            raise RefusedError(
                f"port {USB_PORT} is {vid:04x}:{pid:04x}, not the ISP device"
            )
        self.flen = self._probe()

    def _ioc(self, nr, size):
        return (3 << 30) | (size << 16) | (ord("H") << 8) | nr

    def _probe(self):
        for n in (65, 64, 66):
            try:
                self.fcntl.ioctl(self.fd, self._ioc(7, n), bytearray(n))
                return n
            except OSError:
                pass
        raise OSError("the ISP device answers no feature report")

    def set_feature(self, payload):
        buf = bytearray(self.flen)
        buf[1 : 1 + len(payload)] = payload
        self.fcntl.ioctl(self.fd, self._ioc(6, self.flen), buf)

    def get_feature(self):
        buf = bytearray(self.flen)
        self.fcntl.ioctl(self.fd, self._ioc(7, self.flen), buf)
        return bytes(buf[1:])


def device_mode():
    d = Path(f"/sys/bus/usb/devices/{USB_PORT}")
    try:
        return int((d / "idVendor").read_text(), 16), int(
            (d / "idProduct").read_text(), 16
        )
    except FileNotFoundError:
        return None


def isp_session_age():
    found = f"usb {USB_PORT}: New USB device found, idVendor={ISP_ID[0]:04x}, idProduct={ISP_ID[1]:04x}"
    log = subprocess.run(
        [
            "journalctl",
            "-k",
            "-b",
            "-o",
            "short-monotonic",
            "--no-pager",
            "--grep",
            found,
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    lines = log.stdout.strip().splitlines()
    if not lines or not lines[-1].startswith("["):
        return None
    return time.clock_gettime(time.CLOCK_MONOTONIC) - float(
        lines[-1][1 : lines[-1].index("]")]
    )


class Chip:
    def __init__(self, dev, sleep=time.sleep, session_age=isp_session_age):
        self.dev = dev
        self.sleep = sleep
        self.session_age = session_age

    def read_block(self, addr, n=BLOCK):
        a = bytes([addr & 0xFF, addr >> 8 & 0xFF, addr >> 16 & 0xFF])
        for _ in range(3):
            self.dev.set_feature(bytes([0xD1]) + a + bytes([n]))
            self.sleep(0.004)
            r = self.dev.get_feature()
            if r[0] == 0xD1 and r[1:4] == a:
                return r[5 : 5 + n]
            self.sleep(0.05)
        raise OSError(f"read failed at {addr:#x}")

    def read(self, lo, hi):
        out = bytearray()
        for a in range(lo, hi, BLOCK):
            out += self.read_block(a, min(BLOCK, hi - a))
        return bytes(out)

    def read_region(self):
        say("reading slot B and the selector (about 20 s)")
        return Region(self.read(B_START, REGION_END))

    def _guard(self, s):
        if s not in WRITABLE:
            raise RefusedError(f"refusing to erase or program sector {s:#07x}")

    def selector_window(self, written):
        age = self.session_age()
        if age is None or age > SELECTOR_WINDOW:
            when = "at an unknown time" if age is None else f"{age:.0f} s ago"
            raise RefusedError(
                f"recovery started {when}; the selector is only written in a session's first "
                f"{SELECTOR_WINDOW} s, and {written} sector(s) were written before it. "
                "Enter recovery again and run the same command"
            )

    def write_sector(self, s, d):
        self._guard(s)
        a = bytes([s & 0xFF, s >> 8 & 0xFF, s >> 16 & 0xFF])
        for attempt in range(1, 5):
            self.dev.set_feature(bytes([0xC0]))
            self.dev.set_feature(bytes([0xC2]) + a + b"\x01\x00")
            self.sleep(0.03)
            if not erased(self.read(s, s + SECTOR)):
                say(f"  {s:#07x}: erase not confirmed (try {attempt})")
                continue
            if erased(d):
                return
            for off in range(0, SECTOR, 57):
                chunk = d[off : off + 57]
                self.dev.set_feature(
                    bytes([0xC1, off & 0xFF, off >> 8, len(chunk)]) + chunk
                )
                self.sleep(0.005)
            self.dev.set_feature(bytes([0xD0]))
            self.sleep(0.008)
            r = self.dev.get_feature()
            if r[1] | r[2] << 8 != sum(d) & 0xFFFF:
                say(f"  {s:#07x}: staging sum mismatch (try {attempt})")
                continue
            self._guard(s)
            self.dev.set_feature(bytes([0xC3]) + a + b"\x00\x04")
            self.sleep(0.05)
            if self.read(s, s + SECTOR) == d:
                return
            say(f"  {s:#07x}: read-back mismatch (try {attempt})")
        raise OSError(f"sector {s:#07x} did not take after 4 tries")


def write(chip, segments):
    """Writes slot B's changed sectors in address order, then switches the
    selector to B once B reads back whole, and verifies both."""
    cur = chip.read_region()
    parts = asus_bytes(cur, load_saved())
    save(parts)
    target = target_for(cur, segments, parts)
    todo = [s for s in B_SECTORS if cur.sector(s) != target.sector(s)]
    switch = cur.sector(SELECTOR) != target.sector(SELECTOR)
    say(f"now starts {cur.starts()}; {len(todo) + switch} sector(s) to write")
    t = time.time()
    for i, s in enumerate(todo, 1):
        chip.write_sector(s, target.sector(s))
        if i % 10 == 0 or i == len(todo):
            say(f"  {i}/{len(todo)} sectors of slot B, {time.time() - t:.0f}s")
    if switch:
        if chip.read(B_START, B_END) != target.get(B_START, B_END):
            raise OSError(
                "slot B on the chip differs from the target; selector left as it was"
            )
        chip.selector_window(len(todo))
        chip.write_sector(SELECTOR, target.sector(SELECTOR))
    final = chip.read_region()
    if final.data != target.data:
        bad = sorted(s for s in WRITABLE if final.sector(s) != target.sector(s))
        raise OSError(
            "chip differs from the target at " + " ".join(f"{s:#x}" for s in bad[:8])
        )
    say(f"verified: the controller starts {final.starts()}")
    return final


def rollback(chip):
    """Switches the selector back to slot A, the only sector it writes."""
    cur = chip.read(SELECTOR, REGION_END)
    saved = load_saved()
    if selector_ok(cur):
        base = cur
    elif saved and erased(cur):
        base = saved[2]
    else:
        raise RefusedError(
            "the selector on the chip is neither intact nor erased with a saved copy; nothing written"
        )
    target = bytearray(base)
    target[PREFERENCE] = 0
    if cur == target:
        say("the selector already prefers A")
        return
    chip.selector_window(0)
    chip.write_sector(SELECTOR, bytes(target))
    say("verified: the controller starts A (stock)")


def restart(dev, seconds=20):
    dev.set_feature(bytes([0xC4]))
    t0 = time.monotonic()
    say("0.0s restart requested")
    last = ISP_ID
    while time.monotonic() - t0 < seconds:
        mode = device_mode()
        if mode != last:
            say(f"{time.monotonic() - t0:.1f}s {NAMES.get(mode, mode)}")
            last = mode
        time.sleep(0.05)
    say(f"port {USB_PORT} is now {NAMES.get(last, last)}")


def stock_hidraw():
    import fcntl

    nodes = list(
        Path(f"/sys/bus/usb/devices/{USB_PORT}/{USB_PORT}:1.0").glob("*/hidraw/hidraw*")
    )
    if len(nodes) != 1:
        raise RefusedError(f"no single hidraw node on USB port {USB_PORT}")
    fd = os.open(f"/dev/{nodes[0].name}", os.O_RDWR)
    info = fcntl.ioctl(fd, (2 << 30) | (8 << 16) | (ord("H") << 8) | 3, bytes(8))
    if struct.unpack("=IHH", info)[1:] != STOCK_ID:
        os.close(fd)
        raise RefusedError(f"port {USB_PORT} is not the stock keyboard")

    def feature(op, payload):
        buf = bytearray(STOCK_REPORT)
        buf[: len(payload)] = payload
        n = fcntl.ioctl(
            fd, (3 << 30) | (STOCK_REPORT << 16) | (ord("H") << 8) | op, buf
        )
        return bytes(buf[:n])

    return fd, feature


def request_recovery(feature, sleep=time.sleep):
    """Asks ASUS's firmware for factory recovery the way ASUS's updater does:
    read its build (unlocking the vendor commands first if it answers blank),
    check it is an ASUS keyboard build, then send the recovery command."""

    def version():
        feature(6, bytes.fromhex("a5 40 00"))
        return feature(7, b"\xa5")

    r = version()
    if len(r) >= 61 and r[0] in (0xA5, 0xFF) and r[1:61] == b"\xff" * 60:
        feature(6, b"\xa5ITE Tech. Inc.\0")
        sleep(0.1)
        r = version()
    build = r[3:23]
    if r[:3] != bytes.fromhex("a5 40 14") or not STOCK_BUILD.fullmatch(build):
        raise RefusedError(
            f"the stock keyboard reported no ASUS build: {r[:23].hex(' ')}"
        )
    say(f"stock firmware {build.decode('ascii')}: asking it for recovery")
    feature(6, bytes.fromhex("a5 09"))


def wait_for_recovery(timeout=120):
    mode = device_mode()
    if mode == ISP_ID:
        return
    if mode == STOCK_ID:
        fd, feature = stock_hidraw()
        try:
            request_recovery(feature)
        finally:
            os.close(fd)
    else:
        say("hold Delete + Right for 2 s to enter recovery")
    t0 = time.monotonic()
    while device_mode() != ISP_ID:
        if time.monotonic() - t0 > timeout:
            raise RefusedError(
                f"no factory recovery on port {USB_PORT} after {timeout} s"
            )
        time.sleep(0.2)
    say("factory recovery is up")
    time.sleep(1)


def main(argv=None):
    p = argparse.ArgumentParser(
        prog="flash-forte-keyboard", description=__doc__.split("\n\n")[0]
    )
    p.add_argument("--elf", required=True, help="the slot-B firmware image")
    p.add_argument(
        "command",
        nargs="?",
        default="write",
        choices=("write", "rollback", "reset", "status"),
        help="write QMK to slot B (the default), switch the selector back to stock's slot A, "
        "restart the controller from recovery, or show what the keyboard port is",
    )
    a = p.parse_args(argv)
    try:
        if Path("/sys/class/dmi/id/product_name").read_text().strip() != PRODUCT:
            raise RefusedError(f"this is not a {PRODUCT}")
        if a.command == "status":
            say(NAMES.get(device_mode(), f"unknown {device_mode()}"))
            return 0
        if os.geteuid() != 0:
            os.execvp("sudo", ["sudo", sys.executable, "-I", *sys.argv])
        segments = elf_segments(Path(a.elf).read_bytes())
        wait_for_recovery()
        dev = Hidraw()
        chip = Chip(dev)
        if a.command == "write":
            write(chip, segments)
        elif a.command == "rollback":
            rollback(chip)
        restart(dev)
    except RefusedError as e:
        print(f"refused: {e}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
