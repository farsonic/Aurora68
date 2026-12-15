; SPDX-License-Identifier: MPL-2.0
;
; mandrow.asm - one row of the Mandelbrot set for Aurora68's Mandelbrot tool (the Lisa name: A68/MROW.TEXT):
;
;       PROCEDURE M68Row(dst: LONGINT; x0, y0, step, count, most: INTEGER); EXTERNAL;
;
; Backstory (14 December 2026): the owner asked for a program that shows the new CPU speeds off. This is the
; 68000's half of it, written the way a 68000 does such sums best: 16-bit numbers with 12 bits after the
; point and MULS, three multiplications a round. dst is the address of the row's bytes, x0 and y0 the first
; pixel's point, step the distance to the next pixel, count the pixels (a multiple of 8) and most the rounds
; a point is given. A pixel is black when its point is still inside after most rounds, or left after an odd
; number of them; the Pi's ARM draws the same picture with the same rule (mandcore.h).
;
; 15 December 2026, for the picture in colour: M68Cnt, below, takes the same arguments and leaves a byte a pixel
; at dst instead, 0 for a point still inside and otherwise 1 + the rounds it stayed, modulo 254, as the ARM's
; mandCounts does (mandcore.h). count need not be a multiple of 8 there.
;
; D0 the point's real part, D1 its imaginary part, D2 and D3 the running x and y, D4 the rounds left,
; D5 and D6 the squares, D7 the byte being filled behind a marker bit, A0 where it goes, A1 the step.
; On the stack after the registers: 24 the return, 28 most, 30 count, 32 step, 34 y0, 36 x0, 38 dst.
;
        .PROC   M68ROW,7
        MOVEM.L D3-D7/A2,-(SP)
        MOVE.L  38(SP),A0
        MOVE.W  36(SP),D0
        MOVE.W  34(SP),D1
        MOVE.W  32(SP),A1
        MOVEQ   #1,D7
MPIXEL  MOVEQ   #0,D2
        MOVEQ   #0,D3
        MOVE.W  28(SP),D4
MROUND  MOVE.W  D2,D5
        MULS    D5,D5           ; x times x, 24 bits after the point
        MOVE.W  D3,D6
        MULS    D6,D6           ; y times y
        MOVE.L  D5,A2
        ADDA.L  D6,A2
        CMPA.L  #$04000000,A2   ; 4 or more: the point has left
        BGE.S   MLEFT
        MULS    D2,D3           ; x times y
        ASL.L   #5,D3           ; twice that, and the top word is 12 bits after the point
        SWAP    D3
        ADD.W   D1,D3
        SUB.L   D6,D5
        ASL.L   #4,D5
        SWAP    D5
        MOVE.W  D5,D2
        ADD.W   D0,D2
        SUBQ.W  #1,D4
        BNE.S   MROUND
        BRA.S   MBLACK          ; still inside
MLEFT   MOVE.W  28(SP),D5
        SUB.W   D4,D5           ; the rounds it stayed
        BTST    #0,D5
        BNE.S   MBLACK
        ADD.W   D7,D7
        BRA.S   MNEXT
MBLACK  ADD.W   D7,D7
        ADDQ.W  #1,D7
MNEXT   BTST    #8,D7           ; the marker has come out: eight pixels
        BEQ.S   MMORE
        MOVE.B  D7,(A0)+
        MOVEQ   #1,D7
MMORE   ADD.W   A1,D0
        SUBQ.W  #1,30(SP)
        BNE.S   MPIXEL
        MOVEM.L (SP)+,D3-D7/A2
        MOVE.L  (SP)+,A0
        ADDA.W  #14,SP
        JMP     (A0)

        .PROC   M68CNT,7
        MOVEM.L D3-D7/A2,-(SP)
        MOVE.L  38(SP),A0
        MOVE.W  36(SP),D0
        MOVE.W  34(SP),D1
        MOVE.W  32(SP),A1
CPIXEL  MOVEQ   #0,D2
        MOVEQ   #0,D3
        MOVE.W  28(SP),D4
CROUND  MOVE.W  D2,D5
        MULS    D5,D5
        MOVE.W  D3,D6
        MULS    D6,D6
        MOVE.L  D5,A2
        ADDA.L  D6,A2
        CMPA.L  #$04000000,A2
        BGE.S   CLEFT
        MULS    D2,D3
        ASL.L   #5,D3
        SWAP    D3
        ADD.W   D1,D3
        SUB.L   D6,D5
        ASL.L   #4,D5
        SWAP    D5
        MOVE.W  D5,D2
        ADD.W   D0,D2
        SUBQ.W  #1,D4
        BNE.S   CROUND
        CLR.B   (A0)+           ; still inside: 0
        BRA.S   CNEXT
CLEFT   MOVE.W  28(SP),D5
        SUB.W   D4,D5           ; the rounds it stayed
CWRAP   CMP.W   #254,D5
        BLT.S   CPUT
        SUB.W   #254,D5
        BRA.S   CWRAP
CPUT    ADDQ.W  #1,D5
        MOVE.B  D5,(A0)+
CNEXT   ADD.W   A1,D0
        SUBQ.W  #1,30(SP)
        BNE.S   CPIXEL
        MOVEM.L (SP)+,D3-D7/A2
        MOVE.L  (SP)+,A0
        ADDA.W  #14,SP
        JMP     (A0)
        .END
