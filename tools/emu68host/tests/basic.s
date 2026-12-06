| SPDX-License-Identifier: MPL-2.0
| emu68-hosted test: plain integer code, loaded at 0x10000. Each label is a block start the test translates.
        .text
        .globl _start
_start:
        moveq   #5,%d0
        move.l  #0x12345678,%d1
        add.l   %d0,%d1
        lea     data,%a0
        move.l  (%a0)+,%d2
        move.w  (%a0),%d3
        swap    %d3
        eor.l   %d2,%d3
        lsl.l   #3,%d3
        move.l  %d3,-(%a7)
        tst.l   %d3
        beq.s   1f
        addq.l  #1,%d0
1:      rts

loop:   moveq   #9,%d1
2:      add.l   %d1,%d0
        dbf     %d1,2b
        rts

        .align  4
data:   .long   0xdeadbeef
        .word   0x1234
