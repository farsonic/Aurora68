/* SPDX-License-Identifier: MPL-2.0
 *
 * psmac_native.h — native ARM calls from the Macintosh (13 December 2026, docs/08 item 192, sdk/native/README.md).
 *
 * A Mac program hands the kernel a block of AArch64 code (an "ARM image", built with sdk/native) and calls into it;
 * the code runs on core 0, the 68k's own core, while the 68k waits for its answer. The Mac reaches the kernel through
 * one page of the slot-9 window (psmb.h, PSMB_OFF_NATIVE) that the kernel leaves unmapped, so that every access to it
 * traps to core 0: at $F905F000 in 32-bit mode and $0095F000 in 24-bit mode (the window's 24-bit alias).
 *
 * The Mac writes the address of a parameter block (struct a68n_block, 68k logical, either mode) to A68N_REG_CALL; the
 * kernel carries out the block's operation before the write completes and leaves its answer in the block. Everything
 * is big-endian, the 68k's order and the kernel's. This header is the kernel's copy of the interface; the Mac's is
 * sdk/native/a68native.h and the ARM code's sdk/native/a68arm.h (keep the three in step: the static asserts here and
 * in a68native.h check the sizes).
 */
#ifndef PSMAC_NATIVE_H
#define PSMAC_NATIVE_H
#include <stdint.h>

/* the page's registers (offsets in the page) */
#define A68N_REG_CALL     0x00u     /* W32: the address of a parameter block; the operation is done when the write returns */
#define A68N_REG_ID       0x04u     /* R32: A68N_MAGIC */
#define A68N_REG_VERSION  0x08u     /* R32: A68N_VERSION */
#define A68N_REG_STATUS   0x0Cu     /* R32: the last operation's status (signed) */

#define A68N_MAGIC        0x4136384Eu   /* 'A68N': a parameter block's first long, and the ID register */
#define A68N_VERSION      3u        /* 2: images run at EL0, A68N_E_TIMEOUT (item 193); 3: asks, A68N_OP_RESUME (item 195) */

/* operations (struct a68n_block.op) */
#define A68N_OP_INFO      0u        /* arg[0..2] <- version, images loaded, bytes of images; result <- flags (A68N_INFO_*) */
#define A68N_OP_LOAD      1u        /* arg[0] = the image's address, arg[1] = its length -> handle */
#define A68N_OP_CALL      2u        /* handle, sel, arg[0..5] -> result (64 bits), time_us */
#define A68N_OP_FREE      3u        /* handle */
#define A68N_OP_RESUME    4u        /* handle, arg[0] = the answer to the image's ask -> as CALL */

#define A68N_INFO_ON      1u        /* calls are allowed now (not in Classic Mode) */

/* status (struct a68n_block.status) */
#define A68N_ASKS          1        /* CALL or RESUME: the ARM code asks the Mac something (env->ask) and waits for
                                       RESUME: result_lo = its code, arg[0..4] = its arguments */
#define A68N_OK            0
#define A68N_SLICED        2        /* the Lisa mode's own, never in a program's block (15 December 2026): the call
                                       ran its slice and was set aside (psmac_native_block_sliced, psmac_native_more) */
#define A68N_E_BLOCK      -1        /* the block is not in RAM, or its magic is wrong */
#define A68N_E_OP         -2        /* an operation this kernel does not know */
#define A68N_E_MEMORY     -3        /* no room for the image (or too many images) */
#define A68N_E_IMAGE      -4        /* not an ARM image, or a damaged one */
#define A68N_E_HANDLE     -5        /* no such image */
#define A68N_E_FAULT      -6        /* the ARM code stopped with an exception (a bad address, mostly): see the Pi's log */
#define A68N_E_OFF        -7        /* native calls are off: Classic Mode, mac.native=off or mac.mmu=full */
#define A68N_E_ADDRESS    -8        /* the image is not in RAM */
#define A68N_E_TIMEOUT    -9        /* the ARM code ran longer than mac.native.limit (2 s unless set) and was stopped */
#define A68N_E_STATE     -10        /* RESUME: no call of this image is waiting for an answer */

/* the parameter block, 64 bytes, anywhere in the Mac's RAM */
struct a68n_block {
    uint32_t magic;       /* A68N_MAGIC */
    uint16_t op;          /* A68N_OP_* */
    int16_t  status;      /* <- A68N_OK or A68N_E_* */
    uint32_t handle;      /* <- LOAD; -> CALL, FREE */
    uint32_t sel;         /* -> CALL: the image's own selector, its second argument */
    uint32_t arg[6];      /* -> CALL: the arguments; LOAD: arg[0] address, arg[1] length; <- INFO */
    uint32_t result_hi;   /* <- CALL: the 64-bit result */
    uint32_t result_lo;
    uint32_t time_us;     /* <- CALL: how long the ARM code ran */
    uint32_t reserved[3];
};
_Static_assert(sizeof(struct a68n_block) == 64, "struct a68n_block is 64 bytes");

