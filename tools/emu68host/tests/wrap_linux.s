| SPDX-License-Identifier: MPL-2.0
| The reference for the run tests (run.sh): a test body (run_*.s, linked first, at 0x10000) called the way the
| hosted build calls it (stack at 0x80000, the return address at 0x7fffc), on qemu-m68k's 68040 under Linux.
| Afterwards the registers are printed as the hosted build prints them (D0-D7, A0-A7, then the CCR).
        .text
        .globl  _start
_start:
        lea     0x80000,%sp
        jsr     body
        movem.l %d0-%d7/%a0-%a7,save
        move.w  %ccr,%d0
        move.w  %d0,save_ccr

        lea     buf,%a0
        lea     save,%a1
        moveq   #'D',%d4
        bsr.s   line
        moveq   #'A',%d4
        bsr.s   line
        move.b  #'C',(%a0)+
        move.b  #'C',(%a0)+
        move.b  #'R',(%a0)+
        move.b  #'=',(%a0)+
        moveq   #0,%d0
        move.w  save_ccr,%d0
        moveq   #1,%d5                  | two digits
        bsr.s   hex
        move.b  #10,(%a0)+

        move.l  %a0,%d3
        sub.l   #buf,%d3
        moveq   #4,%d0                  | write(1, buf, len)
        moveq   #1,%d1
        move.l  #buf,%d2
        trap    #0
        moveq   #1,%d0                  | exit(0)
        moveq   #0,%d1
        trap    #0

| one line of eight registers from (a1)+, named d4 0..7
line:   moveq   #0,%d6
1:      move.b  %d4,(%a0)+
        move.b  %d6,%d0
        add.b   #'0',%d0
        move.b  %d0,(%a0)+
        move.b  #'=',(%a0)+
        move.l  (%a1)+,%d0
        moveq   #7,%d5
        bsr.s   hex
        addq.l  #1,%d6
        cmp.l   #8,%d6
        beq.s   2f
        move.b  #' ',(%a0)+
        bra.s   1b
2:      move.b  #10,(%a0)+
        rts

| d0 as d5+1 hex digits (lower case) to (a0)+
hex:    move.l  %d5,%d7
        lsl.l   #2,%d7
3:      move.l  %d0,%d1
        lsr.l   %d7,%d1
        and.l   #15,%d1
        move.b  digits(%pc,%d1.l),(%a0)+
        subq.l  #4,%d7
        bpl.s   3b
        rts
digits: .ascii  "0123456789abcdef"

        .data
        .align  4
save:   .space  64
save_ccr: .word 0
buf:    .space  256

| the stack: 0x70000-0x80000 (run.sh puts .bss there)
        .bss
        .space  0x10000
