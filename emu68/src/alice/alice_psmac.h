/* SPDX-License-Identifier: GPL-2.0-only
 *
 * alice_psmac.h — what the Alice68 service modules need to know about the Macintosh build.
 *
 * History. Alice68 is the user's Raspberry Pi 4 Amiga kernel: Emu68 plus a virtual AGA chipset,
 * with the Pi's WiFi, Ethernet, Bluetooth and USB driven on a spare ARM core and handed to the
 * 68k through "boards" in shared memory. Aurora68 (the Macintosh variant of the same
 * kernel) reuses those modules as they are: the hardware does not care which 68k OS consumes the
 * frames. What differs is the plumbing, and this header plus alice_psmac.c carry all of it:
 *   - the Pi peripherals are reached through a kernel-space mapping (Alice68 maps them at
 *     0xF2000000, the Mac build at 0x3F000000 for the 68k and high up for the kernel's cores,
 *     see src/raspi/start_rpi64.c and psmac/psmac.h);
 *   - there is no Zorro autoconfig: the boards are fixed regions inside the NuBus slot-$9 window
 *     (psmac/psmb.h), announced to the Mac through the window's service table;
 *   - the 68k is interrupted by setting the board's irq flag; the Mac drivers poll from VBL
 *     tasks until the virtual slot interrupt exists (docs/07);
 *   - keyboard and mouse reports become events in an input ring the Mac side injects as ADB-style
 *     events, instead of the Amiga's virtual CIA/JOYDAT;
 *   - firmware files are preloaded by the kernel instead of handed over by the 68k.
 */
#ifndef ALICE_PSMAC_H
#define ALICE_PSMAC_H
#include <stdint.h>

/* A register address the device tree hands out (start_rpi64.c rewrites the ranges to the low
   window) moved to the kernel-space twin of that window; anything else is returned as it is. */
static inline unsigned long alice_periph_hi(unsigned long low_va)
{
    return (low_va >= 0x3f000000ul && low_va < 0x4f000000ul) ? low_va + (0xffffffe800000000ul - 0x3f000000ul) : low_va;
}
#define ALICE_PERI              0xffffffe800000000ull   /* the kernel-space mapping of the Pi peripherals (psmac/psmac.h: PSMAC_PERIPH_HI);
                                                           the low one at 0x3F000000 vanishes for a moment at every Mac MMU switch */

/* where the Alice68 boards live inside the slot-$9 window (psmb.h: 0x20000..0x7FFFF is free) */
#define ALICE_NET_WINDOW_OFF    0x20000u        /* 128 KB network board (alice_net.h layout) */
#define ALICE_USB_WINDOW_OFF    0x40000u        /* 64 KB USB pass-through board (alice68_usbpt.h) */
#define ALICE_STATUS_WINDOW_OFF 0x50000u        /* 4 KB status page (alice_status.h) */
#define ALICE_INPUT_WINDOW_OFF  0x51000u        /* 4 KB input event ring (below) */

/* Input ring: keyboard and mouse reports from USB and Bluetooth, for the Mac side to inject.
   Written by the service core, read by the Mac's input driver; head/tail count up for ever. */
#define ALICE_IN_MAGIC          0x41364949u     /* 'A6II' */
#define ALICE_IN_SLOTS          64
#define ALICE_IN_KEY            1               /* a = USB usage page/usage (boot report byte), b = 1 down / 0 up, c = modifiers */
#define ALICE_IN_MOUSE          2               /* a = dx, b = dy (signed), c = buttons */
#define ALICE_IN_WHEEL          3               /* a = wheel, b = pan */
#define ALICE_IN_MOUSEABS       4               /* a = x, b = y (global, the main screen at 0,0), c = buttons or -1: the remote (docs/13) */
#define ALICE_IN_MACKEY         5               /* a = Mac virtual key code, b = 1 down / 0 up, c = modifiers: the remote */
struct alice_input_event { uint32_t type; int32_t a, b, c; };
struct alice_input_ring {
    uint32_t magic, version, slots;
    uint32_t attached;                          /* Mac: 1 once .PiInput has opened and will take events */
    uint32_t head;                              /* service core: events put */
    uint32_t tail;                              /* Mac: events taken */
    uint32_t dropped;
    uint32_t options;                           /* service core: ALICE_IN_OPT_* (offset 28; 0 before 23 November 2026) */
    struct alice_input_event ev[ALICE_IN_SLOTS];
};
#define ALICE_IN_OPT_NOEDGE     1u              /* mac.edgejump=off: .PiInput's cursor does not jump between screens' edges (docs/10) */
#define ALICE_IN_OPT_RBCTRL     2u              /* mac.rightbutton=ctrl: the right button is a Control-click (24 November 2026) */
#define ALICE_IN_OPT_RBNONE     4u              /* mac.rightbutton=none: the right button is a plain click (default cmd: a Command-click) */
/* .PiInput's feedback (24 November 2026, docs/08 item 139): right after the ring, what the driver made of each event,
   for mac.inputtrace and the heartbeat's [INPUT] line. Written by the Mac (mac/piinput.s IN_FB), read by the kernel. */
