# The IT8252 USB transport, it8252_usb.c, selected with PROTOCOL = it8252.
IT8252_PROTOCOL_DIR = protocol/it8252

# The transport serves one HID interface on interrupt IN endpoint 1 and sends
# keyboard reports, plus extrakey's system and consumer reports when
# KEYBOARD_SHARED_EP puts them on that interface with report IDs. Name the
# features it cannot carry here; otherwise the build stops at
# usb_descriptor.h's generic "not enough available endpoints" error, or
# builds with a sender that drops its reports.
IT8252_UNSUPPORTED_FEATURES := $(strip $(foreach f,MOUSE NKRO CONSOLE RAW MIDI VIRTSER JOYSTICK DIGITIZER PROGRAMMABLE_BUTTON XAP,$(if $(filter yes,$(strip $($(f)_ENABLE))),$(f)_ENABLE)))
ifneq ($(IT8252_UNSUPPORTED_FEATURES),)
  $(call CATASTROPHIC_ERROR,Unsupported USB features,PROTOCOL = it8252 sends only keyboard and extrakey reports on its one endpoint; set $(IT8252_UNSUPPORTED_FEATURES) to no)
endif
ifeq ($(strip $(EXTRAKEY_ENABLE)),yes)
  ifneq ($(strip $(KEYBOARD_SHARED_EP)),yes)
    $(call CATASTROPHIC_ERROR,Too many USB endpoints,PROTOCOL = it8252 has only the boot keyboard endpoint; set EXTRAKEY_ENABLE to no or KEYBOARD_SHARED_EP to yes to carry extrakey reports on it)
  endif
endif

SRC += $(IT8252_PROTOCOL_DIR)/protocol.c $(IT8252_PROTOCOL_DIR)/it8252_usb.c usb_descriptor.c

VPATH += $(TMK_PATH)/$(IT8252_PROTOCOL_DIR)
VPATH += $(TMK_PATH)/protocol/chibios/lufa_utils

OPT_DEFS += -DPROTOCOL_IT8252
OPT_DEFS += -DFIXED_CONTROL_ENDPOINT_SIZE=64 -DFIXED_NUM_CONFIGURATIONS=1 -DMAX_ENDPOINTS=1
# QMK writes string descriptors as L"" literals, which USB needs in UTF-16.
CFLAGS += -fshort-wchar
