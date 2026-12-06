// SPDX-License-Identifier: MPL-2.0
/*
    Aurora68 on macOS, phase 1 (docs/native/01-plan.md): Emu68's 68k translator as a program.

    This is the driver. It is built freestanding, with the kernel's own flags and its own support.c
    (kprintf, memcpy, the TLSF allocator), so that the translator runs exactly as it does in the kernel.
    The only difference is what is underneath: Linux system calls instead of the Pi. It is built twice
    by tools/emu68host/Makefile, big-endian (as the kernel is) and little-endian (as a Mac process is), and
    the two must emit the same AArch64 code for the same 68k code.

    Usage:  emu68-hosted FILE LOADADDR PC [PC...]
            FILE is a flat 68k binary, loaded at LOADADDR (hex). Each PC (hex) is translated as one block,
            and the block's AArch64 words are written to standard output, one per line, as the CPU reads
            them (the first byte in memory is the low byte).

    Phase 1a only translates. Running the code comes next (the guest base register in the emitted code, the
    byte swaps of its loads and stores).
*/

#include <stdint.h>
#include <stdarg.h>
#include "support.h"
#include "tlsf.h"
#include "M68k.h"
#include "cache.h"
#include "config.h"
#include "hosted.h"
#include "hosted_emit.h"
#include "globals.h"

/* ---- Linux system calls (AArch64: the number in x8, the result in x0) ---- */

