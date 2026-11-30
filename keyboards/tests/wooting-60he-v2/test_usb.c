#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <stm32u5xx.h>
#include "tusb.h"
#include "device/dcd.h"
#include "scan_stats.h"
#include "usb.h"

#include "action_util.h"
#include "keycode_config.h"
#include "report.h"

/*
 * Drives the real usb.c and TinyUSB device stack through a fake dcd_* port:
 * SETUP packets go in as the host would send them, and control and interrupt
 * IN data is captured instead of reaching the OTG_HS core. The last test
 * presses keys through QMK's own report code and protocol/wooting.c.
 */

#ifndef NKRO_DEFAULT_ON
#    error "keyboard.json has to turn NKRO on by default with host.default.nkro."
#endif

static RCC_TypeDef rcc;
static PWR_TypeDef pwr;
SYSCFG_TypeDef     fake_syscfg;
GPIO_TypeDef       fake_gpioa, fake_gpioc;
ADC_TypeDef        fake_adc2;
ADC_Common_TypeDef fake_adc12;

RCC_TypeDef *fake_rcc(void) {
    return &rcc;
}

/* OTG_HS's priority, as a bootloader could leave it, and what it was when TinyUSB started the core. */
static uint32_t otg_priority = 15, otg_priority_at_init = 15;
void fake_nvic_set_priority(IRQn_Type irq, uint32_t priority) {
    if (irq == OTG_HS_IRQn) otg_priority = priority;
}

PWR_TypeDef *fake_pwr(void) {
    return &pwr;
}

static uint32_t now_ms;
uint32_t timer_read32(void) {
    return now_ms;
}

/* matrix.c's scan report, as a pattern the feature report has to carry unchanged. */
static int scan_reports;
void wooting_scan_stats(uint8_t report[WOOTING_SCAN_STATS_SIZE]) {
    for (int i = 0; i < WOOTING_SCAN_STATS_SIZE; i++) report[i] = (uint8_t)(i ^ 0x5A);
    scan_reports++;
}

/* What QMK's report code links against, outside the USB path. */
uint16_t timer_read(void) { return 0; }
uint16_t timer_elapsed(uint16_t last) { (void)last; return 0; }
void     layer_on(uint8_t layer) { (void)layer; }
void     layer_off(uint8_t layer) { (void)layer; }
void     eeconfig_update_keymap(const keymap_config_t *config) { (void)config; }
void     clear_keyboard(void) {}
void     suspend_power_down_quantum(void) {}
void     suspend_wakeup_init_quantum(void) {}
void     protocol_post_init(void);

#define SIZE WOOTING_USB_REPORT_SIZE

static uint8_t        ctrl_in[512];
static uint16_t       ctrl_in_len;
static const uint8_t *ctrl_out;
static uint16_t       ctrl_out_len;
static bool           stalled;
static int            wakeups;

/* The keyboard endpoint: the report waiting for the host's poll, and what the host got. */
static uint8_t  inflight[SIZE];
static uint16_t inflight_len;
static bool     busy;
static uint8_t  delivered[64][SIZE];
static uint16_t delivered_len[64];
static int      delivered_count;

bool dcd_init(uint8_t rhport, const tusb_rhport_init_t *rh_init) {
    (void)rhport;
    assert(rh_init->speed == TUSB_SPEED_HIGH);
    otg_priority_at_init = otg_priority;
    return true;
}
void dcd_int_enable(uint8_t rhport) { (void)rhport; }
void dcd_int_disable(uint8_t rhport) { (void)rhport; }
void dcd_int_handler(uint8_t rhport) { (void)rhport; }
void dcd_remote_wakeup(uint8_t rhport) { (void)rhport; wakeups++; }
void dcd_connect(uint8_t rhport) { (void)rhport; }
void dcd_disconnect(uint8_t rhport) { (void)rhport; }
void dcd_sof_enable(uint8_t rhport, bool en) { (void)rhport; (void)en; }
void dcd_edpt0_status_complete(uint8_t rhport, const tusb_control_request_t *request) { (void)rhport; (void)request; }
void dcd_edpt_close_all(uint8_t rhport) { (void)rhport; busy = false; }
void dcd_edpt_stall(uint8_t rhport, uint8_t ep_addr) { (void)rhport; (void)ep_addr; stalled = true; }
void dcd_edpt_clear_stall(uint8_t rhport, uint8_t ep_addr) { (void)rhport; (void)ep_addr; }

bool dcd_edpt_xfer_fifo(uint8_t rhport, uint8_t ep_addr, tu_fifo_t *ff, uint16_t total_bytes, bool is_isr) {
    (void)rhport; (void)ep_addr; (void)ff; (void)total_bytes; (void)is_isr;
    return false;
}

bool dcd_edpt_iso_alloc(uint8_t rhport, uint8_t ep_addr, uint16_t largest_packet_size) {
    (void)rhport; (void)ep_addr; (void)largest_packet_size;
    return false;
}

