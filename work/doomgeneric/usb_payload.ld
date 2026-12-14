ENTRY(_start)
PHDRS { image PT_LOAD FLAGS(7); }
SECTIONS {
    PROVIDE(doom_load_address = 0x80A85E60);
    . = doom_load_address;
    .text : {
        KEEP(*(.text._start))
        *(.text .text.*)
        *(.rodata .rodata.*)
        *(.data .data.* .sdata .sdata.*)
    } :image
    .bss (NOLOAD) : { *(.bss .bss.* .sbss .sbss.* COMMON) } :image
    /DISCARD/ : { *(.comment .note.GNU-stack .reginfo .MIPS.abiflags .pdr) }
}
