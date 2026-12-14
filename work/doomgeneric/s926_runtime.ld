/* An offline load address for the runtime test. The eventual firmware loader
 * must reserve its own address and link the image for that address.
 */
ENTRY(s926_doom_entry)
PHDRS {
    text PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    . = DEFINED(s926_load_base) ? s926_load_base : 0x01000000;
    .text : { *(.text .text.*) } :text
    .rodata : { *(.rodata .rodata.*) } :text
    . = ALIGN(4096);
    _gp = . + 0x7ff0;
    .sdata : { *(.got .got.plt .sdata .sdata.*) } :data
    .sbss (NOLOAD) : { *(.sbss .sbss.*) } :data
    .data : { *(.data .data.*) } :data
    .bss (NOLOAD) : { *(.bss .bss.* COMMON) } :data
    /DISCARD/ : { *(.comment .note.GNU-stack .reginfo .MIPS.abiflags .pdr) }
}
