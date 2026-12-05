| SPDX-License-Identifier: MPL-2.0
| tools/jitrom/jitfpu.s - a stand-in ROM for the solo board: the code where MacQuake68k 1.0.2 stopped with
| "bad F-line" on a tester's SE (5 December 2026, docs/08 item 180), run in RAM as the application ran it.
| GNU as MIT syntax, 68040, linked at $40800000 (tools/jitrom.sh JITSRC=tools/jitrom/jitfpu.s builds and boots it).
|
| The crash record: an F-line at PC $06fc1d86 where memory held "movea.l -360(a6),a0", the first FPU
| instruction ("fmove.s #5.0,fp0") 14 bytes on, with mac.jitcheck=1 on (so not stale code). The exact FPU
| reads its instruction from the 68k's PC as the translated code left it; an F-line there means that PC had
| not moved over the four instructions before it. Each case below copies the instructions to RAM, runs them
| and logs fp0 as an integer (5 - 2 = 3 expected) or the PC an F-line was taken at.
	.text
	.globl	_start
_start:
	.long	0x00080000		| SSP
	.long	reset			| PC

	.equ	MBOX,	0xF9001000
	.equ	X,	0x00010000	| where the test code goes
	.equ	FRAME,	0x00030000	| a6: the routine's frame

	.macro	logv text
	lea	9f(%pc),%a1
	bsr	do_logv
	bra.s	8f
9:	.ascii	"\text"
	.byte	0
	.even
8:
	.endm

	.macro	put from, to
	lea	\from(%pc),%a0
	lea	\to(%pc),%a1
	bsr	copy
	move.l	#0x0808,%d0
	movec	%d0,%cacr
	.endm

reset:
	move.w	#0x2700,%sr
	lea	0x00080000,%sp
1:	cmp.l	#0x50534D42,MBOX-0x1000	| wait for the mailbox ('PSMB')
	bne.s	1b
	move.l	#20000000,%d3
2:	subq.l	#1,%d3
	bne.s	2b
	lea	fline(%pc),%a0
	move.l	%a0,0x2c		| the F-line vector
	moveq	#0,%d0
	logv	"JITFPU: start"

	put	c1, c1_end
	bsr	setup
	jsr	X
	logv	"JITFPU: 1 Quake's sequence, entered at the movea (expect 00000003)"

	put	c2, c2_end
	bsr	setup
	jsr	X
	logv	"JITFPU: 2 with the clr.l (d16,a6,d1.l) and addq before it (expect 00000003)"

	put	c3, c3_end
	bsr	setup
	jsr	X
	logv	"JITFPU: 3 as a loop closed by a backward branch (expect 00000003)"

	put	c4, c4_end
	bsr	setup
	jsr	X
	logv	"JITFPU: 4 the beq taken once, then not (expect 00000003)"

	logv	"JITFPU: done"
99:	bra.s	99b

