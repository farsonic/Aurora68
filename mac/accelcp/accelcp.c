/* mac/accelcp/accelcp.c - Aurora68 Accelerator, the control panel that picks the period accelerator card whose speed
 * the 68k keeps to. MPL-2.0. 8 December 2026, docs/08 item 185.
 *
 * Under Emu68 the Mac runs as fast as the Pi can take it. The kernel can keep it to the speed of an accelerator card
 * of the compact Macs' time instead (emu68/src/psmac/psmac_accel.c, mac.accel= in cmdline.txt); this panel shows the
 * kernel's list of cards and changes the card while the Mac runs. It talks to the kernel through a block in the
 * card's input page (struct alice_accel_set, alice_psmac.h: the kernel's cur_* and list, the panel's req_*), as
 * Aurora68 Mouse does. The kernel applies a change between two 68k instructions' blocks and keeps it in
 * aurora68-accel.txt on the SD card, so the next start runs the same card. What it shows:
 *   - the cards, None (full speed) first, the running one marked;
 *   - the clock, a step of 1 MHz at a time (several cards came at several speeds);
 *   - the calibration, in percent: Speedometer on a real Mac against the same card sets it;
 *   - the rate asked and the rate measured, and how much of the time the 68k waits;
 *   - the FPU and the MMU, which cmdline.txt sets at the start (as a real Mac finds them at the start).
 * Drawn with QuickDraw in one bit, for the SE's screen. The entry (mac/mousecp/entry.s) copies and relocates this
 * image at initDev and calls c_cdev for every message.
 */
#include "toolbox.h"

enum { initDev = 0, hitDev = 1, closeDev = 2, nulDev = 3, updateDev = 4, activDev = 5, deactivDev = 6, keyEvtDev = 7 };
/* our items in 'DITL' -4064 (tools/mac/elf2cdev.py ACCEL_ITEMS), after the Control Panel's own numItems */
enum { I_LIST = 1, I_CLOCK, I_SCALE, I_REVERT, I_INFO };

#define CARDS 14
struct card {
	char word[12];
	char label[32];
	unsigned long khz, kind;
};
/* the kernel's block (alice_psmac.h struct alice_accel_set), in the card's input page */
struct accset {
	unsigned long magic, version;
	unsigned long cards;
	unsigned long cur_card, cur_khz, cur_scale;
	unsigned long cur_fpu, cur_mmu;
	unsigned long rate, measured, waited;
	unsigned long req_seq, req_card, req_khz, req_scale;
	unsigned long ack_seq, saved;
	unsigned long boot_card, boot_khz, boot_scale;
	struct card list[CARDS];
};
#define ACC_MAGIC 0x41364143UL                      /* 'A6AC' */
static volatile struct accset *blk(void)
{
	volatile unsigned char *w = LM_MMU32BIT ? (volatile unsigned char *)0xF9000000 : (volatile unsigned char *)0x00900000;
	return (volatile struct accset *)(w + 0x51000 + 3072);
}

#define ROW 11                                      /* the list's line, Geneva 9 */
#define KHZ_MIN 1000L
#define KHZ_MAX 200000L

static void *dlg;
static short nitems;
static short have;                                  /* the kernel answers with the block */
static short ncards;                                /* the kernel's cards; the list has ncards + 1 lines */
static short sel;                                   /* 0 none, 1.. a card */
static long khz, scale = 100;                       /* the clock shown (khz 0 before a card is chosen) */
static unsigned long seq, shown_measured = 0xffffffffUL, shown_waited = 0xffffffffUL;
static short saved_shown = -1, have_shown = -1;

