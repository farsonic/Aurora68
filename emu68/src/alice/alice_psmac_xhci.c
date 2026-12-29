// SPDX-License-Identifier: GPL-2.0-only
//
// alice_psmac_xhci.c - the USB-A ports of a Pi 4, 400 or CM4 on the Macintosh build.
//
// The ports sit behind the VL805 xHCI controller on the BCM2711's PCIe link. Alice68's driver
// (xhci/frf_xhci.c, included below and compiled nowhere else) brings PCIe and the controller up,
// follows the VL805's hub and configures HID boot keyboards and mice. This file is its host:
//   - the DMA pool: 2 MiB below 1 GiB carved in mmu.c, mapped uncached at POOL_VA + its physical
//     address, so the low 32 bits of every pool pointer are its bus address (the driver hands the
//     controller those);
//   - core 1 runs the driver (start, then a service turn in psmac_usb_core1's loop), core 3 the
//     Mac's input: the reports cross in a single-producer queue, and core 3 gives them to
//     alice_psmac.c's input functions as it does the Pi 3's;
//   - the VL805's firmware notice goes through the kernel's shared mailbox call.
// The approach follows the Pi 4 port a user submitted on 28 December 2026; docs/08 item 196.

#include <stdint.h>
#include "support.h"
#include "mmu.h"
#include "A64.h"
#include "alice_psmac.h"

#define POOL_VA         0xffffffe500000000ull   // clear of the JIT pools (e0..e2), the PowerPC's code (e4), PERIPH_HI (e8)
#define POOL_BYTES      (2u << 20)
#define LINEAR_MAP      0xffffff9000000000ull   // the kernel's cached map of physical memory (mmu.c)
#define PAGE_NO_EXEC    0x60                    // PXN and UXN in mmu_map's high attributes

extern uintptr_t frf_dma_phys;                  // alice_psmac.c; set by mmu.c on a BCM2711
extern int alice_mbox(uint32_t tag, uint32_t a, uint32_t b, uint32_t* out);
extern int psmac_audio_poll(void);

// The real input functions, core 3's (alice_psmac.c)
extern void frf_native_usb_keyboard_boot_report(const uint8_t report[8]);
extern void frf_native_usb_keyboard_force_release(void);
extern void aga_virtual_mouse_update(int dx, int dy, unsigned buttons);
extern void pt_mouse_extra(int wheel, int pan, unsigned buttons);

// ---- the queue from core 1 to core 3 ----

enum {
    XQ_KEYS = 1,
    XQ_MOUSE,
    XQ_WHEEL,
    XQ_RELEASE,
};

struct XhciReport {
    uint8_t kind;
    uint8_t keys[8];
    uint8_t buttons;
    int16_t a;
    int16_t b;
};

#define XQ_SLOTS 256u

static struct XhciReport xq[XQ_SLOTS];
static uint32_t xq_put;
static uint32_t xq_get;
static uint32_t xq_lost;
static uint32_t xq_keys_given;                 // core 3's counts, for the heartbeat
static uint32_t xq_moves_given;
static uint32_t xq_full;                        // set by core 1 when the queue overflowed, cleared by core 3

static void xq_push(const struct XhciReport* r)
{
    uint32_t put = __atomic_load_n(&xq_put, __ATOMIC_RELAXED);
    if (__atomic_load_n(&xq_full, __ATOMIC_ACQUIRE)) {
        return;
    }
    if (put - __atomic_load_n(&xq_get, __ATOMIC_ACQUIRE) >= XQ_SLOTS) {
        xq_lost++;
        __atomic_store_n(&xq_full, 1, __ATOMIC_RELEASE);
        return;
    }
    xq[put % XQ_SLOTS] = *r;
    __atomic_store_n(&xq_put, put + 1, __ATOMIC_RELEASE);
}