#define ALICE_IN_FB_OFF         1056u           /* from the ring's start: sizeof (struct alice_input_ring) */
#define ALICE_IN_FB_MAGIC       0x41364946u     /* 'A6IF': .PiInput has opened (from then on the kernel leaves KeyMap alone) */
struct alice_input_fb {
    uint32_t magic;
    uint16_t mods, buttons;                     /* .PiInput's G_MODS (event-record modifier bits) and G_BUTTONS (0x8000: none yet) */
    uint16_t kmown, btnmods;                    /* the modifier bits it set in KeyMap and will clear; those the buttons held add */
    uint32_t taken;                             /* events taken */
    uint32_t res[ALICE_IN_SLOTS];               /* per ring slot: what posted << 24 (0 none) | MBState << 16 | modifiers word */
    uint32_t km[ALICE_IN_SLOTS];                /* per ring slot: the word at KeyMap+6 << 16 | kmown, after the event */
};
/* The pointer's settings (1 December 2026, docs/09 "The pointer"): in the input page after .PiInput's feedback, for
   the Aurora68 Mouse control panel. The kernel fills cur_* (what applies: cmdline.txt, then aurora68-pointer.txt on
   the card); the panel writes req_* and then bumps req_seq; the kernel applies them, saves the file, and sets ack_seq. */
#define ALICE_IN_PTR_OFF        2048u           /* from the ring's start */
#define ALICE_IN_PTR_MAGIC      0x41365054u     /* 'A6PT' */
struct alice_pointer_set {
    uint32_t magic, version;                    /* kernel: ALICE_IN_PTR_MAGIC, 1 */
    uint32_t cur_modern, cur_speed, cur_accel, cur_drag;   /* kernel: 0/1, percent, percent, pixels */
    uint32_t req_seq;                           /* Mac: bumped after req_* are written */
    uint32_t req_modern, req_speed, req_accel, req_drag;
    uint32_t ack_seq;                           /* kernel: the request applied (and saved when the card allows) */
    uint32_t saved;                             /* kernel: 1 aurora68-pointer.txt holds them, 0 not (yet), 2 cannot */
    uint32_t moves;                             /* kernel: mouse reports since the start, for the panel's activity light */
    uint32_t cur_wheel, req_wheel;              /* the scroll wheel (1 December 2026): 0 off, 1 arrow keys, 2 page keys */
    uint32_t wheels;                            /* kernel: wheel notches since the start */
};
/* The keyboards' settings (1 December 2026, docs/09 "The keyboard"), for the Aurora68 Keyboard control panel, after the
   pointer's block: the kernel's cur_* (aurora68-keyboard.txt on the card), the panel's req_* with req_seq bumped, the
   kernel's ack_seq; and what the panel's key tester shows. A map entry: from = HID page << 16 | usage (7 keyboard,
   12 consumer); to = type << 24 | modifiers << 16 | code: type 0 the key does nothing, 1 a HID keyboard usage with
   those HID modifier bits added, 2 a Mac virtual key code (the keys a PC keyboard lacks: Power, Help, Clear...),
   3 an action, code 1 volume up, 2 volume down, 3 mute (the Mac's own volume, SdVolume, since the same day's evening), 4 Aurora68
   Play's transport, code 1 play/pause, 2 next, 3 previous, 4 stop (Play watches media_seq). */
