; SPDX-License-Identifier: MPL-2.0
;
; a68call.asm - the Aurora68 information call for Lisa Pascal (the Lisa name: A68/CALL.TEXT):
;
;       FUNCTION A68Call(reg, value: INTEGER): INTEGER; EXTERNAL;
;
; Backstory (14 December 2026): the owner asked for a Lisa program that shows the CPU, the memory and so on
; and sets the CPU's speed. Aurora68's emulated CPU has one instruction of its own for that, the word $71A6
; (emu68/src/lisa/lisa_board.h): D0.W is the number of a register and D0.W comes back as its value; with bit
; 15 of D0.W set, D1.W is written to the register first. Pascal cannot write that word, so this does. On a
; real Lisa the word is an illegal instruction and Lisa OS ends the program.
;
        .FUNC   A68CALL,2
        MOVE.L  (SP)+,A0        ; where to return to
        MOVE.W  (SP)+,D1        ; value
        MOVE.W  (SP)+,D0        ; reg
        .WORD   $71A6
        MOVE.W  D0,(SP)         ; the function's result
        JMP     (A0)
;
; Later the same day, the native call:
;
;       FUNCTION A68Nativ(block: LONGINT): INTEGER; EXTERNAL;
;
; block is the address of a parameter block of 64 bytes (lisa_board.h, sdk/native/README.md): the Pi loads an
; ARM image, calls it or frees it while the 68000 waits, and the answer is the block's status, which is in
; the block too. Register 16 written, with the block's address in A0.
;
        .FUNC   A68NATIV,2
        MOVE.L  (SP)+,A1        ; where to return to
        MOVE.L  (SP)+,A0        ; the block
        MOVE.W  #$8010,D0
        .WORD   $71A6
        MOVE.W  D0,(SP)         ; the function's result
        JMP     (A1)
        .END