// Core 3, from psmac_usb_poll: at most 32 reports a turn
void psmac_xhci_poll(void)
{
    uint32_t get = __atomic_load_n(&xq_get, __ATOMIC_RELAXED);
    uint32_t put = __atomic_load_n(&xq_put, __ATOMIC_ACQUIRE);
    int full = __atomic_load_n(&xq_full, __ATOMIC_ACQUIRE);
    if (get == put && !full) {
        return;
    }
    psmac_input_from(ALICE_SRC_USB, 0);
    if (full) {
        // reports were lost: let go of every key rather than leave one held
        frf_native_usb_keyboard_force_release();
        __atomic_store_n(&xq_get, put, __ATOMIC_RELEASE);
        __atomic_store_n(&xq_full, 0, __ATOMIC_RELEASE);
        return;
    }
    for (int n = 0; n < 32 && get != put; n++, get++) {
        const struct XhciReport* r = &xq[get % XQ_SLOTS];
        if (r->kind == XQ_KEYS) {
            frf_native_usb_keyboard_boot_report(r->keys);
            xq_keys_given++;
        } else if (r->kind == XQ_MOUSE) {
            aga_virtual_mouse_update(r->a, r->b, r->buttons);
            xq_moves_given++;
        } else if (r->kind == XQ_WHEEL) {
            pt_mouse_extra(r->a, r->b, r->buttons);
        } else if (r->kind == XQ_RELEASE) {
            frf_native_usb_keyboard_force_release();
        }
    }
    __atomic_store_n(&xq_get, get, __ATOMIC_RELEASE);
}

// ---- Alice68's driver (its PSMAC islands rename the report calls to the producers below) ----

#include "xhci/frf_xhci.c"

void psmac_xhci_key_report(const uint8_t report[8])
{
    struct XhciReport r = { .kind = XQ_KEYS };
    for (int i = 0; i < 8; i++) {
        r.keys[i] = report[i];
    }
    xq_push(&r);
}

void psmac_xhci_key_release(void)
{
    struct XhciReport r = { .kind = XQ_RELEASE };
    xq_push(&r);
}

void psmac_xhci_mouse_update(int dx, int dy, unsigned buttons)
{
    struct XhciReport r = { .kind = XQ_MOUSE, .buttons = (uint8_t)buttons, .a = (int16_t)dx, .b = (int16_t)dy };
    xq_push(&r);
}

void psmac_xhci_wheel(int wheel, int pan, unsigned buttons)
{
    struct XhciReport r = { .kind = XQ_WHEEL, .buttons = (uint8_t)buttons, .a = (int16_t)wheel, .b = (int16_t)pan };
    xq_push(&r);
}

// While the driver waits on the controller (enumerations, control requests), the sound output
// still gets its turn, about every 200 us, as it would in core 1's loop
void psmac_xhci_wait_turn(void)
{
    static uint64_t next;
    uint64_t t = now_ticks();
    if ((int64_t)(t - next) >= 0) {
        next = t + tick_hz() / 5000u;
        psmac_audio_poll();
    }
}

// NOTIFY_XHCI_RESET: the VideoCore loads the VL805's firmware again after the PCIe reset
// (the device at bus 1, slot 0, function 0)
int psmac_xhci_notify_reset(void)
{
    uint32_t v = 0;
    int err = -9;
    for (int i = 0; i < 50 && err == -9; i++) {
        err = alice_mbox(0x00030058u, 1u << 20, 0, &v);
        if (err == -9) {
            mdelay(20);                         // the WiFi has the mailbox for a moment
        }
    }
    return err;
}

// ---- core 1 ----

static int xhci_up;
static uint64_t next_hub;

static int pool_map(void)
{
    uintptr_t phys = frf_dma_phys;
    uintptr_t va = POOL_VA + phys;
    if (!phys) {
        xlog("[USB] Pi 4: no DMA pool below 1 GiB (mmu.c): the USB-A ports stay off\n");
        return -1;
    }
    // nothing in the kernel uses these 2 MiB through the cached map; clean it out before the
    // uncached alias takes over, so no line written back later can overwrite the controller's data
    arm_flush_cache(LINEAR_MAP + phys, POOL_BYTES);
    arm_dcache_invalidate(LINEAR_MAP + phys, POOL_BYTES);
    mmu_map(phys, va, POOL_BYTES, MMU_ISHARE | MMU_ACCESS | MMU_ATTR_UNCACHED, PAGE_NO_EXEC);
    if (mmu_virt2phys(va) != phys || mmu_virt2phys(va + POOL_BYTES - 1) != phys + POOL_BYTES - 1) {
        xlog("[USB] Pi 4: the DMA pool's uncached alias is not in place: the USB-A ports stay off\n");
        return -1;
    }
    for (uint32_t i = 0; i < POOL_BYTES / 4; i++) {
        ((volatile uint32_t*)va)[i] = 0;
    }
    pool = va;
    xlog("[USB] Pi 4: USB-A ports through the VL805, DMA pool %p-%p (uncached at %p)\n", (void*)phys,
         (void*)(phys + POOL_BYTES - 1), (void*)va);
    return 0;
}

