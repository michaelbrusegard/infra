// Host test for it8252_usb.c. The register model in usb_model.c stands in for
// 0xF02F00, and a scripted host drives it with the token sequences a Linux
// host sends while enumerating and polling a boot keyboard whose interface
// also carries consumer and system reports (QMK's KEYBOARD_SHARED_EP with
// EXTRAKEY_ENABLE, usb_config.h). The model's rules are listed in
// usb_model.h.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "it8252_usb.h"
#include "report.h"
#include "usb_descriptor.h"
#include "usb_device_state.h"
#include "usb_model.h"

static int failures;

#define CHECK(cond, ...)                                    \
    do {                                                    \
        if (!(cond)) {                                      \
            failures++;                                     \
            fprintf(stderr, "%s:%d: ", __FILE__, __LINE__); \
            fprintf(stderr, __VA_ARGS__);                   \
            fputc('\n', stderr);                            \
        }                                                   \
    } while (0)

#define reg usb_model_reg

// The transport reads the QMK millisecond clock; tests move it by hand, and
// wait_ms() moves it too. k_ms adds up the waits spent driving K.
static uint32_t now, k_ms;
uint32_t        timer_read32(void) {
    return now;
}

void wait_ms(uint32_t ms) {
    if (usb_model_driving_k()) k_ms += ms;
    now += ms;
}

// ---- host ----

static bool host_ep1_data1;
// The protocol the host selected; boot protocol keyboard reports have no ID.
static bool host_boot;

static int setup_token(const uint8_t setup[8]) {
    return usb_model_setup(setup);
}

static int in_token(uint8_t ep, uint8_t *buf, uint8_t *len, bool *data1) {
    return usb_model_in(ep, buf, len, data1, true);
}

static int in_token_lost_ack(uint8_t ep, uint8_t *buf, uint8_t *len, bool *data1) {
    return usb_model_in(ep, buf, len, data1, false);
}

static int out_token(const uint8_t *data, uint8_t len) {
    return usb_model_out(data, len);
}

static void bus_reset(void) {
    usb_model_bus_reset();
    it8252_usb_task();
}

// A NAKed token is retried after each firmware pass. The host keeps retrying
// while the firmware busy-waits, so wait_us() retries it too unless a test
// turns that off.
static struct {
    bool           active, retry_in_wait, in, lose_ack;
    uint8_t        ep, len, *buf, *rlen;
    const uint8_t *out;
    bool          *data1;
    int            result;
} token = {.retry_in_wait = true};

static int run_token(void) {
    if (!token.in) return out_token(token.out, token.len);
    return (token.lose_ack ? in_token_lost_ack : in_token)(token.ep, token.buf, token.rlen, token.data1);
}

void wait_us(uint32_t us) {
    (void)us;
    if (token.active && token.retry_in_wait && token.result == USB_NAK) token.result = run_token();
}

static int transact(void) {
    for (int i = 0; i < 8; i++) {
        int r = run_token();
        if (r != USB_NAK) return r;
        token.result = USB_NAK;
        token.active = true;
        it8252_usb_task();
        token.active = false;
        if (token.result != USB_NAK) return token.result;
    }
    return USB_NAK;
}

static int in0(uint8_t *buf, uint8_t *len, bool *data1) {
    token.in    = true;
    token.ep    = 0;
    token.buf   = buf;
    token.rlen  = len;
    token.data1 = data1;
    return transact();
}

static int out0(const uint8_t *data, uint8_t len) {
    token.in  = false;
    token.out = data;
    token.len = len;
    return transact();
}

static int packets;

static void send_setup(uint8_t type, uint8_t request, uint16_t value, uint16_t index, uint16_t length) {
    uint8_t s[8] = {type, request, value & 0xFF, value >> 8, index & 0xFF, index >> 8, length & 0xFF, length >> 8};
    int     r    = setup_token(s);
    CHECK(r == USB_ACK, "SETUP %02x %02x not taken: %d", type, request, r);
}

// Control read. Returns the byte count, or -1 if the device stalled.
static int control_in(uint8_t type, uint8_t request, uint16_t value, uint16_t index, uint16_t length, uint8_t *data) {
    send_setup(type, request, value, index, length);
    int  total = 0;
    bool want  = true;
    packets    = 0;
    for (;;) {
        uint8_t pkt[64], n = 0;
        bool    data1 = false;
        int     r     = in0(pkt, &n, &data1);
        if (r == USB_STALL) return -1;
        CHECK(r == USB_ACK, "request %02x %02x: data IN got %d", type, request, r);
        if (r != USB_ACK) return -2;
        CHECK(data1 == want, "request %02x %02x: packet %d has DATA%d", type, request, packets, data1);
        want = !want;
        packets++;
        memcpy(data + total, pkt, n);
        total += n;
        CHECK(total <= length, "request %02x %02x: %d bytes for wLength %d", type, request, total, length);
        if (n < 64 || total >= length) break;
    }
    int r = out0(NULL, 0);
    CHECK(r == USB_ACK, "request %02x %02x: status OUT got %d", type, request, r);
    return total;
}

// Control write with an optional data stage. Returns 0, or -1 if stalled.
static int control_out(uint8_t type, uint8_t request, uint16_t value, uint16_t index, const uint8_t *data, uint8_t length) {
    send_setup(type, request, value, index, length);
    if (length) {
        int r = out0(data, length);
        if (r == USB_STALL) return -1;
        CHECK(r == USB_ACK, "request %02x %02x: data OUT got %d", type, request, r);
    }
    uint8_t pkt[64], n = 0xFF;
    bool    data1 = false;
    int     r     = in0(pkt, &n, &data1);
    if (r == USB_STALL) return -1;
    CHECK(r == USB_ACK && n == 0 && data1, "request %02x %02x: status IN got %d, %d bytes, DATA%d", type, request, r, n, data1);
    return 0;
}

// One interrupt IN poll on EP1, then a firmware pass as the main loop would.
static int poll_ep1(uint8_t report[64], uint8_t *n) {
    bool data1 = false;
    *n         = 0;
    int r      = in_token(1, report, n, &data1);
    if (r == USB_ACK) {
        CHECK(data1 == host_ep1_data1, "EP1 report has DATA%d, want DATA%d", data1, host_ep1_data1);
        host_ep1_data1 = !host_ep1_data1;
    }
    it8252_usb_task();
    return r;
}

static int poll_keyboard(uint8_t report[64]) {
    uint8_t n;
    return poll_ep1(report, &n);
}

