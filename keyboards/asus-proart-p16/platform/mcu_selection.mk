# ITE IT8252, little-endian Andes NDS32: the keyboard selects it with MCU = it8252.
ifneq ($(findstring it8252, $(MCU)),)
  PLATFORM_KEY := nds32
  FIRMWARE_FORMAT := elf
endif