static int pcie_mapped(void)
{
    if (mmu_virt2phys(rc) == (uintptr_t)-1 || mmu_virt2phys(mmio_virt) == (uintptr_t)-1) {
        xlog("[USB] Pi 4: the PCIe registers (%p) or window (%p) are not mapped\n", (void*)rc, (void*)mmio_virt);
        return -1;
    }
    return 0;
}

// Core 1, from psmac_usb_start: about half a second with devices plugged in
void psmac_xhci_start(void)
{
    if (pool_map() || pcie_find() || pcie_mapped() || pcie_bringup() || pcie_enumerate()) {
        xlog("[USB] Pi 4: the USB-A ports are not available\n");
        return;
    }
    int rc_ = vl805_reload((volatile uint32_t*)(pool + P_MBOX));
    xlog("[FRF-XHCI] VL805 firmware reload: %s (%d)\n", rc_ ? "FAILED" : "done", rc_);
    mdelay(5);
    for (int i = 0; i < 20 && !link_up(); i++) {
        mdelay(5);                              // the link comes back after the firmware's load
    }
    if (xhci_start()) {
        xlog("[USB] Pi 4: the USB-A ports are not available\n");
        return;
    }
    mdelay(100);                                // let the devices connect
    for (int p = 1; p <= max_ports; p++) {
        port_pending[p] = 0;
        if (rd32(op + 0x400u + 0x10u * (uint32_t)(p - 1)) & 1u) {
            root_attach(p);
        }
    }
    for (int s = 1; s <= MAX_SLOTS; s++) {
        if (devs[s].used && devs[s].is_hub) {
            hub_poll(s);
        }
    }
    xlog("[FRF-XHCI] boot scan done: %u keyboard(s), %u mouse/mice\n", n_kbd, n_mouse);
    frf_post_usb_devices(n_kbd, n_mouse, 0, 0);
    next_hub = now_ticks() + tick_hz() / 20u;
    xhci_up = 1;
}

// Core 1, each turn of its loop: nonzero when there was something to do
int psmac_xhci_service(void)
{
    struct evt e;
    int busy = 0;
    if (!xhci_up) {
        return 0;
    }
    for (int i = 0; i < 32 && evt_get(&e); i++) {
        int type = (int)((e.ctl >> 10) & 63u);
        busy = 1;
        if (type == 32) {
            on_transfer(&e);
        } else if (type == 34 && (e.p0 >> 24) < 256) {
            port_pending[e.p0 >> 24] = 1;
        }
    }
    for (int p = 1; p <= max_ports; p++) {
        if (port_pending[p]) {
            port_pending[p] = 0;
            root_change(p);
            busy = 1;
        }
    }
    if ((int64_t)(now_ticks() - next_hub) >= 0) {
        next_hub = now_ticks() + tick_hz() / 20u;   // the hubs' ports: every 50 ms
        for (int s = 1; s <= MAX_SLOTS; s++) {
            if (devs[s].used && devs[s].is_hub) {
                hub_poll(s);
            }
        }
    }
    return busy;
}

// For the heartbeat (psmac_usb_report): a line every thirty seconds
void psmac_xhci_report(void)
{
    if (!xhci_up) {
        return;
    }
    kprintf("[USB]   Pi 4 xHCI: kb %u, mouse %u; reports given to the Mac: keyboard %u, mouse %u; lost %u\n", n_kbd,
            n_mouse, xq_keys_given, xq_moves_given, xq_lost);
}