// The report as the host should see it: report ID 1 first in report
// protocol, the 8-byte boot report without it in boot protocol.
static uint8_t keyboard_report(uint8_t *out, uint8_t mods, uint8_t key) {
    uint8_t boot[8] = {mods, 0, key};
    out[0]          = REPORT_ID_KEYBOARD;
    memcpy(out + !host_boot, boot, 8);
    return host_boot ? 8 : 9;
}

static void expect_bytes(const uint8_t *want, uint8_t len, const char *what) {
    uint8_t got[64] = {0}, n;
    int     r       = poll_ep1(got, &n);
    CHECK(r == USB_ACK && n == len && !memcmp(got, want, len), "%s: poll got %d, %d bytes %02x %02x %02x %02x, want %d bytes %02x %02x %02x %02x", what, r, n, got[0], got[1], got[2], got[3], len, want[0], want[1], want[2], want[3]);
}

static void expect_report(uint8_t mods, uint8_t key, const char *what) {
    uint8_t want[9];
    expect_bytes(want, keyboard_report(want, mods, key), what);
}

// Consumer and system reports keep their ID in both protocols.
static void expect_extra(uint8_t id, uint16_t usage, const char *what) {
    uint8_t want[3] = {id, usage & 0xFF, usage >> 8};
    expect_bytes(want, 3, what);
}

static void send(uint8_t mods, uint8_t key) {
    report_keyboard_t report = {.report_id = REPORT_ID_KEYBOARD, .mods = mods, .keys = {key}};
    it8252_usb_driver.send_keyboard(&report);
}

static void send_extra(uint8_t id, uint16_t usage) {
    report_extra_t report = {.report_id = id, .usage = usage};
    it8252_usb_driver.send_extra(&report);
}

static void consumer(uint16_t usage) {
    send_extra(REPORT_ID_CONSUMER, usage);
}

static uint16_t le16(const uint8_t *p) {
    return (uint16_t)(p[0] | p[1] << 8);
}

// ---- tests ----

static void enumerate(void) {
    uint8_t buf[512];
    int     n;

    it8252_usb_init();
    CHECK(reg[DC_CONTROL] == 0x71, "D+ pull-up not connected: dc_control %02x", reg[DC_CONTROL]);
    CHECK(reg[CTRL0] == ENABLE && reg[CTRL1] == 0, "after init EP0 %02x EP1 %02x", reg[CTRL0], reg[CTRL1]);
    bus_reset();

    n = control_in(0x80, 6, 0x0100, 0, 64, buf);
    CHECK(n == 18 && buf[0] == 18 && buf[1] == 1 && le16(buf + 2) == 0x0200 && buf[7] == 64, "device descriptor: %d bytes", n);
    CHECK(le16(buf + 8) == VENDOR_ID && le16(buf + 10) == PRODUCT_ID && buf[17] == 1, "device descriptor ids");
    bus_reset();

    send_setup(0x00, 5, 9, 0, 0);
    it8252_usb_task();
    CHECK(reg[DC_ADDRESS] == 0, "address changed before the status stage");
    uint8_t pkt[64], len = 0xFF;
    bool    data1 = false;
    CHECK(in0(pkt, &len, &data1) == USB_ACK && len == 0 && data1, "SET_ADDRESS status stage");
    CHECK(reg[DC_ADDRESS] == 0, "address changed before the firmware saw the status stage");
    usb_model_host_address = 9;
    uint8_t probe[8] = {0x80, 6, 0, 1, 0, 0, 18, 0};
    CHECK(setup_token(probe) == USB_NO_RESPONSE, "answered at the new address too early");
    it8252_usb_task();
    CHECK(reg[DC_ADDRESS] == 9, "address is %d after the status stage, want 9", reg[DC_ADDRESS]);

    n = control_in(0x80, 6, 0x0100, 0, 18, buf);
    CHECK(n == 18, "device descriptor at address 9: %d bytes", n);
    n = control_in(0x80, 6, 0x0200, 0, 9, buf);
    CHECK(n == 9 && buf[1] == 2, "configuration header: %d bytes", n);
    uint16_t total = le16(buf + 2);
    n              = control_in(0x80, 6, 0x0200, 0, total, buf);
    CHECK(n == total && total == 34 && buf[4] == 1, "configuration: %d of %d bytes, %d interfaces", n, total, buf[4]);
    CHECK(buf[9 + 4] == 1 && buf[9 + 5] == 3 && buf[9 + 6] == 1 && buf[9 + 7] == 1, "interface is not a boot keyboard with one endpoint");
    CHECK(buf[18 + 1] == 0x21 && le16(buf + 18 + 7) == 122, "HID descriptor in the configuration: report descriptor of %d bytes, want 122", le16(buf + 18 + 7));
    CHECK(buf[27 + 2] == 0x81 && buf[27 + 3] == 3 && le16(buf + 27 + 4) == 32, "endpoint is not interrupt IN 0x81 of 32 bytes");

    // Linux asks full-speed USB 2.0 devices for a device qualifier and expects a STALL.
    n = control_in(0x80, 6, 0x0600, 0, 10, buf);
    CHECK(n == -1, "device qualifier: got %d bytes, want STALL", n);
    CHECK(reg[CTRL0] == ENABLE, "EP0 STALL not cleared while the host retried: %02x", reg[CTRL0]);

    n = control_in(0x80, 6, 0x0300, 0, 255, buf);
    CHECK(n == 4 && le16(buf + 2) == 0x0409, "language string: %d bytes", n);
    n = control_in(0x80, 6, 0x0302, 0x0409, 255, buf);
    CHECK(n == 2 + 2 * (int)strlen(PRODUCT) && packets == 2, "product string: %d bytes in %d packets", n, packets);
    for (size_t i = 0; i < strlen(PRODUCT); i++) CHECK(le16(buf + 2 + 2 * i) == (uint8_t)PRODUCT[i], "product string char %zu", i);
    n = control_in(0x80, 6, 0x0301, 0x0409, 255, buf);
    CHECK(n == 64 && packets == 2, "manufacturer string: %d bytes in %d packets, want 64 and a zero-length packet", n, packets);
    n = control_in(0x80, 6, 0x0301, 0x0409, 64, buf);
    CHECK(n == 64 && packets == 1, "manufacturer string with wLength 64: %d bytes in %d packets", n, packets);

    CHECK(control_out(0x00, 9, 1, 0, NULL, 0) == 0, "SET_CONFIGURATION");
    host_ep1_data1 = false;
    CHECK(usb_device_state_get_configure_state() == USB_DEVICE_STATE_CONFIGURED, "QMK does not see the configuration");
    n = control_in(0x80, 8, 0, 0, 1, buf);
    CHECK(n == 1 && buf[0] == 1, "GET_CONFIGURATION");

    CHECK(control_out(0x21, 0x0A, 0, 0, NULL, 0) == 0, "SET_IDLE");
    const void *desc;
    uint16_t    size = get_usb_descriptor(0x2200, 0, 0xFFFF, &desc);
    n                = control_in(0x81, 6, 0x2200, 0, size + 64, buf);
    CHECK(n == size && size == 122 && !memcmp(buf, desc, size), "HID report descriptor: %d of %d bytes", n, size);
    // Report ID items (0x85): keyboard 1, then system 3 and consumer 4.
    int ids = 0;
    for (int i = 0; i + 1 < n; i++)
        if (buf[i] == 0x85) ids = ids * 16 + buf[i + 1];
    CHECK(ids == 0x134, "report IDs in order %x, want 1, 3, 4", ids);
    size = get_usb_descriptor(0x2100, 0, 0xFFFF, &desc);
    n    = control_in(0x81, 6, 0x2100, 0, 255, buf);
    CHECK(n == 9 && size == 9 && !memcmp(buf, desc, 9), "HID descriptor: %d bytes", n);

    CHECK(control_out(0x21, 9, 0x0200, 0, (const uint8_t[]){0x02}, 1) == 0, "SET_REPORT LEDs");
    CHECK(it8252_usb_driver.keyboard_leds() == 0x02, "LED state is %02x", it8252_usb_driver.keyboard_leds());
    CHECK(control_out(0x21, 9, 0x0200, 0, (const uint8_t[]){0x01, 0x04}, 2) == 0, "SET_REPORT LEDs after a report ID");
    CHECK(it8252_usb_driver.keyboard_leds() == 0x04, "LED state after a report ID is %02x", it8252_usb_driver.keyboard_leds());
    CHECK(control_out(0x21, 9, 0x0204, 0, (const uint8_t[]){0x04, 0x01}, 2) == 0, "SET_REPORT with consumer report ID");
    CHECK(it8252_usb_driver.keyboard_leds() == 0x04, "LEDs taken from a report ID 4 output: %02x", it8252_usb_driver.keyboard_leds());
}

