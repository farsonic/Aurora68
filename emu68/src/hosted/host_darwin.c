// SPDX-License-Identifier: MPL-2.0
/*
    Aurora68 on macOS (docs/native/01-plan.md): the hosted driver's system layer for macOS on Apple Silicon.
    host_linux.c is the development builds'; this one is the Mac's, built with GCC (Homebrew's) because the
    translator's context lives in v19-v26, which only GCC can keep out of the compiler's hands (-ffixed-v19...).

    The rest of the program is freestanding with the kernel's support.c, and the system's headers would clash with
    it, so the few libSystem functions used here are declared below with the values of macOS's own headers
    (sys/mman.h, sys/signal.h, mach/arm/_structs.h); they have been stable since macOS 11.

    libSystem is compiled for the platform's ABI, in which v16-v31 belong to the caller: each call into it keeps the
    translator's context registers v19-v26 around it (CALL_KEEPING_CONTEXT), as the kernel's code, compiled with
    them fixed, never needs to.
*/

#include <stdint.h>
#include "host_os.h"

/* ---- libSystem ---- */
long write(int fd, const void *buf, unsigned long len);
long read(int fd, void *buf, unsigned long len);
int open(const char *path, int flags, ...);
int close(int fd);
void _exit(int code) __attribute__((noreturn));
void *mmap(void *addr, unsigned long len, int prot, int flags, int fd, long long offset);
void pthread_jit_write_protect_np(int enabled);
void sys_icache_invalidate(void *start, unsigned long len);

struct darwin_sigaction {
    void (*sa_sigaction)(int, void *, void *);
    uint32_t sa_mask;
    int sa_flags;
};
int sigaction(int sig, const struct darwin_sigaction *act, struct darwin_sigaction *old);

#define D_PROT_READ         0x01
#define D_PROT_WRITE        0x02
#define D_PROT_EXEC         0x04
#define D_MAP_PRIVATE       0x0002
#define D_MAP_NORESERVE     0x0040
#define D_MAP_JIT           0x0800
#define D_MAP_ANON          0x1000
#define D_MAP_FAILED        ((void *)-1)
#define D_O_RDONLY          0
#define D_SIGTRAP           5
#define D_SA_SIGINFO        0x0040

/* the context registers v19-v26, kept in memory across a call into libSystem */
#define KEEP_CONTEXT(buf) \
    __asm__ volatile("stp q19, q20, [%0]\n\tstp q21, q22, [%0, #32]\n\t" \
                     "stp q23, q24, [%0, #64]\n\tstp q25, q26, [%0, #96]" :: "r"(buf) : "memory")
#define RESTORE_CONTEXT(buf) \
    __asm__ volatile("ldp q19, q20, [%0]\n\tldp q21, q22, [%0, #32]\n\t" \
                     "ldp q23, q24, [%0, #64]\n\tldp q25, q26, [%0, #96]" :: "r"(buf) : "memory")
#define CALL_KEEPING_CONTEXT(stmt) \
    do { \
        uint64_t keep_[16] __attribute__((aligned(16))); \
        KEEP_CONTEXT(keep_); \
        stmt; \
        RESTORE_CONTEXT(keep_); \
    } while (0)

void host_exit(int code)
{
    _exit(code);
}

void host_write(int fd, const char *buf, long len)
{
    while (len > 0) {
        long n;
        CALL_KEEPING_CONTEXT(n = write(fd, buf, (unsigned long)len));
        if (n <= 0) {
            return;
        }
        buf += n;
        len -= n;
    }
}

void *host_map(uintptr_t size, int kind)
{
    int prot = D_PROT_READ | D_PROT_WRITE;
    int flags = D_MAP_PRIVATE | D_MAP_ANON;
    if (kind == HOST_MEM_JIT) {
        prot |= D_PROT_EXEC;
        flags |= D_MAP_JIT;
    }
    else if (kind == HOST_MEM_GUEST) {
        flags |= D_MAP_NORESERVE;
    }
    void *p;
    CALL_KEEPING_CONTEXT(p = mmap(0, size, prot, flags, -1, 0));
    if (p == D_MAP_FAILED) {
        return 0;
    }
    if (kind == HOST_MEM_JIT) {
        host_jit_executable(0);     // the translator writes first
    }
    return p;
}

