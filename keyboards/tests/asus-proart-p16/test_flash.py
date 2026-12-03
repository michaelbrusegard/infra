"""Rehearses flash.py against a model of the factory recovery's ISP handlers
on a synthetic chip: random bytes with valid A and B checksums and a selector
that prefers A. NOR programming only clears bits.

Usage: test_flash.py FLASH_PY ELF
"""

import importlib.util
import random
import sys
import tempfile
from pathlib import Path

SIZE = 0x40000
SLOT_A = (0x2000, 0x13800)


class Isp:
    def __init__(self, ff, img):
        self.ff = ff
        self.mem = bytearray(img)
        self.buf = bytearray(b"\xff" * ff.SECTOR)
        self.reply = bytes(64)
        self.log = []
        self.drop_after = None

    def _count(self):
        if self.drop_after is not None:
            if self.drop_after == 0:
                raise OSError("device dropped off the bus")
            self.drop_after -= 1

    def set_feature(self, p):
        sector = self.ff.SECTOR
        p = bytes(p) + bytes(64 - len(p))
        op = p[0]
        if op in (0xC2, 0xC3):
            self._count()
        if op == 0xC0:
            self.buf[:] = b"\xff" * sector
        elif op == 0xC1:
            off, n = p[1] | p[2] << 8, p[3]
            self.buf[off : off + n] = p[4 : 4 + n]
        elif op == 0xC2:
            a = p[3] << 16 | p[2] << 8
            for i in range(p[4]):
                self.mem[a + i * sector : a + (i + 1) * sector] = b"\xff" * sector
                self.log.append(("erase", a + i * sector))
        elif op == 0xC3:
            a, n = p[3] << 16 | p[2] << 8 | p[1], p[5] << 8 | p[4]
            self.mem[a : a + n] = bytes(
                x & y for x, y in zip(self.mem[a : a + n], self.buf[:n], strict=True)
            )
            self.log.append(("program", a))
        elif op == 0xD0:
            s = sum(self.buf) & 0xFFFF
            self.reply = bytes([0xD0, s & 0xFF, s >> 8]) + bytes(61)
        elif op == 0xD1:
            a, n = p[1] | p[2] << 8 | p[3] << 16, p[4]
            self.reply = (
                bytes([0xD1, p[1], p[2], p[3], n])
                + bytes(self.mem[a : a + n])
                + bytes(64)
            )

    def get_feature(self):
        return self.reply[:64]


def slot_checksum(img, lo, hi):
    c = (-sum(img[lo + 2 : hi])) & 0xFFFF
    img[lo : lo + 2] = c.to_bytes(2, "big")


def slot_ok(img, lo, hi):
    return img[lo : lo + 2] == ((-sum(img[lo + 2 : hi])) & 0xFFFF).to_bytes(2, "big")


def starts(ff, img):
    sel = ff.SELECTOR
    if img[sel + ff.CHIP_ID] | img[sel + ff.CHIP_ID + 1] << 8 != 0x8252:
        return "recovery"
    first = img[sel + ff.PREFERENCE] & 1
    slots = (SLOT_A, (ff.B_START, ff.B_END))
    for n in (first, first ^ 1):
        if slot_ok(img, *slots[n]):
            return "AB"[n]
    return "recovery"


def synthetic(ff, seed):
    img = bytearray(random.Random(seed).randbytes(SIZE))
    sel = ff.SELECTOR
    img[sel + ff.PREFERENCE] = 0
    img[sel + ff.CHIP_ID : sel + ff.CHIP_ID + 2] = (0x8252).to_bytes(2, "little")
    img[ff.B_VECTORS[0] : ff.B_VECTORS[0] + 4] = ff.B_FIRST_VECTOR
    slot_checksum(img, *SLOT_A)
    slot_checksum(img, ff.B_START, ff.B_END)
    return bytes(img)


