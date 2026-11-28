# Bare-metal Cortex-M33 platform for the STM32U595 in the Wooting 60HE v2,
# built on the CMSIS headers ChibiOS ships instead of on ChibiOS itself.

TOOLCHAIN ?= arm-none-eabi-
CC      = $(CC_PREFIX) $(TOOLCHAIN)gcc
OBJCOPY = $(TOOLCHAIN)objcopy
OBJDUMP = $(TOOLCHAIN)objdump
SIZE    = $(TOOLCHAIN)size
AR      = $(TOOLCHAIN)ar
NM      = $(TOOLCHAIN)nm
HEX     = $(OBJCOPY) -O $(FORMAT)
EEP     =
BIN     = $(OBJCOPY) -O binary

CMSIS_DIR = $(TOP_DIR)/lib/chibios/os/common/ext
EXTRAINCDIRS += $(CMSIS_DIR)/ARM/CMSIS/Core/Include $(CMSIS_DIR)/ST/STM32U5xx

MCUFLAGS = -mcpu=cortex-m33 -mthumb -mfloat-abi=hard -mfpu=fpv5-sp-d16

OPT_DEFS += -DSTM32U595xx -DPROTOCOL_WOOTING

CFLAGS += -ffunction-sections -fdata-sections -fno-common -fomit-frame-pointer

LDSCRIPT = $(PLATFORM_COMMON_DIR)/wooting_60he_v2.ld
LDFLAGS += -T $(LDSCRIPT) -nostartfiles -Wl,--gc-sections -Wl,--no-warn-rwx-segments --specs=nano.specs $(MCUFLAGS)

PLATFORM_SRC += \
	$(PLATFORM_COMMON_DIR)/startup.c \
	$(PLATFORM_COMMON_DIR)/clock.c \
	$(PLATFORM_COMMON_DIR)/wait.c

bin: $(BUILD_DIR)/$(TARGET).bin sizeafter
	$(COPY) $(BUILD_DIR)/$(TARGET).bin $(TARGET).bin;
