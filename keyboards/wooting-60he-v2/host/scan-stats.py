import errno
import fcntl
import glob
import os
import struct
import sys
import time

SIZE = 60
RULES = "keyboards/wooting-60he-v2/host/70-gaming.rules"
GONE = {errno.ENODEV, errno.ENOENT, errno.ENXIO, errno.ESHUTDOWN}
TRANSIENT = {
    errno.EPROTO,
    errno.EILSEQ,
    errno.ETIME,
    errno.ETIMEDOUT,
    errno.EPIPE,
    errno.EIO,
}
RETRIES = 5
ACL_GRACE_S = 1.0
DESCRIPTOR = bytes.fromhex("0657ff0901")
STATES = {0: "off", 1: "scanning", 2: "waiting for QMK", 3: "faulted"}
STAGES = {
    1: "ADC would not stop",
    2: "PLL2 did not lock",
    3: "ADC regulator not ready",
    4: "linearity calibration did not end",
    5: "ADC not ready",
    6: "a boot sequence did not end",
    7: "a boot sequence overran",
    8: "TIM1 never reached its compare",
    9: "TIM1 compared but no sequence ended",
    10: "a reading waited with no interrupt",
    11: "a scan sequence overran",
    12: "a scan sequence stopped between ranks",
}
NAMES = (
    "version",
    "state",
    "faults",
    "now_us",
    "scans",
    "late",
    "waits",
    "busy_us",
    "loops",
    "longest_scan_us",
    "longest_loop_us",
    "stage",
    "start",
    "last_stage",
    "starts",
    "fault_us",
    "adc_isr",
    "adc_cr",
    "tim1_sr",
    "tim1_cr1",
    "tim1_cnt",
    "tim1_ccr1",
    "fault_samples",
)


class DeviceGoneError(Exception):
    """The keyboard left USB, or its interface went away while being read."""


def hidiocgfeature(length):
    return (3 << 30) | (length << 16) | (ord("H") << 8) | 0x07


def matches(sys_path):
    try:
        with open(os.path.join(sys_path, "device/uevent")) as uevent:
            if "HID_ID=0003:0000FEED:000060E2" not in uevent.read().split():
                return False
        with open(
            os.path.join(sys_path, "device/report_descriptor"), "rb"
        ) as descriptor:
            return descriptor.read(len(DESCRIPTOR)) == DESCRIPTOR
    except OSError as error:
        if error.errno in GONE:
            return False
        raise


def find():
    for sys_path in sorted(glob.glob("/sys/class/hidraw/hidraw*")):
        if matches(sys_path):
            return "/dev/" + os.path.basename(sys_path)
    return None


def no_access(device, error):
    sys.exit(
        f"cannot open {device} for reading: {error.strerror}. {RULES} gives the logged-in user access;"
        " check it is installed, then replug the keyboard"
    )


def open_readonly(device):
    try:
        return os.open(device, os.O_RDONLY | os.O_CLOEXEC)
    except OSError as error:
        if error.errno in GONE:
            raise DeviceGoneError from error
        raise


def feature_report(device):
    buffer = bytearray(SIZE + 1)
    for attempt in range(RETRIES):
        hid = open_readonly(device)
        try:
            return fcntl.ioctl(hid, hidiocgfeature(len(buffer)), buffer), buffer
        except OSError as error:
            if error.errno in GONE:
                raise DeviceGoneError from error
            if error.errno not in TRANSIENT or attempt == RETRIES - 1:
                raise
        finally:
            os.close(hid)
        time.sleep(0.02)
        if not os.path.exists(device):
            raise DeviceGoneError


def read(device):
    length, buffer = feature_report(device)
    if length != SIZE + 1:
        sys.exit(
            f"{device} answered with {length} bytes, not the report ID and {SIZE} bytes of a scan report"
        )
    fields = struct.unpack("<BBHIIIIIIHHBBBBIIIHHHHI", bytes(buffer[1:]))
    if fields[0] != 2:
        sys.exit(f"unknown scan report version {fields[0]}")
    return dict(zip(NAMES, fields, strict=True))


