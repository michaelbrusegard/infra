"""Finds the keyboards' vendor interfaces, the ones 70-gaming.rules opens to the logged-in user."""

import errno
import glob
import os
from typing import NamedTuple

RULES = "keyboards/wooting-60he-v2/host/70-gaming.rules"
HID_ID = "HID_ID=0003:0000FEED:000060E2"
DESCRIPTOR = bytes.fromhex("0657ff0901")
RAW_DESCRIPTOR = bytes.fromhex(
    "0657ff0902a1010962150026ff009520750881020963150026ff00952075089102c0"
)
GONE = {errno.ENODEV, errno.ENOENT, errno.ENXIO, errno.ESHUTDOWN}


class Board(NamedTuple):
    """A keyboard that shows music.

    The Wooting takes a feature report on the interface whose descriptor opens
    with `descriptor`. A raw HID board has an `interface`, takes a 32-byte
    output report there, and its descriptor must be `descriptor` exactly:
    RAW_DESCRIPTOR is QMK's whole raw HID one, with RAW_USAGE_PAGE 0xFF57 and
    RAW_USAGE_ID 0x02, 32 bytes in and 32 out and no report ID.
    """

    name: str
    hid_id: str
    descriptor: bytes
    interface: str | None = None

    @property
    def raw(self):
        return self.interface is not None


WOOTING = Board("Wooting 60HE v2", HID_ID, DESCRIPTOR)
CORNE = Board("Corne v4.1", "HID_ID=0003:00004653:00000004", RAW_DESCRIPTOR, "01")
LULU = Board("Lulu RP2040", "HID_ID=0003:00004273:00007685", RAW_DESCRIPTOR, "01")
BOARDS = (WOOTING, CORNE, LULU)


def matches(sys_path, board=WOOTING):
    try:
        with open(os.path.join(sys_path, "device/uevent")) as uevent:
            if board.hid_id not in uevent.read().split():
                return False
        if board.raw:
            with open(os.path.join(sys_path, "device/../bInterfaceNumber")) as number:
                if number.read().strip() != board.interface:
                    return False
        with open(
            os.path.join(sys_path, "device/report_descriptor"), "rb"
        ) as descriptor:
            if board.raw:
                return descriptor.read(4097) == board.descriptor
            return descriptor.read(len(board.descriptor)) == board.descriptor
    except OSError as error:
        if error.errno in GONE:
            return False
        raise


def find(root="/sys/class/hidraw"):
    for sys_path in sorted(glob.glob(os.path.join(root, "hidraw*"))):
        if matches(sys_path):
            return "/dev/" + os.path.basename(sys_path)
    return None


def find_all(root="/sys/class/hidraw"):
    """(key, device, board) for every board's interface. The key names the HID device, which a replug renews even when the hidraw number comes back."""
    found = []
    for sys_path in sorted(glob.glob(os.path.join(root, "hidraw*"))):
        for board in BOARDS:
            if matches(sys_path, board):
                key = os.path.realpath(os.path.join(sys_path, "device"))
                found.append((key, "/dev/" + os.path.basename(sys_path), board))
                break
    return found
