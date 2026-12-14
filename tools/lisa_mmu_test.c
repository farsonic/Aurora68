/* SPDX-License-Identifier: MPL-2.0
 *
 * lisa_mmu_test.c — the Lisa MMU model (emu68/src/lisa/lisa_mmu.c, docs/28-lisa.md section 6) on the host.
 *
 * Backstory (13 December 2026): the first code of the Lisa mode. Two kinds of test:
 *  - every control code, limit, page and direction against a second, deliberately different statement of the
 *    hardware: the board's own sums (page + SLIM, plus one for a stack, and whether that carries out of 8 bits;
 *    the origin added to the offset in 21 bits), where the model keeps first and last pages per segment;
 *  - the sequences a boot ROM and an operating system go through: SETUP at reset, the ROM and the registers in
 *    special I/O, loading context 0, clearing SETUP, user contexts, the supervisor's context 0, stacks, read-only
 *    segments, I/O, the 21-bit wrap, byte writes to the registers, the serial number bit.
 * And since 14 December 2026 the wide mode, which is Aurora68's and no Lisa's: the latch, the split, the 128
 * segments behind the top byte $01, and all of it gone again at the latch's off and at a reset; and from later
 * that day what a kernel with 32-bit page numbers needs past 15 MiB: the size as a word, the origins' high bits
 * as Lisa OS's own routine leaves them to be found, a stack's 16-bit sum that borrowed, and the window on all of
 * memory, with a 15 MiB kernel's use of a larger machine unchanged; and that the top byte counts in the kernel's
 * context only, never in a program's.
 * Run by tools/lisa_mmu_test.sh (and `make -C mac check`).
 */
#include "lisa_mmu.h"

#include <stdio.h>
#include <stdlib.h>

static int checks, failures;

static void check(int ok, const char *what, unsigned long a, unsigned long b)
{
    checks++;
    if (!ok) {
        failures++;
        if (failures < 30) {
            printf("FAIL %s (%lx, %lx)\n", what, a, b);
        }
    }
}

/* ---------------- the board's statement ---------------- */

static enum LisaTarget board(uint16_t sor, uint16_t slr, uint32_t logical, int write, uint32_t *out)
{
    unsigned control = (slr >> 8) & 0xf;
    unsigned mem_n = (control >> 3) & 1, io_n = (control >> 2) & 1, ro_n = (control >> 1) & 1, stk_n = control & 1;
    unsigned page = (logical >> 9) & 0xff;
    unsigned sum = page + (slr & 0xff) + ((mem_n == 0 && stk_n == 0) ? 1 : 0);
    unsigned carry = sum > 0xff;
    unsigned outside = (mem_n == 0 && stk_n == 0) ? !carry : carry;

    if (mem_n == 0 && io_n == 1) {                       /* main memory ($4-$7) */
        if (outside || (write && ro_n == 0)) {
            return LISA_BUS_ERROR;
        }
        *out = ((uint32_t)(sor & 0xfff) * 512 + (logical & 0x1ffff)) % 0x200000;
        return LISA_TO_RAM;
    }
    if (control == 0x9) {                                /* I/O space */
        if (outside) {
            return LISA_BUS_ERROR;
        }
        *out = ((uint32_t)(sor & 0xfff) * 512 + (logical & 0x1ffff)) % 0x200000;
        return LISA_TO_IO;
    }
    if (control == 0xf) {                                /* special I/O: no limit */
        unsigned sel = (logical >> 15) & 3;
        *out = sel == 0 ? (logical & 0x3fff) : logical;
        return sel == 0 ? LISA_TO_ROM : sel == 1 ? LISA_TO_MMU_REGISTER : LISA_TO_NOTHING;
    }
    return LISA_BUS_ERROR;
}

static void exhaustive(void)
{
    struct LisaMmu mmu;
    unsigned control, slim, page, write;
    unsigned long seed = 12345;

    lisaMmuInit(&mmu);
    lisaMmuControlAccess(&mmu, 0xe012);                  /* SETUP off */
    lisaMmuControlAccess(&mmu, 0xe00a);                  /* user context 1 */
    for (control = 0; control < 16; control++) {
        for (slim = 0; slim < 256; slim++) {
            uint16_t sor;
            seed = seed * 1103515245 + 12345;
            sor = (uint16_t)((seed >> 8) & 0xfff);
            lisaMmuRegisterWrite(&mmu, (37u << 17) | 0x8008, sor, 0xffff);
            lisaMmuRegisterWrite(&mmu, (37u << 17) | 0x8000, (uint16_t)(control << 8 | slim), 0xffff);
            for (page = 0; page < 256; page++) {
                for (write = 0; write < 2; write++) {
                    uint32_t a, b = 0, c = 0;
                    enum LisaTarget m, r;
                    seed = seed * 1103515245 + 12345;
                    a = (37u << 17) | (page << 9) | ((seed >> 4) & 0x1ff);
                    m = lisaMmuTranslate(&mmu, a, write, 0, &b);
                    r = board(sor, (uint16_t)(control << 8 | slim), a, write, &c);
                    check(m == r && (m == LISA_BUS_ERROR || b == c), "against the board's sums", a,
                          (unsigned long)control << 8 | slim);
                }
            }
        }
    }
}