def main():
    spec = importlib.util.spec_from_file_location("flash", sys.argv[1])
    ff = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(ff)
    ff.say = lambda *_: None
    elf = Path(sys.argv[2]).read_bytes()
    segments = ff.elf_segments(elf)
    state = Path(tempfile.mkdtemp())
    fails = []

    def check(name, ok):
        print(("ok   " if ok else "FAIL ") + name)
        if not ok:
            fails.append(name)

    def chip(img):
        isp = Isp(ff, img)
        return isp, ff.Chip(isp, sleep=lambda *_: None, session_age=lambda: 10)

    def refused(fn):
        try:
            fn()
        except ff.RefusedError:
            return True
        return False

    def fresh(name):
        ff.STATE = state / name / "asus.bin"

    stock = synthetic(ff, 1)
    check(
        "synthetic chip: selector prefers A, both slots valid",
        starts(ff, stock) == "A" and slot_ok(stock, ff.B_START, ff.B_END),
    )

    fresh("write")
    isp, c = chip(stock)
    ff.write(c, segments)
    after = bytes(isp.mem)
    check("write: the chip starts B", starts(ff, after) == "B")
    check(
        "write: nothing outside slot B and the selector changed",
        after[: ff.B_START] == stock[: ff.B_START]
        and after[ff.REGION_END :] == stock[ff.REGION_END :],
    )
    check(
        "write: only slot B and the selector erased or programmed",
        {a for _, a in isp.log} <= ff.WRITABLE,
    )
    check(
        "write: the selector is the last sector erased and programmed",
        isp.log[-2:] == [("erase", ff.SELECTOR), ("program", ff.SELECTOR)]
        and all(a != ff.SELECTOR for _, a in isp.log[:-2]),
    )
    check(
        "write: ASUS's slot B header, page signature and selector kept, apart from the checksum and preference byte",
        all(after[lo:hi] == stock[lo:hi] for lo, hi in ff.ASUS[:2])
        and after[ff.SELECTOR : ff.REGION_END]
        == stock[ff.SELECTOR : ff.SELECTOR + ff.PREFERENCE]
        + b"\x01"
        + stock[ff.SELECTOR + ff.PREFERENCE + 1 : ff.REGION_END],
    )
    check(
        "write: slot B holds the ELF's bytes, 0xff elsewhere in its code and vectors",
        all(after[lma : lma + len(chunk)] == chunk for lma, chunk in segments)
        and sum(len(chunk) for _, chunk in segments)
        + after[ff.B_CODE[0] : ff.B_VECTORS[1]].count(0xFF)
        >= ff.B_VECTORS[1] - ff.B_CODE[0],
    )
    check(
        "write: the ASUS bytes are saved",
        ff.load_saved() == [stock[lo:hi] for lo, hi in ff.ASUS],
    )

    n = len(isp.log)
    ff.write(c, segments)
    check("write again: nothing to do", len(isp.log) == n)

    old = bytearray(after)
    old[0x22000] ^= 0x5A
    slot_checksum(old, ff.B_START, ff.B_END)
    isp, c = chip(old)
    ff.write(c, segments)
    check(
        "update over an older QMK: the changed sector and the header, selector untouched",
        {a for _, a in isp.log} == {0x20000, 0x22000} and bytes(isp.mem) == after,
    )

    isp, c = chip(after)
    ff.rollback(c)
    check(
        "rollback: one sector, the selector",
        isp.log == [("erase", ff.SELECTOR), ("program", ff.SELECTOR)],
    )
    check(
        "rollback: A starts, slot B still holds QMK",
        starts(ff, isp.mem) == "A"
        and isp.mem[ff.B_START : ff.B_END] == after[ff.B_START : ff.B_END],
    )
    rolled = bytes(isp.mem)
    check(
        "rollback: the selector is stock's again",
        rolled[ff.SELECTOR : ff.REGION_END] == stock[ff.SELECTOR : ff.REGION_END],
    )
    n = len(isp.log)
    ff.rollback(c)
    check("rollback again: nothing to do", len(isp.log) == n)
    isp, c = chip(rolled)
    ff.write(c, segments)
    check(
        "write after a rollback: only the selector",
        isp.log == [("erase", ff.SELECTOR), ("program", ff.SELECTOR)]
        and bytes(isp.mem) == after,
    )

    fresh("late")
    isp, c = chip(stock)
    c.session_age = lambda: ff.SELECTOR_WINDOW + 1
    late = refused(lambda: ff.write(c, segments))
    check(
        "late session: slot B written, selector refused and left on A",
        late
        and isp.mem[ff.B_START : ff.B_END] == after[ff.B_START : ff.B_END]
        and starts(ff, isp.mem) == "A"
        and ff.SELECTOR not in {a for _, a in isp.log},
    )
    c.session_age = lambda: None
    check(
        "unknown session start: selector refused",
        refused(lambda: ff.write(c, segments)),
    )
    c.session_age = lambda: 10
    ff.write(c, segments)
    check(
        "  then a fresh session writes only the selector",
        bytes(isp.mem) == after
        and isp.log[-2:] == [("erase", ff.SELECTOR), ("program", ff.SELECTOR)],
    )

    for name, s in (
        ("boot block", 0x1000),
        ("slot A", 0x2000),
        ("factory recovery", 0x1E000),
        ("past the selector", ff.REGION_END),
    ):
        _, c = chip(stock)
        check(
            f"guard: refuses to write the {name} ({s:#x})",
            refused(lambda c=c, s=s: c.write_sector(s, b"\0" * ff.SECTOR)),
        )
    bad = bytearray(elf)
    phoff = int.from_bytes(bad[28:32], "little")
    bad[phoff + 12 : phoff + 16] = (0x2400).to_bytes(4, "little")
    check(
        "refuses an ELF that loads outside slot B",
        refused(lambda: ff.elf_segments(bytes(bad))),
    )

    fresh("unsaved")
    broken = bytearray(stock)
    broken[ff.B_START : ff.B_START + ff.SECTOR] = b"\xff" * ff.SECTOR
    isp, c = chip(broken)
    check(
        "refuses an erased slot B header with no saved copy, writing nothing",
        refused(lambda: ff.write(c, segments)) and not isp.log,
    )
    broken = bytearray(stock)
    broken[ff.SELECTOR : ff.REGION_END] = b"\xff" * ff.SECTOR
    isp, c = chip(broken)
    check(
        "refuses an erased selector with no saved copy, writing nothing",
        refused(lambda: ff.write(c, segments)) and not isp.log,
    )
    check("  and so does rollback", refused(lambda: ff.rollback(c)) and not isp.log)
    broken = bytearray(stock)
    broken[0x20100] ^= 1
    isp, c = chip(broken)
    check(
        "refuses a slot B header that fails its checksum with no saved copy",
        refused(lambda: ff.write(c, segments)) and not isp.log,
    )

    fresh("lost")
    isp, c = chip(stock)
    ff.write(c, segments)
    steps = len(isp.log)
    for k in (1, steps // 2, steps - 2, steps - 1):
        isp, c = chip(stock)
        isp.drop_after = k
        try:
            ff.write(c, segments)
            dropped = False
        except OSError:
            dropped = True
        state_k = starts(ff, isp.mem)
        check(
            f"device lost after {k} erase/program step(s): stops, chip starts {state_k}",
            dropped and state_k in ("A", "recovery"),
        )
        isp.drop_after = None
        ff.write(c, segments)
        check(
            "  then a second write completes the target from the saved ASUS bytes",
            bytes(isp.mem) == after,
        )

    isp, c = chip(after)
    isp.drop_after = 1
    try:
        ff.rollback(c)
        dropped = False
    except OSError:
        dropped = True
    check(
        "device lost with the selector erased during rollback: chip starts recovery",
        dropped and starts(ff, isp.mem) == "recovery",
    )
    isp.drop_after = None
    ff.rollback(c)
    check(
        "  then a second rollback restores the selector from the saved copy",
        bytes(isp.mem) == rolled,
    )

    def stock(answers):
        sent = []

        def feature(op, payload):
            sent.append((op, bytes(payload)))
            return answers.pop(0) if op == 7 else b""

        return sent, feature

    blank = b"\xa5" + b"\xff" * 62
    build = bytes.fromhex("a5 40 14") + b"FGA00000.H7606WW.001" + bytes(40)
    sent, feature = stock([blank, build])
    ff.request_recovery(feature, sleep=lambda *_: None)
    check(
        "stock: a blank version unlocks the vendor commands, then recovery is requested",
        (6, b"\xa5ITE Tech. Inc.\0") in sent
        and sent[-1] == (6, bytes.fromhex("a5 09")),
    )
    sent, feature = stock(
        [bytes.fromhex("a5 40 14") + b"NOT A BUILD STRING!!" + bytes(40)]
    )
    check(
        "stock: no recovery request without an ASUS build string",
        refused(lambda: ff.request_recovery(feature, sleep=lambda *_: None))
        and (6, bytes.fromhex("a5 09")) not in sent,
    )

    if fails:
        print(f"{len(fails)} check(s) failed")
        return 1
    print("flash rehearsal passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