bool dcd_edpt_iso_activate(uint8_t rhport, const tusb_desc_endpoint_t *desc_ep) {
    (void)rhport; (void)desc_ep;
    return false;
}

void dcd_set_address(uint8_t rhport, uint8_t dev_addr) {
    (void)dev_addr;
    dcd_edpt_xfer(rhport, 0x80, NULL, 0, false);
}

bool dcd_edpt_open(uint8_t rhport, const tusb_desc_endpoint_t *ep) {
    (void)rhport;
    assert(ep->bmAttributes.xfer == TUSB_XFER_INTERRUPT);
    uint16_t size = tu_edpt_packet_size(ep);
    assert((ep->bEndpointAddress == 0x81 && size == 32 && ep->bInterval == 1) || (ep->bEndpointAddress == 0x82 && size == 8 && ep->bInterval == 10));
    return true;
}

bool dcd_edpt_xfer(uint8_t rhport, uint8_t ep_addr, uint8_t *buffer, uint16_t total_bytes, bool is_isr) {
    (void)is_isr;
    if (ep_addr == 0x80) {
        if (total_bytes) memcpy(ctrl_in + ctrl_in_len, buffer, total_bytes);
        ctrl_in_len += total_bytes;
        dcd_event_xfer_complete(rhport, ep_addr, total_bytes, XFER_RESULT_SUCCESS, false);
    } else if (ep_addr == 0x00) {
        uint16_t n = total_bytes < ctrl_out_len ? total_bytes : ctrl_out_len;
        if (n) memcpy(buffer, ctrl_out, n);
        ctrl_out += n;
        ctrl_out_len -= n;
        dcd_event_xfer_complete(rhport, ep_addr, n, XFER_RESULT_SUCCESS, false);
    } else {
        assert(ep_addr == 0x81 && (total_bytes == 8 || total_bytes == SIZE) && !busy);
        memcpy(inflight, buffer, total_bytes);
        inflight_len = total_bytes;
        busy         = true;
    }
    return true;
}

static void run(void) {
    for (int i = 0; i < 8; i++) wooting_usb_task();
}

static void host_poll(void) {
    if (!busy) return;
    busy = false;
    assert(delivered_count < 64);
    memcpy(delivered[delivered_count], inflight, inflight_len);
    delivered_len[delivered_count++] = inflight_len;
    dcd_event_xfer_complete(0, 0x81, inflight_len, XFER_RESULT_SUCCESS, false);
    run();
}

static void drain(void) {
    for (int i = 0; i < 40 && busy; i++) host_poll();
    assert(!busy);
}

static uint16_t request(uint8_t bm, uint8_t req, uint16_t value, uint16_t index, uint16_t length, const uint8_t *out) {
    tusb_control_request_t setup = {.bmRequestType = bm, .bRequest = req, .wValue = value, .wIndex = index, .wLength = length};
    ctrl_in_len  = 0;
    ctrl_out     = out;
    ctrl_out_len = out ? length : 0;
    stalled      = false;
    dcd_event_setup_received(0, (const uint8_t *)&setup, false);
    run();
    return ctrl_in_len;
}

static uint16_t control(uint8_t bm, uint8_t req, uint16_t value, uint16_t index, uint16_t length, const uint8_t *out) {
    uint16_t len = request(bm, req, value, index, length, out);
    assert(!stalled);
    return len;
}

static void set_gaming(uint16_t length, uint8_t value) {
    control(0x21, 0x09, 0x0200, 1, length, &value);
}

static bool get_gaming(void) {
    assert(control(0xA1, 0x01, 0x0200, 1, 1, NULL) == 1);
    assert(ctrl_in[0] == wooting_usb_gaming());
    return ctrl_in[0];
}

static void set_protocol(uint8_t protocol) {
    control(0x21, 0x0B, protocol, 0, 0, NULL);
}

static uint8_t get_protocol(void) {
    assert(control(0xA1, 0x03, 0, 0, 1, NULL) == 1);
    return ctrl_in[0];
}

static void same(int line, const uint8_t *got, size_t len, const uint8_t *want, size_t want_len) {
    if (len == want_len && memcmp(got, want, len) == 0) return;
    fprintf(stderr, "test_usb.c:%d: got", line);
    for (size_t i = 0; i < len; i++) fprintf(stderr, " %02x", got[i]);
    fprintf(stderr, "\n");
    abort();
}

#define SAME(got, len, want) same(__LINE__, (got), (len), (want), sizeof(want))
#define BYTES(...) ((const uint8_t[]){__VA_ARGS__})

/* A key state as usb.c takes it: modifier bits, then a bit per key usage. */
typedef struct {
    uint8_t b[SIZE];
} state_t;

static state_t keys(uint8_t mods, int n, const uint8_t *usages) {
    state_t s = {{mods}};
    for (int i = 0; i < n; i++) s.b[1 + usages[i] / 8] |= (uint8_t)(1u << (usages[i] % 8));
    return s;
}