/* a line in the Pi's log through the INFO service ([MAC] Aurora68 Accelerator: ...), as Aurora68 Mouse writes its */
static char logline[96];
static void mlog(const char *what, long v1, long v2)
{
	static const char who[] = "Aurora68 Accelerator: ";
	unsigned long n = 0, k, req;
	for (k = 0; who[k]; k++) logline[n++] = who[k];
	for (k = 0; what[k] && n < 66; k++) logline[n++] = what[k];
	for (int j = 0; j < 2; j++) {
		unsigned long u = (unsigned long)(j ? v2 : v1);
		logline[n++] = ' ';
		for (int d = 7; d >= 0; d--) logline[n++] = "0123456789abcdef"[(u >> (d * 4)) & 15];
	}
	volatile unsigned char *c = (LM_MMU32BIT ? (volatile unsigned char *)0xF9000000 : (volatile unsigned char *)0x00900000) + 0x1000;
	volatile unsigned long *rq = (volatile unsigned long *)c, *dn = (volatile unsigned long *)(c + 4);
	req = *rq;
	for (k = 0; *dn != req && k < 2000000; k++) ;
	*(volatile unsigned short *)(c + 8) = 2;
	*(volatile unsigned long *)(c + 28) = (unsigned long)logline;
	*(volatile unsigned long *)(c + 32) = n;
	*rq = req + 1;
	for (k = 0; *dn != req + 1 && k < 4000000; k++) ;
}

static unsigned char pbuf[256];
static const unsigned char *P(const char *s) { return pstr(pbuf, s); }
static void str_at(short h, short v, const char *s) { MoveTo(h, v); DrawString(P(s)); }
static char *put(char *p, const char *s) { while (*s) *p++ = *s++; *p = 0; return p; }
static char *num(char *p, long v)
{
	char t[12]; int k = 0;
	if (v < 0) { *p++ = '-'; v = -v; }
	do { t[k++] = (char)('0' + v % 10); v /= 10; } while (v);
	while (k) *p++ = t[--k];
	*p = 0;
	return p;
}
/* 16 MHz, 7.834 MHz, 15.667 MHz */
static char *mhz(char *p, long k)
{
	p = num(p, k / 1000);
	long f = k % 1000;
	if (f) {
		*p++ = '.';
		*p++ = (char)('0' + f / 100);
		if (f % 100) { *p++ = (char)('0' + f / 10 % 10); if (f % 10) *p++ = (char)('0' + f % 10); }
	}
	return put(p, " MHz");
}
/* thousands of instructions a second as MIPS: 4.00 */
static char *mips(char *p, unsigned long thousands)
{
	p = num(p, (long)(thousands / 1000));
	*p++ = '.';
	*p++ = (char)('0' + thousands % 1000 / 100);
	*p++ = (char)('0' + thousands % 100 / 10);
	*p = 0;
	return p;
}
static void item_box(short i, Rect *r) { short kind; void *h; GetDItem(dlg, nitems + i, &kind, &h, r); }
static void *item_handle(short i) { short kind; void *h; Rect r; GetDItem(dlg, nitems + i, &kind, &h, &r); return h; }
static void small(void) { TextFont(3); TextSize(9); TextFace(0); }   /* Geneva 9 */
static void normal(void) { TextFont(0); TextSize(0); TextFace(0); }  /* the system font, for the controls */
static const char *label_of(short i)                  /* the list's line i */
{
	static char t[32];
	if (i == 0) return "None: the Pi's full speed";
	volatile struct card *c = &blk()->list[i - 1];
	short k = 0;
	for (; k < 31 && c->label[k]; k++) t[k] = c->label[k];
	t[k] = 0;
	return t;
}
static long own_khz(short i) { return i >= 1 && i <= ncards ? (long)blk()->list[i - 1].khz : 0; }
static unsigned long kind_of(short i) { return i >= 1 && i <= ncards ? blk()->list[i - 1].kind : 0; }