static void keyboard_reports(void) {
    uint8_t report[64];
    CHECK(poll_keyboard(report) == USB_NAK, "EP1 answered with no report queued");
    send(0, 0x04);
    expect_report(0, 0x04, "A down");
    CHECK(poll_keyboard(report) == USB_NAK, "EP1 repeated a report");
    send(0, 0);
    expect_report(0, 0, "A up");
    send(0x02, 0x1A);
    expect_report(0x02, 0x1A, "shift+W down");
    send(0, 0);
    expect_report(0, 0, "shift+W up");

    // Six reports while the host is not polling: the queue keeps the first
    // three and the latest one, and the FIFO is never touched while armed.
    send(0, 0x14);
    send(0, 0x08);
    send(0, 0x15);
    send(0, 0x16);
    send(0, 0x17);
    send(0, 0);
    expect_report(0, 0x14, "queued Q");
    expect_report(0, 0x08, "queued E");
    expect_report(0, 0x15, "queued R");
    expect_report(0, 0, "latest state replaces the queue tail");
    CHECK(poll_keyboard(report) == USB_NAK, "EP1 sent more than four queued reports");
    CHECK(usb_model_fifo_writes_while_armed == 0, "EP FIFO written while armed %d times", usb_model_fifo_writes_while_armed);

    // Consumer reports: Volume Up (0x00E9) and its release, 3 bytes each.
    consumer(0xE9);
    expect_extra(REPORT_ID_CONSUMER, 0xE9, "Volume Up down");
    consumer(0);
    expect_extra(REPORT_ID_CONSUMER, 0, "Volume Up up");
    send_extra(REPORT_ID_SYSTEM, 0x82);
    expect_extra(REPORT_ID_SYSTEM, 0x82, "System Sleep down");
    send_extra(REPORT_ID_SYSTEM, 0);
    expect_extra(REPORT_ID_SYSTEM, 0, "System Sleep up");

    // Keyboard and consumer reports queued together keep their order, and a
    // full queue drops the newest report that a later one of its kind
    // replaces: here E, superseded by R, not the consumer press.
    send(0, 0x14);
    consumer(0xCD);
    send(0, 0x08);
    send(0, 0x15);
    consumer(0);
    expect_report(0, 0x14, "queued Q");
    expect_extra(REPORT_ID_CONSUMER, 0xCD, "queued Play/Pause");
    expect_report(0, 0x15, "queued R, E dropped");
    expect_extra(REPORT_ID_CONSUMER, 0, "queued Play/Pause release");
    CHECK(poll_keyboard(report) == USB_NAK, "EP1 sent more than four queued mixed reports");
    // Three keyboard reports waiting: the consumer release still gets
    // through, and the keyboard's latest state too.
    send(0, 0x14);
    send(0, 0x08);
    send(0, 0x15);
    send(0, 0);
    consumer(0xE2);
    consumer(0);
    expect_report(0, 0x14, "queued Q before consumer");
    expect_report(0, 0x08, "queued E before consumer");
    expect_report(0, 0, "keyboard release kept, R dropped");
    expect_extra(REPORT_ID_CONSUMER, 0, "consumer release kept, Mute press dropped");
    CHECK(poll_keyboard(report) == USB_NAK, "EP1 sent more than four queued reports");
    CHECK(usb_model_fifo_writes_while_armed == 0, "EP FIFO written while armed %d times", usb_model_fifo_writes_while_armed);

    // GET_REPORT returns the last report of the requested ID as EP1 sends it.
    uint8_t buf[16];
    send(0, 0x04);
    consumer(0xEA);
    int n = control_in(0xA1, 1, 0x0101, 0, 16, buf);
    CHECK(n == 9 && buf[0] == 1 && buf[3] == 0x04, "GET_REPORT keyboard: %d bytes, id %02x key %02x", n, buf[0], buf[3]);
    n = control_in(0xA1, 1, 0x0104, 0, 16, buf);
    CHECK(n == 3 && buf[0] == 4 && le16(buf + 1) == 0xEA, "GET_REPORT consumer: %d bytes, id %02x usage %04x", n, buf[0], le16(buf + 1));
    n = control_in(0xA1, 1, 0x0103, 0, 16, buf);
    CHECK(n == 3 && buf[0] == 3 && le16(buf + 1) == 0, "GET_REPORT system: %d bytes", n);
    CHECK(control_in(0xA1, 1, 0x0100, 0, 16, buf) == -1, "GET_REPORT without an ID in report protocol was not stalled");
    CHECK(control_in(0xA1, 1, 0x0102, 0, 16, buf) == -1, "GET_REPORT for report ID 2 was not stalled");
    expect_report(0, 0x04, "A down before protocol change");
    expect_extra(REPORT_ID_CONSUMER, 0xEA, "Volume Down before protocol change");
    consumer(0);
    expect_extra(REPORT_ID_CONSUMER, 0, "Volume Down up");

    n = control_in(0xA1, 3, 0, 0, 1, buf);
    CHECK(n == 1 && buf[0] == 1, "GET_PROTOCOL defaults to report protocol");
    CHECK(control_out(0x21, 0x0B, 0, 0, NULL, 0) == 0, "SET_PROTOCOL boot");
    host_boot = true;
    n = control_in(0xA1, 3, 0, 0, 1, buf);
    CHECK(n == 1 && buf[0] == 0 && usb_device_state_get_protocol() == USB_PROTOCOL_BOOT, "GET_PROTOCOL after boot selection");
    send(0x01, 0x04);
    expect_report(0x01, 0x04, "boot protocol report");
    n = control_in(0xA1, 1, 0x0100, 0, 16, buf);
    CHECK(n == 8 && buf[0] == 0x01 && buf[2] == 0x04, "GET_REPORT in boot protocol: %d bytes", n);
    CHECK(control_in(0xA1, 1, 0x0101, 0, 16, buf) == -1, "GET_REPORT with an ID in boot protocol was not stalled");
    consumer(0xE9);
    expect_extra(REPORT_ID_CONSUMER, 0xE9, "consumer report in boot protocol");
    consumer(0);
    expect_extra(REPORT_ID_CONSUMER, 0, "consumer release in boot protocol");
    CHECK(control_out(0x21, 0x0B, 1, 0, NULL, 0) == 0, "SET_PROTOCOL report");
    host_boot = false;
    CHECK(usb_device_state_get_protocol() == USB_PROTOCOL_REPORT, "report protocol not selected");
    send(0, 0);
    expect_report(0, 0, "report protocol report");

    CHECK(control_out(0x21, 0x0A, 0x7D00, 0, NULL, 0) == 0, "SET_IDLE 500 ms");
    n = control_in(0xA1, 2, 0, 0, 1, buf);
    CHECK(n == 1 && buf[0] == 0x7D, "GET_IDLE: %02x", buf[0]);
}

