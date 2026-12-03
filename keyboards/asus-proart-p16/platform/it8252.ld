/*
 * Forte IT8252, application slot B: slot A moved up by 0x1e000. The flash
 * tool keeps ASUS's slot header and page signature as the chip has them.
 *
 *   0x00000-0x1ffff  not ours (boot code, slot A, factory recovery)
 *   0x20000-0x203ff  slot header: left unwritten
 *   0x20400-0x313ff  code, read-only data, .data image; _reset first
 *   0x31400-0x317ff  vector page, executed at address 0; its first word
 *                    48 01 02 00 is stock B's own
 *   0x80000-0x82fff  DLM, 12 KiB, cleared at reset
 *   0x82bf0-0x82fff  above the stock stack top: left unused
 */
OUTPUT_ARCH(nds32)
ENTRY(_reset)

MEMORY
{
  FLASH   (rx)  : ORIGIN = 0x00020400, LENGTH = 0x00011000
  VECPAGE (rx)  : ORIGIN = 0x00031400, LENGTH = 0x00000400
  VECEXEC (rx)  : ORIGIN = 0x00000000, LENGTH = 0x00000400
  DLM     (rw)  : ORIGIN = 0x00080000, LENGTH = 0x00002bf0
}

/* No FILEHDR or PHDRS: the ELF headers must not land in the slot header. */
PHDRS
{
  text PT_LOAD;
  vectors PT_LOAD;
  data PT_LOAD;
  bss PT_LOAD;
}

__dlm_start = 0x00080000;
__dlm_end = 0x00083000;
__stack_top = 0x00082bf0;
/* Smallest gap left between .bss and the stack; the tests check the real need. */
__stack_reserve = 0x800;

SECTIONS
{
  .text :
  {
    KEEP(*(.text.reset))
    *(.text .text.*)
  } > FLASH :text

  .rodata :
  {
    *(.rodata .rodata.* .srodata .srodata.*)
  } > FLASH :text

  /*
   * The stock page keeps a 16-byte signature at +0x80 in the related update
   * images; its value for this board was not read, so nothing may sit there.
   */
  .vectors :
  {
    KEEP(*(.vectors))
  } > VECEXEC AT> VECPAGE :vectors

  /* Word-aligned in flash too: reset copies it a word at a time. */
  .data : AT(ALIGN(LOADADDR(.rodata) + SIZEOF(.rodata), 4))
  {
    . = ALIGN(4);
    __data_start = .;
    _SDA_BASE_ = .;
    *(.data .data.* .sdata .sdata.* .sdata_*)
    . = ALIGN(4);
    __data_end = .;
  } > DLM :data
  __data_load = LOADADDR(.data);

  .bss (NOLOAD) :
  {
    . = ALIGN(4);
    __bss_start = .;
    *(.sbss .sbss.* .sbss_* .scommon .scommon.* .scommon_* .bss .bss.* COMMON)
    . = ALIGN(8);
    __bss_end = .;
  } > DLM :bss

  /DISCARD/ : { *(.comment) *(.note.GNU-stack) }
}

ASSERT(_reset == 0x20400, "_reset must be the stock slot-B entry, 0x20400")
ASSERT(__vectors == 0, "vectors execute at address 0")
ASSERT(LOADADDR(.vectors) == 0x31400, "vector page is the last 1 KiB of slot B")
ASSERT(SIZEOF(.vectors) <= 0x80, "vectors would overlap the signature area")
ASSERT(__stack_top - __bss_end >= __stack_reserve, "less than __stack_reserve left for the stack")
ASSERT(__data_load + SIZEOF(.data) <= 0x31400, "image runs into the vector page")
