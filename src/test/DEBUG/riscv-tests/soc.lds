/* riscv-tests/debug programs run from the data memory of the DEBUG platform. */
OUTPUT_ARCH( "riscv" )

SECTIONS
{
  . = 0x00100000;
  .text :
  {
    *(.text.entry)
    *(.text)
    *(.text.*)
  }
  .rodata : { *(.rodata .rodata.*) }
  .data : { *(.data .data.*) }
  .sdata : {
    __global_pointer$ = . + 0x800;
    *(.srodata.cst16) *(.srodata.cst8) *(.srodata.cst4) *(.srodata.cst2)
    *(.srodata*)
    *(.sdata .sdata.* .gnu.linkonce.s.*)
  }
  __bss_start = .;
  .sbss : {
    *(.sbss .sbss.* .gnu.linkonce.sb.*)
    *(.scommon)
  }
  .bss : { *(.bss .bss.*) }
  __bss_end = .;
  __malloc_start = .;
  . = . + 512;
  _end = .;
}