// An IN the host does not acknowledge still clears READY, with RX_TIME_OUT
// instead of ACK_RXED in the status. The transport must send the same report
// again at the same toggle. Either the host lost the packet, kept its toggle
// and takes the retry, or it took the packet, flipped its toggle and lost
// only its ACK, so the retry is a duplicate it acknowledges and drops.
static void lost_ack(void) {
    uint8_t report[64], n = 0;
    bool    data1 = false;
    send(0, 0x14);
    expect_report(0, 0x14, "Q down");
    send(0, 0);
    CHECK(usb_model_in(1, report, &n, &data1, false) == USB_ACK && n == 9 && report[3] == 0 && data1 == host_ep1_data1, "Q release, host loses the packet");
    CHECK(!(reg[CTRL1] & READY) && reg[STATUS1] == RX_TIME_OUT, "model: unacknowledged IN left EP1 %02x status %02x", reg[CTRL1], reg[STATUS1]);
    it8252_usb_task();
    expect_report(0, 0, "Q release re-sent at the same toggle");
    CHECK(poll_keyboard(report) == USB_NAK && reg[STATUS1] & NAK_SENT, "EP1 sent more after the retry, or the model set no NAK_SENT");

    send(0, 0x04);
    CHECK(usb_model_in(1, report, &n, &data1, false) == USB_ACK && report[3] == 0x04 && data1 == host_ep1_data1, "A down, its ACK is lost");
    host_ep1_data1 = !host_ep1_data1;
    it8252_usb_task();
    CHECK(usb_model_in(1, report, &n, &data1, true) == USB_ACK && report[3] == 0x04 && data1 != host_ep1_data1, "A down not re-sent at its old toggle");
    it8252_usb_task();
    send(0, 0);
    expect_report(0, 0, "A up after the duplicate");
    CHECK(poll_keyboard(report) == USB_NAK, "EP1 sent more after A up");

    // The same for a 3-byte consumer release, with a keyboard report queued
    // behind it: a lost packet goes out again, then a lost ACK duplicates it.
    consumer(0xE9);
    expect_extra(REPORT_ID_CONSUMER, 0xE9, "Volume Up down");
    consumer(0);
    send(0, 0x04);
    CHECK(usb_model_in(1, report, &n, &data1, false) == USB_ACK && n == 3 && report[0] == 4 && report[1] == 0 && data1 == host_ep1_data1, "Volume Up release, host loses the packet");
    it8252_usb_task();
    CHECK(usb_model_in(1, report, &n, &data1, false) == USB_ACK && n == 3 && report[0] == 4 && report[1] == 0 && data1 == host_ep1_data1, "Volume Up release re-sent, its ACK is lost");
    host_ep1_data1 = !host_ep1_data1;
    it8252_usb_task();
    CHECK(usb_model_in(1, report, &n, &data1, true) == USB_ACK && n == 3 && report[0] == 4 && data1 != host_ep1_data1, "Volume Up release not re-sent at its old toggle");
    it8252_usb_task();
    expect_report(0, 0x04, "keyboard report behind the duplicate");
    send(0, 0);
    expect_report(0, 0, "A up after the consumer duplicate");
    CHECK(poll_keyboard(report) == USB_NAK, "EP1 sent more after the consumer retry");
}