#define ALICE_IN_KBD_OFF        2560u
#define ALICE_IN_KBD_MAGIC      0x41364b42u     /* 'A6KB' */
#define ALICE_KBD_MAPS          16
#define ALICE_KBD_SWAP          1u              /* flags: Option and Command swapped (mac.altcmd=1), for a Mac layout's keyboard */
struct alice_keyboard_set {
    uint32_t magic, version;
    uint32_t cur_flags, cur_n, cur_from[ALICE_KBD_MAPS], cur_to[ALICE_KBD_MAPS];
    uint32_t req_seq, req_flags, req_n, req_from[ALICE_KBD_MAPS], req_to[ALICE_KBD_MAPS];
    uint32_t ack_seq, saved;                    /* saved: 1 on the card, 2 the card cannot */
    uint32_t last_from, last_down, last_src;    /* the last key from a keyboard on the Pi, before any mapping */
    uint32_t keys;                              /* key events since the start */
    uint32_t volume;                            /* the Pi's output level 0-16, 0x100 muted (psmac_audio.c) */
    uint32_t last_mods;                         /* the HID modifier bits held with the last key */
    uint32_t media_seq, media_code;             /* kernel: bumped at each transport key (type 4), its code: Aurora68 Play acts */
};
/* the Aurora68 Accelerator control panel (mac/accelcp, 8 December 2026; psmac/psmac_accel.c): the kernel lists its
   cards and says which runs, the panel asks for another; the kernel applies it between two 68k blocks and keeps it in
   aurora68-accel.txt. Card numbers count from 1 in list[]; 0 is no card (full speed).
   Version 2 (8 December 2026, psmac/psmac_period.c, docs/08 item 186): each card's facts (its year, the memory it
   took, the newest System it ran, its FPU) and the period machine: an SE with that card as it was, with its memory
   and its System, and without what the Pi adds (WiFi, Bluetooth, the HDMI screen...). Those are decided at the start
   (aurora68-period.txt on the card, read before cmdline.txt's options are used), so the panel's choice is for the
   next start; p_* is what this start runs, s_* what the file holds. */
#define ALICE_IN_ACC_OFF        3072u
#define ALICE_IN_ACC_MAGIC      0x41364143u     /* 'A6AC' */
#define ALICE_ACC_CARDS         12
#define ALICE_ACC_KIND_FPU      0x100u          /* kind: a 68882 came with it */
#define ALICE_ACC_KIND_FPUOPT   0x200u          /* kind: a socket for an optional 68882 */
struct alice_accel_card {
    char word[12];                              /* mac.accel=WORD, NUL-terminated */
    char label[32];                             /* for the panel's list, NUL-terminated */
    uint32_t khz;                               /* its own clock */
    uint32_t kind;                              /* 0 the compact Mac's 68000, 3 a 68030; | ALICE_ACC_KIND_* */
    uint16_t year;                              /* when it came out */
    uint16_t ram_max_mb;                        /* the most memory a Mac with it had, in MB */
    uint16_t os_max;                            /* the newest System it ran, as SysVersion: 0x0755 for 7.5.5 */
    uint16_t price;                             /* what it cost then, US dollars */
};
/* the period machine's off[] bits: what the Pi adds that a Mac of the time had not (aurora68-period.txt off=) */
#define ALICE_PER_WIFI          (1u << 0)       /* wifi=off */
#define ALICE_PER_BT            (1u << 1)       /* bt=off: Bluetooth keyboards, mice and pads too */
#define ALICE_PER_USB           (1u << 2)       /* usb=off: USB keyboards, mice, sticks and Ethernet adapters */
#define ALICE_PER_ETH           (1u << 3)       /* eth=off (Ethernet cards for the SE existed: kept by default) */
#define ALICE_PER_HDMI          (1u << 4)       /* mac.hdmi=mirror: no second screen, HDMI shows the SE's */
#define ALICE_PER_SOUND         (1u << 5)       /* mac.sndcard=off: no 16-bit stereo card */
#define ALICE_PER_HDMIAUDIO     (1u << 6)       /* mac.audio=off: the SE's own speaker only */
#define ALICE_PER_VIDEO         (1u << 7)       /* mac.video=off: no video decoder card */
#define ALICE_PER_USBDISK       (1u << 8)       /* mac.usbdisk=off */
#define ALICE_PER_EXCHANGE      (1u << 9)       /* mac.exchange=off: no Mac Exchange disk */
#define ALICE_PER_REMOTE        (1u << 10)      /* remote=off */
#define ALICE_PER_POINTER       (1u << 11)      /* mac.pointer=classic mac.wheel=off */
#define ALICE_PER_COUNT         12
#define ALICE_PER_OS_OFF        0               /* p_os, s_os: the System is not looked at */
#define ALICE_PER_OS_WARN       1               /* one too new is named in the panel and the log */
#define ALICE_PER_OS_ENFORCE    2               /* one too new is not started from (its disk is a data disk) */
struct alice_accel_set {
    uint32_t magic, version;                    /* kernel: ALICE_IN_ACC_MAGIC, 2 */
    uint32_t cards;                             /* kernel: entries in list[] */
    uint32_t cur_card, cur_khz, cur_scale;      /* kernel: what runs (card 0: full speed) */
    uint32_t cur_fpu, cur_mmu;                  /* kernel: 1 a 68882, the emulated MMU (cmdline.txt) */
    uint32_t rate;                              /* kernel: the card's 68k instructions a second, in thousands */
    uint32_t measured;                          /* kernel: those run in the last second, thousands */
    uint32_t waited;                            /* kernel: per mille of the last second spent waiting */
    uint32_t req_seq, req_card, req_khz, req_scale;     /* panel: req_khz 0 for the card's own clock */
    uint32_t ack_seq, saved;                    /* kernel: saved 1 on the card, 2 the card cannot */
    uint32_t boot_card, boot_khz, boot_scale;   /* kernel: cmdline.txt's choice (the panel's Revert); boot_khz 0 own */
    /* the period machine (version 2) */
    uint32_t p_on, p_card, p_ram_mb, p_off, p_os, p_fpu;  /* kernel: this start's (p_card as cur_card counts) */
    uint32_t p_sysversion;                      /* kernel: the running System's SysVersion, 0 not yet known */
    uint32_t p_limit;                           /* kernel: the newest System this start's machine ran (0x0755) */
    uint32_t p_refused;                         /* kernel: the SysVersion not started from since the Pi started, 0 none */
    char     p_refused_disk[32];                /* kernel: that disk image's name */
    uint32_t p_lenient;                         /* kernel: 1 no other disk could start, so it was started all the same */
    uint32_t p_input;                           /* kernel: bit 0 a Bluetooth, bit 1 a USB keyboard or mouse used */
    uint32_t p_flags;                           /* kernel: ALICE_PER_F_* */
    uint32_t p_ram_now;                         /* kernel: the Mac's memory now, MB (with or without the period machine) */
    uint32_t s_on, s_ram_mb, s_off, s_os, s_fpu;   /* kernel: what aurora68-period.txt holds (s_ram_mb 0: the most) */
    uint32_t preq_seq, preq_on, preq_ram_mb, preq_off, preq_os, preq_fpu;   /* panel: a new aurora68-period.txt */
    uint32_t pack_seq, p_saved;                 /* kernel: preq_seq taken; 1 written to the card, 2 it cannot be */
    uint32_t p_res[4];
    struct alice_accel_card list[ALICE_ACC_CARDS];
};
#define ALICE_PER_F_PPC         1u              /* mac.cpu=ppc: the period machine is not applied */
#define ALICE_PER_F_RECOVERY    2u              /* a recovery start: not applied */
#define ALICE_PER_F_NOCARD      4u              /* no writable SD card: nothing can be kept */
#define ALICE_PER_F_COMPACT     8u              /* the Pi sits in a compact Mac (mac.board=se and its kin) */
void psmac_accel_poll(volatile struct alice_accel_set *b);     /* psmac_accel.c: from core 3, every pass */
void psmac_period_poll(volatile struct alice_accel_set *b);    /* psmac_period.c: from psmac_accel_poll */

