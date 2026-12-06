| SPDX-License-Identifier: MPL-2.0
| emu68-hosted run test (run.sh): the integer instructions and their condition codes, control flow, and the
| instructions that touch memory in their own ways (movem, movep, link/unlk, pea, cas, cas2, tas, bitfields on
| registers). After each step the result and the CCR are folded into d7 (fold), so that one register shows any
| difference; the other registers end with the last results. Flags the 68040 leaves undefined are cleared
| (andi to ccr) before a fold. Compared with qemu-m68k's 68040.
        .text
        .globl  body

| d7 = rol(d7 + reg, 5) ^ ccr; keeps reg, changes d6
        .macro  fold reg
        move.w  %ccr,%d6
        add.l   \reg,%d7
        rol.l   #5,%d7
        eor.w   %d6,%d7
        .endm

body:
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        moveq   #0,%d7
        lea     area,%a0

| add/sub/addx/subx/neg/negx/cmp with every size and carries
        move.l  #0x7fffffff,%d0
        addq.l  #1,%d0                  | V N
        fold    %d0
        move.l  #0xffffffff,%d1
        add.l   %d1,%d0                 | C X
        fold    %d0
        move.w  #0x8000,%d2
        sub.w   #1,%d2                  | V
        fold    %d2
        move.b  #0x80,%d3
        neg.b   %d3                     | V C X N
        fold    %d3
        moveq   #0,%d4
        negx.l  %d4                     | X set from above: -1
        fold    %d4
        move.l  #0x12345678,%d0
        move.l  #0x9abcdef0,%d1
        add.l   %d1,%d0
        addx.l  %d1,%d0
        fold    %d0
        subx.l  %d1,%d0
        fold    %d0
        moveq   #0,%d0                  | Z kept by addx/subx when zero
        move.w  #4,%ccr
        addx.w  %d0,%d0
        fold    %d0
        cmp.l   %d1,%d0
        fold    %d0
        cmpi.b  #0x7f,%d1
        fold    %d1
        move.l  #100,%a1
        suba.w  #200,%a1                | address registers: no flags, sign-extended word
        fold    %a1
        adda.l  %d1,%a1
        fold    %a1
        cmpa.w  #-100,%a1
        fold    %a1

| logic, not, ext, swap, exg, clr, tst
        move.l  #0xf0f0f0f0,%d0
        and.w   #0x0ff0,%d0
        fold    %d0
        or.b    #0x0f,%d0
        fold    %d0
        eori.l  #0xffff0000,%d0
        fold    %d0
        not.w   %d0
        fold    %d0
        move.w  #0x80,%d1
        ext.w   %d1
        fold    %d1
        move.b  #0x80,%d1
        extb.l  %d1
        fold    %d1
        ext.l   %d1
        swap    %d1
        fold    %d1
        exg     %d0,%a1
        fold    %d0
        fold    %a1
        clr.w   %d0
        fold    %d0
        tst.l   %d1
        fold    %d1

| shifts and rotates, immediate and register counts, all sizes, counts of 0, 32 and more
        move.l  #0x80000001,%d0
        lsl.l   #1,%d0
        fold    %d0
        asr.l   #1,%d0
        fold    %d0
        move.l  #0x40000000,%d0
        asl.l   #2,%d0                  | V: the sign changed
        fold    %d0
        moveq   #0,%d1
        move.l  #0x12345678,%d0
        lsr.l   %d1,%d0                 | count 0: C clear, X kept
        fold    %d0
        moveq   #33,%d1
        lsl.l   %d1,%d0                 | 33: zero
        fold    %d0
        move.l  #0x12345678,%d0
        moveq   #36,%d1
        ror.l   %d1,%d0                 | 36 mod 32 = 4
        fold    %d0
        roxl.w  #3,%d0
        fold    %d0
        moveq   #17,%d1
        roxr.l  %d1,%d0
        fold    %d0
        move.b  #0x81,%d0
        rol.b   #1,%d0
        fold    %d0
        asr.w   #8,%d0
        fold    %d0
        moveq   #63,%d1
        asr.l   %d1,%d0
        fold    %d0
        lsr.w   (area).l                | memory shift: one bit of a word
        fold    %d0

