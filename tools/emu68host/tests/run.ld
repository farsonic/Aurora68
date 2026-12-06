/* SPDX-License-Identifier: MPL-2.0 */
/* The run tests (run.sh): the body and its data at 0x10000 in one writable segment, the reference's stack at
   0x70000-0x80000. The flat binary for the hosted build is the first segment alone. */
PHDRS
{
    text PT_LOAD FLAGS(7);
    bss PT_LOAD FLAGS(6);
}
SECTIONS
{
    . = 0x10000;
    .text : { *(.text) *(.data) *(.rodata*) } :text
    .bss 0x70000 (NOLOAD) : { *(.bss) *(COMMON) } :bss
    /DISCARD/ : { *(.note*) *(.comment) }
}