#define KEYS(mods, ...) keys((mods), sizeof((const uint8_t[]){__VA_ARGS__}), (const uint8_t[]){__VA_ARGS__})

static const state_t nothing = {{0}};

static void send(state_t s) {
    wooting_usb_send_keyboard(s.b);
}

/* A delivered report: a full state in report protocol, or 8 boot report bytes. */
typedef struct {
    uint16_t len;
    uint8_t  b[SIZE];
} report_t;

static report_t full(state_t s) {
    report_t r = {.len = SIZE};
    memcpy(r.b, s.b, SIZE);
    return r;
}

static report_t boot(const uint8_t bytes[8]) {
    report_t r = {.len = 8};
    memcpy(r.b, bytes, 8);
    return r;
}

static void delivered_are(int line, int count, const report_t *want) {
    if (delivered_count != count) {
        fprintf(stderr, "test_usb.c:%d: %d reports, expected %d\n", line, delivered_count, count);
        abort();
    }
    for (int i = 0; i < count; i++) same(line, delivered[i], delivered_len[i], want[i].b, want[i].len);
}

#define DELIVERED(...) delivered_are(__LINE__, sizeof((const report_t[]){__VA_ARGS__}) / sizeof(report_t), (const report_t[]){__VA_ARGS__})
#define NONE_DELIVERED() delivered_are(__LINE__, 0, NULL)

/* The bits of each main item kind, and the input items in order. */
typedef struct {
    unsigned in_bits, out_bits, inputs;
    unsigned page[4], umin[4], umax[4], size[4], count[4], flags[4];
} items_t;

static items_t parse_report_descriptor(const uint8_t *d, uint16_t len) {
    items_t  it   = {0};
    unsigned page = 0, umin = 0, umax = 0, size = 0, count = 0, depth = 0;
    for (uint16_t i = 0; i < len;) {
        uint8_t  prefix = d[i], n = (uint8_t[]){0, 1, 2, 4}[prefix & 3], tag = prefix & 0xFC;
        unsigned data   = 0;
        for (uint8_t b = 0; b < n; b++) data |= (unsigned)d[i + 1 + b] << (8 * b);
        i = (uint16_t)(i + 1 + n);
        assert(tag != 0x84 && tag != 0xB0);
        if (tag == 0x04) page = data;
        if (tag == 0x18) umin = data;
        if (tag == 0x28) umax = data;
        if (tag == 0x74) size = data;
        if (tag == 0x94) count = data;
        if (tag == 0xA0) depth++;
        if (tag == 0xC0) depth--;
        if (tag == 0x80) {
            assert(it.inputs < 4);
            unsigned k  = it.inputs++;
            it.page[k]  = page;
            it.umin[k]  = umin;
            it.umax[k]  = umax;
            it.size[k]  = size;
            it.count[k] = count;
            it.flags[k] = data;
            it.in_bits += size * count;
        }
        if (tag == 0x90) it.out_bits += size * count;
    }
    assert(depth == 0);
    return it;
}

/* Modifier bits, then a variable bit for each usage 0x00-0xEF, and the five LEDs. */
static void check_keyboard_report_descriptor(const uint8_t *d, uint16_t len) {
    items_t it = parse_report_descriptor(d, len);
    assert(it.inputs == 2);
    assert(it.page[0] == 7 && it.umin[0] == 0xE0 && it.umax[0] == 0xE7 && it.size[0] == 1 && it.count[0] == 8 && it.flags[0] == 0x02);
    assert(it.page[1] == 7 && it.umin[1] == 0 && it.umax[1] == 0xEF && it.size[1] == 1 && it.count[1] == 240 && it.flags[1] == 0x02);
    assert(it.in_bits == 8 * SIZE && it.out_bits == 8);
}