/* the list: one line a card, a bullet beside the chosen one */
static void draw_row(const Rect *r, short i)
{
	Rect line;
	line.left = (short)(r->left + 1); line.right = (short)(r->right - 1);
	line.top = (short)(r->top + 2 + i * ROW); line.bottom = (short)(line.top + ROW);
	EraseRect(&line);
	Rect dot; dot.left = (short)(line.left + 3); dot.right = (short)(dot.left + 9);
	dot.top = (short)(line.top + 1); dot.bottom = (short)(dot.top + 9);
	FrameOval(&dot);
	if (i == sel) { InsetRect(&dot, 2, 2); PaintOval(&dot); }   /* a radio button's dot: 5 pixels across */
	small();
	if (i == sel) TextFace(1);
	str_at((short)(line.left + 15), (short)(line.top + 9), label_of(i));
	normal();
}
static void draw_list(void)
{
	Rect r; item_box(I_LIST, &r);
	EraseRect(&r);
	FrameRect(&r);
	if (!have) return;
	for (short i = 0; i <= ncards; i++) draw_row(&r, i);
}

/* a stepper: [<] value [>]; the arrows are 12 pixels wide at each end of the item */
static void draw_arrow(const Rect *r, int right, int dark)
{
	Rect a = *r;
	if (right) a.left = (short)(a.right - 12); else a.right = (short)(a.left + 12);
	EraseRect(&a);
	FrameRect(&a);
	short cx = (short)((a.left + a.right) / 2), cy = (short)((a.top + a.bottom) / 2);
	for (short k = 0; k < 4; k++) {               /* a small triangle */
		short x = right ? (short)(cx - 2 + k) : (short)(cx + 1 - k);
		MoveTo(x, (short)(cy - 3 + k)); LineTo(x, (short)(cy + 3 - k));
	}
	if (dark) { InsetRect(&a, 1, 1); InvertRect(&a); }
}
static void draw_stepper(short item)
{
	Rect r; item_box(item, &r);
	EraseRect(&r);
	if (!have || !sel) {                          /* nothing to step: the frame only */
		small();
		str_at((short)(r.left + 16), (short)(r.top + 11), item == I_CLOCK ? "(the card's)" : "-");
		normal();
		return;
	}
	draw_arrow(&r, 0, 0);
	draw_arrow(&r, 1, 0);
	char t[24], *p = t;
	if (item == I_CLOCK) p = mhz(p, khz);
	else { p = num(p, scale); p = put(p, "%"); }
	small();
	if (item == I_CLOCK && khz != own_khz(sel)) TextFace(4);   /* underlined: not the card's own clock */
	short w = StringWidth(P(t));
	str_at((short)((r.left + r.right - w) / 2), (short)(r.top + 11), t);
	normal();
}

/* the running card in figures */
static void draw_info(void)
{
	Rect r; item_box(I_INFO, &r);
	EraseRect(&r);
	if (!have) return;
	volatile struct accset *b = blk();
	small();
	char t[40], *p;
	short v = (short)(r.top + 9);
	if (!b->cur_card) {
		str_at(r.left, v, "The 68k runs as fast");
		str_at(r.left, (short)(v + 11), "as the Pi can take it.");
	} else {
		unsigned long kind = kind_of((short)b->cur_card);
		str_at(r.left, v, (kind & 0xff) == 0 ? "A 68000's speed" : "A 68030's speed");
		p = put(t, "asked: "); p = mips(p, b->rate); put(p, " MIPS");
		str_at(r.left, (short)(v + 11), t);
		p = put(t, "now: "); p = mips(p, b->measured); put(p, " MIPS");
		str_at(r.left, (short)(v + 22), b->measured ? t : "now: measuring...");
		p = put(t, "waiting: "); p = num(p, (long)((b->waited + 5) / 10)); put(p, "%");
		str_at(r.left, (short)(v + 33), t);
	}
	normal();
	shown_measured = b->measured;
	shown_waited = b->waited;
}