static long host_syscall6(long n, long a, long b, long c, long d, long e, long f)
{
    register long x8 asm("x8") = n;
    register long x0 asm("x0") = a;
    register long x1 asm("x1") = b;
    register long x2 asm("x2") = c;
    register long x3 asm("x3") = d;
    register long x4 asm("x4") = e;
    register long x5 asm("x5") = f;
    asm volatile("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5) : "memory", "cc");
    return x0;
}

#define SYS_openat      56
#define SYS_close       57
#define SYS_read        63
#define SYS_write       64
#define SYS_exit_group  94
#define SYS_mmap        222

#define HOST_AT_FDCWD   -100
#define HOST_PROT_RW    3
#define HOST_PROT_RWX   7
#define HOST_MAP_PRIVATE_ANON_NORESERVE 0x4022  /* MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE */
#define HOST_MAP_PRIVATE_ANON       0x22

static void host_exit(int code) { host_syscall6(SYS_exit_group, code, 0, 0, 0, 0, 0); for (;;) { } }

static void out_flush(int fd);
void __attribute__((noreturn)) host_exit_now(int code)
{
    out_flush(1);
    host_exit(code);
    for (;;) { }
}

static void host_write(int fd, const char *buf, long len)
{
    while (len > 0) {
        long n = host_syscall6(SYS_write, fd, (long)buf, len, 0, 0, 0);
        if (n <= 0)
            return;
        buf += n;
        len -= n;
    }
}

static void *host_mmap(uintptr_t addr, uintptr_t size, int prot, int flags)
{
    long r = host_syscall6(SYS_mmap, (long)addr, (long)size, prot, flags, -1, 0);
    if (r < 0 && r > -4096)
        return NULL;
    return (void *)r;
}

/* ---- kprintf: the kernel's formatter (support.c), into a line buffer written to standard error ---- */

static char out_buf[4096];
static int out_len;

static void out_flush(int fd)
{
    host_write(fd, out_buf, out_len);
    out_len = 0;
}

static void out_putc(void *data, char c)
{
    int fd = (int)(intptr_t)data;
    out_buf[out_len++] = c;
    if (c == '\n' || out_len == sizeof(out_buf))
        out_flush(fd);
}

void vkprintf(const char *format, va_list args)
{
    vkprintf_pc(out_putc, (void *)2, format, args);
}

void kprintf(const char *format, ...)
{
    va_list v;
    va_start(v, format);
    vkprintf(format, v);
    va_end(v);
}

static void outf(const char *format, ...)
{
    va_list v;
    va_start(v, format);
    vkprintf_pc(out_putc, (void *)1, format, v);
    va_end(v);
}

/* ---- the kernel's heaps ---- */

extern void *tlsf;
extern void *jit_tlsf;
struct M68KState *__m68k_state;

/* hosted.h: where the 68k's address 0 is in this process (host_main). */
uintptr_t emu68_guest_base;
extern uint32_t EPOCH;

#define HOST_HEAP_SIZE  (16u << 20)
#define HOST_JIT_SIZE   (16u << 20)

/* ---- options: mac.x=y on the command line, as the Pi reads them from cmdline.txt (psmac_bus.c) ---- */

#define HOST_MAX_OPTIONS 64
static const char *host_options[HOST_MAX_OPTIONS];
static int host_option_count;

const char *psmac_option(const char *key)
{
    const char *found = NULL;
    for (int i = 0; i < host_option_count; i++) {
        const char *o = host_options[i];
        int k = 0;
        while (key[k] && o[k] == key[k])
            k++;
        if (!key[k] && o[k] == '=')
            found = &o[k + 1];          /* the last one given wins */
    }
    return found;
}

/* ---- reading arguments ---- */

static int parse_hex(const char *s, uint32_t *out)
{
    uint32_t v = 0;
    int n = 0;
    if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X'))
        s += 2;
    for (; *s; s++, n++) {
        char c = *s;
        if (c >= '0' && c <= '9') v = (v << 4) | (uint32_t)(c - '0');
        else if (c >= 'a' && c <= 'f') v = (v << 4) | (uint32_t)(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') v = (v << 4) | (uint32_t)(c - 'A' + 10);
        else return 0;
    }
    *out = v;
    return n > 0;
}

/* PC, or START-END/STEP: a block at every STEP bytes from START up to END */
static int parse_range(char *s, uint32_t *start, uint32_t *end, uint32_t *step)
{
    char *dash = NULL, *slash = NULL;
    for (char *c = s; *c; c++) {
        if (*c == '-') dash = c;
        if (*c == '/') slash = c;
    }
    if (!dash)
        return parse_hex(s, start);
    if (!slash || slash < dash)
        return 0;
    *dash = 0;
    *slash = 0;
    return parse_hex(s, start) && parse_hex(dash + 1, end) && parse_hex(slash + 1, step) && *step;
}

/* A block's code as numbers that two builds can compare. Three things differ legitimately and are normalised:
   a call into C is a 64-bit address built with movz and three movk (mov64_immed_u16 in the translator), and where it
   is an address inside this program, the two builds put that function in different places: the immediates become 0.
   A string in the code (EMIT_InjectDebugString) is bytes, not words: each word is read in the 68k's order, and the
   bytes after its zero, whatever that memory held before, become 0. The two words after brk #0x102 and #0x103 (the
   kernel's memory dumps, vectors.c) are data in the host's order: they are read as numbers. */
extern char __executable_start[], _end[];
static void code_normalise(const uint32_t *code, uint32_t count, uint32_t *out)
{
    for (uint32_t i = 0; i < count; i++) {
        uint32_t w = LE32(code[i]);
        out[i] = w;
        if ((w & 0xffe00000u) == 0xd2800000u && i + 3 < count) {   /* movz xN, #imm (hw 0) */
            uint32_t rd = w & 31, k;
            uint64_t v = (w >> 5) & 0xffff;
            for (k = 1; k < 4; k++) {
                uint32_t m = LE32(code[i + k]);
                if ((m & 0xff80001fu) != (0xf2800000u | rd) || ((m >> 21) & 3) != k)
                    break;
                v |= (uint64_t)((m >> 5) & 0xffff) << (16 * k);
            }
            if (k == 4 && v >= (uintptr_t)__executable_start && v < (uintptr_t)_end) {
                for (k = 0; k < 4; k++)
                    out[i + k] = LE32(code[i + k]) & ~(0xffffu << 5);
                i += 3;
            }
            continue;
        }
        /* EMIT_InjectDebugString: ldp x0, x1, [sp], #256, then a b over the string */
        if ((w & 0xfc000000u) == 0x14000000u && i > 0 && LE32(code[i - 1]) == 0xa8d007e0u) {
            uint32_t skip = w & 0x03ffffffu;
            if (skip > 0 && i + skip <= count) {
                const uint8_t *str = (const uint8_t *)&code[i + 1];
                int ended = 0;
                for (uint32_t k = 0; k < skip - 1; k++) {
                    uint32_t x = 0;
                    for (int b = 0; b < 4; b++) {
                        uint8_t c = ended ? 0 : str[4 * k + b];
                        ended |= c == 0;
                        x = (x << 8) | c;
                    }
                    out[i + 1 + k] = x;
                }
                i += skip - 1;
            }
            continue;
        }
        if ((w == 0xd4202040u || w == 0xd4202060u) && i + 2 < count) {   /* brk #0x102, #0x103 (A64.h: svc() hosted) */
            out[i + 1] = code[i + 1];
            out[i + 2] = code[i + 2];
            i += 2;
        }
    }
}

/* host.rawcheck=1: loads and stores whose base register is a 68k address register (x13-x17, x27-x29) still use it as
   a host pointer, the Pi's way: an access the translator emits with EMIT where it needs EMIT_G (hosted_emit.h) */
static uint32_t raw_accesses(const uint32_t *code, uint32_t count)
{
    uint32_t n = 0;
    for (uint32_t i = 0; i < count; i++) {
        uint32_t w = LE32(code[i]);
        if ((w & 0x0a000000u) != 0x08000000u) {
            continue;
        }
        uint32_t rn = (w >> 5) & 31;
        if ((rn >= 13 && rn <= 17) || (rn >= 27 && rn <= 29)) {
            n++;
            outf("  raw %08x at %u\n", w, i);
        }
    }
    return n;
}

static uint32_t code_hash(const uint32_t *words, uint32_t count)
{
    uint32_t h = 2166136261u;
    for (uint32_t i = 0; i < count; i++)
        for (int b = 0; b < 4; b++)
            h = (h ^ ((words[i] >> (8 * b)) & 0xff)) * 16777619u;
    return h;
}

static long load_file(const char *path, void *dst, long max)
{
    long fd = host_syscall6(SYS_openat, HOST_AT_FDCWD, (long)path, 0, 0, 0, 0);
    if (fd < 0)
        return -1;
    long total = 0;
    while (total < max) {
        long n = host_syscall6(SYS_read, fd, (long)((char *)dst + total), max - total, 0, 0, 0);
        if (n <= 0)
            break;
        total += n;
    }
    host_syscall6(SYS_close, fd, 0, 0, 0, 0, 0);
    return total;
}

/* Guest memory: the 68k's whole 4 GB, wherever the system puts it (a Mac reserves the low 4 GB of a process
   for itself), reserved without backing, and 64 KB more so that a read running off the top stays inside. The
   translator follows branches anywhere and reads zeros where nothing was loaded. Its reads go through
   emu68_guest_base (hosted.h); the code it emits does not use it yet, so in phase 1a that code is not run. */
#define GUEST_WINDOW_SIZE   (0x100000000ull + 0x10000ull)

/* ---- step 1b: running translated code ---- */

void host_run_block(struct M68KState *ctx, void *code, uint64_t vregs[16], uintptr_t guest_base);

/* the offsets host_run.S uses */
_Static_assert(__builtin_offsetof(struct M68KState, D) == 0, "host_run.S OFF_D");
_Static_assert(__builtin_offsetof(struct M68KState, A) == 32, "host_run.S OFF_A");
_Static_assert(__builtin_offsetof(struct M68KState, PC) == 76, "host_run.S OFF_PC");
_Static_assert(__builtin_offsetof(struct M68KState, FP) == 104, "host_run.S OFF_FP");
_Static_assert(__builtin_offsetof(struct M68KState, FP[1]) == 112, "host_run.S FP stride");

/* v19-v26 as two 64-bit lanes each (vregs[2 * (n - 19) + lane]); the kernel's context registers by lane */
#define VREG(n, lane)   vregs[2 * ((n) - 19) + (lane)]

static void guest_wr32(uint32_t a, uint32_t v)
{
    uint8_t *p = GUEST_PTR(a);
    p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v;
}

/* The translator's debug traps (A64.h: svc() is brk in a process): the kernel's SVC handler (aarch64/vectors.c) as a
   SIGTRAP handler. #0x100 dumps the AArch64 registers, #0x101 the 68k's, #0x102/#0x103 the 68k memory named by the two
   words after the trap (bytes or words), #0x2nn one register. The brk itself is stepped over (a brk's pc is its own
   address, an svc's the next one). Any other brk stops the program. Linux's frame (arch/arm64 uapi): the ucontext's
   sigcontext at offset 176, regs[31] then sp, pc. */
#define SYS_rt_sigaction    134
#define SYS_rt_sigreturn    139
#define HOST_SIGTRAP        5
#define HOST_SA_SIGINFO     0x00000004u
#define HOST_SA_RESTORER    0x04000000u
#define UC_REGS             (176 + 8)

struct host_sigaction { void (*handler)(int, void *, void *); unsigned long flags; void (*restorer)(void); uint64_t mask; };
void host_sigreturn(void);
asm(".globl host_sigreturn\nhost_sigreturn:\n    mov x8, #139\n    svc #0\n");

static void host_trap(int sig, void *info, void *uc)
{
    (void)sig;
    (void)info;
    uint64_t *x = (uint64_t *)((char *)uc + UC_REGS);
    uint64_t *pc = &x[32];
    uint32_t insn = LE32(*(uint32_t *)(uintptr_t)*pc);
    uint32_t code = (insn >> 5) & 0xffff;

    if ((insn & 0xffe0001fu) != 0xd4200000u) {
        kprintf("[HOST] SIGTRAP at %p, not a brk (%08x)\n", (void *)(uintptr_t)*pc, insn);
        host_exit_now(70);
    }
    if (code == 0x100) {
        kprintf("[JIT:SYS] AArch64 RegDump:\n");
        for (int i = 0; i < 31; i += 4) {
            kprintf("[JIT:SYS]   X%02d=%p   X%02d=%p   X%02d=%p   X%02d=%p\n", i, (void *)(uintptr_t)x[i],
                    i + 1, (void *)(uintptr_t)x[i + 1], i + 2, (void *)(uintptr_t)x[i + 2],
                    i + 3, (void *)(uintptr_t)(i + 3 < 31 ? x[i + 3] : x[31]));
        }
    }
    else if (code == 0x101) {
        static const int dn[8] = { REG_D0, REG_D1, REG_D2, REG_D3, REG_D4, REG_D5, REG_D6, REG_D7 };
        static const int an[8] = { REG_A0, REG_A1, REG_A2, REG_A3, REG_A4, REG_A5, REG_A6, REG_A7 };
        uint32_t sr;
        __asm__ volatile("umov %w0, "REG_SR_ASM : "=r"(sr));
        kprintf("[JIT:SYS] M68k RegDump:\n[JIT] ");
        for (int i = 0; i < 8; i++) {
            kprintf("    D%d = 0x%08x", i, (uint32_t)x[dn[i]]);
        }
        kprintf("\n[JIT] ");
        for (int i = 0; i < 8; i++) {
            kprintf("    A%d = 0x%08x", i, (uint32_t)x[an[i]]);
        }
        kprintf("\n[JIT]     PC = 0x%08x    SR = %04x\n", (uint32_t)x[REG_PC], sr & 0xffff);
    }
    else if (code == 0x102 || code == 0x103) {
        const uint32_t *data = (const uint32_t *)(uintptr_t)(*pc + 4);
        uint32_t from = data[0];
        uint32_t len = data[1];
        kprintf("[SYS:JIT] RAM dump from 0x%08x, len 0x%x\n[SYS:JIT]   ", from, len);
        if (code == 0x102) {
            for (uint32_t i = 0; i < len; i++) {
                kprintf("%02x%s", GUEST_RD8(from + i), (i & 15) == 15 ? "\n[SYS:JIT]   " : " ");
            }
        }
        else {
            for (uint32_t i = 0; i < len / 2; i++) {
                kprintf("%04x%s", GUEST_RD16(from + 2 * i), (i & 7) == 7 ? "\n[SYS:JIT]   " : " ");
            }
        }
        kprintf("\n");
        *pc += 8;
    }
    else if ((code & 0xff00) == 0x200 && (code & 0xff) < 31) {
        kprintf("[JIT:SYS] X%02d=%p\n", code & 0xff, (void *)(uintptr_t)x[code & 0xff]);
    }
    else {
        kprintf("[HOST] brk #0x%x at %p (68k PC %08x): not handled\n", code, (void *)(uintptr_t)*pc,
                (uint32_t)x[REG_PC]);
        host_exit_now(70);
    }
    *pc += 4;
}

static void host_trap_install(void)
{
    struct host_sigaction sa = { host_trap, HOST_SA_SIGINFO | HOST_SA_RESTORER, host_sigreturn, 0 };
    host_syscall6(SYS_rt_sigaction, HOST_SIGTRAP, (long)&sa, 0, sizeof(sa.mask), 0, 0);
}

/* host.run=PC: run from PC with the stack at host.stack (default 0x80000) and a return address of host.sentinel
   (default 0x00f00000) pushed, until the PC reaches the sentinel or host.blocks blocks (default 100000) have run.
   Then the registers are printed, the same as the Pi kernel's test mode prints them. */
static int host_run(struct M68KState *ctx, uint32_t entry)
{
    uint32_t stack = 0x80000, sentinel = 0x00f00000, max = 100000;
    const char *o;
    if ((o = psmac_option("host.stack"))) parse_hex(o, &stack);
    if ((o = psmac_option("host.sentinel"))) parse_hex(o, &sentinel);
    if ((o = psmac_option("host.blocks"))) parse_hex(o, &max);

    /* host.depth=N: at most N 68k instructions per block, no branches inlined (host.depth=1 traces each one) */
    if ((o = psmac_option("host.depth"))) {
        uint32_t depth;
        if (parse_hex(o, &depth)) {
            ctx->JIT_CONTROL = (depth & JCCB_INSN_DEPTH_MASK) << JCCB_INSN_DEPTH;
        }
    }

    host_trap_install();
    static uint64_t vregs[16];
    uint16_t sr = SR_S | SR_IPL;
    stack -= 4;
    guest_wr32(stack, sentinel);
    for (int i = 0; i < 8; i++) {
        ctx->D[i].u32 = 0;
        ctx->A[i].u32 = 0;
        ctx->FP[i].d = 0;
    }
    ctx->A[7].u32 = stack;
    ctx->ISP.u32 = stack;
    ctx->PC = entry;
    /* v19: FPSR s[0], FPIAR s[1], FPCR h[4], SR h[5] (C and V swapped, as M68K_LoadContext), last PC s[3] */
    VREG(19, 0) = 0;
    VREG(19, 1) = (uint64_t)swapVC(sr) << 16;
    /* v20: instruction count d[0], the context pointer d[1] */
    VREG(20, 0) = 0;
    VREG(20, 1) = (uint64_t)(uintptr_t)ctx;
    /* v21: CACR s[0], USP s[1], ISP s[2], MSP s[3] */
    VREG(21, 0) = 0;
    VREG(21, 1) = stack;

    const char *tr = psmac_option("host.trace");
    const int trace = tr && tr[0] == '1';
    uint32_t blocks = 0;
    while (ctx->PC != sentinel && blocks < max) {
        struct M68KTranslationUnit *unit = M68K_GetTranslationUnit((uint16_t *)(uintptr_t)ctx->PC);
        if (trace) {    /* host.trace=1: each block's PC and the registers it starts with */
            kprintf("[RUN] %08x D %08x %08x %08x %08x %08x %08x %08x %08x A %08x %08x %08x %08x %08x %08x %08x %08x\n",
                    ctx->PC, ctx->D[0].u32, ctx->D[1].u32, ctx->D[2].u32, ctx->D[3].u32, ctx->D[4].u32,
                    ctx->D[5].u32, ctx->D[6].u32, ctx->D[7].u32, ctx->A[0].u32, ctx->A[1].u32, ctx->A[2].u32,
                    ctx->A[3].u32, ctx->A[4].u32, ctx->A[5].u32, ctx->A[6].u32, ctx->A[7].u32);
        }
        host_run_block(ctx, unit->mt_ARMEntryPoint, vregs, emu68_guest_base);
        blocks++;
    }
    sr = swapVC((uint32_t)(VREG(19, 1) >> 16) & 0xffff);
    outf("D0=%08x D1=%08x D2=%08x D3=%08x D4=%08x D5=%08x D6=%08x D7=%08x\n",
         ctx->D[0].u32, ctx->D[1].u32, ctx->D[2].u32, ctx->D[3].u32,
         ctx->D[4].u32, ctx->D[5].u32, ctx->D[6].u32, ctx->D[7].u32);
    outf("A0=%08x A1=%08x A2=%08x A3=%08x A4=%08x A5=%08x A6=%08x A7=%08x\n",
         ctx->A[0].u32, ctx->A[1].u32, ctx->A[2].u32, ctx->A[3].u32,
         ctx->A[4].u32, ctx->A[5].u32, ctx->A[6].u32, ctx->A[7].u32);
    outf("PC=%08x SR=%04x blocks=%u%s\n", ctx->PC, sr & 0xffff, blocks, ctx->PC == sentinel ? "" : " (stopped)");
    out_flush(1);
    return ctx->PC == sentinel ? 0 : 1;
}

static int host_main(int argc, char **argv)
{
    /* mac.x=y arguments are options; the rest are FILE LOADADDR PC... */
    int n = 1;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        int has_eq = 0;
        for (const char *c = a; *c; c++)
            if (*c == '=') { has_eq = 1; break; }
        if (has_eq) {
            if (host_option_count < HOST_MAX_OPTIONS)
                host_options[host_option_count++] = a;
        } else {
            argv[n++] = argv[i];
        }
    }
    argc = n;

    if (argc < 4 && !(argc == 3 && psmac_option("host.run"))) {
        kprintf("usage: emu68-hosted [mac.x=y...] FILE LOADADDR PC [PC...]\n"
                "       emu68-hosted [mac.x=y...] host.run=PC FILE LOADADDR\n");
        return 2;
    }

    void *heap = host_mmap(0, HOST_HEAP_SIZE, HOST_PROT_RW, HOST_MAP_PRIVATE_ANON);
    void *jit = host_mmap(0, HOST_JIT_SIZE, HOST_PROT_RWX, HOST_MAP_PRIVATE_ANON);
    void *guest = host_mmap(0, GUEST_WINDOW_SIZE, HOST_PROT_RW, HOST_MAP_PRIVATE_ANON_NORESERVE);
    if (!heap || !jit || !guest) {
        kprintf("[HOST] could not map memory (heap %p, jit %p, guest %p)\n", heap, jit, guest);
        return 1;
    }
    tlsf = tlsf_init_with_memory(heap, HOST_HEAP_SIZE);
    jit_tlsf = tlsf_init_with_memory(jit, HOST_JIT_SIZE);

    uint32_t load;
    emu68_guest_base = (uintptr_t)guest;
    if (!parse_hex(argv[2], &load)) {
        kprintf("[HOST] bad load address %s\n", argv[2]);
        return 2;
    }
    long size = load_file(argv[1], GUEST_PTR(load), 0x100000000ll - load);
    if (size <= 0) {
        kprintf("[HOST] could not read %s\n", argv[1]);
        return 1;
    }

    static struct M68KState state;
    __m68k_state = &state;
    /* The kernel's defaults (start.c, /emu68/defaults): 256 instructions per block (stored as 0), branches
       inlined up to 8191 bytes away, the CCR scanned 20 instructions ahead, loops unrolled up to 8 times. */
    state.JIT_CONTROL = ((EMU68_M68K_INSN_DEPTH & JCCB_INSN_DEPTH_MASK) << JCCB_INSN_DEPTH)
                      | ((EMU68_BRANCH_INLINE_DISTANCE & JCCB_INLINE_RANGE_MASK) << JCCB_INLINE_RANGE)
                      | ((EMU68_MAX_LOOP_COUNT & JCCB_LOOP_COUNT_MASK) << JCCB_LOOP_COUNT);
    state.JIT_CONTROL2 = (EMU68_CCR_SCAN_DEPTH & JC2_CCR_SCAN_MASK) << JC2B_CCR_SCAN_DEPTH;
    state.JIT_CACHE_TOTAL = tlsf_get_total_size(jit_tlsf);
    state.JIT_SOFTFLUSH_THRESH = EMU68_WEAK_CFLUSH_LIMIT;
    state.SR = BE16(SR_S | SR_IPL);
    __asm__ volatile("mov " CTX_POINTER_ASM ", %0" :: "r"(&state));

    /* mac.fpu=exact|double, as the kernel reads it (psmac_fpu.c) */
    {
        extern void psmac_fpu_init(void);
        psmac_fpu_init();
    }

    cache_setup();
    M68K_InitializeCache();

    /* host.unimpl=1: an opcode the translator has no code for dumps the registers and the code around it first, through
       the debug traps (the Pi's diagnostic overlay sets the same flag) */
    {
        const char *ui = psmac_option("host.unimpl");
        if (ui && ui[0] == '1') {
            globals.debug_not_implemented = true;
        }
    }

    /* host.swap=0: no byte swaps on a little-endian host, so it translates as the big-endian build does */
    {
        const char *sw = psmac_option("host.swap");
        if (sw && sw[0] == '0') {
            host_emit_swap = 0;
        }
    }

    {
        const char *run = psmac_option("host.run");
        uint32_t entry;
        if (run) {
            if (!parse_hex(run, &entry)) {
                kprintf("[HOST] bad host.run=%s\n", run);
                return 2;
            }
            return host_run(&state, entry);
        }
    }

    const char *wo = psmac_option("host.words");
    const int words = wo && wo[0] == '1';
    const char *rc = psmac_option("host.rawcheck");
    const int rawcheck = rc && rc[0] == '1';
    uint32_t raw_blocks = 0, raw_total = 0;
    for (int i = 3; i < argc; i++) {
        uint32_t pc, end = 0, step = 0;
        if (!parse_range(argv[i], &pc, &end, &step)) {
            kprintf("[HOST] bad PC %s\n", argv[i]);
            return 2;
        }
        if (!step) {
            struct M68KTranslationUnit *unit = M68K_GetTranslationUnit((uint16_t *)(uintptr_t)pc);
            outf("block %08x m68k %d arm %d\n", pc, (int)unit->mt_M68kInsnCnt, (int)unit->mt_ARMInsnCnt);
            for (uint32_t k = 0; k <= unit->mt_ARMInsnCnt; k++)
                outf("%08x\n", LE32(unit->mt_ARMCode[k]));
            continue;
        }
        for (; pc < end; pc += step) {
            struct M68KTranslationUnit *unit = M68K_GetTranslationUnit((uint16_t *)(uintptr_t)pc);
            uint32_t count = unit->mt_ARMInsnCnt + 1;
            uint32_t *norm = tlsf_malloc(tlsf, count * 4);
            code_normalise(unit->mt_ARMCode, count, norm);
            outf("%08x %d %d %08x\n", pc, (int)unit->mt_M68kInsnCnt, (int)unit->mt_ARMInsnCnt, code_hash(norm, count));
            if (rawcheck) {
                uint32_t r = raw_accesses(unit->mt_ARMCode, count);
                if (r) {
                    raw_blocks++;
                    raw_total += r;
                    outf("  raw %u\n", r);
                }
            }
            if (words)      /* host.words=1: the code too, normalised as for the hash */
                for (uint32_t k = 0; k < count; k++)
                    outf("  %08x\n", norm[k]);
            tlsf_free(tlsf, norm);
            /* the unit is not needed again: give its memory back, as the LRU would. Its code is cleared first: the
               translator does not clear the padding after a string it puts in the code (EMIT_InjectDebugString),
               and a later block would otherwise carry this one's bytes there, different from run to run. */
            REMOVE(&unit->mt_LRUNode);
            REMOVE(&unit->mt_HashNode);
            memset(unit->mt_ARMCode, 0, (unit->mt_ARMInsnCnt + 1) * 4);
            tlsf_free(jit_tlsf, unit);
        }
    }
    if (rawcheck) {
        extern uint32_t host_emit_starved;
        kprintf("[HOST] raw accesses: %u in %u blocks; accesses without a scratch register: %u\n",
                raw_total, raw_blocks, host_emit_starved);
    }
    out_flush(1);
    return 0;
}

/* The entry point: the stack holds argc, then the argv pointers. */
void host_start_c(uintptr_t *sp)
{
    int argc = (int)sp[0];
    char **argv = (char **)&sp[1];
    host_exit(host_main(argc, argv));
}

asm(".globl _start\n"
    "_start:\n"
    "    mov x0, sp\n"
    "    and sp, x0, #~15\n"
    "    bl host_start_c\n"
    "    b .\n");
