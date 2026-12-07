// SPDX-License-Identifier: MPL-2.0
//
// aurora_ppc.cpp - the Power Macintosh G3 behind aurora_engine.h (docs/native/01-plan.md, phase 3).
//
// The machine is emu68/src/ppcsys, the same files the Pi kernel compiles for mac.cpu=ppc and tools/ppchost's
// run_gossamer runs on a development machine; this file is the host around it, as psmac_ppc.cpp is on the Pi:
// the ROM and disk images as files, NVRAM and PRAM in two files, the clock, the display card of our own (its
// driver ROM is the kernel's, psmac_ppc_card_rom.h) with the usual Macintosh sizes, an ADB keyboard and mouse,
// and a thread that runs the core in slices of machine time and sleeps when it is ahead of real time. The
// translator, when asked for, is set up as run_gossamer sets it up (tools/ppchost/jit_host.hpp: MAP_JIT and
// pthread_jit_write_protect_np on the Mac).

#include "aurora_engine.h"

#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "emu68/ppc/cpu.hpp"
#include "emu68/ppc/gossamer.hpp"
#include "emu68/ppc/jit.hpp"
#include "../../../tools/ppchost/jit_host.hpp"
#include "../../../emu68/src/psmac/psmac_ppc_card_rom.h"

using namespace Emu68::PPC;

namespace {

constexpr uint32_t BLOCK_SIZE = 512;
constexpr int DISKS = 4;                        // the two IDE channels' drives 0 and 1
constexpr int DISK_HD = 0;                      // the first channel's drive 0
constexpr int DISK_HD2 = 3;                     // the second channel's drive 1
constexpr int DISK_CD = 2;                      // the second channel's drive 0, where a Beige G3 has its CD-ROM
constexpr uint32_t CARD_VRAM = 16 * 0x100000;
constexpr uint32_t MAX_WIDTH = 1920;
constexpr uint32_t MAX_HEIGHT = 1200;
constexpr uint32_t G3_SPEED = 67;               // instructions a microsecond: a real G3/233 (docs/ppc/05-kernel.md)
constexpr uint32_t SLICE_MICROSECONDS = 1000;   // machine time between two looks at input, the picture, the clock
constexpr int INPUT_RING = 256;
constexpr uint64_t FRAME_MICROSECONDS = 16667;  // pictures at most 60 times a second of real time

enum InputKind {
    INPUT_KEY,
    INPUT_MOUSE,
};

struct Input {
    int kind;
    int a;
    int b;
    int c;
};

// What the guest wrote to a disk that is read-only to it: kept in memory, by block
struct WrittenBlock {
    uint32_t block;
    WrittenBlock* next;
    uint8_t data[BLOCK_SIZE];
};

struct Disk {
    FILE* file;
    uint32_t blocks;
    bool cdrom;
    bool read_only;
    WrittenBlock* written[256];
};

uint64_t nowMicroseconds()
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000u + (uint64_t)ts.tv_nsec / 1000u;
}

// The flags between the application's thread and the machine's
bool flag(const bool* f)
{
    return __atomic_load_n(f, __ATOMIC_ACQUIRE);
}

void setFlag(bool* f, bool value)
{
    __atomic_store_n(f, value, __ATOMIC_RELEASE);
}

bool takeFlag(bool* f)
{
    return __atomic_exchange_n(f, false, __ATOMIC_ACQ_REL);
}

void copyText(char* to, size_t size, const char* text)
{
    if (to == nullptr || size == 0) {
        return;
    }
    snprintf(to, size, "%s", text);
}

}  // namespace

struct AuroraMachine {
    Gossamer machine;
    uint8_t* ram;
    uint8_t* rom;
    uint8_t* card_vram;
    Disk disks[DISKS];
    char storage_path[1024];
    uint32_t wanted_speed;
    bool wanted_jit;
    bool hd_read_only;
    JitHost jit_host;
    bool jit;
    AuroraLogFn log;
    void* log_opaque;

    pthread_t thread;
    pthread_mutex_t lock;                       // the input ring, the frame, the status, the requests
    bool running;
    bool quit;                                  // these four through flag(), setFlag(), takeFlag()
    bool paused;
    bool reset_wanted;
    bool parked;                                // the machine's thread waits and touches neither core nor disks

