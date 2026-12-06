| SPDX-License-Identifier: MPL-2.0
| emu68-hosted run test (run.sh): the FPU. Loads and stores in every format (the 96-bit extended format goes through
| the translator's Load96bit/Store96bit, byte swaps included), the 68040's own arithmetic (no transcendental
| functions: on a 68040 those are software), rounding modes, the condition codes with fbcc/fscc, fmovem. Results
| are folded into d7 as 32-bit patterns (single precision, or the words of a double or extended value in memory)
| with the FPSR's condition code byte. Compared with qemu-m68k's 68040.
        .text
        .globl  body

| d7 = rol(d7 + reg, 5); keeps reg
        .macro  fold reg
        add.l   \reg,%d7
        rol.l   #5,%d7
        .endm

| the FPSR's condition codes (N Z I NAN) into d7
        .macro  foldcc
        fmove.l %fpsr,%d6
        and.l   #0x0f000000,%d6
        fold    %d6
        .endm

| fp register as single precision bits into d7
        .macro  folds fp
        fmove.s \fp,%d6
        fold    %d6
        .endm

| fp register as a double in memory, both words into d7
        .macro  foldd fp
        fmove.d \fp,(%a1)
        move.l  (%a1),%d6
        fold    %d6
        move.l  4(%a1),%d6
        fold    %d6
        .endm

body:
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        moveq   #0,%d7
        lea     area,%a0
        lea     scratch,%a1
        fmove.l #0,%fpcr                | round to nearest, extended

| loads from every format
        fmove.l #-12345,%fp0
        foldd   %fp0
        fmove.w #-300,%fp1
        foldd   %fp1
        fmove.b #-7,%fp2
        foldd   %fp2
        fmove.s #0r1.5,%fp3
        foldd   %fp3
        fmove.d dval,%fp4
        foldd   %fp4
        fmove.x xval,%fp5
        foldd   %fp5
        fmove.s (sval).l,%fp6
        folds   %fp6
        fmove.l (lval).l,%fp7
        folds   %fp7

| arithmetic, in extended and rounded to single/double (fsadd/fdadd...)
        fmove.x %fp4,%fp0
        fadd.x  %fp5,%fp0
        foldd   %fp0
        foldcc
        fsub.d  dval,%fp0
        foldd   %fp0
        fmul.x  %fp3,%fp0
        foldd   %fp0
        fdiv.s  #0r3.0,%fp0
        foldd   %fp0
        fsdiv.s #0r7.0,%fp0
        foldd   %fp0
        fddiv.s #0r7.0,%fp0
        foldd   %fp0
        fmove.s #0r2.0,%fp1
        fsqrt.x %fp1
        foldd   %fp1
        fneg.x  %fp1
        foldd   %fp1
        foldcc
        fabs.x  %fp1
        foldd   %fp1
        fmove.d dval,%fp2
        fint.x  %fp2
        foldd   %fp2
        fmove.d dval,%fp2
        fintrz.x %fp2
        foldd   %fp2
        fmove.s #0r1e30,%fp2
        fmul.x  %fp2,%fp2
        fmul.x  %fp2,%fp2               | 1e120: too big for single
        folds   %fp2                    | infinity
        foldcc
        fmove.s #0r0.0,%fp3
        fdiv.x  %fp3,%fp2               | inf / 0
        foldd   %fp2
        fsub.x  %fp2,%fp2               | inf - inf: NaN
        foldcc
        fmove.s #0r-0.0,%fp3
        foldd   %fp3
        foldcc

| conversions to integers in each rounding mode, and the rounding of fsglmul/fsgldiv
        fmove.s #0r-2.5,%fp0
        fmove.l %fp0,%d0                | nearest even: -2
        fold    %d0
        fmove.l #0x10,%fpcr             | toward zero
        fmove.l %fp0,%d0
        fold    %d0
        fmove.l #0x20,%fpcr             | toward minus infinity
        fmove.l %fp0,%d0
        fold    %d0
        fmove.l #0x30,%fpcr             | toward plus infinity
        fmove.l %fp0,%d0
        fold    %d0
        fmove.w %fp0,%d0
        fold    %d0
        fmove.b %fp0,%d0
        fold    %d0
        fmove.l #0,%fpcr
        fmove.s #0r1e10,%fp0
        fmove.l %fp0,%d0                | saturates
        fold    %d0
        fmove.s #0r1.1,%fp0
        fsglmul.s #0r3.3,%fp0
        foldd   %fp0
        fsgldiv.s #0r0.7,%fp0
        foldd   %fp0
        fmove.l #0x80,%fpcr             | rounding to double
        fmove.s #0r1.0,%fp0
        fdiv.s  #0r3.0,%fp0
        fmove.x %fp0,(%a1)              | extended store: the precision shows in the mantissa
        movem.l (%a1),%d0-%d2
        fold    %d0
        fold    %d1
        fold    %d2
        fmove.l #0x40,%fpcr             | rounding to single
        fmove.s #0r1.0,%fp0
        fdiv.s  #0r3.0,%fp0
        fmove.x %fp0,(%a1)
        movem.l (%a1),%d0-%d2
        fold    %d0
        fold    %d1
        fold    %d2
        fmove.l #0,%fpcr

| stores to memory in every format, and the extended format with every addressing mode
        fmove.s #0r-123.456,%fp0
        fmove.l %fp0,(%a0)
        fmove.w %fp0,4(%a0)
        fmove.b %fp0,6(%a0)
        fmove.s %fp0,8(%a0)
        fmove.d %fp0,12(%a0)
        fmove.x %fp0,20(%a0)
        lea     32(%a0),%a2
        fmove.x %fp4,(%a2)+
        fmove.x %fp5,-(%a2)
        moveq   #12,%d0
        fmove.x %fp1,0(%a2,%d0.l)
        fmove.x 20(%a0),%fp6
        foldd   %fp6
        fcmp.x  %fp0,%fp6
        foldcc

| compares, fbcc, fscc, ftst
        fmove.s #0r1.0,%fp0
        fmove.s #0r2.0,%fp1
        moveq   #0,%d0
        fcmp.x  %fp1,%fp0
        fblt    1f
        moveq   #1,%d0
1:      fbgt    2f
        addq.l  #2,%d0
2:      fbne    3f
        addq.l  #4,%d0
3:      fbueq   4f
        addq.l  #8,%d0
4:      fold    %d0
        fslt    %d0
        fsge    %d1
        fseq    %d2
        fsne    %d3
        fold    %d0
        fold    %d1
        fold    %d2
        fold    %d3
        fsub.x  %fp1,%fp1
        fsub.x  %fp1,%fp1
        ftst.x  %fp1
        foldcc
        fseq    %d0
        fold    %d0
        fmove.s #0r0.0,%fp2
        fdiv.x  %fp2,%fp2               | NaN
        fcmp.x  %fp0,%fp2
        fsun    %d0                     | unordered
        fsogl   %d1
        fold    %d0
        fold    %d1
        moveq   #3,%d2
        moveq   #0,%d3
5:      fadd.s  #0r0.5,%fp0             | (fdbcc is not used: qemu-m68k takes it as 4 bytes, not 6)
        addq.l  #1,%d3
        fcmp.s  #0r2.5,%fp0
        fbge    7f
        dbf     %d2,5b
7:
        fold    %d2
        fold    %d3

| fmovem: extended registers to and from memory, static and dynamic lists, and the control registers
        fmove.s #0r10.0,%fp0
        fmove.s #0r20.0,%fp1
        fmove.s #0r30.0,%fp2
        lea     64(%a0),%a2
        fmovem.x %fp0-%fp2,-(%a2)
        fmovem.x (%a2)+,%fp5-%fp7
        foldd   %fp5
        foldd   %fp6
        foldd   %fp7
        moveq   #0x0c,%d0               | fp4-fp5 in the postincrement order
        fmovem.x %d0,(%a1)
        fmovem.x (%a1),%fp0-%fp1
        foldd   %fp0
        foldd   %fp1
        fmove.l #0x30,%fpcr
        fmovem.l %fpcr,(%a1)            | one register: qemu-m68k stores fpcr/fpsr in the wrong order (fpsr first)
        move.l  (%a1),%d0
        fold    %d0
        fmove.l #0,%fpcr

| the area, summed: every store above, byte for byte in memory order
        moveq   #23,%d1
        move.l  %a0,%a2
6:      add.l   (%a2)+,%d7
        rol.l   #1,%d7
        dbf     %d1,6b

        move.l  %d7,%d0
        movem.l (%sp)+,%d2-%d7/%a2-%a6
        move.l  %d0,%d7
        rts

        .align  4
dval:   .double 3.14159265358979
xval:   .long   0x40000000, 0xc90fdaa2, 0x2168c235      | pi as an extended: exponent word, pad, mantissa
sval:   .single 0r-0.15625
lval:   .long   -1000000
        .align  4
area:   .space  96
scratch: .space 64
