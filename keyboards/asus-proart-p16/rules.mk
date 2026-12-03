MCU = it8252
# protocol/it8252_usb.c, QMK's host driver on the IT8252's USB device controller.
PROTOCOL = it8252
EEPROM_DRIVER = transient
SRC += matrix.c scan.c
OPT_DEFS += -DNO_PRINT -DNO_DEBUG