/* the panel's corner: the list's item is 6 pixels in from its left (elf2cdev.py's DITL) */
static short panel_left(void) { Rect r; item_box(I_LIST, &r); return (short)(r.left - 6); }
static void draw_status(void)
{
	short L = panel_left();
	Rect r; r.left = (short)(L + 6); r.right = (short)(L + 212); r.top = 190; r.bottom = 230;
	EraseRect(&r);
	small();
	volatile struct accset *b = blk();
	if (!have) {
		str_at(r.left, (short)(r.top + 10), "No Aurora68 kernel answers: this");
		str_at(r.left, (short)(r.top + 21), "panel needs kernel 0.23 or later.");
	} else {
		str_at(r.left, (short)(r.top + 10), b->ack_seq != seq ? "Changing card..." :
		       b->saved == 1 ? "Applied, and kept on the SD card." :
		       b->saved == 2 ? "Applied; the SD card cannot keep it." : "A change applies at once.");
		char t[64], *p = put(t, "FPU: ");
		p = put(p, b->cur_fpu ? "68882" : "none");
		p = put(p, b->cur_mmu ? ".  MMU: emulated." : ".  MMU: the ROM's use.");
		str_at(r.left, (short)(r.top + 21), t);
		str_at(r.left, (short)(r.top + 32), "Both are set in cmdline.txt, at the start.");
	}
	normal();
	saved_shown = have ? (short)b->saved : -1;
}
static void draw_all(void)
{
	short L = panel_left(), T = 0;
	void **icn = (void **)GetResource(0x49434E23L /* 'ICN#' */, -4064);
	Rect ir; ir.left = (short)(L + 10); ir.top = (short)(T + 6); ir.right = (short)(ir.left + 32); ir.bottom = (short)(ir.top + 32);
	if (icn) PlotIcon(&ir, icn);
	normal();
	TextFace(1);
	str_at((short)(L + 50), (short)(T + 20), "Aurora68 Accelerator");
	TextFace(0);
	small();
	str_at((short)(L + 50), (short)(T + 33), "The 68k at a period accelerator card's speed");
	normal();
	MoveTo((short)(L + 8), (short)(T + 42)); LineTo((short)(L + 292), (short)(T + 42));
	small();
	TextFace(1);
	Rect c; item_box(I_CLOCK, &c);
	str_at(c.left, (short)(c.top - 4), "Clock");
	Rect s; item_box(I_SCALE, &s);
	str_at(s.left, (short)(s.top - 4), "Calibration");
	TextFace(0);
	normal();
	MoveTo((short)(L + 8), 186); LineTo((short)(L + 292), 186);
	draw_list();
	draw_stepper(I_CLOCK);
	draw_stepper(I_SCALE);
	draw_info();
	draw_status();
}

static void enable(void)
{
	HiliteControl(item_handle(I_REVERT), have ? 0 : 255);
}
static void send(void)
{
	volatile struct accset *b = blk();
	if (!have) return;
	b->req_card = (unsigned long)sel;
	b->req_khz = sel && khz != own_khz(sel) ? (unsigned long)khz : 0;
	b->req_scale = (unsigned long)scale;
	b->req_seq = ++seq;
	mlog("asked: card, kHz", sel, sel ? khz : 0);
	draw_status();
}
static void read_kernel(void)
{
	volatile struct accset *b = blk();
	have = b->magic == ACC_MAGIC;
	if (!have) return;
	ncards = (short)(b->cards > CARDS ? CARDS : b->cards);
	sel = (short)(b->cur_card <= (unsigned long)ncards ? b->cur_card : 0);
	khz = sel ? (long)b->cur_khz : 0;
	scale = (long)b->cur_scale;
	if (scale < 10 || scale > 1000) scale = 100;
	seq = b->req_seq > b->ack_seq ? b->req_seq : b->ack_seq;
}
static void choose(short i)
{
	if (i < 0 || i > ncards || i == sel) return;
	Rect r; item_box(I_LIST, &r);
	short old = sel;
	sel = i;
	khz = own_khz(i);
	draw_row(&r, old);
	draw_row(&r, sel);
	draw_stepper(I_CLOCK);
	draw_stepper(I_SCALE);
	send();
}

