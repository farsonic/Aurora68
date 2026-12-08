/* mac/accelcp/accelcp.c - Aurora68 Accelerator, the control panel for the vintage accelerator card whose speed the
 * 68k keeps to, and for Classic mode around it. MPL-2.0. 8 December 2026 (docs/08 items 185 and 186).
 *
 * Under Emu68 the Mac runs as fast as the Pi can take it. The kernel can keep it to the speed of an accelerator card
 * of the compact Macs' time instead (emu68/src/psmac/psmac_accel.c), and can make the whole machine one of that time
 * (psmac_classic.c): its memory, its FPU, the newest System it ran, and none of what the Pi adds. This panel talks to
 * the kernel through a block in the card's input page (struct alice_accel_set, alice_psmac.h, version 2), as Aurora68
 * Mouse does. Three pages, chosen by the tabs at the top (or Tab):
 *   Speed           the cards, None (full speed) first; the clock (a step of 1 MHz) and the calibration (5 %); the
 *                   rate asked and measured; each card's year, price, memory and System. A change applies at once and
 *                   is kept in aurora68-accel.txt.
 *   Classic Mode    Classic mode on or off; the memory (at most what a Mac with the card had); the optional 68882;
 *                   what to do with a System newer than the machine ran (not start from it, name it, or nothing);
 *                   what the Pi adds, each to leave out (WiFi, Bluetooth, the HDMI screen...). Those are decided when
 *                   the Pi starts: the choice is kept in aurora68-classic.txt and Restart applies it.
 *   Disk            the disk images at the Pi's speed or a period drive's (psmac_disktime.c, docs/08 item 187), its
 *                   facts and a meter; applies at once, kept in aurora68-accel.txt. The kernel's page for it is
 *                   struct psmb_drives at window + 0x5B000 (psmb.h).
 * Drawn with QuickDraw in one bit, for the SE's screen (the panel is 300 by 270). The entry (mac/mousecp/entry.s)
 * copies and relocates this image at initDev and calls c_cdev for every message.
 */
#include "toolbox.h"

enum { initDev = 0, hitDev = 1, closeDev = 2, nulDev = 3, updateDev = 4, activDev = 5, deactivDev = 6, keyEvtDev = 7 };
/* our item in 'DITL' -4064 (tools/mac/elf2cdev.py ACCEL_ITEMS), after the Control Panel's own numItems */
enum { I_BODY = 1 };

#define CARDS 12
struct card {
	char word[12];
	char label[32];
	unsigned long khz, kind;
	unsigned short year, ram_max_mb, os_max, price;
};
#define KIND_FPU 0x100UL
#define KIND_FPUOPT 0x200UL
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
	unsigned long p_on, p_card, p_ram_mb, p_off, p_os, p_fpu;
	unsigned long p_sysversion, p_limit, p_refused;
	char p_refused_disk[32];
	unsigned long p_lenient, p_input, p_flags, p_ram_now;
	unsigned long s_on, s_ram_mb, s_off, s_os, s_fpu;
	unsigned long preq_seq, preq_on, preq_ram_mb, preq_off, preq_os, preq_fpu;
	unsigned long pack_seq, p_saved;
	unsigned long p_res[4];
	struct card list[CARDS];
};
#define ACC_MAGIC 0x41364143UL                      /* 'A6AC' */
#define F_PPC 1UL
#define F_NOCARD 4UL
#define F_COMPACT 8UL
#define NFEAT 12
#define OS_OFF 0
#define OS_WARN 1
#define OS_ENFORCE 2
#define CLS_BT (1UL << 1)
#define CLS_USB (1UL << 2)
#define CLS_ETH (1UL << 3)
#define CLS_HDMI 4
#define OFF_ALL ((1UL << NFEAT) - 1)
#define OFF_DEFAULT (OFF_ALL & ~CLS_ETH)
static const char *const feat_label[NFEAT] = {
	"WiFi", "Bluetooth", "USB (all of it)", "Wired Ethernet", "HDMI second screen", "Sound card",
	"Sound on HDMI", "Video decoder card", "USB disks", "Mac Exchange disk", "Remote control", "Wheel, new pointer"
};

static volatile unsigned char *window(void)
{
	return LM_MMU32BIT ? (volatile unsigned char *)0xF9000000 : (volatile unsigned char *)0x00900000;
}
static volatile struct accset *blk(void) { return (volatile struct accset *)(window() + 0x51000 + 3072); }

#define ROW 11                                      /* a line, Geneva 9 */
#define KHZ_MIN 1000L
#define KHZ_MAX 200000L

static void *dlg;
static short nitems;
static short have;                                  /* the kernel answers with a version 2 block */
static short page;                                  /* 0 Speed, 1 Classic Mode, 2 Disk */
static short ncards;
static short sel;                                   /* 0 none, 1.. a card */
static long khz, scale = 100;
static unsigned long seq, shown_measured = 0xffffffffUL, shown_waited = 0xffffffffUL, acked_shown;
static short saved_shown = -1, have_shown = -1;
/* the Classic Mode page's choice (for the next start), sent once the clicks stop */
static unsigned long w_on, w_ram, w_off, w_os, w_fpu;
static unsigned long pseq;
static short dirty;
static unsigned long dirty_at;
static unsigned long shown_sig = 0xffffffffUL;

/* the INFO service at window + 0x1000: a line in the Pi's log (2), the Pi's restart with the Mac (12) */
static long info(unsigned short cmd, void *buf, unsigned long len)
{
	volatile unsigned char *c = window() + 0x1000;
	volatile unsigned long *rq = (volatile unsigned long *)c, *dn = (volatile unsigned long *)(c + 4);
	unsigned long req = *rq, k;
	for (k = 0; *dn != req && k < 2000000; k++) ;
	*(volatile unsigned short *)(c + 8) = cmd;
	*(volatile unsigned long *)(c + 12) = 0;
	*(volatile unsigned long *)(c + 16) = 0;
	*(volatile unsigned long *)(c + 20) = 0;
	*(volatile unsigned long *)(c + 28) = (unsigned long)buf;
	*(volatile unsigned long *)(c + 32) = len;
	*rq = req + 1;
	for (k = 0; *dn != req + 1 && k < 4000000; k++) ;
	return *dn == req + 1 ? *(volatile long *)(c + 36) : -100;
}
static char logline[96];
static void mlog(const char *what, long v1, long v2)
{
	static const char who[] = "Aurora68 Accelerator: ";
	unsigned long n = 0, k;
	for (k = 0; who[k]; k++) logline[n++] = who[k];
	for (k = 0; what[k] && n < 66; k++) logline[n++] = what[k];
	for (int j = 0; j < 2; j++) {
		unsigned long u = (unsigned long)(j ? v2 : v1);
		logline[n++] = ' ';
		for (int d = 7; d >= 0; d--) logline[n++] = "0123456789abcdef"[(u >> (d * 4)) & 15];
	}
	info(2, logline, n);
}

