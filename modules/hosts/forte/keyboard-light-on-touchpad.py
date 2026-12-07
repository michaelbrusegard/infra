import glob
import os
import sys
import time

TOUCHPAD = "ASCF1A01:00 2808:0234 Touchpad"
KEYBOARD_HID_ID = "0003:0000FEED:00001606"
KEYBOARD_REPORT_ID = 1
KANA = 0x10
NUDGE_INTERVAL_SECONDS = 30


def touchpad_event_device():
    for name_file in glob.glob("/sys/class/input/event*/device/name"):
        with open(name_file) as f:
            if f.read().strip() == TOUCHPAD:
                return "/dev/input/" + name_file.split("/")[4]
    sys.exit(f"no input device named {TOUCHPAD}")


def keyboard_hidraw():
    for uevent in glob.glob("/sys/class/hidraw/hidraw*/device/uevent"):
        with open(uevent) as f:
            if f"HID_ID={KEYBOARD_HID_ID}\n" in f.read():
                return "/dev/" + uevent.split("/")[4]
    return None


def nudge_keyboard():
    path = keyboard_hidraw()
    if path is None:
        return
    try:
        fd = os.open(path, os.O_WRONLY)
        try:
            os.write(fd, bytes([KEYBOARD_REPORT_ID, KANA]))
            os.write(fd, bytes([KEYBOARD_REPORT_ID, 0]))
        finally:
            os.close(fd)
    except OSError as error:
        print(f"could not nudge {path}: {error}", file=sys.stderr)


def main():
    touchpad = os.open(touchpad_event_device(), os.O_RDONLY)
    last_nudge = float("-inf")
    while os.read(touchpad, 4096):
        now = time.monotonic()
        if now - last_nudge >= NUDGE_INTERVAL_SECONDS:
            last_nudge = now
            nudge_keyboard()


main()
