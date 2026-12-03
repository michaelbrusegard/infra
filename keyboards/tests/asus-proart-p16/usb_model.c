// See usb_model.h.
#include "usb_model.h"

#include <stdio.h>
#include <string.h>

uint8_t usb_model_reg[256];
uint8_t usb_model_rx_len;
uint8_t usb_model_tx_len[2];
uint8_t usb_model_host_address;
int     usb_model_fifo_writes_while_armed, usb_model_unexpected_writes, usb_model_fifo_overflows;
uint8_t usb_model_line = 0x20;
int     usb_model_k_signals;

#define reg usb_model_reg
static uint8_t rx[64], rx_pos;
static uint8_t tx[2][64];

static const uint8_t writable[] = {0xE0, 0xE4, 0xE8, 0x58, 0x76, 0x67, 0x77, 0x50, 0x52, 0x53, 0x54, 0x40, 0x44, 0x64, 0x84, 0x74, 0x94, 0x70, 0x90};

uint8_t it8252_usb_read(uint8_t r) {
    if (r == 0x60) return rx_pos < usb_model_rx_len ? rx[rx_pos++] : 0xEE;
    if (r == 0x63) return (uint8_t)(usb_model_rx_len - rx_pos);
    if (r == 0x62) return 0;
    return reg[r];
}

void it8252_usb_write(uint8_t r, uint8_t v) {
    if (!memchr(writable, r, sizeof(writable))) {
        usb_model_unexpected_writes++;
        fprintf(stderr, "usb model: write to unexpected register 0x%02x\n", r);
    }
    int ep = r >= 0x80 ? 1 : 0;
    switch (r) {
        case DC_CONTROL:
            if ((v & 0x0A) == 0x0A && !usb_model_driving_k()) usb_model_k_signals++;
            break;
        case DC_INT_STATUS:
            reg[r] &= (uint8_t)~v;
            return;
        case 0x64:
        case 0x84:
            if (v & 1 && ep == 0) usb_model_rx_len = rx_pos = 0;
            return;
        case 0x74:
        case 0x94:
            if (v & 1) usb_model_tx_len[ep] = 0;
            return;
        case 0x70:
        case 0x90:
            if (reg[CTRL0 + 4 * ep] & READY) usb_model_fifo_writes_while_armed++;
            if (usb_model_tx_len[ep] < 64) {
                tx[ep][usb_model_tx_len[ep]++] = v;
            } else {
                usb_model_fifo_overflows++;
                fprintf(stderr, "usb model: EP%d FIFO overflow\n", ep);
            }
            return;
    }
    reg[r] = v;
}

bool usb_model_driving_k(void) {
    return (reg[DC_CONTROL] & 0x0A) == 0x0A;
}

uint8_t it8252_usb_gcr16(void) {
    return usb_model_driving_k() ? 0x10 : usb_model_line;
}

void usb_model_sof(void) {
    if (usb_model_attached()) reg[DC_INT_STATUS] |= 0x08;
}

void usb_model_host_resume(void) {
    if (usb_model_attached()) reg[DC_INT_STATUS] |= 0x02;
}

bool usb_model_attached(void) {
    return (reg[DC_CONTROL] & 0x41) == 0x41;
}

static bool addressed(void) {
    return usb_model_attached() && reg[DC_ADDRESS] == usb_model_host_address;
}

static void done(uint8_t ep, uint8_t type, uint8_t status) {
    reg[CTRL0 + 4 * ep] &= (uint8_t)~READY;
    reg[TYPE0 + 4 * ep]   = type;
    reg[STATUS0 + 4 * ep] = status;
    reg[DC_INT_STATUS] |= 0x01;
}

static int nak(uint8_t ep) {
    reg[STATUS0 + 4 * ep] |= NAK_SENT;
    return USB_NAK;
}

void usb_model_bus_reset(void) {
    reg[DC_INT_STATUS] |= 0x04;
    usb_model_host_address = 0;
}

int usb_model_setup(const uint8_t setup[8]) {
    if (!addressed() || !(reg[CTRL0] & ENABLE)) return USB_NO_RESPONSE;
    if (reg[CTRL0] & STALL_BIT) return USB_STALL;
    memcpy(rx, setup, 8);
    usb_model_rx_len = 8;
    rx_pos           = 0;
    done(0, 0, 0);
    return USB_ACK;
}

int usb_model_in(uint8_t ep, uint8_t *buf, uint8_t *len, bool *data1, bool ack) {
    uint8_t *ctrl = &reg[CTRL0 + 4 * ep];
    if (!addressed() || !(*ctrl & ENABLE) || (ep && !(*ctrl & DIR_IN))) return USB_NO_RESPONSE;
    if (*ctrl & STALL_BIT) {
        reg[STATUS0 + 4 * ep] = STALL_SENT;
        return USB_STALL;
    }
    if (!(*ctrl & READY) || !(*ctrl & DIR_IN)) return nak(ep);
    memcpy(buf, tx[ep], usb_model_tx_len[ep]);
    *len                    = usb_model_tx_len[ep];
    *data1                  = *ctrl & DATA1;
    usb_model_tx_len[ep]    = 0;
    done(ep, 1, ack ? ACK_RXED : RX_TIME_OUT);
    return USB_ACK;
}

int usb_model_out(const uint8_t *data, uint8_t len) {
    if (!addressed() || !(reg[CTRL0] & ENABLE)) return USB_NO_RESPONSE;
    if (reg[CTRL0] & STALL_BIT) {
        reg[STATUS0] = STALL_SENT;
        return USB_STALL;
    }
    if (!(reg[CTRL0] & READY) || reg[CTRL0] & DIR_IN) return nak(0);
    memcpy(rx, data, len);
    usb_model_rx_len = len;
    rx_pos           = 0;
    done(0, 2, 0);
    return USB_ACK;
}
