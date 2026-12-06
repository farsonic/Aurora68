// SPDX-License-Identifier: MPL-2.0
/*
    Aurora68 on macOS, phase 1 (docs/native/01-plan.md): what the translator and the files compiled with it
    (psmac_mmufault.c, psmac_fpu.c) call in parts of the kernel the hosted build does not have yet.

    Two kinds of name are here:
    - the board's state and switches, with the values a solo board has at start and mac.mmu off;
    - functions that only run with mac.mmu=full, or only on the Pi (the bus, the screen, the JIT loop's own
      frame checks). They report themselves and stop: none of them is reached while translating, and phase 2
      replaces them with the real files.
*/

#include <stdint.h>
#include <stdarg.h>
#include "support.h"
#include "M68k.h"
#include "psmac.h"

/* Never reached in phase 1: the name says which. */
static void __attribute__((noreturn)) hosted_missing(const char *what)
{
    kprintf("[HOST] %s is not in the hosted build yet\n", what);
    extern void host_exit_now(int code) __attribute__((noreturn));
    host_exit_now(70);
}
#define MISSING(name) hosted_missing(#name)

/* ---- the board's switches, as a solo board starts (psmac_bus.c, psmac_mmu.c) ---- */
int psmac_mmu_full;                     /* mac.mmu off */
int psmac_tlb_paranoid;
struct psmac_mmu_views psmac_views;
uint32_t psmac_jit_check;
volatile uint32_t psmac_jit_rechecks;
uint32_t psmac_dbf_slow = 1;            /* psmac_bus.c's default */
struct psmac_core0 psmac_core0;
struct psmac_spwatch psmac_spwatch;

/* ---- the translator's calls at translation time: nothing to do without the board ---- */
void psmac_check_pc(uint32_t pc) { (void)pc; }
void psmac_se_jit_miss(uint32_t pc) { (void)pc; }
int psmac_mmu_translating(void) { return 0; }

void psmac_boot_mark(const char *fmt, ...) { (void)fmt; }

void psmac_fatal(const char *fmt, ...)
{
    va_list v;
    va_start(v, fmt);
    vkprintf(fmt, v);
    va_end(v);
    MISSING(psmac_fatal);
}

/* ---- called from translated code, or only with mac.mmu=full ---- */
void ps_send_reset(void) { MISSING(ps_send_reset); }
void psmac_display_reinit(void) { MISSING(psmac_display_reinit); }
void psmac_pmove(uint32_t ea, uint32_t ext) { (void)ea; (void)ext; MISSING(psmac_pmove); }
uint32_t psmac_moves_exec(uint32_t ea, uint32_t op, uint64_t *regs, uint32_t sr, uint32_t len)
{ (void)ea; (void)op; (void)regs; (void)sr; (void)len; MISSING(psmac_moves_exec); }
uint32_t psmac_pmmu_exec(uint32_t ea, uint32_t op, uint64_t *regs, uint32_t sr, uint32_t lenflags)
{ (void)ea; (void)op; (void)regs; (void)sr; (void)lenflags; MISSING(psmac_pmmu_exec); }
void psmac_sp_mismatch(int kind, uint64_t sp, uint64_t elr, uint64_t x30, uint32_t pc)
{ (void)kind; (void)sp; (void)elr; (void)x30; (void)pc; MISSING(psmac_sp_mismatch); }
uint32_t psmac_mac_rd32(uint32_t logical, int *ok) { (void)logical; (void)ok; MISSING(psmac_mac_rd32); }

/* psmac_mmu.c, mac.mmu=full only */
uint32_t psmac_mmu_l2p(uint32_t logical, int *valid) { (void)logical; (void)valid; MISSING(psmac_mmu_l2p); }
uint8_t *psmac_mmu_ram_ptr_fc(uint32_t logical, int fc) { (void)logical; (void)fc; MISSING(psmac_mmu_ram_ptr_fc); }
int psmac_mmu_probe(uint32_t a, uint32_t len, int fc, int write, uint32_t *bad)
{ (void)a; (void)len; (void)fc; (void)write; (void)bad; MISSING(psmac_mmu_probe); }
void psmac_mmu_check_code_space(uint32_t pc, int super) { (void)pc; (void)super; MISSING(psmac_mmu_check_code_space); }
void psmac_mmu_debug_regs(void) { MISSING(psmac_mmu_debug_regs); }
void psmac_mmu_debug_walk(uint32_t la, int fc) { (void)la; (void)fc; MISSING(psmac_mmu_debug_walk); }
int psmac_mmu_access(uint32_t la, int fc, int write, uint16_t *mmusr)
{ (void)la; (void)fc; (void)write; (void)mmusr; MISSING(psmac_mmu_access); }
int psmac_mmu_cur_view(void) { MISSING(psmac_mmu_cur_view); }
int psmac_mmu_views_apart(void) { MISSING(psmac_mmu_views_apart); }

/* ExecutionLoop.c: the JIT loop. psmac_mmufault.c only compares return addresses with these. */
void JITLoop(void) { MISSING(JITLoop); }
void JITLoopWithCRC32(void) { MISSING(JITLoopWithCRC32); }
void MainLoop(void) { MISSING(MainLoop); }

/* ExecutionLoop.c and LRUCache.cpp: the entry cache in front of the hash table. Phase 1 has no loop, so
   there is nothing to invalidate. */
void LRU_InvalidateAll(void) { }
void LRU_InvalidateByM68kAddress(uint32_t address) { (void)address; }
void M68K_PrintContext(struct M68KState *m68k) { (void)m68k; }

/* psmac_crash.c, psmac_bus.c: counters the exception entry keeps, and the crash report */
volatile uint32_t psmac_fpu_traps, psmac_fpu_trap_pc;
volatile uint32_t psmac_priv_user;
volatile int psmac_fstrace_on, psmac_fstrace_pending;
struct psmac_crash_args;
void psmac_crash_exception(const struct psmac_crash_args *a) { (void)a; MISSING(psmac_crash_exception); }
