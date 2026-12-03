// USB device transport for QMK on the Forte's IT8252.
//
// The controller sits at 0xF02F00. Every named register here has the offset
// and bits of Zephyr v4.2.0's struct usb_it82xx2_regs (soc/ite/ec/it8xxx2/
// chip_chipregs.h), and stock firmware FGA00000.H7606WW.001 drives EP0 and EP1
// at the same offsets; the stock addresses cited below are in that image.
// Clock, pin mux and interrupt setup are not done here.

#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#include "it8252_usb.h"
#include "report.h"
#include "timer.h"
#include "usb_descriptor.h"
#include "usb_device_state.h"
#include "wait.h"

_Static_assert(KEYBOARD_INTERFACE == 0 && TOTAL_INTERFACES == 1, "this transport serves one HID interface");
_Static_assert(KEYBOARD_IN_EPNUM == 1, "keyboard reports go out on EP1");
#if defined(NKRO_ENABLE) || defined(MOUSE_ENABLE)
#    error "the transport sends only keyboard and extrakey reports"
#endif
_Static_assert(FIXED_CONTROL_ENDPOINT_SIZE == 64, "EP0 packets are 64 bytes");
_Static_assert(sizeof(L"") == 2, "build with -fshort-wchar: string descriptors are UTF-16");

#ifdef IT8252_USB_TEST
uint8_t it8252_usb_read(uint8_t reg);
void    it8252_usb_write(uint8_t reg, uint8_t value);
uint8_t it8252_usb_gcr16(void);
#    define rd it8252_usb_read
#    define wr it8252_usb_write
#else
#    define USB_REG(reg) (*(volatile uint8_t *)(0x00F02F00u + (reg)))
static inline uint8_t rd(uint8_t reg) {
    return USB_REG(reg);
}
static inline void wr(uint8_t reg, uint8_t value) {
    USB_REG(reg) = value;
}
// GPIO GCR16 in the it8xxx2 map, outside the USB block; see bus_task.
static inline uint8_t it8252_usb_gcr16(void) {
    return *(volatile uint8_t *)0x00F016E0u;
}
#endif

// Per-endpoint registers: EP_* step 4 per endpoint, FIFO_* step 0x20.
#define EP_CTRL(ep) (0x40 + 4 * (ep))
#define EP_STATUS(ep) (0x41 + 4 * (ep))
#define EP_TRANSTYPE(ep) (0x42 + 4 * (ep))
#define RX_DATA(ep) (0x60 + 0x20 * (ep))
#define RX_COUNT_MSB(ep) (0x62 + 0x20 * (ep))
#define RX_COUNT_LSB(ep) (0x63 + 0x20 * (ep))
#define RX_CTRL(ep) (0x64 + 0x20 * (ep))
#define TX_DATA(ep) (0x70 + 0x20 * (ep))
#define TX_CTRL(ep) (0x74 + 0x20 * (ep))
#define DC_CONTROL 0x50
#define DC_INT_STATUS 0x52
#define DC_INT_MASK 0x53
#define DC_ADDRESS 0x54
#define HOST_DEVICE_CONTROL 0xE0
#define PORT0_MISC 0xE4
#define PORT1_MISC 0xE8