static void check_descriptors(void) {
    uint16_t len = control(0x80, 6, 0x0100, 0, 64, NULL);
    SAME(ctrl_in, len, BYTES(18, 1, 0x00, 0x02, 0, 0, 0, 64, 0xED, 0xFE, 0xE2, 0x60, 0x01, 0x00, 1, 2, 0, 1));

    len = control(0x80, 6, 0x0600, 0, 10, NULL);
    SAME(ctrl_in, len, BYTES(10, 6, 0x00, 0x02, 0, 0, 0, 64, 1, 0));

    static const uint8_t keyboard[]  = {9, 4, 0, 0, 1, 3, 1, 1, 0};
    static const uint8_t gaming[]    = {9, 4, 1, 0, 1, 3, 0, 0, 0};
    static const uint8_t ep_kb[]     = {7, 5, 0x81, 3, 32, 0, 1};
    static const uint8_t ep_gaming[] = {7, 5, 0x82, 3, 8, 0, 10};
    uint8_t  config[59];
    uint16_t report_len[2];
    for (uint8_t type = 2; type <= 7; type = (uint8_t)(type + 5)) {
        assert(control(0x80, 6, 0x0200, 0, 9, NULL) == 9);
        len = control(0x80, 6, (uint16_t)(type << 8), 0, 255, NULL);
        assert(len == 59 && ctrl_in[1] == type && ctrl_in[2] == 59 && ctrl_in[3] == 0);
        assert(ctrl_in[4] == 2 && ctrl_in[5] == 1 && ctrl_in[7] == 0xA0 && ctrl_in[8] == 250);
        SAME(ctrl_in + 9, 9, keyboard);
        SAME(ctrl_in + 27, 7, ep_kb);
        SAME(ctrl_in + 34, 9, gaming);
        SAME(ctrl_in + 52, 7, ep_gaming);
        for (int itf = 0; itf < 2; itf++) {
            const uint8_t *hid = ctrl_in + 18 + 25 * itf;
            assert(hid[0] == 9 && hid[1] == 0x21 && hid[2] == 0x11 && hid[3] == 0x01 && hid[5] == 1 && hid[6] == 0x22);
            report_len[itf] = (uint16_t)(hid[7] | hid[8] << 8);
        }
        if (type == 2) memcpy(config, ctrl_in, 59);
        else assert(memcmp(config + 2, ctrl_in + 2, 57) == 0);
    }

    SAME(ctrl_in, control(0x80, 6, 0x0300, 0, 255, NULL), BYTES(4, 3, 0x09, 0x04));
    for (uint16_t index = 1; index <= 2; index++) {
        len = control(0x80, 6, (uint16_t)(0x0300 | index), 0x0409, 255, NULL);
        assert(len > 2 && ctrl_in[0] == len && ctrl_in[1] == 3);
    }
    assert(request(0x80, 6, 0x0303, 0x0409, 255, NULL) == 0 && stalled);

    control(0x00, 9, 1, 0, 0, NULL);
    assert(tud_mounted());

    len = control(0x81, 6, 0x2200, 0, 255, NULL);
    assert(len == report_len[0]);
    check_keyboard_report_descriptor(ctrl_in, len);
    len = control(0x81, 6, 0x2200, 1, 255, NULL);
    SAME(ctrl_in, len, BYTES(0x06, 0x57, 0xFF, 0x09, 0x01, 0xA1, 0x01, 0x09, 0x01, 0x15, 0x00, 0x25, 0x01, 0x75, 0x08, 0x95, 0x01, 0x91, 0x02,
                             0x09, 0x02, 0x26, 0xFF, 0x00, 0x95, WOOTING_SCAN_STATS_SIZE, 0xB1, 0x02, 0xC0));
    assert(len == report_len[1]);
}

static void enumerate(tusb_speed_t speed) {
    busy = false;
    dcd_event_bus_reset(0, speed, false);
    run();
    assert(!tud_mounted() && !wooting_usb_active());
    control(0x80, 6, 0x0100, 0, 64, NULL);
    control(0x00, 5, 12, 0, 0, NULL);
    control(0x00, 9, 1, 0, 0, NULL);
    assert(tud_mounted() && wooting_usb_active() && tud_speed_get() == speed);
    control(0x21, 0x0A, 0, 0, 0, NULL);
}

static void test_init(void) {
    wooting_usb_init();
    assert(((rcc.CCIPR2 >> 30) & 3) == 1);
    assert(rcc.PLL1CFGR & (1u << 16));
    assert((rcc.AHB2ENR1 & 0xC001u) == 0xC001u);
    assert(rcc.APB3ENR & 2u);
    assert(rcc.AHB3ENR & 4u);
    assert(fake_syscfg.OTGHSPHYCR == 0x2Du);
    assert((fake_syscfg.OTGHSPHYTUNER2 & 0x77u) == 0x02u);
    assert(((fake_gpioa.MODER >> 22) & 0xF) == 0xA);
    assert(((fake_gpioa.OSPEEDR >> 22) & 0xF) == 0xF);
    assert(((fake_gpioa.AFR[1] >> 12) & 0xFF) == 0xAA);
    assert(pwr.SVMCR & (1u << 28));
    assert((pwr.VOSR & (3u << 19)) == (3u << 19));
    assert(!wooting_usb_gaming() && !wooting_usb_active());
    assert(otg_priority_at_init == 0);
}

static const uint8_t usages[] = {0x04, 0x16, 0x07, 0x09, 0x1E, 0x2C, 0x28, 0x39, 0x4F, 0x73, 0xA4, 0x65};
enum { USAGES = sizeof(usages) };

