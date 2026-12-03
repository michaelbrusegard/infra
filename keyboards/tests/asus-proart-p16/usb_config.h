// QMK configuration for the host test. The manufacturer string is 31
// characters, so its descriptor is exactly one 64-byte packet; the product
// string needs two packets. KEYBOARD_SHARED_EP and EXTRAKEY_ENABLE set what
// QMK's protocol.mk defines for KEYBOARD_SHARED_EP = yes and
// EXTRAKEY_ENABLE = yes, as the board build uses them.
#pragma once
#define VENDOR_ID 0xFEED
#define PRODUCT_ID 0x0001
#define DEVICE_VER 0x0001
#define MANUFACTURER "ASUS ProArt P16 USB test string"
#define PRODUCT "IT8252 boot keyboard over EP0 control and EP1 interrupt IN"
#define FIXED_CONTROL_ENDPOINT_SIZE 64
#define FIXED_NUM_CONFIGURATIONS 1
#define MAX_ENDPOINTS 1
#define KEYBOARD_SHARED_EP
#define SHARED_EP_ENABLE
#define EXTRAKEY_ENABLE