/* one step of a stepper: the clock to the next whole MHz, the calibration by 5 % */
static int step(short item, int up)
{
	if (item == I_CLOCK) {
		long k = up ? (khz / 1000 + 1) * 1000 : ((khz + 999) / 1000 - 1) * 1000;
		if (k < KHZ_MIN || k > KHZ_MAX) return 0;
		khz = k;
	} else {
		long s = up ? (scale / 5 + 1) * 5 : ((scale + 4) / 5 - 1) * 5;
		if (s < 10 || s > 1000) return 0;
		scale = s;
	}
	return 1;
}
static void track_stepper(short item)
{
	Rect r; item_box(item, &r);
	Point pt; GetMouse(&pt);
	int up;
	if (pt.h < r.left + 12) up = 0;
	else if (pt.h >= r.right - 12) up = 1;
	else return;
	int changed = step(item, up);
	draw_stepper(item);
	draw_arrow(&r, up, 1);
	unsigned long next = LM_TICKS + 24;           /* held: again after 24 ticks, then every 5 */
	while (StillDown()) {
		if (LM_TICKS >= next) {
			GetMouse(&pt);
			int inside = pt.v >= r.top && pt.v < r.bottom && (up ? pt.h >= r.right - 12 : pt.h < r.left + 12);
			if (inside && step(item, up)) { changed = 1; draw_stepper(item); draw_arrow(&r, up, 1); }
			next = LM_TICKS + 5;
		}
	}
	draw_stepper(item);
	if (changed) send();                          /* once, at the end: each change is also a write to the card */
}

long c_cdev(long message, long item, long numItems, EventRecord *ev, void *dialog, char *base)
{
	(void)base;
	dlg = dialog;
	nitems = (short)numItems;
	SetPort(dlg);
	switch (message) {
	case initDev:
		read_kernel();
		mlog(have ? "opened: card, kHz" : "opened: no kernel block (an older kernel)", sel, khz);
		enable();
		have_shown = have;
		return 0;
	case hitDev:
		if (!have) return 0;
		item -= numItems;
		if (item == I_LIST) {
			Rect r; item_box(I_LIST, &r);
			Point pt; GetMouse(&pt);
			short i = (short)((pt.v - r.top - 2) / ROW);
			if (pt.v >= r.top + 2) choose(i);
		} else if ((item == I_CLOCK || item == I_SCALE) && sel) {
			track_stepper((short)item);
		} else if (item == I_REVERT) {
			volatile struct accset *b = blk();
			short i = (short)(b->boot_card <= (unsigned long)ncards ? b->boot_card : 0);
			Rect r; item_box(I_LIST, &r);
			short old = sel;
			sel = i;
			khz = i ? (b->boot_khz ? (long)b->boot_khz : own_khz(i)) : 0;
			scale = (long)b->boot_scale;
			draw_row(&r, old);
			draw_row(&r, sel);
			draw_stepper(I_CLOCK);
			draw_stepper(I_SCALE);
			send();
		}
		return 0;
	case keyEvtDev: {                                 /* the arrow keys move through the list */
		if (!have || !ev) return 0;
		char ch = (char)(ev->message & 0xff);
		if (ch == 0x1E && sel > 0) choose((short)(sel - 1));
		else if (ch == 0x1F && sel < ncards) choose((short)(sel + 1));
		return 0;
	}
	case nulDev: {
		volatile struct accset *b = blk();
		short h2 = b->magic == ACC_MAGIC;
		if (h2 != have_shown) { read_kernel(); enable(); have_shown = have; draw_all(); return 0; }
		if (!have) return 0;
		if (b->measured != shown_measured || b->waited != shown_waited) draw_info();
		if ((short)b->saved != saved_shown || b->ack_seq == seq) {
			static unsigned long acked_shown;
			if ((short)b->saved != saved_shown || acked_shown != b->ack_seq) { acked_shown = b->ack_seq; draw_status(); }
		}
		return 0;
	}
	case updateDev:
		draw_all();
		return 0;
	case activDev:
	case deactivDev:
	case closeDev:
	default:
		return 0;
	}
}