    Input input[INPUT_RING];
    int input_head;
    int input_tail;

    uint32_t* frame;                            // the latest complete picture, under `lock`
    uint32_t frame_width;
    uint32_t frame_height;
    uint32_t frame_sequence;
    uint32_t pointer_seen;            // the display cards' pointer changes the last picture includes
    uint32_t* drawing;                          // the one being made, by the machine's thread only
    bool mouse_button;

    AuroraStatus status;
    uint32_t disk_reads;
    uint32_t disk_writes;
};

namespace {

void logLine(AuroraMachine* m, const char* format, ...)
{
    if (m->log == nullptr) {
        return;
    }
    char line[512];
    va_list args;
    va_start(args, format);
    vsnprintf(line, sizeof(line), format, args);
    va_end(args);
    m->log(m->log_opaque, line);
}

// ---- the machine's host callbacks (GossamerHost); all on the machine's thread ----

void hostLog(void* opaque, const char* line)
{
    logLine((AuroraMachine*)opaque, "[PPC] %s", line);
}

void serialOut(void*, int, uint8_t)
{
}

int serialIn(void*, int)
{
    return -1;
}

void storagePathFor(AuroraMachine* m, StorageKind kind, char* path, size_t size)
{
    snprintf(path, size, "%s%s", m->storage_path, kind == STORAGE_NVRAM ? "" : ".pram");
}

bool storageLoad(void* opaque, StorageKind kind, uint8_t* data, uint32_t size)
{
    AuroraMachine* m = (AuroraMachine*)opaque;
    if (m->storage_path[0] == 0) {
        return false;
    }
    char path[1100];
    storagePathFor(m, kind, path, sizeof(path));
    FILE* file = fopen(path, "rb");
    if (file == nullptr) {
        return false;
    }
    const bool whole = fread(data, 1, size, file) == size;
    fclose(file);
    return whole;
}

void storageSave(void* opaque, StorageKind kind, const uint8_t* data, uint32_t size)
{
    AuroraMachine* m = (AuroraMachine*)opaque;
    if (m->storage_path[0] == 0) {
        return;
    }
    char path[1100];
    storagePathFor(m, kind, path, sizeof(path));
    FILE* file = fopen(path, "wb");
    if (file == nullptr) {
        logLine(m, "[host] cannot write %s", path);
        return;
    }
    fwrite(data, 1, size, file);
    fclose(file);
}

uint32_t timeOfDay(void*)
{
    // Seconds from 1904 to 1970, then local time
    const time_t now = time(nullptr);
    struct tm local;
    localtime_r(&now, &local);
    return (uint32_t)(now + local.tm_gmtoff) + 2082844800u;
}

void powerRequest(void* opaque, PowerRequest request)
{
    AuroraMachine* m = (AuroraMachine*)opaque;
    logLine(m, "[host] the Macintosh asked to %s", request == POWER_RESTART ? "restart" : "switch off");
}

uint32_t diskBlocks(void* opaque, int disk)
{
    AuroraMachine* m = (AuroraMachine*)opaque;
    return disk >= 0 && disk < DISKS && m->disks[disk].file != nullptr ? m->disks[disk].blocks : 0;
}

WrittenBlock* findWritten(Disk* d, uint32_t block)
{
    for (WrittenBlock* w = d->written[block & 255]; w != nullptr; w = w->next) {
        if (w->block == block) {
            return w;
        }
    }
    return nullptr;
}

bool diskRead(void* opaque, int disk, uint32_t block, uint32_t count, uint8_t* data)
{
    AuroraMachine* m = (AuroraMachine*)opaque;
    if (diskBlocks(m, disk) == 0 || block >= m->disks[disk].blocks || count > m->disks[disk].blocks - block) {
        return false;
    }
    Disk* d = &m->disks[disk];
    m->disk_reads += count;
    for (uint32_t i = 0; i < count; i++) {
        const WrittenBlock* w = d->read_only ? findWritten(d, block + i) : nullptr;
        if (w != nullptr) {
            memcpy(data + i * BLOCK_SIZE, w->data, BLOCK_SIZE);
        } else if (fseeko(d->file, (off_t)(block + i) * BLOCK_SIZE, SEEK_SET) != 0 ||
                   fread(data + i * BLOCK_SIZE, 1, BLOCK_SIZE, d->file) != BLOCK_SIZE) {
            return false;
        }
    }
    return true;
}

bool diskWrite(void* opaque, int disk, uint32_t block, uint32_t count, const uint8_t* data)
{
    AuroraMachine* m = (AuroraMachine*)opaque;
    if (diskBlocks(m, disk) == 0 || block >= m->disks[disk].blocks || count > m->disks[disk].blocks - block) {
        return false;
    }
    Disk* d = &m->disks[disk];
    if (d->cdrom) {
        return false;
    }
    m->disk_writes += count;
    for (uint32_t i = 0; i < count; i++) {
        if (d->read_only) {
            WrittenBlock* w = findWritten(d, block + i);
            if (w == nullptr) {
                w = (WrittenBlock*)malloc(sizeof(WrittenBlock));
                if (w == nullptr) {
                    return false;
                }
                w->block = block + i;
                w->next = d->written[(block + i) & 255];
                d->written[(block + i) & 255] = w;
            }
            memcpy(w->data, data + i * BLOCK_SIZE, BLOCK_SIZE);
        } else if (fseeko(d->file, (off_t)(block + i) * BLOCK_SIZE, SEEK_SET) != 0 ||
                   fwrite(data + i * BLOCK_SIZE, 1, BLOCK_SIZE, d->file) != BLOCK_SIZE) {
            return false;
        }
    }
    return true;
}

DiskKind diskKind(void* opaque, int disk)
{
    AuroraMachine* m = (AuroraMachine*)opaque;
    return disk >= 0 && disk < DISKS && m->disks[disk].cdrom ? DISK_CDROM : DISK_HARD;
}

// ---- disks ----

void closeDisk(Disk* d)
{
    if (d->file != nullptr) {
        fflush(d->file);
        fclose(d->file);
    }
    for (int i = 0; i < 256; i++) {
        WrittenBlock* w = d->written[i];
        while (w != nullptr) {
            WrittenBlock* next = w->next;
            free(w);
            w = next;
        }
        d->written[i] = nullptr;
    }
    d->file = nullptr;
    d->blocks = 0;
}

// A disc image must be 2048-byte sectors and nothing else; a raw image (2352-byte sectors) is refused by name
bool openDisk(Disk* d, const char* path, bool cdrom, bool read_only, char* error, size_t error_size)
{
    d->cdrom = cdrom;
    d->read_only = read_only || cdrom;
    if (path == nullptr || path[0] == 0) {
        return true;
    }
    d->file = fopen(path, d->read_only ? "rb" : "r+b");
    if (d->file == nullptr) {
        char text[1200];
        snprintf(text, sizeof(text), "cannot open %s%s", path, d->read_only ? "" : " for writing");
        copyText(error, error_size, text);
        return false;
    }
    fseeko(d->file, 0, SEEK_END);
    const off_t size = ftello(d->file);
    if (cdrom) {
        static const uint8_t SYNC[12] = {0, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0};
        uint8_t start[12] = {};
        fseeko(d->file, 0, SEEK_SET);
        if (fread(start, 1, sizeof(start), d->file) == sizeof(start) && memcmp(start, SYNC, sizeof(SYNC)) == 0) {
            char text[1200];
            snprintf(text, sizeof(text), "%s is a raw CD image (2352-byte sectors): convert it to 2048-byte sectors "
                     "(an .iso or .cdr) first", path);
            copyText(error, error_size, text);
            closeDisk(d);
            return false;
        }
    }
    d->blocks = (uint32_t)(size / BLOCK_SIZE);
    return true;
}

// ---- the picture ----

void takeFrame(AuroraMachine* m)
{
    Gossamer* g = &m->machine;
    // A new picture when the frame buffer changed or the card's pointer moved (gossamerCardRow draws it,
    // docs/ppc/09-display-card.md section 4)
    const bool changed = gossamerDisplayChanged(g);
    uint32_t pointer = 0;
    for (int i = 0; i < CARD_COUNT; i++) {
        pointer += g->cards[i].cursor_moves;
    }
    if (!changed && pointer == m->pointer_seen) {
        return;
    }
    m->pointer_seen = pointer;
    DisplayMode mode;
    if (!gossamerDisplayMode(g, &mode) || mode.width > MAX_WIDTH || mode.height > MAX_HEIGHT) {
        return;
    }
    for (uint32_t y = 0; y < mode.height; y++) {
        gossamerDisplayRow(g, &mode, y, m->drawing + (size_t)y * mode.width);
    }
    pthread_mutex_lock(&m->lock);
    uint32_t* done = m->drawing;
    m->drawing = m->frame;
    m->frame = done;
    m->frame_width = mode.width;
    m->frame_height = mode.height;
    m->frame_sequence = m->frame_sequence + 1 == 0 ? 1 : m->frame_sequence + 1;
    pthread_mutex_unlock(&m->lock);
}

// ---- the machine's thread ----

void takeInput(AuroraMachine* m)
{
    pthread_mutex_lock(&m->lock);
    while (m->input_tail != m->input_head) {
        const Input in = m->input[m->input_tail];
        m->input_tail = (m->input_tail + 1) % INPUT_RING;
        pthread_mutex_unlock(&m->lock);
        if (in.kind == INPUT_KEY) {
            gossamerKeyEvent(&m->machine, (uint8_t)in.a, in.b != 0);
        } else {
            gossamerMouseEvent(&m->machine, in.a, in.b, in.c != 0);
        }
        pthread_mutex_lock(&m->lock);
    }
    pthread_mutex_unlock(&m->lock);
}

void* runMachine(void* opaque)
{
    AuroraMachine* m = (AuroraMachine*)opaque;
    Gossamer* g = &m->machine;
    Cpu* cpu = &g->cpu;

    // The translator writes its code and runs it on this thread: MAP_JIT memory's write protection is the thread's
    if (m->wanted_jit && !m->jit) {
        JitOptions options = {};
        m->jit = JitNativeHost::make(&m->jit_host, 64) && jitAttach(cpu, &m->jit_host, &options);
        logLine(m, m->jit ? "[host] the PowerPC translator is on" :
                "[host] the PowerPC translator cannot run here: the interpreter runs the machine");
    }
    if (m->jit) {
        JitNativeHost::writeEnd();
    }

    // The core's rate on this computer first, unpaced, then machine time at that rate or a G3's, whichever
    // is less (85 % of the measured rate, as the kernel starts: docs/ppc/05-kernel.md)
    uint64_t started = nowMicroseconds();
    gossamerRun(g, 20000000);
    uint64_t elapsed = nowMicroseconds() - started;
    const uint32_t measured = elapsed > 0 ? (uint32_t)(cpu->insn_count / elapsed) : G3_SPEED;
    uint32_t speed = m->wanted_speed != 0 ? m->wanted_speed : G3_SPEED;
    if (m->wanted_speed == 0 && measured * 85 / 100 < speed) {
        speed = measured * 85 / 100 > 4 ? measured * 85 / 100 : 4;
    }
    gossamerSetSpeed(g, speed);
    logLine(m, "[host] the %s runs %u million instructions a second here; machine time is %u a "
            "microsecond (a real G3/233: %u)", m->jit ? "translator" : "interpreter", measured, speed, G3_SPEED);

    uint64_t base_wall = nowMicroseconds();
    uint64_t base_count = cpu->insn_count;
    uint64_t second_start = base_wall;
    uint64_t second_count = cpu->insn_count;
    uint64_t asleep = 0;
    uint64_t last_frame = 0;
    while (!flag(&m->quit)) {
        if (flag(&m->paused)) {
            setFlag(&m->parked, true);
            usleep(5000);
            base_wall = nowMicroseconds();
            base_count = cpu->insn_count;
            continue;
        }
        setFlag(&m->parked, false);
        if (takeFlag(&m->reset_wanted)) {
            gossamerReset(g);
            gossamerSetSpeed(g, speed);
            logLine(m, "[host] restarted");
        }
        takeInput(m);
        gossamerRun(g, (uint64_t)speed * SLICE_MICROSECONDS);
        if (cpu->stopped) {
            if (g->power_request == POWER_RESTART) {
                gossamerReset(g);
                gossamerSetSpeed(g, speed);
                continue;
            }
            pthread_mutex_lock(&m->lock);
            m->status.stopped = 1;
            snprintf(m->status.why, sizeof(m->status.why), "%s",
                     g->power_request == POWER_DOWN ? "switched off" :
                     cpu->stop_reason != nullptr ? cpu->stop_reason : "the processor stopped");
            pthread_mutex_unlock(&m->lock);
            logLine(m, "[host] stopped: %s", m->status.why);
            setFlag(&m->parked, true);
            while (!flag(&m->quit) && !flag(&m->reset_wanted)) {
                usleep(20000);
            }
            setFlag(&m->parked, false);
            if (flag(&m->reset_wanted)) {
                pthread_mutex_lock(&m->lock);
                m->status.stopped = 0;
                m->status.why[0] = 0;
                pthread_mutex_unlock(&m->lock);
            }
            continue;
        }
        // Real time: sleep while machine time is ahead; when it falls more than 100 ms behind, give the time up
        const uint64_t now = nowMicroseconds();
        if (now - last_frame >= FRAME_MICROSECONDS) {
            takeFrame(m);
            last_frame = now;
        }
        const uint64_t machine_us = (cpu->insn_count - base_count) / speed;
        const uint64_t wall_us = now - base_wall;
        if (machine_us > wall_us) {
            const uint64_t ahead = machine_us - wall_us;
            usleep((useconds_t)ahead);
            asleep += ahead;
        } else if (wall_us - machine_us > 100000) {
            base_wall = now;
            base_count = cpu->insn_count;
        }
        if (now - second_start >= 1000000) {
            pthread_mutex_lock(&m->lock);
            m->status.instructions = cpu->insn_count;
            m->status.mips = (uint32_t)((cpu->insn_count - second_count) / (now - second_start));
            m->status.speed = speed;
            m->status.asleep_percent = (uint32_t)(asleep * 100 / (now - second_start));
            m->status.disk_reads = m->disk_reads;
            m->status.disk_writes = m->disk_writes;
            pthread_mutex_unlock(&m->lock);
            second_start = now;
            second_count = cpu->insn_count;
            asleep = 0;
        }
    }
    gossamerSaveStorage(g);
    return nullptr;
}

}  // namespace