/* Report protocol, the default: every key and modifier, each change in order. */
static void test_reports(void) {
    state_t shift_a = KEYS(0x02, 0x04);
    send(shift_a);
    run();
    assert(!busy);

    dcd_event_bus_reset(0, TUSB_SPEED_HIGH, false);
    run();
    assert(!wooting_usb_active());
    check_descriptors();
    assert(wooting_usb_active() && get_protocol() == 1);
    control(0x21, 0x0A, 0, 0, 0, NULL);
    drain();
    DELIVERED(full(shift_a));

    control(0x21, 0x09, 0x0200, 0, 1, (const uint8_t[]){0x03});
    assert(wooting_usb_leds() == 0x03);

    delivered_count = 0;
    report_t want[2 * USAGES + 1];
    state_t  held = nothing;
    for (int i = 0; i < USAGES; i++) {
        held    = keys((uint8_t)(held.b[0] | 1u << (i % 8)), i + 1, usages);
        want[i] = full(held);
        send(held);
        host_poll();
    }
    assert(held.b[0] == 0xFF);
    SAME(ctrl_in, control(0xA1, 0x01, 0x0100, 0, SIZE, NULL), held.b);

    /* Releases, in an order other than the presses. */
    static const int order[] = {3, 0, 11, 7, 1, 10, 5, 2, 9, 4, 8, 6};
    for (int i = 0; i < USAGES; i++) {
        uint8_t usage = usages[order[i]];
        held.b[1 + usage / 8] &= (uint8_t)~(1u << (usage % 8));
        want[USAGES + i] = full(held);
        send(held);
    }
    want[2 * USAGES] = full(nothing);
    send(nothing);
    drain();
    delivered_are(__LINE__, 2 * USAGES + 1, want);

    /*
     * A backlog past the queue collapses to the current state: the last
     * change arrives, and so does a release that ends the backlog.
     */
    delivered_count = 0;
    state_t many    = KEYS(0x01, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B);
    state_t one     = KEYS(0x00, 0x05);
    for (int i = 0; i < 40; i++) send(i % 2 ? nothing : many);
    send(one);
    drain();
    assert(delivered_count <= 17);
    same(__LINE__, delivered[0], delivered_len[0], many.b, SIZE);
    same(__LINE__, delivered[delivered_count - 1], delivered_len[delivered_count - 1], one.b, SIZE);
    for (int i = 1; i < delivered_count; i++) assert(memcmp(delivered[i], delivered[i - 1], SIZE) != 0);
    delivered_count = 0;
    for (int i = 0; i < 40; i++) send(i % 2 ? one : many);
    send(nothing);
    drain();
    assert(delivered_count <= 17);
    same(__LINE__, delivered[delivered_count - 1], delivered_len[delivered_count - 1], nothing.b, SIZE);
}

/*
 * Boot protocol, as a BIOS sets it: the same endpoint carries 8-byte boot
 * reports, and every switch hands the host the keys held at that moment.
 */
static void test_protocol(void) {
    state_t eight = KEYS(0x02, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B);
    send(eight);
    drain();

    delivered_count = 0;
    set_protocol(0);
    assert(get_protocol() == 0);
    drain();
    static const uint8_t rollover[8] = {0x02, 0, 1, 1, 1, 1, 1, 1};
    DELIVERED(boot(rollover));
    SAME(ctrl_in, control(0xA1, 0x01, 0x0100, 0, 8, NULL), rollover);

    /* Down to six keys they are reported in usage order; states that look the same are skipped. */
    delivered_count = 0;
    send(KEYS(0x02, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0B));
    send(KEYS(0x02, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0B));
    send(KEYS(0x02, 0x05, 0x07, 0x08, 0x09, 0x0B));
    send(KEYS(0x00, 0x05, 0x07, 0x08, 0x09, 0x0B));
    send(KEYS(0x00, 0x05, 0x07, 0x08, 0x09, 0x0B, 0xA4));
    send(KEYS(0x00, 0x05, 0x07, 0x08, 0x09, 0x0B, 0xA4, 0x1F));
    send(KEYS(0xFF, 0x05, 0x07, 0x08, 0x09, 0x0B, 0xA4, 0x1F));
    drain();
    DELIVERED(boot(BYTES(0x02, 0, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0B)),
              boot(BYTES(0x02, 0, 0x05, 0x07, 0x08, 0x09, 0x0B, 0)),
              boot(BYTES(0x00, 0, 0x05, 0x07, 0x08, 0x09, 0x0B, 0)),
              boot(BYTES(0x00, 0, 0x05, 0x07, 0x08, 0x09, 0x0B, 0xA4)),
              boot(BYTES(0x00, 0, 1, 1, 1, 1, 1, 1)),
              boot(BYTES(0xFF, 0, 1, 1, 1, 1, 1, 1)));

    /* Switching with nothing changing still sends the held keys in the new format. */
    state_t held = KEYS(0x20, 0x04, 0x2C);
    send(held);
    drain();
    delivered_count = 0;
    set_protocol(1);
    drain();
    DELIVERED(full(held));
    set_protocol(1);
    drain();
    DELIVERED(full(held), full(held));

    /*
     * A switch with a report in flight and changes queued: the in-flight one
     * goes out as built, the queued ones in the new format.
     */
    delivered_count = 0;
    send(KEYS(0x20, 0x04));
    send(KEYS(0x20));
    assert(busy);
    set_protocol(0);
    drain();
    DELIVERED(full(KEYS(0x20, 0x04)), boot(BYTES(0x20, 0, 0, 0, 0, 0, 0, 0)));

    /* A bus reset returns to report protocol, and enumeration sends the held keys. */
    delivered_count = 0;
    enumerate(TUSB_SPEED_HIGH);
    assert(get_protocol() == 1);
    drain();
    DELIVERED(full(KEYS(0x20)));

    /* At full speed the same endpoint and reports work, in both protocols. */
    delivered_count = 0;
    enumerate(TUSB_SPEED_FULL);
    send(eight);
    set_protocol(0);
    send(nothing);
    drain();
    DELIVERED(full(KEYS(0x20)), boot(rollover), boot(BYTES(0, 0, 0, 0, 0, 0, 0, 0)));
    delivered_count = 0;
    enumerate(TUSB_SPEED_HIGH);
    drain();
    DELIVERED(full(nothing));
}

