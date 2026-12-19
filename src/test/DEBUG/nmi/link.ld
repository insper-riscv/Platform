/* O programa do teste da NMI fica na BOOT_MEMORY, onde estão os vetores. */
ENTRY(_start)
SECTIONS {
  .text 0x00000000 : { *(.text*) }
}