static void halt_and_toggle(void) {
    uint8_t buf[8], report[64];
    CHECK(control_out(0x02, 3, 0, 0x81, NULL, 0) == 0, "SET_FEATURE(ENDPOINT_HALT)");
    CHECK(poll_keyboard(report) == USB_STALL, "halted EP1 did not STALL");
    int n = control_in(0x82, 0, 0, 0x81, 2, buf);
    CHECK(n == 2 && buf[0] == 1, "GET_STATUS of halted EP1");
    send(0, 0x04);
    CHECK(poll_keyboard(report) == USB_STALL, "halted EP1 sent a report");
    CHECK(control_out(0x02, 1, 0, 0x81, NULL, 0) == 0, "CLEAR_FEATURE(ENDPOINT_HALT)");
    host_ep1_data1 = false;
    expect_report(0, 0x04, "report kept across the halt, at DATA0");

    // Clearing a halt resets the toggle even when EP1 was not halted.
    send(0, 0);
    CHECK(control_out(0x02, 1, 0, 0x81, NULL, 0) == 0, "CLEAR_FEATURE on a busy EP1");
    host_ep1_data1 = false;
    expect_report(0, 0, "in-flight report re-sent at DATA0");
    n = control_in(0x82, 0, 0, 0x81, 2, buf);
    CHECK(n == 2 && buf[0] == 0, "GET_STATUS of running EP1");

    // A report the host took just before a halt is not sent again after it.
    uint8_t n8 = 0;
    bool    data1;
    send(0, 0x05);
    CHECK(in_token(1, report, &n8, &data1) == USB_ACK && report[3] == 0x05, "report before the halt");
    host_ep1_data1 = !host_ep1_data1;
    CHECK(control_out(0x02, 3, 0, 0x81, NULL, 0) == 0, "SET_FEATURE(ENDPOINT_HALT) after a report");
    CHECK(control_out(0x02, 1, 0, 0x81, NULL, 0) == 0, "CLEAR_FEATURE(ENDPOINT_HALT) after a report");
    host_ep1_data1 = false;
    CHECK(poll_keyboard(report) == USB_NAK, "report taken before the halt was sent again");
}

static void control_edges(void) {
    uint8_t buf[256];
    CHECK(control_out(0x21, 9, 0x0200, 0, (const uint8_t[]){1, 2, 3}, 3) == -1, "SET_REPORT with 3 bytes was not stalled");
    CHECK(control_out(0x00, 9, 2, 0, NULL, 0) == -1, "SET_CONFIGURATION 2 was not stalled");
    CHECK(control_in(0xC0, 0x7F, 0, 5, 16, buf) == -1, "vendor request was not stalled");
    CHECK(control_in(0xA1, 1, 0x0100, 1, 8, buf) == -1, "GET_REPORT for interface 1 was not stalled");

    // If no token arrives while the firmware waits, STALL stays set and would
    // swallow the next SETUP, until the next firmware pass clears it.
    token.retry_in_wait = false;
    CHECK(control_in(0x80, 6, 0x0600, 0, 10, buf) == -1, "device qualifier was not stalled");
    token.retry_in_wait = true;
    uint8_t setup[8] = {0x80, 6, 0, 1, 0, 0, 18, 0};
    CHECK(setup_token(setup) == USB_STALL, "model: SETUP taken while STALL was set");
    it8252_usb_task();
    CHECK(control_in(0x80, 6, 0x0100, 0, 18, buf) == 18, "SETUP after the STALL was cleared");

    // A SETUP with an error in its status is dropped; the host's retry works.
    send_setup(0x80, 6, 0x0100, 0, 18);
    reg[STATUS0] = 0x01;
    it8252_usb_task();
    CHECK(reg[CTRL0] == ENABLE && usb_model_rx_len == 0, "SETUP with an error was not dropped");
    CHECK(control_in(0x80, 6, 0x0100, 0, 18, buf) == 18, "retried SETUP");

    // A new SETUP aborts a read the host abandoned after its first packet.
    send_setup(0x80, 6, 0x0302, 0x0409, 255);
    uint8_t pkt[64], n = 0;
    bool    data1 = false;
    CHECK(in0(pkt, &n, &data1) == USB_ACK && n == 64, "first packet of the product string");
    it8252_usb_task();
    CHECK(control_in(0x80, 8, 0, 0, 1, buf) == 1 && buf[0] == 1, "SETUP during a data stage");

    // A SET_ADDRESS whose status stage never ran must not apply later.
    send_setup(0x00, 5, 0x22, 0, 0);
    it8252_usb_task();
    CHECK(control_out(0x21, 0x0A, 0, 0, NULL, 0) == 0, "SET_IDLE after an abandoned SET_ADDRESS");
    it8252_usb_task();
    CHECK(reg[DC_ADDRESS] == 9, "abandoned SET_ADDRESS applied: address %d", reg[DC_ADDRESS]);

    // wLength 0 on a read has no data stage, only the status IN.
    CHECK(control_out(0x80, 6, 0x0100, 0, NULL, 0) == 0, "GET_DESCRIPTOR with wLength 0");
}

static void reset_and_unconfigured(void) {
    uint8_t report[64], buf[64];
    send(0, 0x04);
    send(0, 0x05);
    consumer(0xE9);
    CHECK(control_out(0x21, 0x0B, 0, 0, NULL, 0) == 0, "SET_PROTOCOL boot before reset");
    send_setup(0x80, 6, 0x0200, 0, 34);
    it8252_usb_task();
    bus_reset();
    CHECK(reg[DC_ADDRESS] == 0 && reg[CTRL0] == ENABLE && reg[CTRL1] == 0, "after reset address %d EP0 %02x EP1 %02x", reg[DC_ADDRESS], reg[CTRL0], reg[CTRL1]);
    CHECK(usb_model_tx_len[0] == 0 && usb_model_tx_len[1] == 0, "FIFOs not flushed by reset");
    CHECK(usb_device_state_get_configure_state() == USB_DEVICE_STATE_INIT, "QMK still configured after reset");
    CHECK(usb_device_state_get_protocol() == USB_PROTOCOL_REPORT, "reset did not restore report protocol");
    CHECK(poll_keyboard(report) == USB_NO_RESPONSE, "EP1 answered before SET_CONFIGURATION");
    send(0, 0x06);
    consumer(0xEA);
    CHECK(poll_keyboard(report) == USB_NO_RESPONSE, "report sent while unconfigured");
    CHECK(control_in(0x80, 8, 0, 0, 1, buf) == 1 && buf[0] == 0, "GET_CONFIGURATION after reset");
    CHECK(control_out(0x00, 9, 1, 0, NULL, 0) == 0, "SET_CONFIGURATION after reset");
    host_ep1_data1 = false;
    CHECK(poll_keyboard(report) == USB_NAK, "reports from before the configuration were sent");
    send(0, 0);
    expect_report(0, 0, "first report after reconfiguration, with its report ID");
    consumer(0);
    expect_extra(REPORT_ID_CONSUMER, 0, "first consumer report after reconfiguration");
}