/* ---------------- sequences ---------------- */

static uint32_t reg_addr(int segment, int origin)
{
    return ((uint32_t)segment << 17) | 0x8000 | (origin ? 8 : 0);
}

static void set_segment(struct LisaMmu *mmu, int segment, uint16_t sor, uint16_t slr)
{
    uint32_t out;
    int was_setup = mmu->setup;
    /* through translation, as the ROM and the OS do it: SETUP on, the register's address, SETUP back off.
     * The segment loaded is the address's own A23-17, so outside SETUP only segment 127's can be reached. */
    lisaMmuControlAccess(mmu, 0xe010);
    check(lisaMmuTranslate(mmu, reg_addr(segment, 1), 1, 1, &out) == LISA_TO_MMU_REGISTER, "SOR reachable",
          (unsigned long)segment, 0);
    lisaMmuRegisterWrite(mmu, out, sor, 0xffff);
    check(lisaMmuTranslate(mmu, reg_addr(segment, 0), 1, 1, &out) == LISA_TO_MMU_REGISTER, "SLR reachable",
          (unsigned long)segment, 0);
    lisaMmuRegisterWrite(mmu, out, slr, 0xffff);
    if (!was_setup) {
        lisaMmuControlAccess(mmu, 0xe012);
    }
}

static void expect(const struct LisaMmu *mmu, uint32_t a, int write, int sup, enum LisaTarget t, uint32_t to,
                   const char *what)
{
    uint32_t out = 0xdeadbeef;
    enum LisaTarget got = lisaMmuTranslate(mmu, a, write, sup, &out);
    check(got == t && (t == LISA_BUS_ERROR || out == to), what, a, (unsigned long)got << 24 | (out & 0xffffff));
}