/* where an event came from (24 November 2026): each source's mouse buttons and keyboard state are kept apart and OR'd,
   and a source that goes away (a Bluetooth link down, a USB enumeration) lets go of what it held */
enum { ALICE_SRC_USB, ALICE_SRC_TEST, ALICE_SRC_BT0, ALICE_SRC_BT3 = ALICE_SRC_BT0 + 3, ALICE_SRC_REMOTE, ALICE_NSRC };
void psmac_input_from(int src, const uint8_t *addr);   /* the next reports are this source's (addr: a Bluetooth device's, or 0) */
void psmac_input_gone(int src);                 /* that source's keys and buttons let go */

void alice_net_attach(void *base);              /* alice_net.c: use this memory as the board */
void alice_net_reset(void);                     /* alice_net.c: the 68k was reset */
int  alice_fw_preload(const char *name, const uint8_t *data, uint32_t len);
void alice_status_attach(void *page);           /* alice_status.c */
void alice_net_poll(void);
void bt_pi_uart_pump(void);                 /* bt/bt_pi.c: the Bluetooth UART's FIFO into its ring (docs/21), from any long step on core 3 */
void psmac_alice_input_test(uint32_t seconds);  /* alice_psmac.c: scripted mouse and keys for the testbed */
void psmac_input_put(uint32_t type, int32_t a, int32_t b, int32_t c);   /* alice_psmac.c: one event into the ring, as given (the remote) */
int  psmac_input_attached(void);                /* .PiInput has opened and takes events */
uint32_t psmac_input_backlog(void);             /* events in the ring .PiInput has not taken */

#endif
