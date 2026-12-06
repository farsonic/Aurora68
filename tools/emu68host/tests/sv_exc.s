| SPDX-License-Identifier: MPL-2.0
| emu68-hosted supervisor test (run.sh): exceptions. qemu-m68k's user mode cannot take a 68k exception into the
| program's own vector table, so this test checks itself against the MC68040 User's Manual (section 8, the stack frames):
| it points the VBR at its own table, takes each exception, records the frame the handler finds (SR, PC, format and
| vector word, and the address of a format $2 frame), then compares every record with the manual's frame.
| At the end: D0 = number of checks that failed (0 passes), D1 = which ones (bit n = record n; bit 16 the stacks after
| the privilege violation, bit 17 the number of exceptions taken).
| run.sh also requires the two byte orders to end with the same registers.
        .text
        .globl  body
body:
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        movec   %vbr,%a0
        move.l  %a0,oldvbr
        lea     vectors,%a0
        movec   %a0,%vbr
| a write to CACR (on the Pi it also clears the JIT loop's x12, which is the guest base hosted): the stores below
| must still reach the 68k's memory
        movec   %cacr,%d3
        movec   %d3,%cacr
        moveq   #0,%d0
        moveq   #0,%d1

| record 0: trap #0 with C set (the frame's SR is the SR before the trap, with V and C in the 68k's places)
        move.w  #0x2701,%sr
        trap    #0
r0:
| record 1: trap #15 with V set
        move.w  #0x2702,%sr
        trap    #15
r1:
| record 2: trap #5 with X, N and Z set
        move.w  #0x271c,%sr
        trap    #5
r2:
| record 3: illegal: the PC is the instruction's own
        move.l  #2,skip
        move.w  #0x2700,%sr
x3:     illegal
| record 4: an A-line instruction, the PC its own
        move.l  #2,skip
        move.w  #0x2700,%sr
x4:     .word   0xa123
| record 5: divide by zero (format $2: the PC is the next instruction, the address the divide's own)
        moveq   #0,%d3
        move.l  #1000,%d4
x5:     divu.w  %d3,%d4
r5:
| record 6: chk with a negative register (format $2; N is set, the other flags undefined)
        move.w  #-1,%d3
x6:     chk.w   #10,%d3
r6:
| record 7: trapv with V set (format $2)
        move.w  #0x2702,%sr
x7:     trapv
r7:
| record 8: trapt (format $2)
        move.w  #0x2700,%sr
x8:     trapt
r8:
| record 9: privilege violation from user mode: the frame goes on the interrupt stack, the PC is the instruction's
| own; the handler returns to supervisor mode past it
        lea     ustack+64,%a1
        move.l  %a1,%usp
        move.l  %sp,%d5
        move.w  #0x2000,orsr
        move.l  #4,skip
        andi.w  #0xdfff,%sr             | user mode, SR 0x0700
x9:     move.w  #0x2700,%sr
| back in supervisor mode on the same stack, the user stack pointer untouched
        cmp.l   %sp,%d5
        bne.s   f9
        move.l  %usp,%a2
        cmp.l   %a1,%a2
        bne.s   f9
        move.l  %d5,%a2
        cmpi.w  #0x2700,-8(%a2)         | the frame (SR 0x0700, S ORed in by the handler) is below the interrupt stack
        beq.s   ok9
f9:     bset    #16,%d1
        addq.l  #1,%d0
ok9:
| record 10: divu.l by zero (a two-word instruction: the address is still its first word's)
        moveq   #0,%d3
x10:    divu.l  %d3,%d4
r10:

        .macro  expect n, mask, sr, pc, fv, addr
        lea     log+12*\n,%a0
        move.w  (%a0),%d2
        andi.w  #\mask,%d2
        cmpi.w  #\sr,%d2
        bne.s   xfail\@
        cmpi.l  #\pc,2(%a0)
        bne.s   xfail\@
        cmpi.w  #\fv,6(%a0)
        bne.s   xfail\@
        cmpi.l  #\addr,8(%a0)
        beq.s   xok\@
xfail\@: bset    #\n,%d1
        addq.l  #1,%d0
xok\@:
        .endm

        expect  0, 0xffff, 0x2701, r0, 0x0080, 0
        expect  1, 0xffff, 0x2702, r1, 0x00bc, 0
        expect  2, 0xffff, 0x271c, r2, 0x0094, 0
        expect  3, 0xffff, 0x2700, x3, 0x0010, 0
        expect  4, 0xffff, 0x2700, x4, 0x0028, 0
        expect  5, 0xff00, 0x2700, r5, 0x2014, x5
        expect  6, 0xff08, 0x2708, r6, 0x2018, x6
        expect  7, 0xffff, 0x2702, r7, 0x201c, x7
        expect  8, 0xffff, 0x2700, r8, 0x201c, x8
        expect  9, 0xffff, 0x0700, x9, 0x0020, 0
        expect  10, 0xff00, 0x2700, r10, 0x2014, x10

        move.l  count,%d2
        cmpi.l  #11,%d2
        beq.s   1f
        bset    #17,%d1
        addq.l  #1,%d0
1:      move.l  oldvbr,%a0
        movec   %a0,%vbr
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

| every vector: record the frame, then step the stacked PC by skip and OR orsr into the stacked SR (both cleared)
catch:  movem.l %d0/%a0,-(%sp)
        move.l  logp,%a0
        move.w  8(%sp),(%a0)+
        move.l  10(%sp),(%a0)+
        move.w  14(%sp),(%a0)+
        move.w  14(%sp),%d0
        andi.w  #0xf000,%d0
        cmpi.w  #0x2000,%d0
        bne.s   1f
        move.l  16(%sp),(%a0)+
        bra.s   2f
1:      clr.l   (%a0)+
2:      move.l  %a0,logp
        move.l  skip,%d0
        add.l   %d0,10(%sp)
        move.w  orsr,%d0
        or.w    %d0,8(%sp)
        clr.l   skip
        clr.w   orsr
        addq.l  #1,count
        movem.l (%sp)+,%d0/%a0
        rte

        .data
        .balign 4
vectors:
        .rept   256
        .long   catch
        .endr
logp:   .long   log
count:  .long   0
skip:   .long   0
oldvbr: .long   0
orsr:   .word   0
        .balign 4
log:    .space  12*16
ustack: .space  64