#define EP_ENABLE 0x01
#define EP_READY 0x02
#define EP_DATA1 0x04
#define EP_STALL 0x08
#define EP_DIR_IN 0x20
#define EP_STATUS_ERROR 0x0F
#define EP_NAK_SENT 0x10
#define EP_STALL_SENT 0x20
#define EP_ACK_RXED 0x40
#define FIFO_FLUSH 0x01
#define DC_TRANS_DONE 0x01
#define DC_RESUME_EVENT 0x02
#define DC_RESET_EVENT 0x04
#define DC_SOF 0x08
#define DC_BUS_EVENTS 0x0F
// Global enable, full-speed line polarity and rate, D+ pull-up (stock 0xf7de).
#define DC_CONNECT 0x71
// Pull-up, direct line control, D- high: K on the bus (stock 0x8a1c; Zephyr's
// it82xx2_host_wakeup also sets the enable, polarity and rate bits, 0x7B).
#define DC_DRIVE_K 0x4A
// Stock 0x8a24 holds K for 140 WNCKR waits, about 4.3 ms at 30.5 us each on
// related ITE parts. wait_ms(4) holds it 4-5 ms, inside USB's 1-15 ms.
#define RESUME_K_MS 4
// Stock 0x8084 waits about 207 ms (6800 WNCKR waits) for the host to answer.
#define WAKEUP_ANSWER_MS 200
// Stock 0x7fd4 and 0x7fe0: suspend on the 9th tick without a SOF, or the
// 5001st when none came since reset.
#define SUSPEND_IDLE_MS 9
#define SUSPEND_NO_SOF_MS 5001
// GCR16 bits 5 and 4 as stock requires them for suspend (0x7ff6).
#define LINE_MASK 0x30
#define LINE_IDLE 0x20
#define RESET_CORE 0x02
#define PULL_DOWN_EN 0x10
#define ADDRESS_PENDING 0x80
// A host retries a NAKed IN within a frame or two; see ep0_task.
#define RESEND_WINDOW_MS 3

enum { TT_SETUP, TT_IN, TT_OUT };
enum { IDLE, DATA_IN, STATUS_OUT, DATA_OUT, STATUS_IN, STALLED };

static struct {
    uint8_t        setup[8];
    uint8_t        buf[8];
    const uint8_t *data;
    uint16_t       left;
    uint8_t        sent;
    bool           zlp;
    bool           data1;
    uint8_t        stage;
    uint8_t        address;
    bool           final_resent;
    uint32_t       resent_at;
} ep0;

// Reports wait here while EP1 is busy; the first is the one armed in the FIFO.
// kind is the report ID, REPORT_ID_KEYBOARD for keyboard reports in either
// protocol.
#define QUEUE 4
static struct {
    uint8_t report[QUEUE][KEYBOARD_REPORT_SIZE];
    uint8_t len[QUEUE], kind[QUEUE];
    uint8_t count;
    bool    armed, data1, halted;
} ep1;

static struct {
    uint32_t sof_at, woke_at;
    bool     sof_seen, suspended, remote_wakeup, woke;
} bus;

static uint8_t           configuration;
static report_keyboard_t last_keyboard;
#ifdef EXTRAKEY_ENABLE
static report_extra_t last_extra[2] = {{.report_id = REPORT_ID_SYSTEM}, {.report_id = REPORT_ID_CONSUMER}};
#endif

static uint16_t rx_count(uint8_t ep) {
    return (uint16_t)(rd(RX_COUNT_MSB(ep)) << 8 | rd(RX_COUNT_LSB(ep)));
}

// Stock 0xef16: flush the transmit FIFO, then write the packet byte by byte.
static void fifo_write(uint8_t ep, const uint8_t *data, uint8_t len) {
    wr(TX_CTRL(ep), FIFO_FLUSH);
    for (uint8_t i = 0; i < len; i++) wr(TX_DATA(ep), data[i]);
}

static void ep0_idle(void) {
    ep0.stage = IDLE;
    wr(EP_CTRL(0), EP_ENABLE);
}

static void ep0_send(void) {
    ep0.sent = ep0.left < 64 ? (uint8_t)ep0.left : 64;
    fifo_write(0, ep0.data, ep0.sent);
    wr(EP_CTRL(0), EP_ENABLE | EP_READY | EP_DIR_IN | (ep0.data1 ? EP_DATA1 : 0));
}

// Stock 0xf0e6: a zero-length DATA1 packet acknowledges a request.
static void ep0_status_in(void) {
    ep0.stage = STATUS_IN;
    wr(TX_CTRL(0), FIFO_FLUSH);
    wr(EP_CTRL(0), EP_ENABLE | EP_READY | EP_DIR_IN | EP_DATA1);
}

// Stock 0xf104 and 0xf172 arm EP0 OUT as 0x03 for both the status and data stage.
static void ep0_receive(uint8_t stage) {
    ep0.stage = stage;
    wr(EP_CTRL(0), EP_ENABLE | EP_READY);
}