static void sequences(void)
{
    struct LisaMmu mmu;
    int s;

    /* reset: SETUP, so the vectors and the boot program come from the ROM at any segment */
    lisaMmuInit(&mmu);
    check(mmu.setup == 1 && mmu.seg_bits == 0, "SETUP at power on", 0, 0);
    expect(&mmu, 0x000000, 0, 1, LISA_TO_ROM, 0x0000, "reset vector from the ROM");
    expect(&mmu, 0x000004, 0, 1, LISA_TO_ROM, 0x0004, "reset PC from the ROM");
    expect(&mmu, 0xfe1234, 0, 1, LISA_TO_ROM, 0x1234, "the ROM in segment 127");
    expect(&mmu, 0xfe3ffe, 0, 1, LISA_TO_ROM, 0x3ffe, "the ROM's last word");
    expect(&mmu, 0x0a8008, 0, 1, LISA_TO_MMU_REGISTER, 0x0a8008, "an SOR in SETUP");
    expect(&mmu, 0x0a9ff0, 1, 1, LISA_TO_MMU_REGISTER, 0x0a9ff0, "an SLR, mirrored");
    expect(&mmu, 0x010000, 0, 1, LISA_TO_NOTHING, 0x010000, "bit 16: nothing decoded");
    expect(&mmu, 0x004000, 0, 1, LISA_BUS_ERROR, 0, "bit 14 in SETUP: translated, and nothing is loaded yet");

    /* the manual's boot: context 0, RAM in segments 0-15, I/O in 126, special I/O in 127 */
    for (s = 0; s < 16; s++) {
        set_segment(&mmu, s, (uint16_t)(s * 256), 0x700);
    }
    set_segment(&mmu, 126, 0x000, 0x900);
    set_segment(&mmu, 127, 0x000, 0xf00);
    check(lisaMmuRegisterRead(&mmu, reg_addr(3, 1), 0) == 0x300, "SOR read back", 0, 0);
    check(lisaMmuRegisterRead(&mmu, reg_addr(3, 0), 1) == 0x8700, "SLR read back, serial bit 15", 0, 0);
    expect(&mmu, 0x005000, 0, 1, LISA_TO_RAM, 0x005000, "bit 14 in SETUP: RAM once loaded");
    check(lisaMmuControlAccess(&mmu, 0xe012) == 1 && mmu.setup == 0, "SETUP cleared at $E012", 0, 0);
    expect(&mmu, 0x001000, 0, 1, LISA_TO_RAM, 0x001000, "RAM, segment 0");
    expect(&mmu, 0x1ffffe, 1, 1, LISA_TO_RAM, 0x1ffffe, "RAM, segment 15's last word");
    expect(&mmu, 0x200000, 0, 1, LISA_BUS_ERROR, 0, "segment 16 not present");
    expect(&mmu, 0xfc0000 | 0xd241, 1, 1, LISA_TO_IO, 0xd241, "the SCC through segment 126");
    expect(&mmu, 0xfe0400, 0, 1, LISA_TO_ROM, 0x0400, "the ROM through segment 127");
    expect(&mmu, 0xfe8008, 1, 1, LISA_TO_MMU_REGISTER, 0xfe8008, "the registers through segment 127");

    /* limits: a normal segment of L pages has SLIM = 256 - L */
    set_segment(&mmu, 20, 0x040, 0x700 | (256 - 4));
    expect(&mmu, 0x280000 | 0x7fe, 1, 1, LISA_TO_RAM, 0x8000 + 0x7fe, "4 pages: page 3");
    expect(&mmu, 0x280000 | 0x800, 1, 1, LISA_BUS_ERROR, 0, "4 pages: page 4");
    set_segment(&mmu, 21, 0x040, 0x7ff);
    expect(&mmu, 0x2a0000 | 0x1fe, 0, 1, LISA_TO_RAM, 0x8000 + 0x1fe, "SLIM $FF: one page");
    expect(&mmu, 0x2a0000 | 0x200, 0, 1, LISA_BUS_ERROR, 0, "SLIM $FF: no second page");

    /* stacks grow down from the top of the segment: SLIM s leaves pages 255 - s to 255 */
    set_segment(&mmu, 22, 0x100, 0x601);
    expect(&mmu, 0x2c0000 | 0x1fffe, 1, 1, LISA_TO_RAM, (0x100 << 9) + 0x1fffe, "stack: the top word");
    expect(&mmu, 0x2c0000 | 0x1fc00, 1, 1, LISA_TO_RAM, (0x100 << 9) + 0x1fc00, "stack: page 254");
    expect(&mmu, 0x2c0000 | 0x1fbfe, 1, 1, LISA_BUS_ERROR, 0, "stack: page 253 is below it");
    set_segment(&mmu, 23, 0x100, 0x600);
    expect(&mmu, 0x2e0000 | 0x1fe00, 1, 1, LISA_TO_RAM, (0x100 << 9) + 0x1fe00, "stack SLIM 0: page 255 only");
    expect(&mmu, 0x2e0000 | 0x1fdfe, 1, 1, LISA_BUS_ERROR, 0, "stack SLIM 0: not page 254");
    set_segment(&mmu, 24, 0x100, 0x4ff);
    expect(&mmu, 0x300000, 0, 1, LISA_TO_RAM, 0x100 << 9, "read-only stack SLIM $FF: every page");
    expect(&mmu, 0x300000, 1, 1, LISA_BUS_ERROR, 0, "read-only stack: no write");

    /* read-only code */
    set_segment(&mmu, 25, 0x200, 0x500);
    expect(&mmu, 0x320010, 0, 1, LISA_TO_RAM, (0x200 << 9) + 0x10, "read-only: read");
    expect(&mmu, 0x320010, 1, 1, LISA_BUS_ERROR, 0, "read-only: write");

    /* not present, and the codes the manual calls unpredictable */
    set_segment(&mmu, 26, 0x200, 0xc00);
    expect(&mmu, 0x340000, 0, 1, LISA_BUS_ERROR, 0, "not present ($C)");
    set_segment(&mmu, 26, 0x200, 0x000);
    expect(&mmu, 0x340000, 0, 1, LISA_BUS_ERROR, 0, "code $0");

    /* I/O has a limit too; special I/O does not */
    set_segment(&mmu, 27, 0x000, 0x9ff);
    expect(&mmu, 0x3601fe, 1, 1, LISA_TO_IO, 0x1fe, "I/O, one page");
    expect(&mmu, 0x360200, 1, 1, LISA_BUS_ERROR, 0, "I/O beyond its limit");
    set_segment(&mmu, 28, 0x123, 0xfff);
    expect(&mmu, 0x381400, 0, 1, LISA_TO_ROM, 0x1400, "special I/O ignores SLIM and SOR");

    /* the adder's 21 bits */
    set_segment(&mmu, 29, 0xfff, 0x700);
    expect(&mmu, 0x3bfffe, 0, 1, LISA_TO_RAM, 0x1fdfe, "origin + offset wraps at 2 MiB");

    /* user contexts: SEG1 and SEG2 pick them; the supervisor stays in context 0 */
    lisaMmuControlAccess(&mmu, 0xe00a);
    lisaMmuControlAccess(&mmu, 0xe00e);
    check(mmu.seg_bits == 3, "SEG1 and SEG2 set: context 3", 0, 0);
    set_segment(&mmu, 0, 0x800, 0x700);                    /* goes to context 3, whatever the mode */
    expect(&mmu, 0x000100, 0, 0, LISA_TO_RAM, (0x800 << 9) + 0x100, "user: context 3's segment 0");
    expect(&mmu, 0x000100, 0, 1, LISA_TO_RAM, 0x000100, "supervisor: context 0's segment 0");
    expect(&mmu, 0x200000, 0, 0, LISA_BUS_ERROR, 0, "user: context 3 has nothing else");
    check(lisaMmuRegisterRead(&mmu, reg_addr(0, 1), 0) == 0x800, "registers read in the SEG context", 0, 0);
    lisaMmuControlAccess(&mmu, 0xe00b);                    /* odd address, either byte */
    check(mmu.seg_bits == 3, "SEG1 set again at $E00B", 0, 0);
    lisaMmuControlAccess(&mmu, 0xe008);
    check(mmu.seg_bits == 2, "SEG1 cleared at $E008: context 2", 0, 0);
    lisaMmuControlAccess(&mmu, 0xe00c);
    check(mmu.seg_bits == 0, "SEG2 cleared at $E00C", 0, 0);
    check(lisaMmuControlAccess(&mmu, 0xe014) == 0, "$E014 is not the MMU's", 0, 0);

    /* SETUP again, to load a context from RAM: code runs where bit 14 is set */
    lisaMmuControlAccess(&mmu, 0xe010);
    expect(&mmu, 0x004010, 0, 1, LISA_TO_RAM, 0x004010, "SETUP from RAM: bit 14 set runs on");
    expect(&mmu, 0x0c8008, 1, 1, LISA_TO_MMU_REGISTER, 0x0c8008, "SETUP from RAM: registers at bit 14 clear");
    lisaMmuControlAccess(&mmu, 0xe012);

    /* byte writes to a register */
    lisaMmuRegisterWrite(&mmu, reg_addr(40, 1), 0x0034, 0x00ff);
    lisaMmuRegisterWrite(&mmu, reg_addr(40, 1), 0x1200, 0xff00);
    check(lisaMmuRegisterRead(&mmu, reg_addr(40, 1), 0) == 0x234, "byte writes, 12 bits kept", 0, 0);

    /* the 68000's RESET: SETUP and context 0 again, the registers kept */
    lisaMmuControlAccess(&mmu, 0xe00a);
    lisaMmuReset(&mmu);
    check(mmu.setup == 1 && mmu.seg_bits == 0, "RESET: SETUP, SEG clear", 0, 0);
    check(lisaMmuRegisterRead(&mmu, reg_addr(3, 1), 0) == 0x300, "RESET keeps the registers", 0, 0);
}

