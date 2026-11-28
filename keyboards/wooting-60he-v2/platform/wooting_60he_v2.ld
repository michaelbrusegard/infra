/*
 * Wooting's bootloader occupies the first 96 KiB of flash and starts the
 * application at 0x08018000, the base of the stock 2.13.1 and 2.14.2 images,
 * whose initial SP is 0x200C0000, the top of SRAM1. The stock application
 * keeps its settings in the last 24 KiB of flash; the slot stops at 1 MiB so
 * it fits the 2 MiB part as well and stays clear of them.
 */
MEMORY
{
    FLASH (rx) : ORIGIN = 0x08018000, LENGTH = 0x08100000 - 0x08018000
    RAM (rwx)  : ORIGIN = 0x20000000, LENGTH = 768K
}

__stack_top__ = ORIGIN(RAM) + LENGTH(RAM);
__stack_size__ = 0x2000;

ENTRY(Reset_Handler)

SECTIONS
{
    .vectors : ALIGN(4)
    {
        KEEP(*(.vectors))
    } > FLASH

    .text : ALIGN(4)
    {
        *(.text .text.*)
        *(.rodata .rodata.*)
        KEEP(*(.init))
        KEEP(*(.fini))
        . = ALIGN(4);
    } > FLASH

    .ARM.exidx : ALIGN(4)
    {
        *(.ARM.exidx* .gnu.linkonce.armexidx.*)
    } > FLASH

    .preinit_array : ALIGN(4)
    {
        KEEP(*(.preinit_array))
    } > FLASH

    .init_array : ALIGN(4)
    {
        KEEP(*(SORT(.init_array.*)))
        KEEP(*(.init_array))
    } > FLASH

    .data : ALIGN(4)
    {
        __data_start__ = .;
        *(.data .data.*)
        . = ALIGN(4);
        __data_end__ = .;
    } > RAM AT > FLASH
    __data_load__ = LOADADDR(.data);

    .bss (NOLOAD) : ALIGN(4)
    {
        __bss_start__ = .;
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end__ = .;
    } > RAM

    /* Reserves the stack below __stack_top__ so RAM overflow fails the link. */
    .stack ORIGIN(RAM) + LENGTH(RAM) - __stack_size__ (NOLOAD) :
    {
        . = . + __stack_size__;
    } > RAM

    ASSERT(__bss_end__ <= ADDR(.stack), "RAM overflows into the stack")
    ASSERT(SIZEOF(.preinit_array) + SIZEOF(.init_array) == 0, "startup.c runs no constructors")
}