static void ep0_reply(const void *data, uint16_t len) {
    uint16_t want = (uint16_t)(ep0.setup[6] | ep0.setup[7] << 8);
    if (!want) {
        ep0_status_in();
        return;
    }
    ep0.data  = data;
    ep0.zlp   = len < want;
    ep0.left  = ep0.zlp ? len : want;
    ep0.data1 = true;
    ep0.stage = DATA_IN;
    ep0_send();
}

static void ep0_reply_bytes(uint8_t a, uint8_t b, uint8_t len) {
    ep0.buf[0] = a;
    ep0.buf[1] = b;
    ep0_reply(ep0.buf, len);
}

// The controller does not clear STALL itself, and a SETUP that arrives while
// it is set gets stalled as well. Like Zephyr's ctrl_ep_stall_workaround,
// wait up to 3 ms for the host's next token to take the STALL; if none comes,
// the next it8252_usb_task() clears it.
static void ep0_stall(void) {
    ep0.stage = STALLED;
    wr(EP_CTRL(0), EP_ENABLE | EP_READY | EP_STALL);
    for (uint8_t i = 0; i < 200 && !(rd(EP_STATUS(0)) & EP_STALL_SENT); i++) wait_us(15);
    if (rd(EP_STATUS(0)) & EP_STALL_SENT) ep0_idle();
}

static void ep1_remove(uint8_t i) {
    ep1.count--;
    for (; i < ep1.count; i++) {
        memcpy(ep1.report[i], ep1.report[i + 1], ep1.len[i + 1]);
        ep1.len[i]  = ep1.len[i + 1];
        ep1.kind[i] = ep1.kind[i + 1];
    }
}

// READY also clears when the host never acknowledges the IN. Only ACK_RXED
// (bit 6 of the status, per the related IT82302 datasheet 7.21.4.28) moves on
// to the next report; otherwise the same report goes out again at the same
// toggle, which a host that did take it drops as a duplicate.
static void ep1_task(void) {
    if (ep1.armed) {
        if (rd(EP_CTRL(1)) & EP_READY) return;
        ep1.armed = false;
        if (rd(EP_STATUS(1)) & EP_ACK_RXED) {
            ep1.data1 = !ep1.data1;
            ep1_remove(0);
        }
    }
    if (!ep1.count || ep1.halted || !configuration || bus.suspended) return;
    fifo_write(1, ep1.report[0], ep1.len[0]);
    wr(EP_CTRL(1), EP_ENABLE | EP_DIR_IN | EP_READY | (ep1.data1 ? EP_DATA1 : 0));
    ep1.armed = true;
}

// Halting or clearing EP1 keeps queued reports. Clearing restarts at DATA0
// and re-sends the report that was in the FIFO when the halt came.
static void ep1_halt(bool halt) {
    ep1_task();
    ep1.armed  = false;
    ep1.halted = halt;
    wr(TX_CTRL(1), FIFO_FLUSH);
    if (halt) {
        wr(EP_CTRL(1), EP_ENABLE | EP_DIR_IN | EP_READY | EP_STALL);
        return;
    }
    ep1.data1 = false;
    wr(EP_CTRL(1), EP_ENABLE | EP_DIR_IN);
    ep1_task();
}

static void set_configuration(uint8_t value) {
    configuration = value;
    memset(&ep1, 0, sizeof(ep1));
    wr(TX_CTRL(1), FIFO_FLUSH);
    wr(EP_CTRL(1), value ? EP_ENABLE | EP_DIR_IN : 0);
    usb_device_state_set_configuration(value != 0, value);
}

#ifdef KEYBOARD_SHARED_EP
#    define KEYBOARD_ID REPORT_ID_KEYBOARD
#else
#    define KEYBOARD_ID 0
#endif