/* ---------------- the wide mode ---------------- */

/* 14 December 2026: what Aurora68 adds for more than 2 MiB (lisa_mmu.h), as a kernel built with the memory rules
 * uses it on a 4 MiB machine: the boot ROM's segments first, then the latch, the split and the window */
static void wide(void)
{
    struct LisaMmu mmu;
    const uint32_t split = 3800, extra = 2u << 20, window = 0x01000000;
    int s;

    lisaMmuInit(&mmu);
    lisaMmuSetExtra(&mmu, extra);
    for (s = 0; s < 16; s++) {
        set_segment(&mmu, s, (uint16_t)(s * 256), 0x700);
    }
    set_segment(&mmu, 126, 0x000, 0x900);
    set_segment(&mmu, 127, 0x000, 0xf00);
    lisaMmuControlAccess(&mmu, 0xe012);

    /* the latch off: a Lisa */
    expect(&mmu, window + 0x1000, 0, 1, LISA_TO_RAM, 0x001000, "latch off: the top byte is not decoded");
    lisaMmuSplitWrite(&mmu, 0, 0x0e);
    check(mmu.split == LISA_SPLIT_NONE, "latch off: the split is not written", mmu.split, 0);
    set_segment(&mmu, 20, 0x1064, 0x700);
    check(lisaMmuRegisterRead(&mmu, reg_addr(20, 1), 0) == 0x064, "latch off: an origin keeps 12 bits", 0, 0);

    /* the latch on: the segments loaded before go on as they were */
    check(lisaMmuControlAccess(&mmu, 0xe0e2) == 1 && mmu.wide == 1, "the latch on at $E0E2", 0, 0);
    expect(&mmu, window + 0x1000, 0, 1, LISA_BUS_ERROR, 0, "latch on: segment 128 not present");
    expect(&mmu, 0xa0001000, 0, 1, LISA_TO_RAM, 0x001000, "latch on: another top byte is still ignored");
    expect(&mmu, 0x1ffffe, 1, 1, LISA_TO_RAM, 0x1ffffe, "latch on: a 12-bit origin as before");
    lisaMmuSplitWrite(&mmu, 0, (uint8_t)(split >> 8));
    lisaMmuSplitWrite(&mmu, 1, (uint8_t)split);
    check(mmu.split == split && lisaMmuSplitRead(&mmu, 0) == split >> 8 && lisaMmuSplitRead(&mmu, 1) == (split & 0xff),
          "the split written and read back", mmu.split, 0);
    expect(&mmu, 0x1ffffe, 1, 1, LISA_TO_RAM, 0x1ffffe, "a 12-bit origin knows nothing of the split");

    /* the window: segments 128 to 159 on all 4 MiB */
    for (s = 0; s < 32; s++) {
        set_segment(&mmu, 128 + s, (uint16_t)(s * 256), 0x700);
    }
    expect(&mmu, window + 0x1000, 0, 1, LISA_TO_RAM, 0x001000, "window: below the split, the page itself");
    expect(&mmu, window + (split << 9) - 2, 1, 1, LISA_TO_RAM, (split << 9) - 2, "window: the last word below");
    expect(&mmu, window + (split << 9), 1, 1, LISA_TO_RAM, 0x200000, "window: the added memory starts at the split");
    expect(&mmu, window + (split << 9) + extra - 2, 1, 1, LISA_TO_RAM, 0x3ffffe, "window: the added memory's end");
    expect(&mmu, window + (split << 9) + extra, 0, 1, LISA_TO_RAM, split << 9, "window: then the top part");
    expect(&mmu, window + 0x3ffffe, 0, 1, LISA_TO_RAM, 0x1ffffe, "window: its last word is the 2 MiB's last");
    expect(&mmu, window + 0x400000, 0, 1, LISA_BUS_ERROR, 0, "window: segment 160 not present");

    /* a program's context: the top byte is not decoded there, whatever it holds. (Later on 14 December 2026: the
       Pascal class library keeps a number in the top byte of the pointers in a class's table, 1 among them, and
       Lisa Calendar followed one into the window's segments: system error 10201.) */
    lisaMmuControlAccess(&mmu, 0xe00a);
    set_segment(&mmu, 5, 0x300, 0x700);
    expect(&mmu, window + (5u << 17) + 0x20, 0, 0, LISA_TO_RAM, (0x300u << 9) + 0x20,
           "a program: the top byte $01 is ignored as any other");
    expect(&mmu, 0xa0000000 + (5u << 17) + 0x20, 1, 0, LISA_TO_RAM, (0x300u << 9) + 0x20,
           "a program: its own segment at any top byte");
    expect(&mmu, window + (5u << 17) + 0x20, 0, 1, LISA_TO_RAM, (5u * 256u << 9) + 0x20,
           "the supervisor meanwhile: the window's segment 133");
    lisaMmuControlAccess(&mmu, 0xe008);

    /* a wide origin in one of the Lisa's segments, and a stack whose pages straddle the split */
    set_segment(&mmu, 20, 4196, 0x700);
    check(lisaMmuRegisterRead(&mmu, reg_addr(20, 1), 1) == 4196, "a wide origin reads back whole", 0, 0);
    expect(&mmu, (20u << 17) + 0x10, 0, 1, LISA_TO_RAM, 0x200000 + ((4196 - split) << 9) + 0x10, "a wide origin");
    set_segment(&mmu, 21, (uint16_t)(split - 2 + 4 - 256), 0x6fc);     /* four pages from split - 2, as a stack */
    expect(&mmu, (21u << 17) + (252u << 9), 1, 1, LISA_TO_RAM, (split - 2) << 9, "stack: its first page, below");
    expect(&mmu, (21u << 17) + (255u << 9), 1, 1, LISA_TO_RAM, 0x200000 + (1u << 9), "stack: its last, added memory");

    /* a segment of the top part: its origin is higher by the added pages */
    set_segment(&mmu, 22, (uint16_t)(split + (extra >> 9) + 50), 0x700);
    expect(&mmu, (22u << 17) + 0x10, 0, 1, LISA_TO_RAM, ((split + 50) << 9) + 0x10, "top part: the 2 MiB's own page");

    /* the latch off again, by the write or by a reset: 12 bits everywhere, the split forgotten; a segment of the
       top part stays on its page */
    lisaMmuControlAccess(&mmu, 0xe0e0);
    check(mmu.wide == 0 && mmu.split == LISA_SPLIT_NONE, "the latch off at $E0E0", mmu.split, 0);
    check(lisaMmuRegisterRead(&mmu, reg_addr(20, 1), 0) == (4196 & 0xfff), "latch off: 12 bits again", 0, 0);
    expect(&mmu, (20u << 17) + 0x10, 0, 1, LISA_TO_RAM, (100u << 9) + 0x10, "latch off: within 2 MiB");
    check(lisaMmuRegisterRead(&mmu, reg_addr(22, 1), 0) == split + 50, "latch off: the top part's origin folded back",
          lisaMmuRegisterRead(&mmu, reg_addr(22, 1), 0), 0);
    expect(&mmu, (22u << 17) + 0x10, 0, 1, LISA_TO_RAM, ((split + 50) << 9) + 0x10, "latch off: the top part stays");
    lisaMmuControlAccess(&mmu, 0xe0e2);
    set_segment(&mmu, 20, 4196, 0x700);
    lisaMmuReset(&mmu);
    check(mmu.wide == 0 && lisaMmuRegisterRead(&mmu, reg_addr(20, 1), 0) == (4196 & 0xfff), "RESET: the latch off",
          0, 0);
}

