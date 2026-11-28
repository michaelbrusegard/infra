# QMK's host driver on the TinyUSB device stack in usb.c. TINYUSB is the
# TinyUSB source tree, passed in by the Nix build.

ifeq ($(strip $(TINYUSB)),)
    $(call CATASTROPHIC_ERROR,Missing TinyUSB,Set TINYUSB to a TinyUSB 0.21.0 source tree.)
endif

SRC += $(TMK_PATH)/protocol/wooting/wooting.c

LIB_SRC += \
	$(TINYUSB)/src/tusb.c \
	$(TINYUSB)/src/common/tusb_fifo.c \
	$(TINYUSB)/src/device/usbd.c \
	$(TINYUSB)/src/class/hid/hid_device.c \
	$(TINYUSB)/src/portable/synopsys/dwc2/dcd_dwc2.c \
	$(TINYUSB)/src/portable/synopsys/dwc2/dwc2_common.c

EXTRAINCDIRS += $(TINYUSB)/src