// The last report of an ID, as EP1 would send it now; 0 if there is none.
static uint8_t input_report(uint8_t id, const void **report) {
    if (usb_device_state_get_protocol() == USB_PROTOCOL_BOOT) {
        *report = &last_keyboard.mods;
        return id == 0 ? 8 : 0;
    }
    if (id == KEYBOARD_ID) {
        *report = &last_keyboard;
        return KEYBOARD_REPORT_SIZE;
    }
#ifdef EXTRAKEY_ENABLE
    if (id == REPORT_ID_SYSTEM || id == REPORT_ID_CONSUMER) {
        *report = &last_extra[id - REPORT_ID_SYSTEM];
        return sizeof(report_extra_t);
    }
#endif
    return 0;
}

static void ep0_setup(void) {
    const uint8_t *s     = ep0.setup;
    uint16_t       value = (uint16_t)(s[2] | s[3] << 8);
    uint16_t       index = (uint16_t)(s[4] | s[5] << 8);
    uint16_t       len   = (uint16_t)(s[6] | s[7] << 8);
    bool           hid   = (s[0] & 0x7F) == 0x21 && index == KEYBOARD_INTERFACE;

    switch (s[0] << 8 | s[1]) {
        case 0x8006: // GET_DESCRIPTOR: device, configuration, string
        case 0x8106: // GET_DESCRIPTOR: HID, HID report
        {
            const void *desc;
            uint16_t    size = get_usb_descriptor(value, index, len, &desc);
            if (!size) break;
            ep0_reply(desc, size);
            return;
        }
        case 0x0005: // SET_ADDRESS, applied once the status stage is done
            ep0.address = ADDRESS_PENDING | (value & 0x7F);
            ep0_status_in();
            return;
        case 0x8008: // GET_CONFIGURATION
            ep0_reply_bytes(configuration, 0, 1);
            return;
        case 0x0009: // SET_CONFIGURATION
            if (value > 1) break;
            set_configuration((uint8_t)value);
            ep0_status_in();
            return;
        case 0x8000: // GET_STATUS device: bus powered, remote wakeup as the host set it
            ep0_reply_bytes(bus.remote_wakeup ? 0x02 : 0, 0, 2);
            return;
        case 0x8100: // GET_STATUS interface
            ep0_reply_bytes(0, 0, 2);
            return;
        case 0x0001: // CLEAR_FEATURE(DEVICE_REMOTE_WAKEUP), stock 0xf576
        case 0x0003: // SET_FEATURE(DEVICE_REMOTE_WAKEUP), stock 0xf4d4; TEST_MODE is high speed only
            if (value != 1) break;
            bus.remote_wakeup = s[1] == 0x03;
            ep0_status_in();
            return;
        case 0x8200: // GET_STATUS endpoint
            if ((index & 0x7F) != 0 && (index != 0x81 || !configuration)) break;
            ep0_reply_bytes(index == 0x81 && ep1.halted, 0, 2);
            return;
        case 0x0201: // CLEAR_FEATURE(ENDPOINT_HALT)
        case 0x0203: // SET_FEATURE(ENDPOINT_HALT)
            if (value != 0 || index != 0x81 || !configuration) break;
            ep1_halt(s[1] == 0x03);
            ep0_status_in();
            return;
        case 0x810A: // GET_INTERFACE
            if (!configuration || index != 0) break;
            ep0_reply_bytes(0, 0, 1);
            return;
        case 0x010B: // SET_INTERFACE
            if (!configuration || index != 0 || value != 0) break;
            ep0_status_in();
            return;
        case 0xA101: // GET_REPORT(input)
        {
            const void *report;
            if (!hid || value >> 8 != 1) break;
            uint8_t size = input_report(value & 0xFF, &report);
            if (!size) break;
            ep0_reply(report, size);
            return;
        }
        case 0xA102: // GET_IDLE
            if (!hid) break;
            ep0_reply_bytes(usb_device_state_get_idle_rate(), 0, 1);
            return;
        case 0xA103: // GET_PROTOCOL
            if (!hid) break;
            ep0_reply_bytes(usb_device_state_get_protocol(), 0, 1);
            return;
        case 0x2109: // SET_REPORT(output): LED state, optionally after a report ID
            if (!hid || len == 0 || len > 2) break;
            ep0_receive(DATA_OUT);
            return;
        case 0x210A: // SET_IDLE: the rate is recorded, idle repeats are not sent
            if (!hid) break;
            usb_device_state_set_idle_rate(value >> 8);
            ep0_status_in();
            return;
        case 0x210B: // SET_PROTOCOL: boot protocol drops the keyboard report's ID
            if (!hid) break;
            usb_device_state_set_protocol(value & 0xFF);
            ep0_status_in();
            return;
    }
    ep0_stall();
}

