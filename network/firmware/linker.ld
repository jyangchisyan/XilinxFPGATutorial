ENTRY(_start)
MEMORY { bram (rwx) : ORIGIN = 0, LENGTH = 256K }
SECTIONS
{
    .vectors 0 : { KEEP(*(.vectors)) } > bram
    .text 0x50 : { *(.text.boot) *(.text*) *(.init*) *(.fini*) } > bram
    .rodata : { *(.rodata*) } > bram
    .sdata2 : { _SDA2_BASE_ = . + 0x8000; *(.sdata2*) } > bram
    .data : { *(.data*) } > bram
    .sdata : { _SDA_BASE_ = . + 0x8000; *(.sdata*) } > bram
    .bss (NOLOAD) : {
        . = ALIGN(8); __bss_start = .;
        *(.sbss*) *(.bss*) *(COMMON)
        . = ALIGN(8); __bss_end = .;
    } > bram
    .heap (NOLOAD) : {
        . = ALIGN(8); _heap_start = .; _heap = .; HeapBase = .;
        . += 32768; _heap_end = .; HeapLimit = .;
    } > bram
    _stack_top = ORIGIN(bram) + LENGTH(bram) - 16;
    _stack = _stack_top;
    _end = __bss_end; end = __bss_end;
    ASSERT(_heap_end <= _stack_top - 16384, "Network firmware exceeds BRAM or leaves less than 16 KiB stack")
}