static void test_gaming(void) {
    assert(!get_gaming());
    set_gaming(1, 0x01);
    assert(get_gaming());
    set_gaming(1, 0x02);
    assert(!get_gaming());
    set_gaming(1, 0x01);
    set_gaming(0, 0x00);
    assert(get_gaming());

    control(0x21, 0x09, 0x0200, 0, 1, (const uint8_t[]){0x02});
    assert(wooting_usb_leds() == 0x02 && get_gaming());
    set_gaming(1, 0x00);
    set_gaming(1, 0x01);
    assert(wooting_usb_leds() == 0x02);
    assert(request(0xA1, 0x01, 0x0100, 1, 8, NULL) == 0 && stalled);
    assert(request(0xA1, 0x01, 0x0300, 1, 8, NULL) == 0 && stalled && scan_reports == 0);
    assert(get_gaming());

    /* The scan report: read whole as a feature report, and a write to it changes nothing. */
    for (uint16_t length = WOOTING_SCAN_STATS_SIZE; length <= 64; length = (uint16_t)(length + 64 - WOOTING_SCAN_STATS_SIZE)) {
        assert(control(0xA1, 0x01, 0x0300, 1, length, NULL) == WOOTING_SCAN_STATS_SIZE);
        for (int i = 0; i < WOOTING_SCAN_STATS_SIZE; i++) assert(ctrl_in[i] == (uint8_t)(i ^ 0x5A));
    }
    assert(scan_reports == 2);
    control(0x21, 0x09, 0x0300, 1, 1, (const uint8_t[]){0x00});
    assert(get_gaming() && wooting_usb_leds() == 0x02);

    /* Suspend: presses signal remote wakeup, and resume sends the keys held then. */
    control(0x00, 3, 1, 0, 0, NULL);
    dcd_event_bus_signal(0, DCD_EVENT_SUSPEND, false);
    run();
    assert(tud_suspended() && wooting_usb_gaming() && !wooting_usb_active());
    delivered_count = 0;
    send(KEYS(0x00, 0x04));
    assert(wakeups == 1 && !busy);
    send(nothing);
    assert(wakeups == 1);
    send(KEYS(0x10));
    assert(wakeups == 2);
    dcd_event_bus_signal(0, DCD_EVENT_RESUME, false);
    run();
    assert(wooting_usb_active());
    drain();
    DELIVERED(full(KEYS(0x10)));
    assert(get_gaming());

    /* A key held into suspend and released there is released on resume. */
    dcd_event_bus_signal(0, DCD_EVENT_SUSPEND, false);
    run();
    delivered_count = 0;
    send(nothing);
    assert(wakeups == 2);
    dcd_event_bus_signal(0, DCD_EVENT_RESUME, false);
    run();
    drain();
    DELIVERED(full(nothing));

    send(KEYS(0x02, 0x04));
    drain();
    delivered_count = 0;
    enumerate(TUSB_SPEED_HIGH);
    assert(wooting_usb_leds() == 0 && !get_gaming());
    drain();
    DELIVERED(full(KEYS(0x02, 0x04)));

    /* Changes while unconfigured are not queued; configuring sends the current state. */
    set_gaming(1, 0x01);
    control(0x00, 9, 0, 0, 0, NULL);
    assert(!tud_mounted() && !wooting_usb_gaming() && !wooting_usb_active());
    delivered_count = 0;
    send(nothing);
    send(KEYS(0x00, 0x1A));
    run();
    assert(!busy);
    control(0x00, 9, 1, 0, 0, NULL);
    drain();
    DELIVERED(full(KEYS(0x00, 0x1A)));
    send(nothing);
    drain();
}

