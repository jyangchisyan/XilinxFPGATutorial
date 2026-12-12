/* 256 KiB LMB BRAM, initialised from the bitstream. Vectors come from crt0.
 * Code, the FreeRTOS heap (task stacks, queues) and lwIP's small variables stay
 * in BRAM. lwIP's large zero-initialised arrays -- its 64 KiB heap, the pbuf
 * pool and the other memp pools -- go to DDR2 after the ddr task's 1 MiB test
 * window; main() clears them before the scheduler starts. */
_STACK_SIZE = 0x1000;   /* startup and main() stack; tasks get stacks from the FreeRTOS heap */
_HEAP_SIZE  = 0x800;    /* newlib heap; FreeRTOS uses its own ucHeap in .bss */

MEMORY {
    bram    (rwx) : ORIGIN = 0x50,       LENGTH = 256K - 0x50
    ddr_net (rw)  : ORIGIN = 0x80100000, LENGTH = 15M   /* ends where net.h's UDP ring starts */
}
ENTRY(_start)

SECTIONS
{
    .vectors.reset 0x0         : { KEEP(*(.vectors.reset)) }
    .vectors.sw_exception 0x8  : { KEEP(*(.vectors.sw_exception)) }
    .vectors.interrupt 0x10    : { KEEP(*(.vectors.interrupt)) }
    .vectors.hw_exception 0x20 : { KEEP(*(.vectors.hw_exception)) }

    .text : { *(.text) *(.text.*) *(.gnu.linkonce.t.*) } > bram
    .init : { KEEP(*(.init)) } > bram
    .fini : { KEEP(*(.fini)) } > bram
    .ctors : {
        __CTOR_LIST__ = .; ___CTORS_LIST___ = .;
        KEEP(*crtbegin.o(.ctors)) KEEP(*(EXCLUDE_FILE(*crtend.o) .ctors)) KEEP(*(SORT(.ctors.*))) KEEP(*(.ctors))
        __CTOR_END__ = .; ___CTORS_END___ = .;
    } > bram
    .dtors : {
        __DTOR_LIST__ = .; ___DTORS_LIST___ = .;
        KEEP(*crtbegin.o(.dtors)) KEEP(*(EXCLUDE_FILE(*crtend.o) .dtors)) KEEP(*(SORT(.dtors.*))) KEEP(*(.dtors))
        PROVIDE(__DTOR_END__ = .); PROVIDE(___DTORS_END___ = .);
    } > bram
    .rodata : { __rodata_start = .; *(.rodata) *(.rodata.*) *(.gnu.linkonce.r.*) __rodata_end = .; } > bram
    .sdata2 : { . = ALIGN(8); __sdata2_start = .; *(.sdata2) *(.sdata2.*) *(.gnu.linkonce.s2.*) . = ALIGN(8); __sdata2_end = .; } > bram
    .sbss2  : { __sbss2_start = .; *(.sbss2) *(.sbss2.*) *(.gnu.linkonce.sb2.*) __sbss2_end = .; } > bram
    .data   : { . = ALIGN(4); __data_start = .; *(.data) *(.data.*) *(.gnu.linkonce.d.*) __data_end = .; } > bram
    .got    : { *(.got) } > bram
    .got1   : { *(.got1) } > bram
    .got2   : { *(.got2) } > bram
    .eh_frame : { *(.eh_frame) } > bram
    .jcr    : { *(.jcr) } > bram
    .gcc_except_table : { *(.gcc_except_table) } > bram
    .sdata  : { . = ALIGN(8); __sdata_start = .; *(.sdata) *(.sdata.*) *(.gnu.linkonce.s.*) __sdata_end = .; } > bram
    .sbss (NOLOAD) : { . = ALIGN(4); __sbss_start = .; *(.sbss) *(.sbss.*) *(.gnu.linkonce.sb.*) . = ALIGN(8); __sbss_end = .; } > bram
    .tdata  : { __tdata_start = .; *(.tdata) *(.tdata.*) *(.gnu.linkonce.td.*) __tdata_end = .; } > bram
    .tbss   : { __tbss_start = .; *(.tbss) *(.tbss.*) *(.gnu.linkonce.tb.*) __tbss_end = .; } > bram
    /* Must precede .bss: the first matching rule claims an input section. */
    .ddr_bss (NOLOAD) : {
        . = ALIGN(64); __ddr_bss_start = .;
        *liblwip4.a:*(.bss .bss.* COMMON)
        . = ALIGN(4); __ddr_bss_end = .;
    } > ddr_net
    .bss (NOLOAD) : { . = ALIGN(4); __bss_start = .; *(.bss) *(.bss.*) *(.gnu.linkonce.b.*) *(COMMON) . = ALIGN(4); __bss_end = .; } > bram

    _SDA_BASE_  = __sdata_start  + ((__sbss_end  - __sdata_start)  / 2);
    _SDA2_BASE_ = __sdata2_start + ((__sbss2_end - __sdata2_start) / 2);

    .heap (NOLOAD)  : { . = ALIGN(8); _heap = .; _heap_start = .; . += _HEAP_SIZE; _heap_end = .; } > bram
    .stack (NOLOAD) : { _stack_end = .; . += _STACK_SIZE; . = ALIGN(8); _stack = .; __stack = _stack; } > bram
    _end = .;
}