def describe_fault(r):
    if not r["stage"]:
        return "no fault since power-on"
    return (
        f"first fault       stage {r['stage']}, {STAGES.get(r['stage'], 'unknown')}, on ADC start {r['start']} of {r['starts']},"
        f" {r['fault_us'] / 1e6:.3f} s after TIM2 started, after {r['fault_samples']} sequences\n"
        f"  ADC1 ISR {r['adc_isr']:08x} CR {r['adc_cr']:08x}, TIM1 SR {r['tim1_sr']:04x} CR1 {r['tim1_cr1']:04x}"
        f" CNT {r['tim1_cnt']} CCR1 {r['tim1_ccr1']}\n"
        f"latest fault      stage {r['last_stage']}, {STAGES.get(r['last_stage'], 'unknown')}"
    )


def watch(timeout):
    """From plug-in until the board drops off USB: a scanner that never works hands over to the bootloader 6 s after boot."""
    deadline = time.monotonic() + timeout
    device = None
    last = None
    while time.monotonic() < deadline:
        if device is None:
            device = find()
            found = time.monotonic()
            if device is None:
                time.sleep(0.02)
                continue
        try:
            r = read(device)
        except PermissionError as error:
            if last is not None or time.monotonic() - found > ACL_GRACE_S:
                no_access(device, error)
            time.sleep(0.02)
            continue
        except DeviceGoneError:
            if last is None:
                device = None
                time.sleep(0.02)
                continue
            print("gone from USB, as on the handover to the bootloader")
            return
        key = (r["state"], r["stage"], r["last_stage"], r["starts"], r["scans"] > 0)
        if key != last:
            print(
                f"{r['now_us'] / 1e6:8.3f} s  {STATES.get(r['state'], r['state'])}, {r['scans']} scans, {r['starts']} ADC starts"
            )
            print(describe_fault(r))
            last = key
        time.sleep(0.05)
    if device is None:
        sys.exit("no Wooting 60HE v2 QMK gaming interface appeared")
    if last is None:
        sys.exit("the gaming interface never answered a report read")


def measure(seconds):
    device = find()
    if device is None:
        sys.exit("no Wooting 60HE v2 QMK gaming interface found")
    try:
        a = read(device)
        time.sleep(seconds)
        b = read(device)
    except PermissionError as error:
        no_access(device, error)
    except DeviceGoneError:
        sys.exit(f"{device} left USB before both reports were read")
    span = (b["now_us"] - a["now_us"]) % 2**32
    scans = (b["scans"] - a["scans"]) % 2**32
    late = (b["late"] - a["late"]) % 2**32
    waits = (b["waits"] - a["waits"]) % 2**32
    busy = (b["busy_us"] - a["busy_us"]) % 2**32
    loops = (b["loops"] - a["loops"]) % 2**32
    print(
        f"device            {device}, {STATES.get(b['state'], b['state'])}, {b['faults']} faults since boot"
    )
    print(f"over              {span / 1e6:.2f} s")
    if scans:
        print(
            f"full scans        {scans / span * 1e6:.0f} per second, every {span / scans:.1f} us on average"
        )
        print(
            f"late scans        {late} ({100 * late / scans:.2f}%), {waits} waits for QMK"
        )
    else:
        print("full scans        none")
    print(f"scan interrupt    {100 * busy / span:.1f}% of the CPU")
    if loops:
        print(
            f"QMK main loop     {loops / span * 1e6:.0f} passes per second, {span / loops:.0f} us on average"
        )
    print(
        f"longest since boot  scan to scan {b['longest_scan_us']} us, between QMK passes {b['longest_loop_us']} us"
    )
    print(describe_fault(b))


def main():
    try:
        if sys.argv[1:2] == ["fault"]:
            watch(float(sys.argv[2]) if len(sys.argv) > 2 else 20.0)
        else:
            measure(float(sys.argv[1]) if len(sys.argv) > 1 else 5.0)
    except OSError as error:
        name = errno.errorcode.get(error.errno, error.errno)
        sys.exit(f"reading the scan report failed: {error.strerror} ({name})")


main()