extern "C" {

AuroraMachine* aurora_ppc_create(const AuroraPpcConfig* config, char* error, size_t error_size)
{
    if (config == nullptr || config->rom_path == nullptr) {
        copyText(error, error_size, "no ROM given");
        return nullptr;
    }
    AuroraMachine* m = (AuroraMachine*)calloc(1, sizeof(AuroraMachine));
    if (m == nullptr) {
        copyText(error, error_size, "out of memory");
        return nullptr;
    }
    pthread_mutex_init(&m->lock, nullptr);
    m->wanted_speed = config->speed;
    m->wanted_jit = config->jit != 0;
    m->hd_read_only = config->hd_read_only != 0;
    copyText(m->storage_path, sizeof(m->storage_path), config->storage_path != nullptr ? config->storage_path : "");

    // The ROM: 4 MB, and the Beige G3's (its checksum is its first word)
    m->rom = (uint8_t*)malloc(ROM_SIZE);
    FILE* file = fopen(config->rom_path, "rb");
    if (m->rom == nullptr || file == nullptr) {
        char text[1200];
        snprintf(text, sizeof(text), "cannot open the ROM %s", config->rom_path);
        copyText(error, error_size, text);
        if (file != nullptr) {
            fclose(file);
        }
        aurora_destroy(m);
        return nullptr;
    }
    const size_t got = fread(m->rom, 1, ROM_SIZE, file);
    fseeko(file, 0, SEEK_END);
    const off_t rom_size = ftello(file);
    fclose(file);
    const uint32_t checksum = ((uint32_t)m->rom[0] << 24) | ((uint32_t)m->rom[1] << 16) | ((uint32_t)m->rom[2] << 8) |
                              m->rom[3];
    if (got != ROM_SIZE || rom_size != (off_t)ROM_SIZE) {
        copyText(error, error_size, "the ROM must be the Power Macintosh G3's 4 MB ROM (79D68D63)");
        aurora_destroy(m);
        return nullptr;
    }
    if (checksum != 0x79D68D63) {
        char text[200];
        snprintf(text, sizeof(text), "this ROM's checksum is %08X: the Beige G3's is 79D68D63", checksum);
        copyText(error, error_size, text);
        aurora_destroy(m);
        return nullptr;
    }

    const uint32_t ram_mib = config->ram_mib != 0 ? config->ram_mib : 256;
    m->ram = (uint8_t*)calloc(ram_mib, 0x100000);
    m->card_vram = (uint8_t*)calloc(1, CARD_VRAM);
    m->frame = (uint32_t*)calloc((size_t)MAX_WIDTH * MAX_HEIGHT, 4);
    m->drawing = (uint32_t*)calloc((size_t)MAX_WIDTH * MAX_HEIGHT, 4);
    if (m->ram == nullptr || m->card_vram == nullptr || m->frame == nullptr || m->drawing == nullptr) {
        copyText(error, error_size, "out of memory");
        aurora_destroy(m);
        return nullptr;
    }

    if (!openDisk(&m->disks[DISK_HD], config->hd_path, false, config->hd_read_only != 0, error, error_size) ||
        !openDisk(&m->disks[DISK_HD2], config->hd2_path, false, config->hd_read_only != 0, error, error_size) ||
        !openDisk(&m->disks[DISK_CD], config->cd_path, true, true, error, error_size)) {
        aurora_destroy(m);
        return nullptr;
    }

    GossamerHost host = {};
    host.opaque = m;
    host.log = hostLog;
    host.serial_out = serialOut;
    host.serial_in = serialIn;
    host.storage_load = storageLoad;
    host.storage_save = storageSave;
    host.time_of_day = timeOfDay;
    host.power = powerRequest;
    host.disk_blocks = diskBlocks;
    host.disk_read = diskRead;
    host.disk_write = diskWrite;
    host.disk_kind = diskKind;
    if (!gossamerInit(&m->machine, &host, m->ram, ram_mib * 0x100000, m->rom)) {
        char text[200];
        snprintf(text, sizeof(text), "%u MB of RAM cannot be made of three DIMMs of 8 to 256 MB", ram_mib);
        copyText(error, error_size, text);
        aurora_destroy(m);
        return nullptr;
    }

    // The display card of our own in slot 14 (docs/ppc/09-display-card.md), in colour, with the sizes a
    // Macintosh monitor had and two of today's
    if (!gossamerAttachCard(&m->machine, 0, m->card_vram, CARD_VRAM, CARD_ROM, sizeof(CARD_ROM))) {
        copyText(error, error_size, "the display card cannot be attached");
        aurora_destroy(m);
        return nullptr;
    }
    const uint32_t colour = CARD_DEPTH_8 | CARD_DEPTH_16 | CARD_DEPTH_32;
    gossamerCardAddMode(&m->machine, 0, 640, 480, CARD_DEPTH_1 | colour);
    gossamerCardAddMode(&m->machine, 0, 800, 600, colour);
    gossamerCardAddMode(&m->machine, 0, 832, 624, colour);
    gossamerCardAddMode(&m->machine, 0, 1024, 768, colour);
    gossamerCardAddMode(&m->machine, 0, 1152, 870, colour);
    gossamerCardAddMode(&m->machine, 0, 1280, 960, colour);
    gossamerCardAddMode(&m->machine, 0, 1280, 1024, colour);
    gossamerCardAddMode(&m->machine, 0, 1440, 900, colour);
    if (config->large_modes) {
        gossamerCardAddMode(&m->machine, 0, 1600, 1200, colour);
        gossamerCardAddMode(&m->machine, 0, 1920, 1080, colour);
    }
    gossamerAddKeyboard(&m->machine);
    gossamerAddMouse(&m->machine);
    return m;
}

void aurora_set_log(AuroraMachine* m, AuroraLogFn log, void* opaque)
{
    m->log = log;
    m->log_opaque = opaque;
}

int aurora_start(AuroraMachine* m)
{
    if (m->running) {
        return 0;
    }
    setFlag(&m->quit, false);
    if (pthread_create(&m->thread, nullptr, runMachine, m) != 0) {
        return -1;
    }
    m->running = true;
    pthread_mutex_lock(&m->lock);
    m->status.running = 1;
    pthread_mutex_unlock(&m->lock);
    return 0;
}

void aurora_stop(AuroraMachine* m)
{
    if (!m->running) {
        return;
    }
    setFlag(&m->quit, true);
    pthread_join(m->thread, nullptr);
    m->running = false;
    pthread_mutex_lock(&m->lock);
    m->status.running = 0;
    pthread_mutex_unlock(&m->lock);
    for (int i = 0; i < DISKS; i++) {
        if (m->disks[i].file != nullptr) {
            fflush(m->disks[i].file);
        }
    }
}

void aurora_destroy(AuroraMachine* m)
{
    if (m == nullptr) {
        return;
    }
    aurora_stop(m);
    for (int i = 0; i < DISKS; i++) {
        closeDisk(&m->disks[i]);
    }
    free(m->ram);
    free(m->rom);
    free(m->card_vram);
    free(m->frame);
    free(m->drawing);
    pthread_mutex_destroy(&m->lock);
    free(m);
}

void aurora_pause(AuroraMachine* m, int paused)
{
    setFlag(&m->paused, paused != 0);
}

void aurora_reset(AuroraMachine* m)
{
    setFlag(&m->reset_wanted, true);
}

uint32_t aurora_frame(AuroraMachine* m, uint32_t* pixels, size_t capacity, uint32_t* width, uint32_t* height)
{
    pthread_mutex_lock(&m->lock);
    const uint32_t sequence = m->frame_sequence;
    const uint32_t w = m->frame_width;
    const uint32_t h = m->frame_height;
    if (width != nullptr) {
        *width = w;
    }
    if (height != nullptr) {
        *height = h;
    }
    const bool fits = (size_t)w * h <= capacity;
    if (sequence != 0 && pixels != nullptr && fits) {
        memcpy(pixels, m->frame, (size_t)w * h * 4);
    }
    pthread_mutex_unlock(&m->lock);
    return sequence != 0 && (pixels == nullptr || fits) ? sequence : 0;
}

static void queueInput(AuroraMachine* m, int kind, int a, int b, int c)
{
    pthread_mutex_lock(&m->lock);
    const int next = (m->input_head + 1) % INPUT_RING;
    if (next != m->input_tail) {
        m->input[m->input_head] = Input{kind, a, b, c};
        m->input_head = next;
    }
    pthread_mutex_unlock(&m->lock);
}

void aurora_key(AuroraMachine* m, uint8_t adb_code, int down)
{
    queueInput(m, INPUT_KEY, adb_code, down != 0, 0);
}

void aurora_mouse(AuroraMachine* m, int delta_x, int delta_y, int button_down)
{
    // The ADB mouse's counters are 7 bits: large moves go as several reports
    while (delta_x != 0 || delta_y != 0 || (button_down != 0) != m->mouse_button) {
        const int step_x = delta_x > 40 ? 40 : (delta_x < -40 ? -40 : delta_x);
        const int step_y = delta_y > 40 ? 40 : (delta_y < -40 ? -40 : delta_y);
        queueInput(m, INPUT_MOUSE, step_x, step_y, button_down);
        m->mouse_button = button_down != 0;
        delta_x -= step_x;
        delta_y -= step_y;
    }
}

// A drive's image is changed while the machine's thread is parked between two slices
static void replaceDisk(AuroraMachine* m, int index, const Disk* replacement)
{
    const bool was_paused = flag(&m->paused);
    setFlag(&m->paused, true);
    while (m->running && !flag(&m->parked)) {
        usleep(1000);
    }
    closeDisk(&m->disks[index]);
    m->disks[index] = *replacement;
    gossamerDiskChanged(&m->machine, index);    // a CD-ROM drive sees the new disc; a hard disk, at the next reset
    setFlag(&m->paused, was_paused);
}

int aurora_insert_cd(AuroraMachine* m, const char* path, char* error, size_t error_size)
{
    Disk replacement = {};
    if (!openDisk(&replacement, path, true, true, error, error_size)) {
        return -1;
    }
    replaceDisk(m, DISK_CD, &replacement);
    return 0;
}

int aurora_set_disk(AuroraMachine* m, int which, const char* path, char* error, size_t error_size)
{
    if (which != 0 && which != 1) {
        copyText(error, error_size, "there are two hard disks, 0 and 1");
        return -1;
    }
    Disk replacement = {};
    if (!openDisk(&replacement, path, false, m->hd_read_only, error, error_size)) {
        return -1;
    }
    replaceDisk(m, which == 0 ? DISK_HD : DISK_HD2, &replacement);
    return 0;
}

void aurora_status(AuroraMachine* m, AuroraStatus* status)
{
    pthread_mutex_lock(&m->lock);
    *status = m->status;
    pthread_mutex_unlock(&m->lock);
}

}  // extern "C"
