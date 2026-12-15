; SPDX-License-Identifier: MIT
;
; Licence (15 December 2026, the owner's choice): MIT, with lisatcp.pas; the text is in Riptide's
; docs/LISATCP-LICENSE.txt.
;
; ltcpcall.asm - the machine code under LisaTCP's Pascal unit (lisatcp.pas; the Lisa name: A68/LTCA.TEXT).
;
; Backstory (15 December 2026): the owner asked for LisaTCP's steps 2 and 3, the kernel carrying LisaTCP's
; exchanges (T1, Riptide's docs/LISATCP.md, section 9.1) and the unit Lisa programs use. Pascal cannot write
; Aurora68's own instruction ($71A6, emu68/src/lisa/lisa_board.h), so these four do (and a fifth, below). They have names of their
; own, so that a program may also link a68call.asm's A68Call and A68There.
;
;       FUNCTION LtcpHere: INTEGER;                             1 on Aurora68's Lisa, 0 on any other
;       FUNCTION LtcpReg (reg: INTEGER): INTEGER;               an information register read
;       FUNCTION LtcpXchg (exch: LONGINT; len: INTEGER): INTEGER;   LisaTCP's exchange call (register 22)
;       PROCEDURE LtcpMove (src, dst, n: LONGINT);              n bytes from src to dst
;       FUNCTION LtNCall (entry, a, b, c, d: LONGINT): LONGINT;  a call into LisaTCP.n68 (below)
;
; LtcpHere asks with EXG D0,D0 ($C140), which every 68000 has and which changes nothing: with 'A68?' in D0,
; Aurora68's CPU leaves 'A68!' there. The others are made only after a 1 from it: on a real Lisa $71A6 is an
; illegal instruction and Lisa OS ends the program.
;
        .FUNC   LTCPHERE,0
        MOVE.L  #$4136383F,D0   ; 'A68?'
        .WORD   $C140           ; EXG D0,D0
        SUB.L   #$41363821,D0   ; 'A68!' came back: 0
        SEQ     D0
        AND.W   #1,D0
        MOVE.W  D0,4(SP)        ; the function's result, above the return address
        RTS
;
        .FUNC   LTCPREG,1
        MOVE.L  (SP)+,A0        ; where to return to
        MOVE.W  (SP)+,D0        ; the register
        .WORD   $71A6
        MOVE.W  D0,(SP)         ; the function's result
        JMP     (A0)
;
; The exchange: A0 its address, D1 its length, D0 register 22 written. The kernel copies the exchange to the
; card, runs the card until it has answered and copies the answer back; D0 comes back 0, or a fault of the
; board's (lisa_board.h, LISA_LTCP_*), which the unit turns into a LisaTCP result.
;
        .FUNC   LTCPXCHG,3
        MOVE.L  (SP)+,A1        ; where to return to
        MOVE.W  (SP)+,D1        ; len
        MOVE.L  (SP)+,A0        ; exch
        MOVE.W  #$8016,D0
        .WORD   $71A6
        MOVE.W  D0,(SP)         ; the function's result
        JMP     (A1)
;
;
; 15 December 2026, the native provider (LisaTCP.n68, Riptide built for the 68000; lisatcp.pas, LtLoad): a call
; into the image's table with C's convention, as the image was compiled: four longs pushed last first, the
; caller takes them off, the answer in D0. The image keeps D2-D7 and A2-A6, so Pascal's A5 and A6 survive.
;
;       FUNCTION LtNCall (entry, a, b, c, d: LONGINT): LONGINT;
;
        .FUNC   LTNCALL,5
        MOVE.L  4(SP),-(SP)     ; d
        MOVE.L  12(SP),-(SP)    ; c
        MOVE.L  20(SP),-(SP)    ; b
        MOVE.L  28(SP),-(SP)    ; a: the first of C's arguments, on top
        MOVE.L  36(SP),A0       ; entry
        JSR     (A0)
        LEA     16(SP),SP
        MOVE.L  D0,24(SP)       ; the function's result, above entry, d, c, b, a and the return address
        MOVE.L  (SP)+,A0        ; where to return to
        LEA     20(SP),SP       ; entry, a, b, c and d
        JMP     (A0)
;
        .PROC   LTCPMOVE,6
        MOVE.L  (SP)+,D2        ; where to return to
        MOVE.L  (SP)+,D0        ; n
        MOVE.L  (SP)+,A1        ; dst
        MOVE.L  (SP)+,A0        ; src
        BRA.S   MOVTEST
MOVLOOP MOVE.B  (A0)+,(A1)+
MOVTEST SUBQ.L  #1,D0
        BGE.S   MOVLOOP
        MOVE.L  D2,A0
        JMP     (A0)
        .END