| multiply and divide, signed and unsigned, 16 and 32 bits, 64-bit results, overflow
        move.w  #-3,%d0
        muls.w  #1000,%d0
        fold    %d0
        move.w  #0xffff,%d0
        mulu.w  %d0,%d0
        fold    %d0
        move.l  #0x12345678,%d0
        mulu.l  #0x9abc,%d0
        fold    %d0
        move.l  #0x12345678,%d1
        move.l  #-7,%d0
        muls.l  %d1,%d2:%d0             | 64 bits
        fold    %d0
        fold    %d2
        move.l  #0x80000000,%d0
        mulu.l  %d0,%d3:%d0
        fold    %d0
        fold    %d3
        move.l  #100000,%d0
        divu.w  #7,%d0
        fold    %d0
        move.l  #-100000,%d0
        divs.w  #7,%d0
        fold    %d0
        move.l  #0x10000000,%d0
        divu.w  #1,%d0                  | overflow: V, d0 unchanged
        andi    #0xf3,%ccr              | N and Z are undefined after an overflow
        fold    %d0
        move.l  #1000000007,%d0
        divul.l #13,%d1:%d0
        fold    %d0
        fold    %d1
        move.l  #-1000000007,%d0
        divsl.l #13,%d1:%d0
        fold    %d0
        fold    %d1
        moveq   #1,%d0
        moveq   #0,%d1
        move.l  #0x80000000,%d2
        divs.l  #2,%d0:%d1              | 64 by 32: 0x1_00000000 / 2 = 0x80000000, overflow
        andi    #0xf3,%ccr
        fold    %d0
        fold    %d1

| BCD
        move.w  #0x10,%ccr              | X
        move.b  #0x45,%d0
        move.b  #0x38,%d1
        abcd    %d1,%d0                 | 45+38+1 = 84
        andi    #0xf5,%ccr              | N and V are undefined
        fold    %d0
        sbcd    %d1,%d0
        andi    #0xf5,%ccr              | N and V are undefined
        fold    %d0
        nbcd    %d0
        andi    #0xf5,%ccr              | N and V are undefined
        fold    %d0
| (pack and unpk left out: qemu-m68k takes the register form as one word, without the adjustment)

| bit operations and bitfields on registers
        move.l  #0x12345678,%d0
        bset    #31,%d0
        fold    %d0
        moveq   #35,%d1                 | register bit numbers are mod 32
        bclr    %d1,%d0
        fold    %d0
        bchg    #0,%d0
        fold    %d0
        btst    #4,%d0
        fold    %d0
        bfextu  %d0{8:8},%d1
        fold    %d1
        bfexts  %d0{4:4},%d1
        fold    %d1
        bfffo   %d0{12:20},%d1
        fold    %d1
        bfchg   %d0{28:8}               | wraps around
        fold    %d0
        moveq   #-1,%d1
        bfins   %d1,%d0{0:3}
        fold    %d0
        bftst   %d0{16:16}
        fold    %d0

| scc, dbcc, bcc (cmp2 and chk2 left out: qemu-m68k's 68040
| does not decode them)
        move.l  #0x1234,%d0
        moveq   #-5,%d1
        cmp.l   %d1,%d0
        shi     %d2
        sls     %d3
        sgt     %d4
        slt     %d5
        fold    %d2
        fold    %d3
        fold    %d4
        fold    %d5
        scs     %d2
        svs     %d3
        smi     %d4
        sge     %d5
        fold    %d2
        fold    %d3
        fold    %d4
        fold    %d5
        moveq   #9,%d0
        moveq   #0,%d1
1:      addq.l  #3,%d1
        cmp.l   #20,%d1
        dbgt    %d0,1b                  | stops when d1 > 20
        fold    %d0
        fold    %d1
        moveq   #0,%d2
        moveq   #-1,%d0
        bmi.s   2f
        moveq   #1,%d2
2:      bvs.s   3f
        addq.l  #2,%d2
3:      bne.w   4f
        addq.l  #4,%d2
4:      fold    %d2