static unsigned char pbuf[256];
static const unsigned char *P(const char *s) { return pstr(pbuf, s); }
static void str_at(short h, short v, const char *s) { MoveTo(h, v); DrawString(P(s)); }
static short width(const char *s) { return StringWidth(P(s)); }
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
static char *mips(char *p, unsigned long thousands)
{
	p = num(p, (long)(thousands / 1000));
	*p++ = '.';
	*p++ = (char)('0' + thousands % 1000 / 100);
	*p++ = (char)('0' + thousands % 100 / 10);
	*p = 0;
	return p;
}
/* SysVersion: 0x0710 -> 7.1, 0x0755 -> 7.5.5 */
static char *sysv(char *p, unsigned long v)
{
	*p++ = (char)('0' + ((v >> 8) & 15));
	*p++ = '.';
	*p++ = (char)('0' + ((v >> 4) & 15));
	if (v & 15) { *p++ = '.'; *p++ = (char)('0' + (v & 15)); }
	*p = 0;
	return p;
}
static void small(void) { TextFont(3); TextSize(9); TextFace(0); }   /* Geneva 9 */
static void normal(void) { TextFont(0); TextSize(0); TextFace(0); }  /* the system font */
static const unsigned char gray_pat[8] = { 0xAA, 0x55, 0xAA, 0x55, 0xAA, 0x55, 0xAA, 0x55 };
static void dim(const Rect *r)                        /* every other pixel taken out: the HIG's dimmed */
{
	PenPat(gray_pat);
	PenMode(11);                                      /* patBic */
	PaintRect(r);
	PenNormal();
}
static void rect(Rect *r, short l, short t, short rr, short b) { r->left = l; r->top = t; r->right = rr; r->bottom = b; }
static int inside(Point pt, const Rect *r) { return pt.h >= r->left && pt.h < r->right && pt.v >= r->top && pt.v < r->bottom; }
static short L;                                       /* the panel's left edge in the window (the body item is 4 in) */
static void hline(short y) { MoveTo((short)(L + 8), y); LineTo((short)(L + 292), y); }
static void find_left(void) { Rect r; short kind; void *h; GetDItem(dlg, nitems + I_BODY, &kind, &h, &r); L = (short)(r.left - 4); }

static volatile struct card *card_at(short i) { return &blk()->list[i - 1]; }
static const char *label_of(short i)
{
	static char t[32];
	if (i == 0) return "None: the Pi's full speed";
	volatile struct card *c = card_at(i);
	short k = 0;
	for (; k < 31 && c->label[k]; k++) t[k] = c->label[k];
	t[k] = 0;
	return t;
}
static long own_khz(short i) { return i >= 1 && i <= ncards ? (long)card_at(i)->khz : 0; }
static unsigned long kind_of(short i) { return i >= 1 && i <= ncards ? card_at(i)->kind : 0; }
static short machine(void) { return sel ? sel : 1; }   /* Classic mode's card: the SE's own 68000 without one */
static unsigned long ram_max(void) { return card_at(machine())->ram_max_mb ? card_at(machine())->ram_max_mb : 4; }
static int classic_running(void) { return have && blk()->p_on; }
/* the newest System for the machine shown: the kernel's own while it runs that machine (mac.classic.limit= lowers it) */
static unsigned long os_limit(void)
{
	volatile struct accset *b = blk();
	if (classic_running() && b->p_limit && b->p_card == (unsigned long)machine()) return b->p_limit;
	return card_at(machine())->os_max;
}

/* ---- the tabs and the header ---- */
#define PAGES 3
static void tab_rect(short i, Rect *r)                /* Speed, Classic Mode, Disk */
{
	static const short x[PAGES + 1] = { 8, 68, 164, 216 };
	rect(r, (short)(L + x[i]), 46, (short)(L + x[i + 1] - 4), 61);
}
static void draw_tabs(void)
{
	Rect all; rect(&all, (short)(L + 4), 45, (short)(L + 296), 62);
	EraseRect(&all);
	for (short i = 0; i < PAGES; i++) {
		Rect r; tab_rect(i, &r);
		FrameRoundRect(&r, 8, 8);
		small();
		TextFace(1);
		const char *s = i == 2 ? "Disk" : i ? "Classic Mode" : "Speed";
		str_at((short)((r.left + r.right - width(s)) / 2), (short)(r.top + 11), s);
		normal();
		if (i == page) InvertRoundRect(&r, 8, 8);
	}
	small();
	if (have) str_at((short)(L + 224), 57, blk()->p_on ? "Classic: on" : "Classic: off");
	normal();
}
static void draw_header(void)
{
	Rect top; rect(&top, (short)(L + 4), 2, (short)(L + 296), 44);
	EraseRect(&top);
	void **icn = (void **)GetResource(0x49434E23L /* 'ICN#' */, -4064);
	Rect ir; rect(&ir, (short)(L + 10), 6, (short)(L + 42), 38);
	if (icn) PlotIcon(&ir, icn);
	normal();
	TextFace(1);
	str_at((short)(L + 50), 20, "Aurora68 Accelerator");
	small();
	str_at((short)(L + 50), 33, page == 2 ? "Disk images at the speed of a drive of the time" :
	       page ? "Your Mac as it was, with a card of its time" : "The 68k at a vintage accelerator card's speed");
	normal();
	hline(42);
	draw_tabs();
}