/* the ARM image (an 'ARMc' resource, or any block of memory): this header, then the code and data linked at 0 */
#define A68N_IMAGE_MAGIC  0x41363841u   /* 'A68A' */
struct a68n_image {
    uint32_t magic;       /* A68N_IMAGE_MAGIC */
    uint16_t version;     /* 1 */
    uint16_t header;      /* sizeof(struct a68n_image): the image's bytes start here */
    uint32_t entry;       /* the entry point, from the first byte after the header (the image links at 0) */
    uint32_t size;        /* bytes of code and data after the header */
    uint32_t bss;         /* zeroed bytes after them */
    uint32_t relocs;      /* the number of 64-bit absolute addresses to move (offsets after the image's bytes, 4 each) */
    uint32_t flags;       /* A68N_IMAGE_PRIVATE or 0 */
    uint32_t crc;         /* CRC-32 of the bytes after the header, relocations included */
};
_Static_assert(sizeof(struct a68n_image) == 32, "struct a68n_image is 32 bytes");
#define A68N_IMAGE_PRIVATE 1u       /* a copy of its own at every LOAD (zeroed BSS), never shared with an earlier one */

/* what the ARM code is given (its first argument). Grows at the end only; version says how far. */
struct a68n_env {
    uint32_t version;                             /* 2 (ask added) */
    uint32_t mac_ram;                             /* bytes of the Mac's RAM */
    void     (*log)(const char *fmt, ...);        /* a line to the Pi's log (printf's formats, kprintf) */
    uint64_t (*micros)(void);                     /* microseconds since the Pi started */
    void    *(*mac_ptr)(uint32_t addr, uint32_t len);   /* the Mac's logical address as a pointer, if all len bytes are RAM; 0 if not */
    uint32_t (*ask)(uint32_t code, uint32_t a0, uint32_t a1, uint32_t a2, uint32_t a3, uint32_t a4);
                                                  /* version 2: stop, let the Mac do something (the call answers A68N_ASKS),
                                                     go on when it RESUMEs; returns the Mac's answer, 0xffffffff if
                                                     another image's call is already waiting */
};

/* 14 December 2026: the Lisa mode (psmac_lisa.c). A Lisa program's block reaches the kernel through the Lisa's
   information call (emu68/src/lisa/lisa_board.h, LISA_CALL_NATIVE) and comes here already copied; the images are the
   same and run the same way. The Lisa's memory is not the 68k map EL0 sees on the Macintosh: the Lisa's own MMU is
   emulated, so its RAM is mapped once for EL0 (psmac_native_guest_map, not executable) and the Lisa mode says where
   a program's address is in it. copy answers 0 when done, as psmac_mac_copy does; ptr answers EL0's pointer for
   len bytes at a program's address, or 0 when they are not RAM in one run. */
struct psmac_native_guest {
    int      (*copy)(uint32_t logical, void *buf, uint32_t len, int to_guest);
    uint64_t (*ptr)(uint32_t addr, uint32_t len);
    uint32_t ram;                               /* bytes of the guest's RAM: the image's env->mac_ram */
};
void psmac_native_guest_set(const struct psmac_native_guest *g, int on, uint32_t limit_ms);
uint64_t psmac_native_guest_map(uintptr_t phys, uint32_t bytes);
int  psmac_native_block(struct a68n_block *b);  /* the block's operation done; its status */
int  psmac_native_block_sliced(struct a68n_block *b, int may_slice);   /* the same; a call may answer A68N_SLICED */
int  psmac_native_more(struct a68n_block *b);   /* the next slice of the call set aside: as CALL, or A68N_SLICED */
void psmac_native_drop(void);                   /* forget the call set aside */
void psmac_native_slice_set(uint32_t ms);       /* lisa.native.slice: a slice's ms, 0 none */
uint32_t psmac_native_run_us(void);             /* the last operation's time in ARM code */
void psmac_native_selftest(uint32_t rounds);   /* lisa.native.selftest: the slices checked with real ARM code */

/* the kernel side (psmac_native.c) */
int  psmac_native_enabled(void);                /* calls are taken now */
int  psmac_native_present(void);                /* the Mac is told they exist (the panel may have them off) */
uint32_t psmac_native_state(void);              /* ALICE_NAT_* for the Accelerator panel */
uint64_t psmac_native_stats(uint32_t *calls);   /* us in ARM code since boot (the running call's too), calls */
int  psmac_native_access(uint32_t addr, int size, int write, uint32_t data, uint32_t *val);
int  psmac_native_fault(uint64_t vector, uint64_t esr, uint64_t far, uint64_t elr, uint64_t *ctx);
void psmac_native_watch(void);

#endif
