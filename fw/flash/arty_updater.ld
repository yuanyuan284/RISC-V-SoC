ENTRY(_start)
MEMORY {
    RAM (rwx) : ORIGIN = 0x8000B000, LENGTH = 8K
}
SECTIONS {
    .text : {
        *(.text.start)
        *(.text*)
        *(.rodata*)
    } > RAM
    .data : {
        *(.data*)
        *(.sdata*)
    } > RAM
    .bss (NOLOAD) : {
        *(.bss*)
        *(.sbss*)
        *(COMMON)
    } > RAM
    PROVIDE(_stack_top = 0x80010000);
}