// One EP0 IN, retried like in0, whose handshake the device never sees.
static int in0_lost_ack(uint8_t *buf, uint8_t *len, bool *data1) {
    token.lose_ack = true;
    int r          = in0(buf, len, data1);
    token.lose_ack = false;
    return r;
}

// EP0 IN transactions whose ACK the device does not receive. The device cannot
// tell a lost packet from a lost ACK, so it sends the same bytes at the same
// toggle until an ACK arrives, a SETUP replaces the request or the bus resets.
static void ep0_lost_ack(void) {
    const void    *desc;
    uint16_t       size    = get_usb_descriptor(0x0302, 0x0409, 255, &desc);
    const uint8_t *product = desc;
    uint8_t        pkt[64], n = 0, buf[256];
    bool           data1 = false;
    CHECK(size > 64 && size < 128, "product string is %d bytes, want two packets", size);

    // Packet lost: the host asks again and gets the same bytes, still DATA1.
    send_setup(0x80, 6, 0x0302, 0x0409, 255);
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 64 && data1, "first product packet");
    it8252_usb_task();
    CHECK(in0(pkt, &n, &data1) == USB_ACK && n == 64 && data1 && !memcmp(pkt, product, 64), "lost packet re-sent as %d bytes, DATA%d", n, data1);
    it8252_usb_task();
    CHECK(in0(pkt, &n, &data1) == USB_ACK && n == size - 64 && !data1 && !memcmp(pkt, product + 64, n), "second packet after the retry: %d bytes, DATA%d", n, data1);
    CHECK(out0(NULL, 0) == USB_ACK, "status OUT after the retried read");

    // ACK lost on a packet the host kept: it expects DATA0 next, so it takes
    // the DATA1 copy as a duplicate, acknowledges and drops it, and asks again.
    send_setup(0x80, 6, 0x0302, 0x0409, 255);
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 64 && data1 && !memcmp(pkt, product, 64), "first product packet, ACK lost");
    it8252_usb_task();
    CHECK(in0(pkt, &n, &data1) == USB_ACK && n == 64 && data1 && !memcmp(pkt, product, 64), "duplicate of the first packet: %d bytes, DATA%d", n, data1);
    it8252_usb_task();
    CHECK(in0(pkt, &n, &data1) == USB_ACK && n == size - 64 && !data1 && !memcmp(pkt, product + 64, n), "second packet after the duplicate: %d bytes, DATA%d", n, data1);
    CHECK(out0(NULL, 0) == USB_ACK, "status OUT after the duplicate");

    // Final packet lost: the host asks for it again, once before the firmware
    // has re-armed it, and gets it.
    send_setup(0x80, 6, 0x0100, 0, 18);
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 18, "device descriptor, packet lost");
    CHECK(in_token(0, pkt, &n, &data1) == USB_NAK, "model: IN before the re-arm was not NAKed");
    it8252_usb_task();
    CHECK(in0(pkt, &n, &data1) == USB_ACK && n == 18 && data1 && pkt[0] == 18 && pkt[1] == 1, "final packet not re-sent: %d bytes, DATA%d", n, data1);
    CHECK(out0(NULL, 0) == USB_ACK, "status OUT after the re-sent final packet");
    CHECK(reg[CTRL0] == ENABLE, "EP0 not idle after the read: %02x", reg[CTRL0]);

    // Final packet kept, ACK lost: the host moves on to the status OUT, which
    // is NAKed while the packet is re-armed. Once OUTs were NAKed and the IN
    // stayed unclaimed for the retry window, the firmware takes the status.
    send_setup(0x80, 6, 0x0100, 0, 18);
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 18 && data1, "device descriptor, ACK lost");
    CHECK(out_token(NULL, 0) == USB_NAK, "model: status OUT before the re-arm was not NAKed");
    it8252_usb_task();
    CHECK(reg[CTRL0] == (ENABLE | READY | DIR_IN | DATA1), "final packet not re-armed at DATA1: %02x", reg[CTRL0]);
    now += 1;
    it8252_usb_task();
    CHECK(out_token(NULL, 0) == USB_NAK, "status OUT taken inside the IN retry window");
    now += 2;
    it8252_usb_task();
    CHECK(out_token(NULL, 0) == USB_ACK, "status OUT not taken after the lost final ACK");
    it8252_usb_task();
    CHECK(reg[CTRL0] == ENABLE, "EP0 not idle after the status OUT: %02x", reg[CTRL0]);

    // The window alone is not enough: the status needs a NAKed OUT.
    send_setup(0x80, 8, 0, 0, 1);
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 1 && pkt[0] == 1, "GET_CONFIGURATION, ACK lost");
    it8252_usb_task();
    now += 3;
    it8252_usb_task();
    CHECK(reg[CTRL0] & DIR_IN, "status taken with no OUT NAKed: %02x", reg[CTRL0]);
    CHECK(out_token(NULL, 0) == USB_NAK, "model: status OUT to a re-armed IN was not NAKed");
    it8252_usb_task();
    CHECK(out_token(NULL, 0) == USB_ACK, "status OUT not taken after a NAK past the window");
    it8252_usb_task();
    CHECK(reg[CTRL0] == ENABLE, "EP0 not idle after the status OUT: %02x", reg[CTRL0]);

    // Status IN lost: the zero-length DATA1 packet goes out again.
    send_setup(0x21, 0x0A, 0, 0, 0);
    it8252_usb_task();
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 0 && data1, "SET_IDLE status, lost");
    it8252_usb_task();
    CHECK(in0(pkt, &n, &data1) == USB_ACK && n == 0 && data1, "SET_IDLE status not re-sent: %d bytes, DATA%d", n, data1);
    it8252_usb_task();
    CHECK(reg[CTRL0] == ENABLE, "EP0 not idle after the status retry: %02x", reg[CTRL0]);

    // Status IN kept, ACK lost: the host's next SETUP replaces the re-armed status.
    send_setup(0x21, 0x0A, 0, 0, 0);
    it8252_usb_task();
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 0, "SET_IDLE status, ACK lost");
    it8252_usb_task();
    CHECK(control_in(0x80, 8, 0, 0, 1, buf) == 1 && buf[0] == 1, "SETUP after a re-armed status IN");

    // SET_ADDRESS takes effect only once its status IN is acknowledged.
    send_setup(0x00, 5, 5, 0, 0);
    it8252_usb_task();
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 0 && data1, "SET_ADDRESS status, lost");
    it8252_usb_task();
    CHECK(reg[DC_ADDRESS] == 0, "address %d applied on an unacknowledged status", reg[DC_ADDRESS]);
    CHECK(in0(pkt, &n, &data1) == USB_ACK && n == 0 && data1, "SET_ADDRESS status not re-sent");
    it8252_usb_task();
    CHECK(reg[DC_ADDRESS] == 5, "address %d after the acknowledged status, want 5", reg[DC_ADDRESS]);
    usb_model_host_address = 5;
    CHECK(control_in(0x80, 8, 0, 0, 1, buf) == 1, "request at address 5");

    // SET_ADDRESS status kept, ACK lost: the host talks to the new address,
    // where the device cannot hear it, until it gives up and resets the bus.
    send_setup(0x00, 5, 6, 0, 0);
    it8252_usb_task();
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 0, "SET_ADDRESS 6 status, ACK lost");
    it8252_usb_task();
    usb_model_host_address = 6;
    uint8_t probe[8]       = {0x80, 6, 0, 1, 0, 0, 18, 0};
    CHECK(setup_token(probe) == USB_NO_RESPONSE && reg[DC_ADDRESS] == 5, "address %d after a lost SET_ADDRESS ACK, want 5", reg[DC_ADDRESS]);
    bus_reset();
    CHECK(reg[DC_ADDRESS] == 0 && reg[CTRL0] == ENABLE && usb_model_tx_len[0] == 0, "after reset address %d EP0 %02x", reg[DC_ADDRESS], reg[CTRL0]);
    CHECK(control_in(0x80, 6, 0x0100, 0, 18, buf) == 18, "device descriptor after the reset");

    // A SETUP replaces a re-armed data packet.
    send_setup(0x80, 6, 0x0302, 0x0409, 255);
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 64, "first product packet before an abandoned read");
    it8252_usb_task();
    CHECK(reg[CTRL0] & READY, "packet not re-armed: %02x", reg[CTRL0]);
    CHECK(control_in(0x80, 6, 0x0100, 0, 18, buf) == 18 && buf[1] == 1, "SETUP while a packet was re-armed");

    // A SETUP also ends a re-armed final packet: the new read is not taken
    // for its status stage, even after a NAK and the window.
    send_setup(0x80, 6, 0x0100, 0, 18);
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 18, "device descriptor before a new SETUP");
    it8252_usb_task();
    send_setup(0x80, 6, 0x0302, 0x0409, 255);
    CHECK(in_token(0, pkt, &n, &data1) == USB_NAK, "model: IN before the reply was armed was not NAKed");
    it8252_usb_task();
    now += 3;
    it8252_usb_task();
    CHECK(reg[CTRL0] == (ENABLE | READY | DIR_IN | DATA1), "new read lost its first packet: EP0 %02x", reg[CTRL0]);
    CHECK(control_in(0x80, 8, 0, 0, 1, buf) == 1, "SETUP after the abandoned read");

    // A bus reset ends a re-armed final packet, and no retry state survives it.
    send_setup(0x80, 6, 0x0100, 0, 18);
    CHECK(in0_lost_ack(pkt, &n, &data1) == USB_ACK && n == 18, "device descriptor before a reset");
    CHECK(out_token(NULL, 0) == USB_NAK, "model: status OUT before the re-arm was not NAKed");
    it8252_usb_task();
    bus_reset();
    CHECK(reg[CTRL0] == ENABLE && usb_model_tx_len[0] == 0, "after reset EP0 %02x, %d bytes queued", reg[CTRL0], usb_model_tx_len[0]);
    now += 5;
    it8252_usb_task();
    CHECK(reg[CTRL0] == ENABLE, "EP0 %02x after a reset that ended a retry", reg[CTRL0]);
    CHECK(control_in(0x80, 6, 0x0100, 0, 18, buf) == 18, "device descriptor after the reset");
}