/* A music report as the host writes it, with `n` of its bytes changed. Playing reports carry art colours and a ramp of magnitudes. */
static void set_music_report(uint16_t value, uint16_t length, uint8_t flags, int n, const int *at, const uint8_t *to) {
    uint8_t report[64] = {'W', 'M', 'L', 2, flags};
    if (flags & WOOTING_MUSIC_ART) memcpy(report + 6, (const uint8_t[6]){0x11, 0x22, 0x33, 0x44, 0x55, 0x66}, 6);
    if (flags & WOOTING_MUSIC_PLAYING) {
        for (int i = 0; i < WOOTING_MUSIC_BANDS; i++) report[12 + i] = 255 - 16 * i;
    }
    for (int i = 0; i < n; i++) report[at[i]] = to[i];
    control(0x21, 0x09, value, 1, length, report);
}

#define MUSIC(flags) set_music_report(0x0300, WOOTING_MUSIC_SIZE, (flags), 0, NULL, NULL)

static bool music_is(uint8_t flags, uint8_t first_band, uint32_t at) {
    wooting_music_t m;
    if (!wooting_usb_music(&m)) return false;
    return m.flags == flags && m.bands[0] == first_band && m.at == at;
}

/*
 * Music lighting: a feature report write of the scan report's length, no
 * report ID, "WML" version 2. Anything else changes nothing, and reads of
 * the feature report, the gaming report and the keyboard LEDs are as before.
 */
static void test_music(void) {
    wooting_music_t m;
    delivered_count = 0;
    assert(!wooting_usb_music(&m));

    now_ms = 1000;
    MUSIC(WOOTING_MUSIC_PLAYING | WOOTING_MUSIC_ART);
    assert(wooting_usb_music(&m));
    assert(m.flags == 3 && m.at == 1000);
    SAME(m.a, 3, BYTES(0x11, 0x22, 0x33));
    SAME(m.b, 3, BYTES(0x44, 0x55, 0x66));
    for (int i = 0; i < WOOTING_MUSIC_BANDS; i++) assert(m.bands[i] == 255 - 16 * i);

    /* Every report replaces the last: no art clears the colours, a heartbeat's zero magnitudes clear the bands. */
    now_ms = 1100;
    MUSIC(WOOTING_MUSIC_PLAYING);
    assert(music_is(1, 255, 1100));
    assert(wooting_usb_music(&m) && m.a[0] == 0 && m.b[2] == 0);
    now_ms = 1350;
    static const int every_band[] = {12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27};
    static const uint8_t silent[16];
    set_music_report(0x0300, WOOTING_MUSIC_SIZE, WOOTING_MUSIC_PLAYING, 16, every_band, silent);
    assert(music_is(1, 0, 1350));
    assert(wooting_usb_music(&m));
    for (int i = 0; i < WOOTING_MUSIC_BANDS; i++) assert(m.bands[i] == 0);
    now_ms = 1400;
    MUSIC(WOOTING_MUSIC_PLAYING | WOOTING_MUSIC_ART);
    assert(music_is(3, 255, 1400));

    /* Every malformed write is ignored. */
    now_ms = 2000;
    static const struct {
        uint16_t value, length;
        uint8_t  flags;
        int      at;
        uint8_t  to;
    } bad[] = {
        {0x0300, WOOTING_MUSIC_SIZE - 1, 3, 0, 'W'},
        {0x0300, WOOTING_MUSIC_SIZE + 1, 3, 0, 'W'},
        {0x0300, 64, 3, 0, 'W'},
        {0x0301, WOOTING_MUSIC_SIZE, 3, 0, 'W'},
        {0x0200, WOOTING_MUSIC_SIZE, 3, 0, 'W'},
        {0x0300, WOOTING_MUSIC_SIZE, 3, 0, 'w'},
        {0x0300, WOOTING_MUSIC_SIZE, 3, 2, 'X'},
        {0x0300, WOOTING_MUSIC_SIZE, 3, 3, 0},
        {0x0300, WOOTING_MUSIC_SIZE, 3, 3, 1},
        {0x0300, WOOTING_MUSIC_SIZE, 3, 3, 3},
        {0x0300, WOOTING_MUSIC_SIZE, 3, 4, 0x07},
        {0x0300, WOOTING_MUSIC_SIZE, 3, 4, 0x83},
        {0x0300, WOOTING_MUSIC_SIZE, 3, 4, WOOTING_MUSIC_ART},
        {0x0300, WOOTING_MUSIC_SIZE, 3, 5, 0x01},
        {0x0300, WOOTING_MUSIC_SIZE, 1, 6, 0x01},
        {0x0300, WOOTING_MUSIC_SIZE, 1, 11, 0x01},
        {0x0300, WOOTING_MUSIC_SIZE, 3, 28, 0x01},
        {0x0300, WOOTING_MUSIC_SIZE, 3, WOOTING_MUSIC_SIZE - 1, 0x01},
        {0x0300, WOOTING_MUSIC_SIZE, 0, 6, 0x01},
        {0x0300, WOOTING_MUSIC_SIZE, 0, 12, 0x01},
        {0x0300, WOOTING_MUSIC_SIZE, 0, 27, 0x01},
    };
    for (size_t i = 0; i < sizeof(bad) / sizeof(bad[0]); i++) {
        set_music_report(bad[i].value, bad[i].length, bad[i].flags, 1, &bad[i].at, &bad[i].to);
        if (!music_is(3, 255, 1400)) {
            fprintf(stderr, "test_usb.c:%d: bad music report %zu was taken\n", __LINE__, i);
            abort();
        }
    }
    assert(request(0x21, 0x09, 0x0300, 1, 65, (const uint8_t[65]){'W', 'M', 'L', 2, 1}) == 0 && stalled);
    assert(music_is(3, 255, 1400));

    /* The keyboard interface takes no music, and keeps its LEDs. */
    uint8_t leds_before = wooting_usb_leds();
    control(0x21, 0x09, 0x0300, 0, WOOTING_MUSIC_SIZE, (const uint8_t[WOOTING_MUSIC_SIZE]){'W', 'M', 'L', 2, 1, 0, 0, 0, 0, 0, 0, 0, 9});
    assert(music_is(3, 255, 1400) && wooting_usb_leds() == leds_before);

    /* The scan report and gaming mode read and write as before. */
    int reports = scan_reports;
    assert(control(0xA1, 0x01, 0x0300, 1, WOOTING_SCAN_STATS_SIZE, NULL) == WOOTING_SCAN_STATS_SIZE);
    for (int i = 0; i < WOOTING_SCAN_STATS_SIZE; i++) assert(ctrl_in[i] == (uint8_t)(i ^ 0x5A));
    assert(scan_reports == reports + 1);
    bool was = get_gaming();
    set_gaming(1, 0x01);
    assert(get_gaming() && music_is(3, 255, 1400));
    set_gaming(1, was);

    /* Stop clears every field; playing again takes the next report as it is. */
    now_ms = 2500;
    MUSIC(0);
    assert(music_is(0, 0, 2500));
    assert(wooting_usb_music(&m) && m.a[0] == 0 && m.bands[WOOTING_MUSIC_BANDS - 1] == 0);
    now_ms = 2600;
    MUSIC(WOOTING_MUSIC_PLAYING);
    assert(music_is(1, 255, 2600));

    /* Configuring again forgets it. */
    enumerate(TUSB_SPEED_HIGH);
    assert(!wooting_usb_music(&m));
    MUSIC(WOOTING_MUSIC_PLAYING);
    assert(music_is(1, 255, 2600));
    control(0x00, 9, 0, 0, 0, NULL);
    assert(!wooting_usb_music(&m));
    control(0x00, 9, 1, 0, 0, NULL);
    drain();
    now_ms = 0;
}