/* 14 December 2026, later: the same on a machine with 15 MiB, the most the kernel's rules take (Lisa OS keeps
 * page numbers in 16 signed bits). The window's 120 segments, origins past 16,384 pages, and the top part
 * 26,624 pages up */
static void wideFifteen(uint32_t machine)
{
    struct LisaMmu mmu;
    const uint32_t split = 3800, extra = 13u << 20, window = 0x01000000, all = 15u << 20;
    int s;

    lisaMmuInit(&mmu);
    lisaMmuSetExtra(&mmu, machine - LISA_BASE_BYTES);
    check(lisaMmuSizeByte(&mmu) == 120, "15 MiB: the size byte says 120 segments on any larger machine", machine, 0);
    lisaMmuControlAccess(&mmu, 0xe012);
    lisaMmuControlAccess(&mmu, 0xe0e2);
    lisaMmuSplitWrite(&mmu, 0, (uint8_t)(split >> 8));
    lisaMmuSplitWrite(&mmu, 1, (uint8_t)split);
    for (s = 0; s < 120; s++) {
        set_segment(&mmu, 128 + s, (uint16_t)(s * 256), 0x700);
    }
    check(lisaMmuRegisterRead(&mmu, reg_addr(128 + 119, 1), 1) == 119 * 256, "15 MiB: the last origin reads back whole",
          0, 0);
    expect(&mmu, window + (split << 9) - 2, 1, 1, LISA_TO_RAM, (split << 9) - 2, "15 MiB: the last word below the split");
    expect(&mmu, window + (split << 9), 1, 1, LISA_TO_RAM, 0x200000, "15 MiB: the added memory starts at the split");
    expect(&mmu, window + (8u << 20), 1, 1, LISA_TO_RAM, 0x200000 + (8u << 20) - (split << 9), "15 MiB: past 8 MiB");
    expect(&mmu, window + (split << 9) + extra - 2, 1, 1, LISA_TO_RAM, all - 2, "15 MiB: the added memory's end");
    expect(&mmu, window + (split << 9) + extra, 0, 1, LISA_TO_RAM, split << 9, "15 MiB: then the top part");
    expect(&mmu, window + all - 2, 0, 1, LISA_TO_RAM, 0x1ffffe, "15 MiB: the window's last word is the 2 MiB's last");
    expect(&mmu, window + all, 0, 1, LISA_BUS_ERROR, 0, "15 MiB: segment 248 not present");
    set_segment(&mmu, 22, (uint16_t)(split + (extra >> 9) + 50), 0x700);
    expect(&mmu, (22u << 17) + 0x10, 0, 1, LISA_TO_RAM, ((split + 50) << 9) + 0x10, "15 MiB: a segment of the top part");
    lisaMmuControlAccess(&mmu, 0xe0e0);
    check(lisaMmuRegisterRead(&mmu, reg_addr(22, 1), 0) == split + 50, "15 MiB: latch off, the top part folded back",
          lisaMmuRegisterRead(&mmu, reg_addr(22, 1), 0), 0);
}