// The last data packet of a read went out again because its ACK did not
// arrive. If the host did take it, it has moved on to the status OUT, which
// the controller NAKs while EP0 is armed for IN. A host that still wanted the
// packet would have claimed the re-armed IN within the window, so a NAK with
// the IN still unclaimed after it means the status stage.
static bool ep0_host_in_status_stage(void) {
    return ep0.stage == DATA_IN && ep0.final_resent && rd(EP_STATUS(0)) & EP_NAK_SENT && TIMER_DIFF_32(timer_read32(), ep0.resent_at) >= RESEND_WINDOW_MS;
}

static void ep0_task(void) {
    uint8_t ctrl = rd(EP_CTRL(0));
    if (ctrl & EP_STALL) {
        if (rd(EP_STATUS(0)) & EP_STALL_SENT) ep0_idle();
        return;
    }
    if (ctrl & EP_READY) {
        if (ep0_host_in_status_stage()) ep0_receive(STATUS_OUT);
        return;
    }

    uint8_t type = rd(EP_TRANSTYPE(0)) & 3;
    if (type == TT_SETUP && rx_count(0)) {
        // Stock 0xf1a4 drops a SETUP whose status has an error bit set.
        if (rx_count(0) != 8 || rd(EP_STATUS(0)) & EP_STATUS_ERROR) {
            wr(RX_CTRL(0), FIFO_FLUSH);
            ep0_idle();
            return;
        }
        for (uint8_t i = 0; i < 8; i++) ep0.setup[i] = rd(RX_DATA(0));
        ep0.address      = 0;
        ep0.final_resent = false;
        ep0_setup();
        return;
    }

    // READY also clears on an IN the host never acknowledged (see ep1_task).
    // The device cannot tell a lost packet from a lost ACK, so EP0 sends the
    // same packet at the same toggle until an ACK, a SETUP or a bus reset.
    bool acked = rd(EP_STATUS(0)) & EP_ACK_RXED;
    if (ep0.stage == DATA_IN && type == TT_IN && !acked) {
        ep0.final_resent = ep0.left == ep0.sent && !(ep0.sent == 64 && ep0.zlp);
        ep0.resent_at    = timer_read32();
        ep0_send();
    } else if (ep0.stage == STATUS_IN && type == TT_IN && !acked) {
        ep0_status_in();
    } else if (ep0.stage == DATA_IN && type == TT_IN) {
        ep0.final_resent = false;
        ep0.data += ep0.sent;
        ep0.left -= ep0.sent;
        ep0.data1 = !ep0.data1;
        bool more = ep0.left || (ep0.sent == 64 && ep0.zlp);
        if (!ep0.left) ep0.zlp = false;
        if (more) {
            ep0_send();
        } else {
            ep0_receive(STATUS_OUT);
        }
    } else if (ep0.stage == DATA_OUT && type == TT_OUT) {
        uint16_t n = rx_count(0);
        for (uint8_t i = 0; i < n && i < sizeof(ep0.buf); i++) ep0.buf[i] = rd(RX_DATA(0));
        wr(RX_CTRL(0), FIFO_FLUSH);
        // Like QMK's ChibiOS driver: two bytes are a report ID and the LEDs.
        if (n == 1 || (n == 2 && ep0.buf[0] == REPORT_ID_KEYBOARD)) usb_device_state_set_leds(ep0.buf[n - 1]);
        ep0_status_in();
    } else if (ep0.stage == STATUS_IN && type == TT_IN) {
        // Stock 0xfa16: the new address takes effect after the status stage.
        if (ep0.address & ADDRESS_PENDING) wr(DC_ADDRESS, ep0.address & 0x7F);
        ep0.address = 0;
        ep0_idle();
    } else if (ep0.stage == STATUS_OUT && type == TT_OUT) {
        wr(RX_CTRL(0), FIFO_FLUSH);
        ep0_idle();
    }
}