/* ---- widgets ---- */
static void checkbox(short x, short y, const char *s, int on, int enabled, int bold)
{
	small();
	if (bold) TextFace(1);
	Rect r; rect(&r, x, y, (short)(x + 15 + width(s)), (short)(y + ROW));
	EraseRect(&r);
	Rect b; rect(&b, x, (short)(y + 1), (short)(x + 9), (short)(y + 10));
	FrameRect(&b);
	if (on) {
		/* dimmed, the X is two pixels wide: the gray pattern takes every other pixel, which is the whole of a 45-degree
		   line on one parity, so a one-pixel X could vanish */
		for (short k = 0; k <= (enabled ? 0 : 1); k++) {
			MoveTo((short)(b.left + k), b.top); LineTo((short)(b.right - 1), (short)(b.bottom - 1 - k));
			MoveTo((short)(b.right - 1 - k), b.top); LineTo(b.left, (short)(b.bottom - 1 - k));
		}
	}
	str_at((short)(x + 13), (short)(y + 9), s);
	normal();
	if (!enabled) dim(&r);
}
static void radio(short x, short y, const char *s, int on, int enabled)
{
	small();
	Rect r; rect(&r, x, y, (short)(x + 15 + width(s)), (short)(y + ROW));
	EraseRect(&r);
	Rect d; rect(&d, x, (short)(y + 1), (short)(x + 9), (short)(y + 10));
	FrameOval(&d);
	if (on) { InsetRect(&d, 2, 2); PaintOval(&d); }
	str_at((short)(x + 13), (short)(y + 9), s);
	normal();
	if (!enabled) dim(&r);
}
static void button(const Rect *r, const char *s, int enabled)
{
	EraseRoundRect(r, 10, 10);
	FrameRoundRect(r, 10, 10);
	small();
	TextFace(1);
	str_at((short)((r->left + r->right - width(s)) / 2), (short)(r->top + (r->bottom - r->top) / 2 + 4), s);
	normal();
	if (!enabled) { Rect d = *r; InsetRect(&d, 1, 1); dim(&d); }
}
/* the button followed while the mouse is down: 1 if released inside */
static int track_button(const Rect *r)
{
	int in = 1;
	InvertRoundRect(r, 10, 10);
	while (StillDown()) {
		Point pt; GetMouse(&pt);
		int now = inside(pt, r);
		if (now != in) { InvertRoundRect(r, 10, 10); in = now; }
	}
	if (in) InvertRoundRect(r, 10, 10);
	return in;
}
/* a stepper: [<] value [>], the arrows 12 pixels wide at each end */
static void draw_arrow(const Rect *r, int right, int dark)
{
	Rect a = *r;
	if (right) a.left = (short)(a.right - 12); else a.right = (short)(a.left + 12);
	EraseRect(&a);
	FrameRect(&a);
	short cx = (short)((a.left + a.right) / 2), cy = (short)((a.top + a.bottom) / 2);
	for (short k = 0; k < 4; k++) {
		short x = right ? (short)(cx - 2 + k) : (short)(cx + 1 - k);
		MoveTo(x, (short)(cy - 3 + k)); LineTo(x, (short)(cy + 3 - k));
	}
	if (dark) { InsetRect(&a, 1, 1); InvertRect(&a); }
}
static void stepper(const Rect *r, const char *value, int underline, int enabled)
{
	EraseRect(r);
	draw_arrow(r, 0, 0);
	draw_arrow(r, 1, 0);
	small();
	if (underline) TextFace(4);
	str_at((short)((r->left + r->right - width(value)) / 2), (short)(r->top + 11), value);
	normal();
	if (!enabled) dim(r);
}

/* ======== the Speed page ======== */
static void list_rect(Rect *r) { rect(r, (short)(L + 6), 66, (short)(L + 196), (short)(66 + 4 + 12 * ROW)); }
static void clock_rect(Rect *r) { rect(r, (short)(L + 204), 80, (short)(L + 294), 96); }
static void scale_rect(Rect *r) { rect(r, (short)(L + 204), 116, (short)(L + 294), 132); }
static void revert_rect(Rect *r) { rect(r, (short)(L + 214), 186, (short)(L + 290), 202); }

