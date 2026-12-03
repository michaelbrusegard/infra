// Register-level model of the IT8252 USB device controller at 0xF02F00, and
// the bus-side token primitives a host uses against it. Build the transport
// with IT8252_USB_TEST so its register access lands in it8252_usb_read/write
// here. Used by test_usb.c.
//
// Rules, from Zephyr v4.2.0 udc_it82xx2.c, the stock firmware, and the related
// IT82302 datasheet 7.21.4.24-28 (not measured on the IT8252):
// - A completed transaction clears READY, records its type and sets its status.
//   An IN the host acknowledges sets ACK_RXED (bit 6). An IN the host does not
//   acknowledge still clears READY, with RX_TIME_OUT (bit 3) instead.
// - A token to an enabled endpoint that is not ready is NAKed and sets
//   NAK_SENT (bit 4); the other status bits stay.
// - DC_INT_STATUS is write-one-to-clear.
// - A SETUP is taken whenever EP0 is enabled, except while its STALL is set.
// - FIFO force-empty discards the FIFO; the RX count drops as bytes are read.
// - The address register does not change on bus reset.
// - Each SOF sets DC_SOF (bit 3) of DC_INT_STATUS and a host resume sets
//   DC_RESUME_EVENT (bit 1), whatever DC_INT_MASK holds: Zephyr's suspend
//   handler reads the SOF bit with its interrupt masked.
// - DC_CONTROL with direct control (bit 3) and D- (bit 1) drives K, as stock
//   0x8a1c and Zephyr's it82xx2_host_wakeup do.
// - GPIO GCR16 (0xF016E0) bits 5 and 4 follow D+ and D-: 0x20 on an idle bus,
//   0x10 in K. Stock reads them so (0x7ff6, 0x80a2); nothing documents it.
#pragma once

#include <stdbool.h>
#include <stdint.h>

enum { CTRL0 = 0x40, STATUS0 = 0x41, TYPE0 = 0x42, CTRL1 = 0x44, STATUS1 = 0x45, TYPE1 = 0x46 };
enum { DC_CONTROL = 0x50, DC_INT_STATUS = 0x52, DC_ADDRESS = 0x54 };
enum { ENABLE = 0x01, READY = 0x02, DATA1 = 0x04, STALL_BIT = 0x08, DIR_IN = 0x20 };
enum { RX_TIME_OUT = 0x08, NAK_SENT = 0x10, STALL_SENT = 0x20, ACK_RXED = 0x40 };
enum { USB_ACK, USB_NAK, USB_STALL, USB_NO_RESPONSE };

extern uint8_t usb_model_reg[256];
extern uint8_t usb_model_rx_len;
extern uint8_t usb_model_tx_len[2];
// The address the host sends tokens to; the device answers only once its
// address register matches.
extern uint8_t usb_model_host_address;
// Misuse the model saw: FIFO writes while the endpoint is armed, writes to
// registers outside the transport's set, and FIFO overflows.
extern int usb_model_fifo_writes_while_armed, usb_model_unexpected_writes, usb_model_fifo_overflows;

// True once the firmware has enabled the controller and its D+ pull-up.
bool usb_model_attached(void);
// The host drives a bus reset; the firmware sees it on its next pass.
void usb_model_bus_reset(void);
int  usb_model_setup(const uint8_t setup[8]);
// An IN token. On USB_ACK the device sent data; `ack` says whether its
// controller then received the host's ACK handshake.
int usb_model_in(uint8_t ep, uint8_t *buf, uint8_t *len, bool *data1, bool ack);
int usb_model_out(const uint8_t *data, uint8_t len);
// The host starts a frame.
void usb_model_sof(void);
// The host signals resume; SOFs follow with usb_model_sof().
void usb_model_host_resume(void);
// D+ and D- as GCR16 bits 5 and 4 show them while the device does not drive K.
extern uint8_t usb_model_line;
// Times the firmware started driving K, and whether it is now.
extern int usb_model_k_signals;
bool       usb_model_driving_k(void);
