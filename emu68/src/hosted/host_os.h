// SPDX-License-Identifier: MPL-2.0
/*
    Aurora68 on macOS (docs/native/01-plan.md): what the hosted driver needs from the system it runs on. Two
    layers give it: host_linux.c (raw system calls, the development builds under qemu-aarch64) and host_darwin.c
    (libSystem, the Mac). Everything else in src/hosted/ is the same on both.
*/
#ifndef HOST_OS_H
#define HOST_OS_H

#include <stdint.h>

/* the kinds of memory the driver maps */
enum {
    HOST_MEM_HEAP,      // the kernel's heap (tlsf): read and write
    HOST_MEM_JIT,       // translated code: written by the translator, run by the CPU (MAP_JIT on the Mac)
    HOST_MEM_GUEST,     // the 68k's 4 GB: reserved, backed only where touched
};

void host_write(int fd, const char *buf, long len);
void host_exit(int code) __attribute__((noreturn));
void *host_map(uintptr_t size, int kind);           // NULL if the system refuses
long host_read_file(const char *path, void *dst, long max);   // bytes read, or -1

/* The JIT memory is either writable or executable for the running thread (the Mac's rule; Linux maps it both ways
   and does nothing here). The driver keeps it writable and makes it executable only while a block runs. */
void host_jit_executable(int on);
extern int host_wx;      // host.wx=1: Linux keeps the Mac's rule too (host_linux.c); the Mac always does

/* the program's own code and data, for code_normalise (addresses of the program's functions in translated code) */
void host_image_range(uintptr_t *lo, uintptr_t *hi);

/* A brk in translated code: x[0..30], x[31] = sp, x[32] = pc (the handler may move it), and the 68k's SR as v19.h[5]
   held it when the trap was taken. */
typedef void (*host_trap_fn)(uint64_t *x, uint32_t sr);
void host_trap_install(host_trap_fn fn);

/* the driver's entry, called by the layer's own (_start on Linux, main on the Mac) */
int host_main(int argc, char **argv);

#endif
