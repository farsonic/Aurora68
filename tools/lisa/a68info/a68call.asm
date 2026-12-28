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
; real Lisa the word is an illegal instruction and Lisa OS ends the program, so a program asks A68There
; (below) first.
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
;
; The same day, for real Lisas ("Would be good if people could use our build on a real Lisa"):
;
;       FUNCTION A68There: INTEGER; EXTERNAL;
;
; 1 on Aurora68's emulated Lisa, 0 on any other, a real one among them, where the two functions above would
; end the program. It asks with an instruction every 68000 has and that changes nothing, EXG D0,D0 (the word
; $C140): with 'A68?' in D0, Aurora68's CPU leaves 'A68!' there (lisa_board.h, the probe). A program calls
; this first and the two above only after a 1.
;
        .FUNC   A68THERE,0
        MOVE.L  #$4136383F,D0   ; 'A68?'
        .WORD   $C140           ; EXG D0,D0
        SUB.L   #$41363821,D0   ; 'A68!' came back: 0
        SEQ     D0
        AND.W   #1,D0
        MOVE.W  D0,4(SP)        ; the function's result, above the return address
        RTS
;
; 15 December 2026, for the palette (register 27, a colour's number and its $RRGGBB in all 32 bits of D1):
;
;       FUNCTION A68Long(reg: INTEGER; value: LONGINT): INTEGER; EXTERNAL;
;
; as A68Call, with D1 a long. Only after A68There gave 1.
;
        .FUNC   A68LONG,3
        MOVE.L  (SP)+,A0        ; where to return to
        MOVE.L  (SP)+,D1        ; value
        MOVE.W  (SP)+,D0        ; reg
        .WORD   $71A6
        MOVE.W  D0,(SP)         ; the function's result
        JMP     (A0)
;
; 16 December 2026, for the Clock's time zone (register 31, level 13; the owner asked for "a settings screen for
; the Aurora clock with the ability to set the timezone using same breakdown as Linux uses"):
;
;       FUNCTION A68Zone(block: LONGINT; doSet: INTEGER): INTEGER; EXTERNAL;
;
; block is the address of 80 bytes, the zone's name and its POSIX rule as Pascal strings in 32 and 48
; (lisa_board.h, LISA_ZONE_BLOCK); doSet 1 gives the Pi the zone (1 taken, 2 taken and the Pi sets the clock
; itself, 0 not), 0 asks for the Pi's (1, or 0 when it has none). Register 31 written, A0 the block, D1 doSet.
; Only after A68There gave 1 and the level is 13 or more.
;
        .FUNC   A68ZONE,3
        MOVE.L  (SP)+,A1        ; where to return to
        MOVE.W  (SP)+,D1        ; doSet
        MOVE.L  (SP)+,A0        ; the block
        MOVE.W  #$801F,D0
        .WORD   $71A6
        MOVE.W  D0,(SP)         ; the function's result
        JMP     (A1)
;
; 28 December 2026, for Aurora68 Pictures (register 96, level 14; the owner asked for "an app to show images"
; with "as many colours as we possibly can"):
;
;       FUNCTION A68Pix(blk: LONGINT; doSet: INTEGER): INTEGER; EXTERNAL;
;
; blk is the address of 16 bytes (lisa_board.h, LISA_PIXELS_BLOCK): a bitmap's baseAddr, its bounds, and the
; address of a byte a pixel, its colours; doSet 1 tells the board that copies from that bitmap take those colours,
; 0 forgets it. 1 taken, 0 not. Register 96 written, A0 the block, D1 doSet. Only after A68There gave 1 and the
; level is 14 or more.
;
        .FUNC   A68PIX,3
        MOVE.L  (SP)+,A1        ; where to return to
        MOVE.W  (SP)+,D1        ; doSet
        MOVE.L  (SP)+,A0        ; the block
        MOVE.W  #$8060,D0
        .WORD   $71A6
        MOVE.W  D0,(SP)         ; the function's result
        JMP     (A1)
;
; 28 December 2026, for Aurora68 Sound (register 97, level 15; the owner asked for "a sound card for the Lisa so
; we can play audio", "seen as an expansion card"):
;
;       FUNCTION A68Snd(blk: LONGINT; op: INTEGER): INTEGER; EXTERNAL;
;
; blk is the address of 64 bytes (lisa_board.h, LISA_SOUND_BLOCK) and op the operation (LISA_SOUND_*: status,
; start, write, end, stop, pause, resume, volume); 1 done, 0 not. Register 97 written, A0 the block, D1 op. Only
; after A68There gave 1, the level is 15 or more and register 97 names a slot.
;
        .FUNC   A68SND,3
        MOVE.L  (SP)+,A1        ; where to return to
        MOVE.W  (SP)+,D1        ; op
        MOVE.L  (SP)+,A0        ; the block
        MOVE.W  #$8061,D0
        .WORD   $71A6
        MOVE.W  D0,(SP)         ; the function's result
        JMP     (A1)
        .END