static void draw_row(short i)
{
	Rect r; list_rect(&r);
	Rect line;
	rect(&line, (short)(r.left + 1), (short)(r.top + 2 + i * ROW), (short)(r.right - 1), (short)(r.top + 2 + (i + 1) * ROW));
	EraseRect(&line);
	Rect dot; rect(&dot, (short)(line.left + 3), (short)(line.top + 1), (short)(line.left + 12), (short)(line.top + 10));
	FrameOval(&dot);
	if (i == sel) { InsetRect(&dot, 2, 2); PaintOval(&dot); }
	small();
	if (i == sel) TextFace(1);
	str_at((short)(line.left + 15), (short)(line.top + 9), label_of(i));
	normal();
	if (i == 0 && classic_running()) dim(&line);    /* full speed is not of the period */
}
static void draw_list(void)
{
	Rect r; list_rect(&r);
	EraseRect(&r);
	FrameRect(&r);
	if (!have) return;
	for (short i = 0; i <= ncards; i++) draw_row(i);
}
static void draw_steppers(void)
{
	Rect c; clock_rect(&c);
	Rect s; scale_rect(&s);
	char t[24];
	if (!have || !sel) {
		EraseRect(&c); EraseRect(&s);
		small();
		str_at((short)(c.left + 4), (short)(c.top + 11), "(no card)");
		str_at((short)(s.left + 4), (short)(s.top + 11), "-");
		normal();
		return;
	}
	mhz(t, khz);
	stepper(&c, t, khz != own_khz(sel), 1);
	put(num(t, scale), "%");
	stepper(&s, t, 0, 1);
}
static void draw_info(void)
{
	Rect r; rect(&r, (short)(L + 204), 138, (short)(L + 296), 184);
	EraseRect(&r);
	if (!have) return;
	volatile struct accset *b = blk();
	small();
	char t[40], *p;
	short v = (short)(r.top + 9);
	if (!b->cur_card) {
		str_at(r.left, v, "Full speed: the 68k");
		str_at(r.left, (short)(v + 11), "as fast as the Pi");
		str_at(r.left, (short)(v + 22), "can take it.");
	} else {
		str_at(r.left, v, (kind_of((short)b->cur_card) & 0xff) == 0 ? "A 68000's speed" : "A 68030's speed");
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
/* a card's facts: "1990, about $695. 16 MHz 68030, FPU socket" / "Took up to 4 MB; ran up to System 7.1" */
static void facts(short i, char *a, char *b2)
{
	volatile struct card *c = card_at(i);
	char *p = num(a, c->year);
	if (c->price) { p = put(p, ", about $"); p = num(p, c->price); }
	p = put(p, ". ");
	p = mhz(p, (long)c->khz);
	p = put(p, (c->kind & 0xff) ? " 68030" : " 68000");
	put(p, (c->kind & KIND_FPU) ? ", 68882" : (c->kind & KIND_FPUOPT) ? ", FPU socket" : ", no FPU");
	p = put(b2, "Took up to ");
	p = num(p, c->ram_max_mb);
	p = put(p, " MB; ran up to System ");
	sysv(p, c->os_max);
}
static void draw_speed_status(void)
{
	Rect r; rect(&r, (short)(L + 6), 206, (short)(L + 296), 268);
	EraseRect(&r);
	small();
	volatile struct accset *b = blk();
	if (!have) {
		str_at(r.left, (short)(r.top + 10), "No Aurora68 kernel answers: this panel");
		str_at(r.left, (short)(r.top + 21), "needs kernel 0.23 or later.");
		normal();
		saved_shown = -1;
		return;
	}
	char t[80], u[80];
	if (sel) {
		facts(sel, t, u);
		TextFace(1);
		str_at(r.left, (short)(r.top + 10), label_of(sel));
		TextFace(0);
		str_at(r.left, (short)(r.top + 21), t);
		str_at(r.left, (short)(r.top + 32), u);
	} else {
		str_at(r.left, (short)(r.top + 10), "No card: the Pi's full speed, the fastest");
		str_at(r.left, (short)(r.top + 21), "68k there is (hundreds of MIPS).");
	}
	str_at(r.left, (short)(r.top + 46), b->ack_seq != seq ? "Changing card..." :
	       b->saved == 1 ? "Applied at once, and kept on the SD card." :
	       b->saved == 2 ? "Applied; the SD card cannot keep it." :
	       classic_running() ? "Memory, FPU, System: the Classic Mode page." : "A change applies at once.");
	char *p = put(t, "FPU now: ");
	p = put(p, b->cur_fpu ? "68882" : "none");
	put(p, b->cur_mmu ? ".  MMU: emulated." : ".");
	str_at(r.left, (short)(r.top + 57), t);
	normal();
	saved_shown = (short)b->saved;
	acked_shown = b->ack_seq;
}
static void draw_speed(void)
{
	small();
	TextFace(1);
	Rect c; clock_rect(&c);
	str_at(c.left, (short)(c.top - 4), "Clock");
	Rect s; scale_rect(&s);
	str_at(s.left, (short)(s.top - 4), "Calibration");
	normal();
	draw_list();
	draw_steppers();
	draw_info();
	Rect rv; revert_rect(&rv);
	button(&rv, "Revert", have);
	hline(204);
	draw_speed_status();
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
	if (!page) draw_speed_status();
}
static void choose(short i)
{
	if (i < 0 || i > ncards || i == sel) return;
	if (i == 0 && classic_running()) { SysBeep(1); return; }
	short old = sel;
	sel = i;
	khz = own_khz(i);
	if (!page) { draw_row(old); draw_row(sel); draw_steppers(); }
	send();
}
static int step(int clock, int up)
{
	if (clock) {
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
static void track_stepper(int clock, Point pt)
{
	Rect r; if (clock) clock_rect(&r); else scale_rect(&r);
	int up;
	if (pt.h < r.left + 12) up = 0;
	else if (pt.h >= r.right - 12) up = 1;
	else return;
	int changed = step(clock, up);
	draw_steppers();
	draw_arrow(&r, up, 1);
	unsigned long next = LM_TICKS + 24;           /* held: again after 24 ticks, then every 5 */
	while (StillDown()) {
		if (LM_TICKS >= next) {
			GetMouse(&pt);
			int in = pt.v >= r.top && pt.v < r.bottom && (up ? pt.h >= r.right - 12 : pt.h < r.left + 12);
			if (in && step(clock, up)) { changed = 1; draw_steppers(); draw_arrow(&r, up, 1); }
			next = LM_TICKS + 5;
		}
	}
	draw_steppers();
	if (changed) send();                          /* once, at the end: each change is also a write to the card */
}
static void revert(void)
{
	volatile struct accset *b = blk();
	short i = (short)(b->boot_card <= (unsigned long)ncards ? b->boot_card : 0);
	if (i == 0 && classic_running()) i = 1;
	short old = sel;
	sel = i;
	khz = i ? (b->boot_khz ? (long)b->boot_khz : own_khz(i)) : 0;
	scale = (long)b->boot_scale;
	if (scale < 10 || scale > 1000) scale = 100;
	draw_row(old);
	draw_row(sel);
	draw_steppers();
	send();
}
static void hit_speed(Point pt)
{
	Rect r;
	list_rect(&r);
	if (inside(pt, &r)) {
		if (pt.v >= r.top + 2) choose((short)((pt.v - r.top - 2) / ROW));
		return;
	}
	clock_rect(&r);
	if (inside(pt, &r) && sel) { track_stepper(1, pt); return; }
	scale_rect(&r);
	if (inside(pt, &r) && sel) { track_stepper(0, pt); return; }
	revert_rect(&r);
	if (inside(pt, &r) && track_button(&r)) revert();
}

/* ======== the Classic Mode page ======== */
static const unsigned long ram_steps[] = { 1, 2, 4, 5, 8, 16, 32, 64, 128 };
static const unsigned long os_value[3] = { OS_ENFORCE, OS_WARN, OS_OFF };
static unsigned long ram_shown(void) { unsigned long m = ram_max(); return w_ram && w_ram < m ? w_ram : m; }
static void p_on_rect(Rect *r) { rect(r, (short)(L + 8), 66, (short)(L + 220), 77); }
static void p_ram_rect(Rect *r) { rect(r, (short)(L + 62), 104, (short)(L + 142), 120); }
static void p_fpu_rect(Rect *r) { rect(r, (short)(L + 8), 124, (short)(L + 280), 135); }
static void p_os_rect(short i, Rect *r)
{
	static const short x[3] = { 54, 126, 180 };     /* Not started, Named, Ignored */
	rect(r, (short)(L + x[i]), 138, (short)(L + x[i] + (i == 0 ? 68 : 50)), 149);
}
static void p_feat_rect(short i, Rect *r)
{
	short col = (short)(i / 6), row = (short)(i % 6);
	rect(r, (short)(L + 8 + col * 146), (short)(176 + row * ROW), (short)(L + 8 + col * 146 + 140), (short)(176 + (row + 1) * ROW));
}
static void p_restart_rect(Rect *r) { rect(r, (short)(L + 222), 246, (short)(L + 292), 264); }

static int pending(void)                              /* the file holds something this start does not run */
{
	volatile struct accset *b = blk();
	if (!have || (b->p_flags & F_PPC)) return 0;
	if (b->s_on != b->p_on) return 1;
	if (!b->s_on) return 0;
	unsigned long s_ram = b->s_ram_mb && b->s_ram_mb < ram_max() ? b->s_ram_mb : ram_max();
	return s_ram != b->p_ram_mb || b->s_off != b->p_off || b->s_os != b->p_os ||
	       ((card_at(machine())->kind & KIND_FPUOPT) && b->s_fpu != b->p_fpu) || b->p_card != (unsigned long)machine();
}
static void p_draw_ram(void)
{
	Rect r; p_ram_rect(&r);
	char t[16];
	put(num(t, (long)ram_shown()), " MB");
	stepper(&r, t, 0, (int)w_on);
	Rect m; rect(&m, (short)(L + 148), 104, (short)(L + 296), 122);
	EraseRect(&m);
	small();
	char u[40], *p = put(u, "most with this card: ");
	p = num(p, (long)ram_max()); put(p, " MB");
	str_at(m.left, (short)(m.top + 9), u);
	normal();
}
static void p_draw_fpu(void)
{
	Rect r; p_fpu_rect(&r);
	EraseRect(&r);
	unsigned long k = card_at(machine())->kind;
	if (k & KIND_FPUOPT) {
		checkbox(r.left, r.top, "A 68882 in the card's FPU socket", (int)w_fpu, (int)w_on, 0);
	} else {
		small();
		str_at((short)(r.left + 13), (short)(r.top + 9), (k & KIND_FPU) ? "FPU: the 68882 that came with the card" :
		       (k & 0xff) ? "FPU: none (the card had no socket)" : "FPU: none (a 68000 takes none)");
		normal();
	}
}
static void p_draw_os(void)
{
	Rect r; rect(&r, (short)(L + 6), 137, (short)(L + 296), 162);
	EraseRect(&r);
	small();
	TextFace(1);
	str_at((short)(L + 8), 147, "System:");
	normal();
	static const char *const os_label[3] = { "Not started", "Named", "Ignored" };
	for (short i = 0; i < 3; i++) {
		Rect o; p_os_rect(i, &o);
		radio(o.left, o.top, os_label[i], w_os == os_value[i], (int)w_on);
	}
	volatile struct accset *b = blk();
	unsigned long limit = os_limit();
	char t[90], *p = put(t, "if newer than ");
	p = sysv(p, limit);
	if (b->p_sysversion) {
		p = put(p, ". This Mac runs ");
		p = sysv(p, b->p_sysversion);
		p = put(p, b->p_sysversion > limit ? ": too new" : ": fine");
		unsigned long ram = w_on ? ram_shown() : b->p_ram_now;
		if (b->p_sysversion >= 0x0750 && ram < 4) put(p, "; it needs 4 MB");
		else if (b->p_sysversion >= 0x0700 && ram < 2) put(p, "; it needs 2 MB");
	} else {
		put(p, ".");
	}
	small();
	str_at((short)(L + 54), 159, t);
	normal();
}
static void p_draw_feats(void)
{
	Rect r; rect(&r, (short)(L + 6), 164, (short)(L + 296), 176 + 6 * ROW);
	EraseRect(&r);
	small();
	TextFace(1);
	str_at((short)(L + 8), 173, "Leave out what the Pi adds:");
	normal();
	unsigned long flags = have ? blk()->p_flags : 0;
	for (short i = 0; i < NFEAT; i++) {
		Rect f; p_feat_rect(i, &f);
		int usable = w_on && !(i == CLS_HDMI && !(flags & F_COMPACT));
		checkbox(f.left, f.top, feat_label[i], (w_off >> i) & 1, usable, 0);
	}
}
static void p_draw_status(void)
{
	Rect r; rect(&r, (short)(L + 6), 244, (short)(L + 220), 268);
	EraseRect(&r);
	volatile struct accset *b = blk();
	small();
	const char *a = "", *c = "";
	static char t[64], u[64];
	if (!have) {
		a = "No Aurora68 kernel answers: this page";
		c = "needs kernel 0.23 or later.";
	} else if (b->p_flags & F_PPC) {
		a = "Not applied: the Pi runs a PowerPC Mac";
		c = "(mac.cpu=ppc). Classic mode is for the 68k.";
	} else if (dirty || b->pack_seq != pseq) {
		a = "Saving...";
	} else if (w_on && (w_off & CLS_BT) && (b->p_input & 1)) {
		a = "A Bluetooth keyboard or mouse is in use:";
		c = "without Bluetooth, use the Mac's ADB ones.";
	} else if (w_on && (w_off & CLS_USB) && (b->p_input & 2)) {
		a = "A USB keyboard or mouse is in use:";
		c = "without USB, use the Mac's ADB ones.";
	} else if (pending()) {
		a = (b->p_flags & F_NOCARD) || b->p_saved == 2 ? "The SD card cannot keep it." : "Kept on the SD card.";
		c = "Restart to use it: it is set as the Pi starts.";
	} else if (b->p_refused && b->p_lenient) {
		char *p = put(t, "No other startup disk: System ");
		sysv(p, b->p_refused);
		a = t;
		c = "was started all the same.";
	} else if (b->p_refused) {
		char *p = put(t, "System ");
		p = sysv(p, b->p_refused);
		put(p, " was not started: too new");
		a = t;
		p = put(u, "for this machine (");
		for (short k = 0; k < 20 && b->p_refused_disk[k]; k++) *p++ = b->p_refused_disk[k];
		put(p, ")");
		c = u;
	} else if (b->p_on) {
		a = "This start runs Classic mode.";
		c = "Turn it off here; Restart brings back the rest.";
	} else {
		a = "Off: the Mac has all the Pi gives it.";
		c = "Turn it on, then Restart.";
	}
	str_at(r.left, (short)(r.top + 9), a);
	str_at(r.left, (short)(r.top + 19), c);
	normal();
	Rect rs; p_restart_rect(&rs);
	button(&rs, "Restart", pending() && !dirty);
}
static void draw_classic(void)
{
	Rect r; p_on_rect(&r);
	checkbox(r.left, r.top, "Classic mode: this Mac as it was", (int)w_on, have && !(blk()->p_flags & F_PPC), 1);
	if (!have) { p_draw_status(); return; }
	Rect m; rect(&m, (short)(L + 6), 80, (short)(L + 296), 102);
	EraseRect(&m);
	small();
	char t[80], u[80];
	char *p = put(t, sel ? "An SE with the " : "");
	put(p, sel ? label_of(sel) : "A Macintosh SE, its own 68000");
	str_at((short)(L + 21), 89, t);
	facts(machine(), t, u);
	str_at((short)(L + 21), 100, t);
	TextFace(1);
	str_at((short)(L + 8), 115, "Memory");
	normal();
	p_draw_ram();
	p_draw_fpu();
	p_draw_os();
	p_draw_feats();
	hline(242);
	p_draw_status();
	shown_sig = 0xffffffffUL;
}

static void classic_send_later(void) { dirty = 1; dirty_at = LM_TICKS; p_draw_status(); }
static void classic_send(void)
{
	volatile struct accset *b = blk();
	dirty = 0;
	if (!have) return;
	b->preq_on = w_on;
	b->preq_ram_mb = w_ram >= ram_max() ? 0 : w_ram;
	b->preq_off = w_off;
	b->preq_os = w_os;
	b->preq_fpu = w_fpu;
	b->preq_seq = ++pseq;
	mlog("classic: on, off", (long)w_on, (long)w_off);
}
static void p_step_ram(int up)
{
	unsigned long cur = ram_shown(), m = ram_max(), nv = cur;
	short n = (short)(sizeof ram_steps / sizeof ram_steps[0]);
	if (up) {
		for (short i = 0; i < n; i++) {
			if (ram_steps[i] > cur && ram_steps[i] <= m) { nv = ram_steps[i]; break; }
		}
	} else {
		for (short i = (short)(n - 1); i >= 0; i--) {
			if (ram_steps[i] < cur) { nv = ram_steps[i]; break; }
		}
	}
	if (nv == cur) { SysBeep(1); return; }
	w_ram = nv >= m ? 0 : nv;
	p_draw_ram();
	p_draw_os();
	classic_send_later();
}
static void hit_classic(Point pt)
{
	Rect r;
	volatile struct accset *b = blk();
	p_on_rect(&r);
	if (inside(pt, &r)) {
		if (b->p_flags & F_PPC) return;
		w_on = !w_on;
		if (w_on && !b->s_on) {                     /* the defaults: everything the Pi adds but a wired port... */
			w_off = OFF_DEFAULT;
			if (b->p_input & 1) w_off &= ~CLS_BT;   /* ...and the radio a keyboard in use needs */
			if (b->p_input & 2) w_off &= ~CLS_USB;
			w_ram = 0;
			w_os = OS_ENFORCE;
			if (!sel) choose(1);                    /* full speed is not of the period */
		}
		draw_tabs();
		draw_classic();
		classic_send_later();
		return;
	}
	if (!w_on) return;
	p_ram_rect(&r);
	if (inside(pt, &r)) {
		int up = pt.h >= r.right - 12;
		if (pt.h >= r.left + 12 && !up) return;
		draw_arrow(&r, up, 1);
		p_step_ram(up);
		while (StillDown()) ;
		p_draw_ram();
		return;
	}
	p_fpu_rect(&r);
	if (inside(pt, &r) && (card_at(machine())->kind & KIND_FPUOPT)) {
		w_fpu = !w_fpu;
		p_draw_fpu();
		classic_send_later();
		return;
	}
	for (short i = 0; i < 3; i++) {
		p_os_rect(i, &r);
		if (inside(pt, &r)) { w_os = os_value[i]; p_draw_os(); classic_send_later(); return; }
	}
	for (short i = 0; i < NFEAT; i++) {
		p_feat_rect(i, &r);
		if (inside(pt, &r)) {
			if (i == CLS_HDMI && !(b->p_flags & F_COMPACT)) return;
			w_off ^= 1UL << i;
			checkbox(r.left, r.top, feat_label[i], (w_off >> i) & 1, 1, 0);
			classic_send_later();
			return;
		}
	}
	p_restart_rect(&r);
	if (inside(pt, &r) && pending() && !dirty && track_button(&r)) {
		mlog("restart for Classic mode: on, off", (long)b->s_on, (long)b->s_off);
		info(12, 0, 0);                             /* PSMB_INFO_DISPRESTART: the Pi restarts with the Mac */
		ShutDown(2);                                /* ShutDwnStart: programs quit, disks put away, then the restart */
	}
}

/* ======== the Disk page ======== */
/* the kernel's page for the drive (psmb.h struct psmb_drives, psmac_disktime.c), at window + 0x5B000 */
#define DRIVES 6
#define DRV_MAGIC 0x41364453UL                      /* 'A6DS' */
struct drv {
	char word[12];
	char label[40];
	unsigned short year, mb, seek10, t2t10, rpm, media_kbs, cache_kb, res;
};
struct drvpage {
	unsigned long magic, version, count, cur, from, bus_kbs, scale;
	unsigned long req_seq, req_drive, ack_seq, saved;
	unsigned long cmds, blocks, last_us, last_blocks, busy_pm, kbs_now;
	unsigned long board;                                /* 1 the Plus, 2 the SE, 3 another Mac */
	unsigned long res[3];
	struct drv list[DRIVES];
};
static volatile struct drvpage *dpg(void) { return (volatile struct drvpage *)(window() + 0x5B000); }
static short dhave, dcount, dsel;                   /* the page answers; its drives; 0 the Pi, 1.. a drive */
static unsigned long dseq, d_acked_shown = 0xffffffffUL, d_saved_shown = 0xffffffffUL, d_meter_shown = 0xffffffffUL;
static void d_read(void)
{
	volatile struct drvpage *d = dpg();
	dhave = d->magic == DRV_MAGIC && d->version >= 1;
	if (!dhave) return;
	dcount = (short)(d->count > DRIVES ? DRIVES : d->count);
	dsel = (short)(d->cur <= (unsigned long)dcount ? d->cur : 0);
	dseq = d->req_seq > d->ack_seq ? d->req_seq : d->ack_seq;
}
static void d_row_rect(short i, Rect *r) { rect(r, (short)(L + 8), (short)(90 + i * 13), (short)(L + 290), (short)(90 + i * 13 + ROW)); }
static const char *d_label(short i)
{
	static char t[44];
	if (i == 0) return "As fast as the Pi reads them (no waiting)";
	volatile struct drv *v = &dpg()->list[i - 1];
	short k = 0;
	for (; k < 39 && v->label[k]; k++) t[k] = v->label[k];
	t[k] = 0;
	return t;
}
static char *ms10(char *p, unsigned long tenths)    /* "19" or "6.5" */
{
	p = num(p, (long)(tenths / 10));
	if (tenths % 10) { *p++ = '.'; *p++ = (char)('0' + tenths % 10); *p = 0; }
	return p;
}
static void d_draw_facts(void)
{
	Rect r; rect(&r, (short)(L + 6), 146, (short)(L + 296), 202);
	EraseRect(&r);
	volatile struct drvpage *d = dpg();
	small();
	char t[90], *p;
	short v = 156;
	if (!dsel) {
		str_at((short)(L + 8), v, "A block in microseconds, megabytes a second: a");
		str_at((short)(L + 8), (short)(v + 11), "hundred times a drive of 1987. Programs that");
		str_at((short)(L + 8), (short)(v + 22), "load as they go (games, installers) finish at once.");
		normal();
		return;
	}
	volatile struct drv *e = &d->list[dsel - 1];
	p = put(t, "Average seek ");
	p = ms10(p, e->seek10);
	p = put(p, " ms (");
	p = ms10(p, e->t2t10);
	p = put(p, " to the next track), ");
	p = num(p, e->rpm);
	put(p, " rpm");
	str_at((short)(L + 8), v, t);
	unsigned long rate = e->media_kbs < d->bus_kbs ? e->media_kbs : d->bus_kbs;
	p = num(t, e->media_kbs);
	p = put(p, " KB/s off the platters, ");
	if (e->cache_kb) { p = num(p, e->cache_kb); put(p, " KB buffer"); } else put(p, "no buffer");
	str_at((short)(L + 8), (short)(v + 11), t);
	p = put(t, d->board == 1 ? "The Plus's SCSI" : d->board == 2 ? "The SE's SCSI" : "This Mac's SCSI");
	p = put(p, " takes ");
	p = num(p, (long)d->bus_kbs);
	p = put(p, " KB/s at most: ");
	p = num(p, (long)rate);
	put(p, " KB/s it is.");
	str_at((short)(L + 8), (short)(v + 22), t);
	/* a 400 KB file in one read, from somewhere else on the disk: the command, an average seek, half a turn, the transfer */
	unsigned long ms = 2 + e->seek10 / 10 + 30000UL / (e->rpm ? e->rpm : 3600) + 400UL * 1000 / (rate ? rate : 1);
	if (d->scale && d->scale != 100) ms = ms * d->scale / 100;
	p = put(t, "A 400 KB file takes about ");
	p = num(p, (long)(ms / 1000));
	*p++ = '.';
	p = num(p, (long)(ms % 1000 / 100));
	put(p, d->scale != 100 ? " s (scaled)." : " s; at the Pi's speed, none.");
	str_at((short)(L + 8), (short)(v + 33), t);
	normal();
}
static void d_draw_meter(void)
{
	Rect r; rect(&r, (short)(L + 6), 206, (short)(L + 296), 230);
	EraseRect(&r);
	volatile struct drvpage *d = dpg();
	small();
	char t[90], *p;
	p = put(t, "Last second: ");
	p = num(p, (long)d->kbs_now);
	p = put(p, " KB moved");
	if (dsel) { p = put(p, "; the Mac waited "); p = num(p, (long)((d->busy_pm + 5) / 10)); put(p, "% of it on the drive."); }
	else put(p, ".");
	str_at((short)(L + 8), 216, t);
	if (d->cmds && dsel) {
		p = put(t, "The last read or write: ");
		p = num(p, (long)d->last_blocks);
		p = put(p, d->last_blocks == 1 ? " block, " : " blocks, ");
		p = num(p, (long)(d->last_us / 1000));
		*p++ = '.';
		p = num(p, (long)(d->last_us % 1000 / 100));
		put(p, " ms as the drive.");
		str_at((short)(L + 8), 227, t);
	}
	normal();
	d_meter_shown = d->kbs_now ^ (d->busy_pm << 16) ^ d->cmds;
}
static void d_draw_status(void)
{
	Rect r; rect(&r, (short)(L + 6), 236, (short)(L + 296), 268);
	EraseRect(&r);
	volatile struct drvpage *d = dpg();
	small();
	if (!dhave) {
		str_at((short)(L + 8), 246, "No Aurora68 kernel answers: this page");
		str_at((short)(L + 8), 257, "needs kernel 0.23 or later.");
		normal();
		return;
	}
	str_at((short)(L + 8), 246, d->ack_seq != dseq ? "Changing..." :
	       d->saved == 1 ? "Applied at once, and kept on the SD card." :
	       d->saved == 2 ? "Applied; the SD card cannot keep it." :
	       d->from == 3 ? "Classic mode's choice: the drive of the card's time." :
	       d->from == 1 ? "As cmdline.txt says (mac.drive=)." : "A change applies at once.");
	str_at((short)(L + 8), 257, "Disk images only: USB disks and SCSI keep their pace.");
	normal();
	d_acked_shown = d->ack_seq;
	d_saved_shown = d->saved;
}
static void draw_disk(void)
{
	d_read();
	small();
	str_at((short)(L + 8), 76, "The disk images on the SD card answer as fast as the");
	str_at((short)(L + 8), 86, "Pi reads them, or as a hard disk of the time did:");
	for (short i = 0; i <= (dhave ? dcount : 0); i++) {
		Rect r; d_row_rect(i, &r);
		radio(r.left, (short)(r.top + 2), d_label(i), dhave && i == dsel, dhave);
	}
	hline(144);
	if (dhave) { d_draw_facts(); hline(204); d_draw_meter(); }
	hline(234);
	d_draw_status();
}
static void d_choose(short i)
{
	if (!dhave || i < 0 || i > dcount || i == dsel) return;
	Rect r;
	d_row_rect(dsel, &r); radio(r.left, (short)(r.top + 2), d_label(dsel), 0, 1);
	dsel = i;
	d_row_rect(dsel, &r); radio(r.left, (short)(r.top + 2), d_label(dsel), 1, 1);
	volatile struct drvpage *d = dpg();
	d->req_drive = (unsigned long)i;
	d->req_seq = ++dseq;
	mlog("disk: drive", i, 0);
	d_draw_facts();
	d_draw_status();
}
static void hit_disk(Point pt)
{
	for (short i = 0; i <= dcount; i++) {
		Rect r; d_row_rect(i, &r);
		if (inside(pt, &r)) { d_choose(i); return; }
	}
}

/* ======== the whole ======== */
static void draw_page(void)
{
	Rect r; rect(&r, (short)(L + 4), 63, (short)(L + 296), 268);
	EraseRect(&r);
	if (page == 2) draw_disk(); else if (page) draw_classic(); else draw_speed();
}
static void draw_all(void)
{
	draw_header();
	draw_page();
}
static unsigned long classic_sig(void)                 /* what the Classic Mode page shows that the kernel can change */
{
	volatile struct accset *b = blk();
	return b->p_sysversion ^ (b->p_refused << 12) ^ (b->p_lenient << 28) ^ (b->p_input << 30) ^ (b->p_saved << 24) ^
	       (b->pack_seq << 16) ^ (b->s_on << 2) ^ (b->p_on << 1) ^ (b->s_off << 4);
}
static void read_kernel(void)
{
	volatile struct accset *b = blk();
	have = b->magic == ACC_MAGIC && b->version >= 2;
	if (!have) return;
	ncards = (short)(b->cards > CARDS ? CARDS : b->cards);
	sel = (short)(b->cur_card <= (unsigned long)ncards ? b->cur_card : 0);
	khz = sel ? (long)b->cur_khz : 0;
	scale = (long)b->cur_scale;
	if (scale < 10 || scale > 1000) scale = 100;
	seq = b->req_seq > b->ack_seq ? b->req_seq : b->ack_seq;
	w_on = b->s_on; w_ram = b->s_ram_mb; w_off = b->s_off; w_os = b->s_os; w_fpu = b->s_fpu;
	pseq = b->preq_seq > b->pack_seq ? b->preq_seq : b->pack_seq;
	dirty = 0;
}

long c_cdev(long message, long item, long numItems, EventRecord *ev, void *dialog, char *base)
{
	(void)base;
	dlg = dialog;
	nitems = (short)numItems;
	SetPort(dlg);
	find_left();
	switch (message) {
	case initDev:
		read_kernel();
		page = 0;
		mlog(have ? "opened: card, kHz" : "opened: no version 2 block (an older kernel)", sel, khz);
		have_shown = have;
		return 0;
	case hitDev: {
		if (item - numItems != I_BODY) return 0;
		Point pt; GetMouse(&pt);
		for (short i = 0; i < PAGES; i++) {
			Rect t; tab_rect(i, &t);
			if (inside(pt, &t)) {
				if (i != page) { page = i; draw_all(); }
				return 0;
			}
		}
		if (page == 2) { hit_disk(pt); return 0; }
		if (!have) return 0;
		if (page) hit_classic(pt); else hit_speed(pt);
		return 0;
	}
	case keyEvtDev: {                                 /* the arrow keys move through the list; Tab changes page */
		if (!ev) return 0;
		char ch = (char)(ev->message & 0xff);
		if (ch == 9) { page = (short)((page + 1) % PAGES); draw_all(); return 0; }
		if (page == 2) {
			if (ch == 0x1E && dsel > 0) d_choose((short)(dsel - 1));
			else if (ch == 0x1F && dsel < dcount) d_choose((short)(dsel + 1));
			return 0;
		}
		if (!have || page) return 0;
		if (ch == 0x1E && sel > (classic_running() ? 1 : 0)) choose((short)(sel - 1));
		else if (ch == 0x1F && sel < ncards) choose((short)(sel + 1));
		return 0;
	}
	case nulDev: {
		volatile struct accset *b = blk();
		short h2 = b->magic == ACC_MAGIC && b->version >= 2;
		if (h2 != have_shown) { read_kernel(); have_shown = have; draw_all(); return 0; }
		if (page == 2) {
			volatile struct drvpage *d = dpg();
			short h3 = d->magic == DRV_MAGIC && d->version >= 1;
			if (h3 != dhave) { draw_page(); return 0; }
			if (!dhave) return 0;
			if (d->ack_seq != d_acked_shown || d->saved != d_saved_shown) d_draw_status();
			static unsigned long meter_tick;           /* at most twice a second: the SE draws slowly */
			if ((d->kbs_now ^ (d->busy_pm << 16) ^ d->cmds) != d_meter_shown && LM_TICKS - meter_tick >= 30) {
				meter_tick = LM_TICKS;
				d_draw_meter();
			}
			if (dirty && LM_TICKS - dirty_at >= 30) classic_send();
			return 0;
		}
		if (!have) return 0;
		if (dirty && LM_TICKS - dirty_at >= 30) { classic_send(); if (page) p_draw_status(); }
		if (page) {
			unsigned long sig = classic_sig();
			if (sig != shown_sig) { shown_sig = sig; draw_tabs(); p_draw_os(); p_draw_status(); }
			return 0;
		}
		if (b->measured != shown_measured || b->waited != shown_waited) draw_info();
		if ((short)b->saved != saved_shown || b->ack_seq != acked_shown) draw_speed_status();
		return 0;
	}
	case closeDev:
		if (dirty) classic_send();
		return 0;
	case updateDev:
		draw_all();
		return 0;
	case activDev:
	case deactivDev:
	default:
		return 0;
	}
}
