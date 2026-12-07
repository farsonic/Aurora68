// SPDX-License-Identifier: MPL-2.0
/*
    Aurora68 on macOS (docs/native/01-plan.md): the hosted driver's system layer for Linux on AArch64, the development
    builds run under qemu-aarch64 and qemu-aarch64_be. Raw system calls, no C library: the program is freestanding,
    with the kernel's own support.c, so that the translator runs as it does in the kernel. host_darwin.c is the Mac's.
*/

#include <stdint.h>
#include "host_os.h"

/* ---- system calls (AArch64: the number in x8, the result in x0) ---- */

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

#define SYS_openat          56
#define SYS_close           57
#define SYS_read            63
#define SYS_write           64
#define SYS_exit_group      94
#define SYS_rt_sigaction    134
#define SYS_mmap            222
#define SYS_mprotect        226

#define HOST_AT_FDCWD       -100
#define HOST_PROT_RW        3
#define HOST_PROT_RX        5
#define HOST_PROT_RWX       7
#define HOST_MAP_PRIVATE_ANON           0x22    /* MAP_PRIVATE | MAP_ANONYMOUS */
#define HOST_MAP_PRIVATE_ANON_NORESERVE 0x4022  /* and MAP_NORESERVE */

void host_exit(int code)
{
    host_syscall6(SYS_exit_group, code, 0, 0, 0, 0, 0);
    for (;;) {
    }
}

void host_write(int fd, const char *buf, long len)
{
    while (len > 0) {
        long n = host_syscall6(SYS_write, fd, (long)buf, len, 0, 0, 0);
        if (n <= 0) {
            return;
        }
        buf += n;
        len -= n;
    }
}

static long jit_base;
static long jit_size;

void *host_map(uintptr_t size, int kind)
{
    int prot = kind == HOST_MEM_JIT ? HOST_PROT_RWX : HOST_PROT_RW;
    int flags = kind == HOST_MEM_GUEST ? HOST_MAP_PRIVATE_ANON_NORESERVE : HOST_MAP_PRIVATE_ANON;
    long r = host_syscall6(SYS_mmap, 0, (long)size, prot, flags, -1, 0);
    if (r < 0 && r > -4096) {
        return 0;
    }
    if (kind == HOST_MEM_JIT) {
        jit_base = r;
        jit_size = (long)size;
    }
    return (void *)r;
}

long host_read_file(const char *path, void *dst, long max)
{
    long fd = host_syscall6(SYS_openat, HOST_AT_FDCWD, (long)path, 0, 0, 0, 0);
    if (fd < 0) {
        return -1;
    }
    long total = 0;
    while (total < max) {
        long n = host_syscall6(SYS_read, fd, (long)((char *)dst + total), max - total, 0, 0, 0);
        if (n <= 0) {
            break;
        }
        total += n;
    }
    host_syscall6(SYS_close, fd, 0, 0, 0, 0, 0);
    return total;
}

/* Linux maps the JIT memory writable and executable at once. With host.wx=1 it keeps the Mac's rule instead, one
   or the other, so that a write to code memory while a block runs faults here as it does on the Mac (SIGBUS there) */
int host_wx;
void host_jit_executable(int on)
{
    if (host_wx && jit_size != 0) {
        host_syscall6(SYS_mprotect, jit_base, jit_size, on ? HOST_PROT_RX : HOST_PROT_RW, 0, 0, 0);
    }
}

/* the linker's symbols for the start of the image and the end of its data */
extern char __executable_start[], _end[];
void host_image_range(uintptr_t *lo, uintptr_t *hi)
{
    *lo = (uintptr_t)__executable_start;
    *hi = (uintptr_t)_end;
}

/* ---- SIGTRAP: the translator's brk (A64.h) ----
   Linux's frame (arch/arm64 uapi): the ucontext's sigcontext at offset 176, its fault_address first, then regs[31],
   sp, pc. Linux leaves the NEON registers as they were when the signal came, so the SR is read from v19 itself. */
#define HOST_SIGTRAP        5
#define HOST_SA_SIGINFO     0x00000004u
#define HOST_SA_RESTORER    0x04000000u
#define UC_REGS             (176 + 8)

struct host_sigaction {
    void (*handler)(int, void *, void *);
    unsigned long flags;
    void (*restorer)(void);
    uint64_t mask;
};
void host_sigreturn(void);
asm(".globl host_sigreturn\nhost_sigreturn:\n    mov x8, #139\n    svc #0\n");

static host_trap_fn trap_fn;

static void host_sigtrap(int sig, void *info, void *uc)
{
    (void)sig;
    (void)info;
    uint32_t sr;
    __asm__ volatile("umov %w0, v19.h[5]" : "=r"(sr));
    trap_fn((uint64_t *)((char *)uc + UC_REGS), sr);
}

/* A fault (host.wx=1): where, and which address, then the program stops */
static void host_sigsegv(int sig, void *info, void *uc)
{
    (void)info;
    const uint64_t *regs = (const uint64_t *)((char *)uc + UC_REGS);
    const uint64_t fault = *(const uint64_t *)((char *)uc + 176);
    uintptr_t lo, hi;
    host_image_range(&lo, &hi);
    const uint64_t pc = regs[32];
    char line[160];
    int n = 0;
    const char *head = "[HOST] fault (signal ";
    while (*head) {
        line[n++] = *head++;
    }
    line[n++] = '0' + sig / 10;
    line[n++] = '0' + sig % 10;
    const char *mid[3] = { ") at pc ", " (image +", ") address " };
    uint64_t val[3] = { pc, pc >= lo && pc < hi ? pc - lo : 0xffffffffffffffffull, fault };
    for (int k = 0; k < 3; k++) {
        for (const char *c = mid[k]; *c; c++) {
            line[n++] = *c;
        }
        for (int d = 60; d >= 0; d -= 4) {
            line[n++] = "0123456789abcdef"[(val[k] >> d) & 15];
        }
    }
    line[n++] = '\n';
    host_write(2, line, n);
    host_exit(71);
}

void host_trap_install(host_trap_fn fn)
{
    trap_fn = fn;
    struct host_sigaction sa = { host_sigtrap, HOST_SA_SIGINFO | HOST_SA_RESTORER, host_sigreturn, 0 };
    host_syscall6(SYS_rt_sigaction, HOST_SIGTRAP, (long)&sa, 0, sizeof(sa.mask), 0, 0);
    if (host_wx) {
        struct host_sigaction segv = { host_sigsegv, HOST_SA_SIGINFO | HOST_SA_RESTORER, host_sigreturn, 0 };
        host_syscall6(SYS_rt_sigaction, 11, (long)&segv, 0, sizeof(segv.mask), 0, 0);
        host_syscall6(SYS_rt_sigaction, 7, (long)&segv, 0, sizeof(segv.mask), 0, 0);
    }
}

/* ---- the entry point: the stack holds argc, then the argv pointers ---- */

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
