// SPDX-License-Identifier: MPL-2.0
//
// aurora_engine.h - Aurora68's machines as a library for a native application (docs/native/01-plan.md, phase 3).
//
// One machine per process for now: the Power Macintosh G3 (the same core and chips the Pi kernel runs with
// mac.cpu=ppc, emu68/src/ppcsys). The 68k solo board joins behind the same calls when phase 2 has it running
// natively. The machine runs on a thread of its own, paced to real time; everything here may be called from any
// other thread (the application's main thread): input is queued for the machine's thread and the picture is
// copied out of a buffer the machine's thread fills.

#ifndef AURORA_ENGINE_H
#define AURORA_ENGINE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct AuroraMachine AuroraMachine;

typedef struct AuroraPpcConfig {
    const char* rom_path;       // the Beige G3's 4 MB ROM (79D68D63)
    const char* cd_path;        // a CD image of 2048-byte sectors (.iso, .cdr, .toast), or NULL for an empty drive
    const char* hd_path;        // an ATA hard disk image, or NULL
    const char* hd2_path;       // a second ATA disk (the second channel's drive 1), or NULL
    const char* storage_path;   // where NVRAM and parameter RAM are kept between runs (two files: PATH, PATH.pram),
                                // or NULL to keep them in memory only
    uint32_t ram_mib;           // 32 to 768, a sum of at most three DIMMs of 8 to 256 MB (0: 256)
    uint32_t speed;             // instructions a microsecond of machine time; 0: a real G3/233's (67) or less if
                                // this computer cannot keep up
    int hd_read_only;           // nonzero: what the guest writes to the hard disks is kept in memory and lost
    int large_modes;            // nonzero: the display also offers 1600x1200 and 1920x1080
    int jit;                    // nonzero: the PowerPC translator (docs/ppc/08-speed.md) where it can run (arm64);
                                // elsewhere, or when it cannot be set up, the interpreter, with a log line
} AuroraPpcConfig;

// The machine, not yet running. NULL with the reason in `error` when it cannot be made (no ROM, the wrong ROM,
// a RAM size that is not DIMMs, a disc that is a raw image...).
AuroraMachine* aurora_ppc_create(const AuroraPpcConfig* config, char* error, size_t error_size);

// Diagnostics: one line at a time, without a newline, from the machine's thread. Set before aurora_start.
typedef void (*AuroraLogFn)(void* opaque, const char* line);
void aurora_set_log(AuroraMachine* machine, AuroraLogFn log, void* opaque);

int aurora_start(AuroraMachine* machine);           // 0 when its thread is running
void aurora_stop(AuroraMachine* machine);           // waits for the thread; NVRAM and PRAM are saved
void aurora_destroy(AuroraMachine* machine);        // stops it first if it runs

// Paused, the machine's thread waits and machine time does not pass
void aurora_pause(AuroraMachine* machine, int paused);
// The restart button: the machine starts again from its ROM (the disks stay)
void aurora_reset(AuroraMachine* machine);

// The picture. Copies the latest complete frame as 0x00RRGGBB pixels, `*width` by `*height`, into `pixels`
// (`capacity` pixels). Returns 0 while the guest has set no mode (or when `capacity` is too small: the size is
// still given), else the frame's sequence number, which changes with every new picture: compare it with the last
// to skip copying an unchanged one (`pixels` may be NULL to ask only).
uint32_t aurora_frame(AuroraMachine* machine, uint32_t* pixels, size_t capacity, uint32_t* width, uint32_t* height);

// Input, as an ADB keyboard and mouse. Key codes are ADB's (the same as macOS's virtual key codes for most keys;
// the application maps the few that differ). The mouse moves by deltas; its button is down or up.
void aurora_key(AuroraMachine* machine, uint8_t adb_code, int down);
void aurora_mouse(AuroraMachine* machine, int delta_x, int delta_y, int button_down);

// The disc in the CD-ROM drive: a new image, or NULL to take it out. 0 when it was accepted.
int aurora_insert_cd(AuroraMachine* machine, const char* path, char* error, size_t error_size);

// A hard disk image for disk 0 (the first channel's) or 1 (the second's), or NULL for none, while the machine runs.
// The Macintosh finds it at its next restart (aurora_reset), as a real one finds a drive fitted with the power off.
int aurora_set_disk(AuroraMachine* machine, int which, const char* path, char* error, size_t error_size);

typedef struct AuroraStatus {
    uint64_t instructions;      // executed since the start
    uint32_t mips;              // millions of instructions a second, over the last second
    uint32_t speed;             // instructions a microsecond of machine time now
    uint32_t asleep_percent;    // of the last second, waiting for real time
    uint32_t disk_reads;        // blocks read from all disks
    uint32_t disk_writes;
    int running;                // the thread runs
    int stopped;                // the core stopped: switched off, or a fatal error (see `why`)
    char why[96];
} AuroraStatus;
void aurora_status(AuroraMachine* machine, AuroraStatus* status);

#ifdef __cplusplus
}
#endif

#endif
