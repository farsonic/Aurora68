; SPDX-License-Identifier: MPL-2.0
;
; zcrc.asm - ZMODEM's two checks for Aurora68 Terminal (the Lisa name: A68/ZCRC.TEXT):
;
;       FUNCTION ZCrc16 (crc, b: INTEGER): INTEGER; EXTERNAL;
;       FUNCTION ZCrc32 (crc: LONGINT; b: INTEGER): LONGINT; EXTERNAL;
;
; Backstory (16 December 2026). The owner asked for ZMODEM after the Terminal could show a BBS ("Start
; zmodem"). ZMODEM checks every header and every piece of a file with a CRC, and Lisa Pascal has no exclusive
; or and no shifts for numbers, so the CRCs are worked out here, one byte at a time, as the Terminal reads or
; writes it. The two are as ZMODEM's description (Chuck Forsberg's, 1988) gives them:
;
;   ZCrc16, CRC-16 of the CCITT polynomial $1021 as XMODEM has it: no reflection, started at 0 and sent high
;   byte first. Run over a piece and its two check bytes it comes to 0.
;   ZCrc32, the CRC-32 of Ethernet and zip ($EDB88320, reflected): started at $FFFFFFFF, the check sent is
;   its complement, low byte first. Run over a piece and its four check bytes it comes to $DEBB20E3.
;
; The bit at a time loop, without a table, keeps the Terminal's globals as they are; eight rounds of three
; instructions are about 150 of the 68000's cycles. Pascal's convention: the arguments pushed in order, the
; function's result above them; D0 to D2, A0 and A1 may be changed.
;
        .FUNC   ZCRC16,2
        MOVE.L  (SP)+,A0        ; where to return to
        MOVE.W  (SP)+,D1        ; the byte
        MOVE.W  (SP)+,D0        ; the CRC so far
        LSL.W   #8,D1
        EOR.W   D1,D0
        MOVEQ   #7,D2
Z16BIT  LSL.W   #1,D0           ; the top bit out to the carry
        BCC.S   Z16NEXT
        EOR.W   #$1021,D0
Z16NEXT DBRA    D2,Z16BIT
        MOVE.W  D0,(SP)         ; the function's result
        JMP     (A0)

        .FUNC   ZCRC32,3
        MOVE.L  (SP)+,A0        ; where to return to
        MOVE.W  (SP)+,D1        ; the byte
        MOVE.L  (SP)+,D0        ; the CRC so far
        AND.W   #$00FF,D1
        EOR.W   D1,D0
        MOVE.L  #$EDB88320,D1
        MOVEQ   #7,D2
Z32BIT  LSR.L   #1,D0           ; the low bit out to the carry
        BCC.S   Z32NEXT
        EOR.L   D1,D0
Z32NEXT DBRA    D2,Z32BIT
        MOVE.L  D0,(SP)         ; the function's result
        JMP     (A0)

        .END