// One full-speed frame: a SOF, a millisecond, a firmware pass.
static void frames(int n) {
    for (int i = 0; i < n; i++) {
        usb_model_sof();
        now++;
        it8252_usb_task();
    }
}

// Milliseconds with no SOF: the host has stopped the bus.
static void idle_ms(int n) {
    for (int i = 0; i < n; i++) {
        now++;
        it8252_usb_task();
    }
}

static int device_status(void) {
    uint8_t buf[2] = {0xFF, 0xFF};
    int     n      = control_in(0x80, 0, 0, 0, 2, buf);
    return n == 2 ? buf[0] | buf[1] << 8 : -1;
}

// A K the firmware drives now: it must be held 1-15 ms and leave the pull-up
// on, connected as before.
static bool resume_signalled(void) {
    int signals = usb_model_k_signals;
    k_ms        = 0;
    it8252_usb_wakeup_host();
    if (usb_model_k_signals == signals) return false;
    CHECK(usb_model_k_signals == signals + 1 && k_ms >= 1 && k_ms <= 15, "resume K held %u ms in %d signals, want one of 1-15 ms", k_ms, usb_model_k_signals - signals);
    CHECK(reg[DC_CONTROL] == 0x71, "DC_CONTROL %02x after the resume K, want 0x71", reg[DC_CONTROL]);
    return true;
}

