# Freestanding IT8252 build with the Andes nds32le-elf toolchain (GCC 4.9.4):
# this platform's reset, vectors, slot-B linker script and string routines,
# and no newlib, libgloss or libgcc.
TOOLCHAIN_PREFIX ?= nds32le-elf-
CC      = $(CC_PREFIX) $(TOOLCHAIN_PREFIX)gcc
OBJCOPY = $(TOOLCHAIN_PREFIX)objcopy
OBJDUMP = $(TOOLCHAIN_PREFIX)objdump
SIZE    = $(TOOLCHAIN_PREFIX)size
AR      = $(TOOLCHAIN_PREFIX)ar
NM      = $(TOOLCHAIN_PREFIX)nm
HEX     =
BIN     =
EEP     =

# Stock code reached from its entry points uses neither r11-r14/r16-r27 nor
# the V3-only ALU-with-shift instructions, so build for V3m with 16 registers
# and none of the string, performance, EX9 or IFC extensions. The HW1 entry
# saves only what this ABI clobbers.
MCUFLAGS += -mlittle-endian -march=v3m -mreduced-regs -mno-ext-string -mno-ext-perf -mno-ext-perf2 -mno-ifc -mno-ex9

COMPILEFLAGS += -ffreestanding
COMPILEFLAGS += -fno-common
COMPILEFLAGS += -funsigned-char
COMPILEFLAGS += -funsigned-bitfields
COMPILEFLAGS += -ffunction-sections
COMPILEFLAGS += -fdata-sections
COMPILEFLAGS += -fshort-enums
COMPILEFLAGS += -fstack-usage
# Debug information for the simulator tests, which read driver state by name. GCC
# generates the same code with or without -g.
COMPILEFLAGS += -g
CFLAGS += $(COMPILEFLAGS)
CFLAGS += -fno-strict-aliasing
# GCC 4.9 flags the universal zero initializer {0} (GCC bug 53119, fixed in
# GCC 5), and QMK builds with -Werror.
CFLAGS += -Wno-missing-braces
# mculib's ctype macros index a table with a char; -funsigned-char keeps it positive.
CFLAGS += -Wno-char-subscripts

# string.c supplies memcpy, memset and memcmp. Its loops must stay loops, or
# GCC turns them into calls to themselves.
CFLAGS += -fno-tree-loop-distribute-patterns
# gate.c runs before QMK after every reset: QMK unless Delete + Right are
# pressed in the first second, then a watchdog on ET1 that QMK feeds.
SRC += crt0.S string.c gate.c handoff.c
LDFLAGS += -Wl,--defsym=it8252_factory_recovery=0x1e000
LDFLAGS += -nostdlib -nostartfiles -T $(PLATFORM_PATH)/$(PLATFORM_KEY)/it8252.ld
LDFLAGS += -Wl,--gc-sections,--mno-ex9,--mno-ifc

BOOTLOADER_TYPE = none
DEBOUNCE_TYPE ?= sym_defer_g

flash:
	$(call CATASTROPHIC_ERROR,No flashing,Flash with nix run .#flash-forte-keyboard)
