| SPDX-License-Identifier: MPL-2.0
| emu68-hosted supervisor test (run.sh): the 68040's cache instructions, CINV and CPUSH, every scope (line, page,
| all) and every cache field (data, instruction, both). On the Pi the data cache forms are EL1 maintenance of the 68k
| address and the instruction cache forms run the block's rest from a copy in .bss; in a process neither can be done,
| and the hosted build ends the block and has the run loop flush the translations (docs/native/01-plan.md).
| Checked: the registers around them keep their values, the memory they name keeps its contents, and code changed
| in memory and then flushed runs as changed.
| At the end: D0 = number of checks that failed (0 passes), D1 = which ones (bit n = check n).
        .text
        .globl  body
body:
        movem.l %d2-%d7/%a2-%a6,-(%sp)
        moveq   #0,%d0
        moveq   #0,%d1

| known values in the registers the cache instructions must not touch
        move.l  #0x11111111,%d3
        move.l  #0x22222222,%d4
        move.l  #0x33333333,%d5
        move.l  #0x44444444,%d6
        move.l  #0x55555555,%d7
        lea     buffer,%a0
        lea     buffer+16,%a1
        move.l  #0x66666666,%a2
        move.l  #0x77777777,%a3
        move.l  #0xdeadbeef,(%a0)
        move.l  #0xcafef00d,(%a1)

| every form
        cinvl   %dc,(%a0)
        cinvl   %ic,(%a0)
        cinvl   %bc,(%a1)
        cinvp   %dc,(%a0)
        cinvp   %ic,(%a0)
        cinvp   %bc,(%a1)
        cinva   %dc
        cinva   %ic
        cinva   %bc
        cpushl  %dc,(%a0)
        cpushl  %ic,(%a0)
        cpushl  %bc,(%a1)
        cpushp  %dc,(%a0)
        cpushp  %ic,(%a0)
        cpushp  %bc,(%a1)
        cpusha  %dc
        cpusha  %ic
        cpusha  %bc

| check 0: the data registers
        cmp.l   #0x11111111,%d3
        bne.s   1f
        cmp.l   #0x22222222,%d4
        bne.s   1f
        cmp.l   #0x33333333,%d5
        bne.s   1f
        cmp.l   #0x44444444,%d6
        bne.s   1f
        cmp.l   #0x55555555,%d7
        beq.s   2f
1:      bset    #0,%d1
        addq.l  #1,%d0
| check 1: the address registers
2:      cmp.l   #buffer,%a0
        bne.s   1f
        cmp.l   #buffer+16,%a1
        bne.s   1f
        cmp.l   #0x66666666,%a2
        bne.s   1f
        cmp.l   #0x77777777,%a3
        beq.s   2f
1:      bset    #1,%d1
        addq.l  #1,%d0
| check 2: the memory the instructions named
2:      cmp.l   #0xdeadbeef,(%a0)
        bne.s   1f
        cmp.l   #0xcafef00d,(%a1)
        beq.s   2f
1:      bset    #2,%d1
        addq.l  #1,%d0

| check 3: code run once, changed in memory, the caches pushed: the change runs
2:      bsr     patched
        cmp.l   #1,%d2
        beq.s   2f
        bset    #3,%d1
        addq.l  #1,%d0
2:      move.w  #0x7405,patched         | moveq #1,%d2 becomes moveq #5,%d2
        cpusha  %bc
        bsr     patched
        cmp.l   #5,%d2
        beq.s   2f
        bset    #4,%d1
        addq.l  #1,%d0
| check 5: the same with a line flush of the instruction cache
2:      move.w  #0x7407,patched         | moveq #7,%d2
        lea     patched,%a0
        cpushl  %dc,(%a0)
        cinvl   %ic,(%a0)
        bsr     patched
        cmp.l   #7,%d2
        beq.s   2f
        bset    #5,%d1
        addq.l  #1,%d0

2:      movem.l (%sp)+,%d2-%d7/%a2-%a6
        rts

patched:
        moveq   #1,%d2
        rts

        .data
        .balign 16
buffer: .space  32