// The host stops sending SOFs: suspend after 9 ms on an idle (J) line, as
// stock counts it. Reports queued then or sent while suspended are dropped,
// as in QMK's ChibiOS driver, and remote wakeup K goes out only if the host
// enabled it. The host resumes with K and SOFs, or with a bus reset.
static void suspend_resume(void) {
    uint8_t report[64], buf[8];
    CHECK(control_out(0x00, 9, 1, 0, NULL, 0) == 0, "SET_CONFIGURATION before suspend");
    host_ep1_data1 = false;

    // Remote wakeup: GET_STATUS reports what SET_FEATURE and CLEAR_FEATURE set.
    CHECK(device_status() == 0, "GET_STATUS(device) %04x after reset, want remote wakeup off", device_status());
    CHECK(control_out(0x00, 3, 1, 0, NULL, 0) == 0, "SET_FEATURE(DEVICE_REMOTE_WAKEUP)");
    CHECK(device_status() == 0x0002, "GET_STATUS(device) %04x, want remote wakeup on", device_status());
    CHECK(control_out(0x00, 1, 1, 0, NULL, 0) == 0, "CLEAR_FEATURE(DEVICE_REMOTE_WAKEUP)");
    CHECK(device_status() == 0, "GET_STATUS(device) %04x after CLEAR_FEATURE", device_status());
    CHECK(control_out(0x00, 3, 2, 0, NULL, 0) == -1, "SET_FEATURE(TEST_MODE) was not stalled");
    CHECK(control_in(0x81, 0, 0, 0, 2, buf) == 2 && buf[0] == 0, "GET_STATUS(interface)");

    // Suspend comes on the 9th millisecond without a SOF, and not while the
    // line is not idle.
    frames(20);
    consumer(0xE2);
    expect_extra(REPORT_ID_CONSUMER, 0xE2, "Mute down before suspend");
    send(0, 0x04);
    expect_report(0, 0x04, "A down before suspend");
    send(0, 0x05);
    idle_ms(8);
    CHECK(!it8252_usb_suspended(), "suspended after 8 ms without a SOF");
    usb_model_line = 0x00;
    idle_ms(3);
    CHECK(!it8252_usb_suspended(), "suspended with the line not idle");
    usb_model_line = 0x20;
    it8252_usb_task();
    CHECK(it8252_usb_suspended(), "not suspended after 9 ms without a SOF on an idle line");
    CHECK(usb_device_state_get_configure_state() == USB_DEVICE_STATE_SUSPEND, "QMK does not see the suspend");
    CHECK(!(reg[CTRL1] & READY), "EP1 still armed while suspended: %02x", reg[CTRL1]);

    // Reports sent while suspended go nowhere, and no K without remote wakeup.
    send(0, 0x05);
    consumer(0xE9);
    CHECK(!resume_signalled(), "resume K sent with remote wakeup off");
    idle_ms(200);
    CHECK(!resume_signalled() && it8252_usb_suspended(), "resume K or resume with remote wakeup off");

    // The host resumes: K (resume bit alone does not end the suspend), then SOFs.
    usb_model_host_resume();
    it8252_usb_task();
    CHECK(it8252_usb_suspended(), "resume bit alone ended the suspend");
    frames(1);
    CHECK(!it8252_usb_suspended(), "SOF after resume did not end the suspend");
    CHECK(usb_device_state_get_configure_state() == USB_DEVICE_STATE_CONFIGURED, "QMK not configured after resume");
    CHECK(!(reg[DC_INT_STATUS] & 0x0A), "SOF and resume bits not cleared: %02x", reg[DC_INT_STATUS]);
    CHECK(poll_keyboard(report) == USB_NAK, "a report from before or during suspend was sent after resume");
    uint8_t get[16];
    CHECK(control_in(0xA1, 1, 0x0101, 0, 16, get) == 9 && get[0] == 1 && get[1] == 0 && get[3] == 0, "GET_REPORT keyboard after suspend: id %02x mods %02x key %02x, want 01 00 00", get[0], get[1], get[3]);
    CHECK(control_in(0xA1, 1, 0x0104, 0, 16, get) == 3 && get[0] == 4 && le16(get + 1) == 0, "GET_REPORT consumer after suspend: %04x", le16(get + 1));
    send(0, 0);
    expect_report(0, 0, "first report after resume, at the toggle the dropped one had");

    // Remote wakeup on: a key during suspend sends one K, held 1-15 ms, and
    // none again while the host answers.
    CHECK(control_out(0x00, 3, 1, 0, NULL, 0) == 0, "SET_FEATURE(DEVICE_REMOTE_WAKEUP) again");
    frames(5);
    CHECK(!resume_signalled(), "resume K sent while the bus was running");
    idle_ms(9);
    CHECK(it8252_usb_suspended(), "not suspended the second time");
    send(0, 0x06);
    CHECK(resume_signalled(), "no resume K with remote wakeup on");
    CHECK(!resume_signalled(), "second K straight after the first");
    idle_ms(20);
    CHECK(!resume_signalled(), "second K while the host signals resume");
    usb_model_host_resume();
    frames(1);
    CHECK(!it8252_usb_suspended() && !resume_signalled(), "not resumed after the host answered the K");
    CHECK(poll_keyboard(report) == USB_NAK, "the key pressed during suspend was sent");
    send(0, 0x07);
    expect_report(0, 0x07, "key after remote wakeup");
    send(0, 0);
    expect_report(0, 0, "release after remote wakeup: no key left down");

    // A host that does not answer gets another K once the 200 ms wait is over.
    idle_ms(9);
    CHECK(it8252_usb_suspended(), "not suspended the third time");
    CHECK(resume_signalled(), "no K on the third suspend");
    idle_ms(199);
    CHECK(!resume_signalled(), "K again within 200 ms");
    idle_ms(1);
    CHECK(resume_signalled(), "no K after 200 ms without an answer");
    // Stock sends no K while 0x52 shows bus activity, here the host's resume.
    idle_ms(200);
    usb_model_host_resume();
    CHECK(!resume_signalled(), "K while the resume bit was pending");

    // A bus reset while suspended ends it, unconfigures and clears remote wakeup.
    bus_reset();
    CHECK(!it8252_usb_suspended(), "still suspended after a bus reset");
    CHECK(usb_device_state_get_configure_state() == USB_DEVICE_STATE_INIT && reg[CTRL1] == 0 && reg[DC_ADDRESS] == 0, "after the reset: state %d EP1 %02x address %d", usb_device_state_get_configure_state(), reg[CTRL1], reg[DC_ADDRESS]);
    CHECK(device_status() == 0, "remote wakeup survived the bus reset");
    // With no SOF since the reset, stock waits 5 s.
    idle_ms(5000);
    CHECK(!it8252_usb_suspended(), "suspended within 5 s of a reset with no SOF");
    idle_ms(1);
    CHECK(it8252_usb_suspended(), "not suspended 5 s after a reset with no SOF");
    frames(1);
    CHECK(!it8252_usb_suspended(), "SOF did not end the suspend after reset");
    CHECK(control_out(0x00, 9, 1, 0, NULL, 0) == 0, "SET_CONFIGURATION after the reset");
    host_ep1_data1 = false;
    send(0, 0x04);
    expect_report(0, 0x04, "report after reset and resume");
}

int main(void) {
    enumerate();
    keyboard_reports();
    lost_ack();
    halt_and_toggle();
    control_edges();
    reset_and_unconfigured();
    ep0_lost_ack();
    suspend_resume();
    CHECK(usb_model_unexpected_writes == 0, "%d writes to registers outside the expected set", usb_model_unexpected_writes);
    CHECK(usb_model_fifo_writes_while_armed == 0, "EP FIFO written while armed %d times", usb_model_fifo_writes_while_armed);
    CHECK(usb_model_fifo_overflows == 0, "EP FIFO overflowed %d times", usb_model_fifo_overflows);
    if (failures) {
        fprintf(stderr, "%d failures\n", failures);
        return 1;
    }
    puts("USB host test passed");
    return 0;
}