// Stock 0xef94 on a bus reset: flush EP0 and EP1 FIFOs, address 0, EP0 enabled.
static void bus_reset(void) {
    wr(DC_INT_STATUS, DC_RESET_EVENT);
    for (uint8_t ep = 0; ep < 2; ep++) {
        wr(RX_CTRL(ep), FIFO_FLUSH);
        wr(TX_CTRL(ep), FIFO_FLUSH);
    }
    wr(DC_ADDRESS, 0);
    memset(&ep0, 0, sizeof(ep0));
    // Stock 0xf76e: a reset also ends a suspend and clears remote wakeup.
    memset(&bus, 0, sizeof(bus));
    bus.sof_at = timer_read32();
    ep0_idle();
    set_configuration(0);
    usb_device_state_set_reset();
    usb_device_state_set_protocol(USB_PROTOCOL_REPORT);
}

// As QMK's ChibiOS driver does at suspend: queued reports and the last
// reports GET_REPORT returns are dropped; send_keyboard and send_extra drop
// reports while suspended. A report the host already took moves the toggle on.
static void suspend(void) {
    bus.suspended = true;
    bus.woke      = false;
    // Stock 0x800e writes back every pending bit; a reset must still be seen.
    wr(DC_INT_STATUS, rd(DC_INT_STATUS) & (uint8_t)~DC_RESET_EVENT);
    ep1_task();
    if (ep1.armed) {
        ep1.armed = false;
        wr(TX_CTRL(1), FIFO_FLUSH);
        wr(EP_CTRL(1), EP_ENABLE | EP_DIR_IN);
    }
    ep1.count = 0;
    memset(&last_keyboard.mods, 0, 8);
#ifdef EXTRAKEY_ENABLE
    last_extra[0].usage = last_extra[1].usage = 0;
#endif
    usb_device_state_set_suspend(configuration != 0, configuration);
}

// Stock 0x7f92 counts ticks since the last SOF, which clears the SOF and resume
// bits (0x0A). Suspend also needs GCR16 bit 5 set and bit 4 clear; stock's
// wakeup wait (0x80a2) reads bit 4 set as the host's resume K, so they look
// like D+ and D-. Stock's USB interrupt (0xf974) ends a suspend on a SOF, a
// reset or a transfer; the resume bit alone does not.
static void bus_task(uint8_t status) {
    uint32_t now = timer_read32();
    if (status & DC_SOF) {
        wr(DC_INT_STATUS, DC_SOF | DC_RESUME_EVENT);
        bus.sof_at   = now;
        bus.sof_seen = true;
        if (bus.suspended) {
            bus.suspended = false;
            usb_device_state_set_resume(configuration != 0, configuration);
        }
        return;
    }
    if (bus.suspended || TIMER_DIFF_32(now, bus.sof_at) < (bus.sof_seen ? SUSPEND_IDLE_MS : SUSPEND_NO_SOF_MS)) return;
    if ((it8252_usb_gcr16() & LINE_MASK) == LINE_IDLE) suspend();
}

void it8252_usb_task(void) {
    uint8_t status = rd(DC_INT_STATUS);
    if (status & DC_RESET_EVENT) bus_reset();
    if (status & DC_TRANS_DONE) wr(DC_INT_STATUS, DC_TRANS_DONE);
    bus_task(status);
    ep0_task();
    ep1_task();
}

bool it8252_usb_suspended(void) {
    return bus.suspended;
}

