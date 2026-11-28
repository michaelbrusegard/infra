ifeq ($(strip $(MCU)),cortex-m33)
  PLATFORM_KEY := wooting
  FIRMWARE_FORMAT ?= bin
endif