| subroutines: bsr, jsr through a register and a table, rts, link/unlk, pea, lea
        bsr.w   sub1
        fold    %d0
        lea     sub2,%a3
        jsr     (%a3)
        fold    %d0
        moveq   #2,%d1
        lea     table,%a3
        move.l  (%a3,%d1.l*4),%a4
        jsr     (%a4)
        fold    %d0
        bsr     frame
        fold    %d0
        pea     0x1234(%a0)
        move.l  (%sp)+,%d0
        sub.l   %a0,%d0
        fold    %d0
        lea     -8(%sp),%a5
        move.l  %sp,%d0
        sub.l   %a5,%d0
        fold    %d0
        jmp     5f
        moveq   #-1,%d7                 | not reached
5:

| movem: to memory with -(An) and (An), from memory with (An)+ and d16(An), word sign extension
        moveq   #1,%d0
        moveq   #2,%d1
        moveq   #3,%d2
        move.l  #0x8000,%d3
        lea     16(%a0),%a2
        movem.l %d0-%d3,-(%a2)
        movem.w %d0-%d3,32(%a0)
        moveq   #0,%d0
        moveq   #0,%d1
        moveq   #0,%d2
        moveq   #0,%d3
        movem.l (%a2)+,%d0-%d1
        fold    %d0
        fold    %d1
        fold    %a2
        movem.w 32(%a0),%d2/%a3/%a4     | words, sign-extended into all 32 bits
        fold    %d2
        fold    %a3
        fold    %a4
        movem.l (%a0),%d0-%d3
        fold    %d3

| movep: words and longs to and from alternate bytes
        move.l  #0x11223344,%d0
        movep.l %d0,49(%a0)
        move.w  #0xaabb,%d1
        movep.w %d1,58(%a0)
        moveq   #0,%d2
        movep.l 49(%a0),%d2
        fold    %d2
        movep.w 57(%a0),%d2
        fold    %d2
        move.l  48(%a0),%d3
        fold    %d3
        move.l  56(%a0),%d3
        fold    %d3

| cas, cas2, tas
        move.l  #0x55,64(%a0)
        moveq   #0x55,%d0
        move.l  #0x66,%d1
        cas.l   %d0,%d1,64(%a0)         | equal: store
        fold    %d0
        move.l  64(%a0),%d2
        fold    %d2
        cas.l   %d0,%d1,64(%a0)         | not equal: d0 = memory
        fold    %d0
        move.w  #0x1234,68(%a0)
        move.w  #0x1234,%d0
        move.w  #0x4321,%d1
        cas.w   %d0,%d1,68(%a0)
        fold    %d0
        move.b  #0x12,70(%a0)
        moveq   #0x13,%d0
        cas.b   %d0,%d1,70(%a0)
        fold    %d0
        lea     64(%a0),%a2
        lea     72(%a0),%a3
        move.l  #0xabc,(%a3)
        move.l  #0x66,%d0
        move.l  #0xabc,%d1
        move.l  #0x111,%d2
        move.l  #0x222,%d3
        cas2.l  %d0:%d1,%d2:%d3,(%a2):(%a3)
        fold    %d0
        move.l  (%a2),%d4
        fold    %d4
        move.l  (%a3),%d4
        fold    %d4
        cas2.l  %d0:%d1,%d2:%d3,(%a2):(%a3)     | now unequal: d0, d1 loaded
        fold    %d0
        fold    %d1
        clr.b   76(%a0)
        tas     76(%a0)
        fold    %d0
        tas     76(%a0)
        move.b  76(%a0),%d0
        fold    %d0

| the stack and the area summed into d7 too
        moveq   #19,%d1
        move.l  %a0,%a2
6:      add.l   (%a2)+,%d7
        rol.l   #1,%d7
        dbf     %d1,6b

        move.l  %d7,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        move.l  %d0,%d7                 | the checksum survives the restore
        rts

sub1:   moveq   #11,%d0
        rts
sub2:   moveq   #22,%d0
        rts
sub3:   moveq   #33,%d0
        rts
frame:  link    %a6,#-12
        move.l  #0x77,-4(%a6)
        move.l  -4(%a6),%d0
        add.l   4(%a6),%d0              | plus the return address
        sub.l   #body,%d0
        unlk    %a6
        rts

        .align  4
table:  .long   sub1, sub2, sub3
        .align  4
area:   .space  128
