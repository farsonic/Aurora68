| SPDX-License-Identifier: MPL-2.0
| emu68-hosted run test (run.sh): memory accesses in every addressing mode and size, reads and writes, so that the
| guest base and the byte swaps of step 1b are exercised. Ends with rts; the registers are compared with qemu-m68k's
| 68040. d7 ends as a checksum of the scratch area.
        .text
        .globl  body
body:
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        lea     area,%a0
        lea     area+64,%a1

| (An), all sizes, write then read back in other sizes (byte order)
        move.l  #0x11223344,(%a0)
        move.b  (%a0),%d0               | 0x11
        move.b  3(%a0),%d1              | 0x44
        move.w  1(%a0),%d2              | 0x2233 (odd address: 68020+)
        move.w  #0xa5b6,2(%a0)
        move.l  (%a0),%d3               | 0x1122a5b6
        move.b  #0x7f,1(%a0)
        move.l  (%a0),%d4               | 0x117fa5b6

| (An)+ and -(An), sizes 1/2/4, and the byte case of a7 kept even
        move.l  %a1,%a2
        move.b  #1,(%a2)+
        move.b  #2,(%a2)+
        move.w  #0x0304,(%a2)+
        move.l  #0x05060708,(%a2)+
        move.l  -(%a2),%d5              | 0x05060708
        move.w  -(%a2),%d6              | 0x0304
        add.w   -(%a2),%d6              | + 0x0102 = 0x0406
        move.l  %a2,%d0
        sub.l   %a1,%d0                 | 0
        or.l    %d0,%d6

| d16(An), d8(An,Xn.w/.l*scale), absolute .w/.l, d16(PC), d8(PC,Xn)
        moveq   #3,%d0
        move.l  #-2,%d1
        move.l  #0xcafef00d,16(%a0)
        move.w  16(%a0,%d0.w*2),%d2     | area+22: 0 (not written yet)
        move.w  #0xbeef,22(%a0)
        move.w  16(%a0,%d0.w*2),%d2     | 0xbeef
        move.b  18(%a0,%d1.l),%d3       | area+16: 0xca
        move.l  pcdata(%pc),%d4         | 0x0badf00d
        move.w  pcdata+2(%pc,%d0.w),%d5 | pcdata+5: 0xf00d? (odd)
        move.l  (area+16).l,%a3         | 0xcafef00d

| 68020 memory indirect: ([bd,An],Xn,od) and ([bd,An,Xn],od)
        move.l  #area+32,40(%a0)        | a pointer at area+40
        move.l  #0x99887766,32+4(%a0)   | at area+36
        moveq   #4,%d0
        move.l  ([40,%a0]),%d6          | *(area+32) = 0
        move.l  ([40,%a0],%d0.l,0),%d6  | *(area+32+4) = 0x99887766
        move.l  ([36,%a0,%d0.l],-4),%a4 | *(*(area+40))-4 = *(area+28) = 0

| read-modify-write on memory: add/sub/and/or/eor/neg/not/addq/subq/clr on all sizes
        move.l  #0x0000fffe,48(%a0)
        addq.w  #3,50(%a0)              | 0x00000001 and X/C set
        addx.l  %d0,%d0                 | d0 = 4+4+1 = 9 (X from above)
        not.b   48(%a0)                 | 0xff000001
        neg.w   48(%a0)                 | 0x0100 0001: -(0xff00) = 0x0100
        eor.l   %d4,48(%a0)
        or.w    #0x8000,52(%a0)
        and.l   #0xfff0fff0,48(%a0)
        clr.b   49(%a0)
        subq.l  #7,52(%a0)

| bit operations on memory (byte), and bitfields in memory
        bset    #7,56(%a0)
        bchg    #0,56(%a0)
        btst    #7,56(%a0)
        sne     57(%a0)
        move.l  #0x12345678,60(%a0)
        bfextu  60(%a0){4:12},%d1       | 0x234
        bfins   %d1,60(%a0){20:12}      | 0x12345234
        bfset   60(%a0){0:4}            | 0xf2345234

| sums, so memory written above is compared too
        move.l  %a1,%d0
        sub.l   %a0,%d0                 | 64
        moveq   #31,%d7
        moveq   #0,%d1
        move.l  %a0,%a5
1:      move.w  (%a5)+,%d0
        add.l   %d0,%d1
        rol.l   #3,%d1
        dbf     %d7,1b
        move.l  %d1,%d7
        move.l  %a5,%a6
        sub.l   %a0,%a6                 | 64

        movem.l (%sp)+,%d2-%d5/%a2-%a3  | partly restore: keep d6,d7,a4-a6 results
        lea     20(%sp),%sp             | skip the saved d6,d7,a4,a5,a6
        rts

        .align  4
pcdata: .long   0x0badf00d
        .long   0x12345678
        .align  4
area:   .space  128