/* QMK's own report code, through protocol/wooting.c, with keyboard.json's NKRO default. */
static void test_qmk(void) {
    protocol_post_init();
    keymap_config.nkro = NKRO_DEFAULT_ON;
    assert(keymap_config.nkro);

    static const uint8_t ten[] = {0x04, 0x16, 0x07, 0x09, 0x1A, 0x08, 0x2C, 0x1E, 0x1F, 0x28};
    delivered_count = 0;
    add_mods(0xFF);
    for (size_t i = 0; i < sizeof(ten); i++) {
        add_key_to_report(ten[i]);
        send_keyboard_report();
        host_poll();
    }
    drain();
    assert(delivered_count == 10);
    state_t all = keys(0xFF, 10, ten);
    same(__LINE__, delivered[9], delivered_len[9], all.b, SIZE);

    /* A BIOS takes over with all of them held, then they are released. */
    delivered_count = 0;
    set_protocol(0);
    drain();
    for (int i = 0; i < 4; i++) {
        del_key_from_report(ten[i]);
        send_keyboard_report();
    }
    del_mods(0xFF);
    send_keyboard_report();
    drain();
    DELIVERED(boot(BYTES(0xFF, 0, 1, 1, 1, 1, 1, 1)),
              boot(BYTES(0xFF, 0, 0x08, 0x1A, 0x1E, 0x1F, 0x28, 0x2C)),
              boot(BYTES(0x00, 0, 0x08, 0x1A, 0x1E, 0x1F, 0x28, 0x2C)));

    /* Back in report protocol the rest are held until QMK releases them. */
    delivered_count = 0;
    set_protocol(1);
    clear_keys_from_report();
    send_keyboard_report();
    drain();
    DELIVERED(full(keys(0, 6, ten + 4)), full(nothing));

    /* With NKRO turned off QMK sends 6KRO reports, which go out as the same key bits. */
    delivered_count    = 0;
    keymap_config.nkro = false;
    add_mods(0x02);
    add_key_to_report(KC_A);
    add_key_to_report(KC_ENTER);
    send_keyboard_report();
    clear_mods();
    clear_keys_from_report();
    send_keyboard_report();
    drain();
    DELIVERED(full(KEYS(0x02, KC_A, KC_ENTER)), full(nothing));
}

int main(void) {
    test_init();
    test_reports();
    test_protocol();
    test_gaming();
    test_music();
    test_qmk();
    puts("usb: all passed");
    return 0;
}