/* ---------------- past 15 MiB ---------------- */

/* where a page number is in the RAM, said the other way round from the model: the RAM is the 2 MiB and then the
 * added memory, and the page numbers have the added memory in the middle */
static uint32_t ramOfPage(uint32_t page, uint32_t split, uint32_t taken)
{
    if (page < split) {
        return page << 9;
    }
    if (page < split + (taken >> 9)) {
        return LISA_BASE_BYTES + ((page - split) << 9);
    }
    return (page - (taken >> 9)) << 9;
}

/* a segment as the boot loader's routine programs it for Lisa OS, from the table entry (origin in 16 bits, the
 * pages, the access) and after the kernel has written the origin's high bits: the limit first, then the origin;
 * a stack's origin is origin + pages - 256 summed in 16 bits and its limit pages - 1, any other's limit -pages */
static void loaderSegment(struct LisaMmu *mmu, int context, int segment, uint32_t origin, unsigned pages, unsigned access)
{
    uint16_t sor = (uint16_t)origin, slr;
    uint32_t out;
    uint8_t seg_bits = mmu->seg_bits;

    lisaMmuHighWrite(mmu, (uint32_t)(context * 128 + segment) * 2, 0xff);       /* the even byte holds nothing */
    lisaMmuHighWrite(mmu, (uint32_t)(context * 128 + segment) * 2 + 1, (uint8_t)(origin >> 16));
    if (access == 6) {
        sor = (uint16_t)(sor + pages - 0x100);
        slr = (uint16_t)(0x600 | ((pages - 1) & 0xff));
    } else {
        slr = (uint16_t)(access << 8 | ((0x100 - pages) & 0xff));
    }
    mmu->seg_bits = (uint8_t)context;
    lisaMmuControlAccess(mmu, 0xe010);
    check(lisaMmuTranslate(mmu, reg_addr(segment, 0), 1, 1, &out) == LISA_TO_MMU_REGISTER, "loader: limit reachable", 0, 0);
    lisaMmuRegisterWrite(mmu, out, slr, 0xffff);
    check(lisaMmuTranslate(mmu, reg_addr(segment, 1), 1, 1, &out) == LISA_TO_MMU_REGISTER, "loader: origin reachable", 0, 0);
    lisaMmuRegisterWrite(mmu, out, sor, 0xffff);
    lisaMmuControlAccess(mmu, 0xe012);
    mmu->seg_bits = seg_bits;
}

/* 14 December 2026, later still: a machine of `machine` bytes of which a kernel with 32-bit page numbers takes
 * `taken_all` (tools/lisa/edits/mem128.edits) */
