/* The program lives in the data memory, the one the debugger can write. */
ENTRY(_start)
MEMORY { ram (rwx) : ORIGIN = 0x00100000, LENGTH = 0x40000 }
SECTIONS {
  .text : { *(.text.start) *(.text*) } > ram
  .rodata : { *(.rodata*) *(.srodata*) } > ram
  .data : { *(.data*) __global_pointer$ = . + 0x800; *(.sdata*) } > ram
  .bss : { *(.sbss*) *(.bss*) } > ram
  __stack_top = ORIGIN(ram) + LENGTH(ram) - 16;
}