// Stock 0x8022: only if the host enabled remote wakeup and 0x52 shows no bus
// activity. Until the host answers, stock sends no second K.
void it8252_usb_wakeup_host(void) {
    if (!bus.suspended || !bus.remote_wakeup || rd(DC_INT_STATUS) & DC_BUS_EVENTS) return;
    if (bus.woke && TIMER_DIFF_32(timer_read32(), bus.woke_at) < WAKEUP_ANSWER_MS) return;
    wr(DC_CONTROL, DC_DRIVE_K);
    wait_ms(RESUME_K_MS);
    wr(DC_CONTROL, DC_CONNECT);
    bus.woke    = true;
    bus.woke_at = timer_read32();
}

// Stock 0xf796, with the D+ pull-up connected last instead of first.
void it8252_usb_init(void) {
    wr(HOST_DEVICE_CONTROL, RESET_CORE);
    wait_ms(1);
    wr(PORT0_MISC, rd(PORT0_MISC) & ~PULL_DOWN_EN);
    wr(PORT1_MISC, rd(PORT1_MISC) & ~PULL_DOWN_EN);
    wr(HOST_DEVICE_CONTROL, 0);
    // Stock 0xf7ca-0xf7da writes these right after the core reset. Zephyr's
    // map lists them as reserved; their meaning is unknown.
    wr(0x58, 0x01);
    wr(0x76, 0x04);
    wr(0x67, 0xF0);
    wr(0x77, 0xF8);
    wr(DC_INT_STATUS, DC_TRANS_DONE | DC_RESET_EVENT | DC_SOF);
    // Stock 0xf7f0. SOF is in the mask, in case the status bit depends on it.
    wr(DC_INT_MASK, DC_TRANS_DONE | DC_RESET_EVENT | DC_SOF);
    usb_device_state_init();
    bus_reset();
    wr(DC_CONTROL, DC_CONNECT);
}

// A full queue drops the newest waiting report that a later report of its
// kind, queued or this one, supersedes, so each kind's latest state still gets
// through. With three kinds and at least three waiting reports there always is
// one; the armed report is never dropped.
static void ep1_queue(uint8_t kind, const void *report, uint8_t len) {
    if (!configuration) return;
    if (ep1.count == QUEUE) {
        uint8_t drop = QUEUE - 1;
        for (uint8_t i = ep1.armed; i < QUEUE; i++) {
            for (uint8_t j = i + 1; j <= QUEUE; j++) {
                if ((j < QUEUE ? ep1.kind[j] : kind) == ep1.kind[i]) {
                    drop = i;
                    break;
                }
            }
        }
        ep1_remove(drop);
    }
    memcpy(ep1.report[ep1.count], report, len);
    ep1.len[ep1.count]  = len;
    ep1.kind[ep1.count] = kind;
    ep1.count++;
    ep1_task();
}

// As QMK's ChibiOS and LUFA drivers: boot protocol sends the 8 bytes from
// mods onwards, report protocol the whole report, with its ID when shared.
static void send_keyboard(report_keyboard_t *report) {
    if (bus.suspended) return;
    last_keyboard = *report;
    if (usb_device_state_get_protocol() == USB_PROTOCOL_BOOT) {
        ep1_queue(REPORT_ID_KEYBOARD, &report->mods, 8);
    } else {
        ep1_queue(REPORT_ID_KEYBOARD, report, KEYBOARD_REPORT_SIZE);
    }
}

static uint8_t keyboard_leds(void) {
    return usb_device_state_get_leds();
}

static void send_nkro(report_nkro_t *report) {
    (void)report;
}

static void send_mouse(report_mouse_t *report) {
    (void)report;
}

// System and consumer reports keep their ID in both protocols, as in QMK's
// ChibiOS and LUFA drivers.
static void send_extra(report_extra_t *report) {
#ifdef EXTRAKEY_ENABLE
    if (bus.suspended || (report->report_id != REPORT_ID_SYSTEM && report->report_id != REPORT_ID_CONSUMER)) return;
    last_extra[report->report_id - REPORT_ID_SYSTEM] = *report;
    ep1_queue(report->report_id, report, sizeof(*report));
#else
    (void)report;
#endif
}

host_driver_t it8252_usb_driver = {keyboard_leds, send_keyboard, send_nkro, send_mouse, send_extra};