static void wideLarge(uint32_t machine, uint32_t taken_all)
{
    struct LisaMmu mmu;
    const uint32_t split = 3800, window = LISA_WINDOW, taken = taken_all - LISA_BASE_BYTES;
    const uint32_t pages = taken_all >> 9, old = (15u << 20) - LISA_BASE_BYTES;
    uint32_t origin, k, out;
    unsigned length;

    lisaMmuInit(&mmu);
    lisaMmuSetExtra(&mmu, machine - LISA_BASE_BYTES);
    lisaMmuControlAccess(&mmu, 0xe012);
    check((uint32_t)(lisaMmuSizeRead(&mmu, 0) << 8 | lisaMmuSizeRead(&mmu, 1)) == machine >> 17, "the size word", machine, 0);
    check(lisaMmuSizeByte(&mmu) == (machine >> 17 < 120 ? machine >> 17 : 120), "the size byte stops at 120", machine, 0);

    /* nothing is taken with the latch off, nor a size that is not there */
    lisaMmuSizeWrite(&mmu, 0, (uint8_t)(taken_all >> 25));
    lisaMmuSizeWrite(&mmu, 1, (uint8_t)(taken_all >> 17));
    lisaMmuHighWrite(&mmu, 41, 3);
    check(mmu.window == 0 && lisaMmuHighRead(&mmu, 41) == 0, "latch off: no size taken, no high bits kept", mmu.window, 0);
    lisaMmuControlAccess(&mmu, 0xe0e2);
    check(mmu.taken == (machine - LISA_BASE_BYTES < old ? machine - LISA_BASE_BYTES : old) && mmu.window == 0,
          "latch on: 15 MiB at most until a size is taken", mmu.taken, 0);
    expect(&mmu, window + 0x1000, 0, 1, LISA_BUS_ERROR, 0, "no size taken: no window, segment 128 not present");
    lisaMmuSizeWrite(&mmu, 0, (uint8_t)(((machine >> 17) + 1) >> 8));
    lisaMmuSizeWrite(&mmu, 1, (uint8_t)((machine >> 17) + 1));
    check(mmu.window == 0, "a size larger than the machine is not taken", mmu.window, 0);
    lisaMmuSizeWrite(&mmu, 0, 0);
    lisaMmuSizeWrite(&mmu, 1, 16);
    check(mmu.window == 0, "a size of 2 MiB is not taken", mmu.window, 0);
    lisaMmuSizeWrite(&mmu, 0, (uint8_t)(taken_all >> 25));
    lisaMmuSizeWrite(&mmu, 1, (uint8_t)(taken_all >> 17));
    check(mmu.taken == taken && mmu.window == taken_all, "the size taken", mmu.taken, mmu.window);
    lisaMmuSplitWrite(&mmu, 0, (uint8_t)(split >> 8));
    lisaMmuSplitWrite(&mmu, 1, (uint8_t)split);

    /* the window: every page of it, the word at a different place in each */
    for (k = 0; k < pages; k++) {
        uint32_t at = (k * 2) & 0x1fe;
        enum LisaTarget got = lisaMmuTranslate(&mmu, window + (k << 9) + at, 1, 1, &out);

        check(got == LISA_TO_RAM && out == ramOfPage(k, split, taken) + at && out < taken_all, "window: a page", k, out);
    }
    expect(&mmu, window + taken_all - 2, 0, 1, LISA_TO_RAM, LISA_BASE_BYTES - 2, "window: its last word is the 2 MiB's last");
    /* context 0 only, and not in setup mode: elsewhere, and past its end, the address decodes as before */
    lisaMmuControlAccess(&mmu, 0xe00a);
    expect(&mmu, window + 0x1000, 0, 0, LISA_BUS_ERROR, 0, "window: not in a user context");
    expect(&mmu, window + 0x1000, 0, 1, LISA_TO_RAM, 0x1000, "window: the supervisor's from any context");
    lisaMmuControlAccess(&mmu, 0xe008);
    expect(&mmu, window + 0x1000, 0, 0, LISA_TO_RAM, 0x1000, "window: context 0 in user mode");
    lisaMmuControlAccess(&mmu, 0xe010);
    expect(&mmu, window + 0x1000, 0, 1, LISA_TO_ROM, 0x1000, "window: not in setup mode (the ROM)");
    expect(&mmu, window + reg_addr(3, 1), 1, 1, LISA_TO_MMU_REGISTER, 0x1000000 + reg_addr(3, 1),
           "window: not in setup mode (segment 131's origin)");
    lisaMmuControlAccess(&mmu, 0xe012);
    set_segment(&mmu, 5, 0x500, 0x700);
    if (taken_all >> 24 != 0) {
        expect(&mmu, ((window + taken_all + 0xffffff) & 0xff000000u) + (5u << 17) + 0x20, 0, 1, LISA_TO_RAM,
               ramOfPage(0x500, split, taken) + 0x20, "past the window: 24 bits, as any top byte");
    } else {
        expect(&mmu, window + taken_all, 0, 1, LISA_BUS_ERROR, 0, "past the window: the segments of $01xxxxxx");
    }
    expect(&mmu, 0xa0000000u + (5u << 17) + 0x20, 0, 1, LISA_TO_RAM, ramOfPage(0x500, split, taken) + 0x20,
           "a program's top byte is still ignored");

    /* origins of more than 16 bits, as Lisa OS's routine programs them: plain segments first */
    for (origin = 0; origin + 256 <= pages; origin += 6997) {
        loaderSegment(&mmu, 0, 30, origin, 256, 7);
        check(lisaMmuRegisterRead(&mmu, reg_addr(30, 1), 0) == (origin & 0xffff) &&
              lisaMmuHighRead(&mmu, 61) == origin >> 16 && lisaMmuHighRead(&mmu, 60) == 0,
              "an origin's 16 bits and its high bits read back", origin, 0);
        for (k = 0; k < 256; k += 51) {
            expect(&mmu, (30u << 17) + (k << 9) + 6, 1, 1, LISA_TO_RAM, ramOfPage(origin + k, split, taken) + 6,
                   "an origin past 16 bits");
        }
    }
    /* stacks of every length where the 16-bit sum borrows and where it does not: around each multiple of 65,536
       pages, and at the bottom of memory with nothing above the 16 bits */
    for (origin = 0; origin + 256 <= pages; origin += 0x10000) {
        uint32_t near;

        for (near = origin > 300 ? origin - 300 : 0; near < origin + 300 && near + 256 <= pages; near += 7) {
            for (length = 1; length <= 256; length += (length < 4 || length > 252) ? 1 : 37) {
                loaderSegment(&mmu, 0, 31, near, length, 6);
                expect(&mmu, (31u << 17) + ((256 - length) << 9) + 2, 1, 1, LISA_TO_RAM, ramOfPage(near, split, taken) + 2,
                       "stack: its first page");
                expect(&mmu, (31u << 17) + (255u << 9) + 2, 1, 1, LISA_TO_RAM,
                       ramOfPage(near + length - 1, split, taken) + 2, "stack: its last page");
                if (length < 256) {
                    expect(&mmu, (31u << 17) + ((255 - length) << 9), 1, 1, LISA_BUS_ERROR, 0, "stack: the page below");
                }
            }
        }
    }
    /* each context has its own entries, 128 after one another */
    loaderSegment(&mmu, 2, 40, pages - 256, 256, 7);
    check(lisaMmuHighRead(&mmu, (2 * 128 + 40) * 2 + 1) == (pages - 256) >> 16 && lisaMmuHighRead(&mmu, 81) == 0,
          "context 2's entry", lisaMmuHighRead(&mmu, (2 * 128 + 40) * 2 + 1), 0);
    lisaMmuControlAccess(&mmu, 0xe00e);
    expect(&mmu, (40u << 17) + 0x10, 0, 0, LISA_TO_RAM, ramOfPage(pages - 256, split, taken) + 0x10, "context 2's segment");
    expect(&mmu, (40u << 17) + 0x10, 0, 1, LISA_BUS_ERROR, 0, "and not context 0's");
    lisaMmuControlAccess(&mmu, 0xe00c);

    /* a segment of the top part, and the latch off: 12 bits, on the page of the 2 MiB it showed; the size taken,
       the window and the high bits forgotten */
    loaderSegment(&mmu, 0, 22, split + (taken >> 9) + 50, 256, 7);
    expect(&mmu, (22u << 17) + 0x10, 0, 1, LISA_TO_RAM, ((split + 50) << 9) + 0x10, "top part: the 2 MiB's own page");
    lisaMmuControlAccess(&mmu, 0xe0e0);
    check(lisaMmuRegisterRead(&mmu, reg_addr(22, 1), 0) == split + 50, "latch off: the top part's origin folded back",
          lisaMmuRegisterRead(&mmu, reg_addr(22, 1), 0), 0);
    expect(&mmu, (22u << 17) + 0x10, 0, 1, LISA_TO_RAM, ((split + 50) << 9) + 0x10, "latch off: the top part stays");
    check(mmu.window == 0 && lisaMmuHighRead(&mmu, 45) == 0 && mmu.taken <= old, "latch off: as before a size was taken",
          mmu.window, mmu.taken);
    expect(&mmu, window + (5u << 17) + 0x20, 0, 1, LISA_TO_RAM, (0x500u << 9) + 0x20, "latch off: no window");
}

int main(void)
{
    exhaustive();
    sequences();
    wide();
    wideFifteen(15u << 20);
    wideFifteen(16u << 20);
    wideFifteen(128u << 20);
    wideLarge(8u << 20, 8u << 20);
    wideLarge(16u << 20, 16u << 20);
    wideLarge(32u << 20, 32u << 20);
    wideLarge(64u << 20, 64u << 20);
    wideLarge(128u << 20, 128u << 20);
    wideLarge(128u << 20, 40u << 20);
    printf("lisa_mmu_test: %d checks, %d failures\n", checks, failures);
    return failures != 0;
}