| the frame Quake's routine had: two different pointers at -360 and -328 (so the beq is not taken), at -648
| the single 2.0 (fsub.s d1 takes d1's bits as a single), at -636 a single
setup:	lea	FRAME,%a6
	move.l	#0x00031000,-360(%a6)
	move.l	#0x00032000,-328(%a6)
	move.l	#0x40000000,-648(%a6)	| 2.0f
	move.l	#0x3f800000,-636(%a6)	| 1.0f
	moveq	#0,%d0
	moveq	#0,%d1
	rts

copy:	move.l	#X,%a2
1:	move.w	(%a0)+,(%a2)+
	cmp.l	%a1,%a0
	bcs.s	1b
	rts

| an F-line: log where, return 0xFFFFFFFF from the routine (the frame is a format-0 or format-2 one: unwind
| to the jsr's return address, which the routine's caller saved below)
fline:	move.l	2(%sp),%d0
	logv	"JITFPU:   F-line taken at PC"
	move.l	#0xffffffff,%d0
	lea	0x00080000,%sp		| the main program's stack before its jsr
	move.l	retaddr,-(%sp)
	rts

| ---- the cases, copied to X ----
| 1: exactly the words of the crash record from the PC on
c1:	move.l	(%sp),retaddr
	movea.l	-360(%a6),%a0
	cmpa.l	-328(%a6),%a0
	beq.s	9f
	move.l	-648(%a6),%d1
	fmove.s	#0f5.0,%fp0
	fsub.s	%d1,%fp0
	fmove.s	-636(%a6),%fp1
	fmove.l	%fp0,%d0
	rts
9:	moveq	#-2,%d0
	rts
c1_end:

| 2: the words before the PC too
c2:	move.l	(%sp),retaddr
	move.l	%d0,%d1
	lsl.l	#5,%d1
	clr.l	(-488,%a6,%d1.l)
	addq.l	#1,%d0
	movea.l	-360(%a6),%a0
	cmpa.l	-328(%a6),%a0
	beq.s	9f
	move.l	-648(%a6),%d1
	fmove.s	#0f5.0,%fp0
	fsub.s	%d1,%fp0
	fmove.s	-636(%a6),%fp1
	fmove.l	%fp0,%d0
	rts
9:	moveq	#-2,%d0
	rts
c2_end:

| 3: a loop around the clearing, then the sequence
c3:	move.l	(%sp),retaddr
	moveq	#0,%d0
1:	move.l	%d0,%d1
	lsl.l	#5,%d1
	clr.l	(-488,%a6,%d1.l)
	addq.l	#1,%d0
	cmpi.l	#4,%d0
	blt.s	1b
	movea.l	-360(%a6),%a0
	cmpa.l	-328(%a6),%a0
	beq.s	9f
	move.l	-648(%a6),%d1
	fmove.s	#0f5.0,%fp0
	fsub.s	%d1,%fp0
	fmove.s	-636(%a6),%fp1
	fmove.l	%fp0,%d0
	rts
9:	moveq	#-2,%d0
	rts
c3_end:

| 4: the sequence inside a loop whose beq is taken the first time (a0 = -328's pointer), not the second
c4:	move.l	(%sp),retaddr
	move.l	-328(%a6),-360(%a6)	| equal at first
	moveq	#0,%d2
1:	movea.l	-360(%a6),%a0
	cmpa.l	-328(%a6),%a0
	beq.s	8f
	move.l	-648(%a6),%d1
	fmove.s	#0f5.0,%fp0
	fsub.s	%d1,%fp0
	fmove.s	-636(%a6),%fp1
	fmove.l	%fp0,%d0
	rts
8:	move.l	#0x00031000,-360(%a6)	| different from now on
	addq.l	#1,%d2
	cmpi.l	#3,%d2
	blt.s	1b
	moveq	#-2,%d0
	rts
c4_end:

| ---- the log: a1 = C string, d0 = value -> "text XXXXXXXX" (as jitrom.s) ----
do_logv:
	movem.l	%d0-%d2/%a0-%a2,-(%sp)
	lea	-160(%sp),%sp
	move.l	%sp,%a2
1:	move.b	(%a1)+,(%a2)+
	bne.s	1b
	move.b	#' ',-1(%a2)
	moveq	#7,%d2
2:	rol.l	#4,%d0
	move.b	%d0,%d1
	and.b	#15,%d1
	add.b	#'0',%d1
	cmp.b	#'9',%d1
	bls.s	3f
	addq.b	#7,%d1
3:	move.b	%d1,(%a2)+
	dbf	%d2,2b
	clr.b	(%a2)
	move.l	%sp,%a1
	lea	MBOX,%a0
	moveq	#0,%d1
4:	tst.b	(%a1,%d1.w)
	beq.s	5f
	addq.w	#1,%d1
	bra.s	4b
5:	move.l	%d1,%d2
10:	move.w	#2,8(%a0)
	move.l	%a1,28(%a0)
	move.l	%d2,32(%a0)
	move.l	(%a0),%d0
	addq.l	#1,%d0
	move.l	%d0,(%a0)
	move.l	#50000000,%d1
6:	cmp.l	4(%a0),%d0
	beq.s	7f
	subq.l	#1,%d1
	bne.s	6b
	bra.s	10b
7:	lea	160(%sp),%sp
	movem.l	(%sp)+,%d0-%d2/%a0-%a2
	rts

	.equ	retaddr, 0x00020000	| the jsr's return address, saved by each case

	.org	0x80000-4
	.long	0