long host_read_file(const char *path, void *dst, long max)
{
    int fd;
    CALL_KEEPING_CONTEXT(fd = open(path, D_O_RDONLY));
    if (fd < 0) {
        return -1;
    }
    long total = 0;
    while (total < max) {
        long n;
        /* macOS refuses a read of more than INT_MAX bytes (EINVAL) where Linux shortens it: 1 GiB at a time */
        unsigned long want = (unsigned long)(max - total);
        if (want > 0x40000000ul) {
            want = 0x40000000ul;
        }
        CALL_KEEPING_CONTEXT(n = read(fd, (char *)dst + total, want));
        if (n <= 0) {
            break;
        }
        total += n;
    }
    CALL_KEEPING_CONTEXT(close(fd));
    return total;
}

int host_wx = 1;

/* MAP_JIT memory is writable or executable for each thread, never both (Apple's rule for Apple Silicon) */
void host_jit_executable(int on)
{
    CALL_KEEPING_CONTEXT(pthread_jit_write_protect_np(on));
}

/* The translator's cache maintenance (support.c) on the Mac: the system's call, which knows the cores' line sizes and
   is what Apple documents for code written at run time. */
void host_cache_sync(uintptr_t addr, uint32_t length)
{
    CALL_KEEPING_CONTEXT(sys_icache_invalidate((void *)addr, length));
}

/* The image: the Mach-O header the linker puts at the start of __TEXT, and the segments its load commands list
   (LC_SEGMENT_64, 0x19: the name at 8, vmaddr at 24, vmsize at 32), less __PAGEZERO, moved by the image's slide. */
extern const char _mh_execute_header[];
void host_image_range(uintptr_t *lo, uintptr_t *hi)
{
    const uint8_t *h = (const uint8_t *)_mh_execute_header;
    uint32_t ncmds = *(const uint32_t *)(h + 16);
    const uint8_t *lc = h + 32;
    uint64_t text = 0, top = 0;
    for (uint32_t i = 0; i < ncmds; i++) {
        uint32_t cmd = *(const uint32_t *)lc;
        uint32_t size = *(const uint32_t *)(lc + 4);
        if (cmd == 0x19) {
            const char *name = (const char *)(lc + 8);
            uint64_t vmaddr = *(const uint64_t *)(lc + 24);
            uint64_t vmsize = *(const uint64_t *)(lc + 32);
            int pagezero = name[2] == 'P' && name[3] == 'A' && name[4] == 'G' && name[5] == 'E';
            int is_text = name[2] == 'T' && name[3] == 'E' && name[4] == 'X' && name[5] == 'T' && name[6] == 0;
            if (is_text) {
                text = vmaddr;
            }
            if (!pagezero && vmaddr + vmsize > top) {
                top = vmaddr + vmsize;
            }
        }
        lc += size;
    }
    uintptr_t slide = (uintptr_t)h - (uintptr_t)text;
    *lo = (uintptr_t)h;
    *hi = (uintptr_t)top + slide;
}

/* ---- SIGTRAP: the translator's brk (A64.h) ----
   The ucontext's uc_mcontext pointer is at 48; the machine context is the exception state (16 bytes), the thread
   state (__x[29], __fp, __lr, __sp, __pc: the same order as Linux's regs[31], sp, pc), then the NEON state (__v[32],
   16 bytes each). The SR is v19.h[5] as the signal found it: bytes 10 and 11 of __v[19]. */
#define UC_MCONTEXT         48
#define MC_SS               16
#define MC_NS_V             288

static host_trap_fn trap_fn;

static void host_sigtrap(int sig, void *info, void *uc)
{
    (void)sig;
    (void)info;
    uint8_t *mc = *(uint8_t **)((uint8_t *)uc + UC_MCONTEXT);
    uint32_t sr = *(uint16_t *)(mc + MC_NS_V + 19 * 16 + 10);
    trap_fn((uint64_t *)(mc + MC_SS), sr);
}

void host_trap_install(host_trap_fn fn)
{
    trap_fn = fn;
    struct darwin_sigaction sa = { host_sigtrap, 0, D_SA_SIGINFO };
    CALL_KEEPING_CONTEXT(sigaction(D_SIGTRAP, &sa, 0));
}

/* ---- the entry point: libSystem's start calls main ---- */

int main(int argc, char **argv)
{
    return host_main(argc, argv);
}
