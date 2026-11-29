MCU = cortex-m33
CUSTOM_MATRIX = lite
EEPROM_DRIVER = transient

SRC += \
	hall.c \
	matrix.c \
	rgb.c \
	scan_map.c \
	scan_select.c \
	usb.c
