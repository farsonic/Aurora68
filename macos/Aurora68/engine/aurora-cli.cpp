// SPDX-License-Identifier: MPL-2.0
//
// aurora-cli.cpp - the engine without a window (aurora_engine.h): runs the Power Macintosh for some seconds of
// real time, prints the engine's log and its status each second, and writes the last picture as a PPM. It checks
// the engine on Linux and on the Mac where the application cannot be watched, and is what a bug report runs.
//
//   aurora-cli ROM [--cd IMAGE] [--hd IMAGE] [--hd2 IMAGE] [--ram MIB] [--speed N] [--storage PATH] [--jit]
//              [--hd-read-only] [--seconds N] [--shot FILE.ppm] [--click-at SECONDS]

#include "aurora_engine.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void printLine(void*, const char* line)
{
    printf("%s\n", line);
    fflush(stdout);
}

static int writeShot(AuroraMachine* machine, const char* path)
{
    uint32_t width = 0;
    uint32_t height = 0;
    aurora_frame(machine, nullptr, 0, &width, &height);
    if (width == 0 || height == 0) {
        printf("[cli] no picture: the Macintosh has set no display mode\n");
        return -1;
    }
    uint32_t* pixels = (uint32_t*)malloc((size_t)width * height * 4);
    if (pixels == nullptr || aurora_frame(machine, pixels, (size_t)width * height, &width, &height) == 0) {
        free(pixels);
        return -1;
    }
    FILE* file = fopen(path, "wb");
    if (file == nullptr) {
        free(pixels);
        return -1;
    }
    fprintf(file, "P6\n%u %u\n255\n", width, height);
    for (size_t i = 0; i < (size_t)width * height; i++) {
        const uint8_t rgb[3] = {(uint8_t)(pixels[i] >> 16), (uint8_t)(pixels[i] >> 8), (uint8_t)pixels[i]};
        fwrite(rgb, 1, 3, file);
    }
    fclose(file);
    free(pixels);
    printf("[cli] %ux%u picture written to %s\n", width, height, path);
    return 0;
}

int main(int argc, char** argv)
{
    AuroraPpcConfig config = {};
    int seconds = 30;
    int click_at = -1;
    const char* shot = nullptr;
    for (int i = 1; i < argc; i++) {
        const bool more = i + 1 < argc;
        if (!strcmp(argv[i], "--cd") && more) {
            config.cd_path = argv[++i];
        } else if (!strcmp(argv[i], "--hd") && more) {
            config.hd_path = argv[++i];
        } else if (!strcmp(argv[i], "--hd2") && more) {
            config.hd2_path = argv[++i];
        } else if (!strcmp(argv[i], "--ram") && more) {
            config.ram_mib = (uint32_t)strtoul(argv[++i], nullptr, 0);
        } else if (!strcmp(argv[i], "--speed") && more) {
            config.speed = (uint32_t)strtoul(argv[++i], nullptr, 0);
        } else if (!strcmp(argv[i], "--storage") && more) {
            config.storage_path = argv[++i];
        } else if (!strcmp(argv[i], "--seconds") && more) {
            seconds = atoi(argv[++i]);
        } else if (!strcmp(argv[i], "--shot") && more) {
            shot = argv[++i];
        } else if (!strcmp(argv[i], "--click-at") && more) {
            click_at = atoi(argv[++i]);
        } else if (!strcmp(argv[i], "--jit")) {
            config.jit = 1;
        } else if (!strcmp(argv[i], "--hd-read-only")) {
            config.hd_read_only = 1;
        } else if (!strcmp(argv[i], "--large-modes")) {
            config.large_modes = 1;
        } else if (argv[i][0] != '-' && config.rom_path == nullptr) {
            config.rom_path = argv[i];
        } else {
            fprintf(stderr, "usage: %s ROM [--cd IMAGE] [--hd IMAGE] [--hd2 IMAGE] [--ram MIB] [--speed N] "
                    "[--storage PATH] [--jit] [--hd-read-only] [--large-modes] [--seconds N] [--shot FILE.ppm] "
                    "[--click-at SECONDS]\n", argv[0]);
            return 2;
        }
    }
    char error[512];
    AuroraMachine* machine = aurora_ppc_create(&config, error, sizeof(error));
    if (machine == nullptr) {
        fprintf(stderr, "[cli] %s\n", error);
        return 1;
    }
    aurora_set_log(machine, printLine, nullptr);
    if (aurora_start(machine) != 0) {
        fprintf(stderr, "[cli] the machine's thread cannot be started\n");
        aurora_destroy(machine);
        return 1;
    }
    for (int s = 1; s <= seconds; s++) {
        sleep(1);
        if (s == click_at) {
            aurora_mouse(machine, 0, 0, 1);
            usleep(100000);
            aurora_mouse(machine, 0, 0, 0);
        }
        AuroraStatus status;
        aurora_status(machine, &status);
        uint32_t width = 0;
        uint32_t height = 0;
        const uint32_t frame = aurora_frame(machine, nullptr, 0, &width, &height);
        printf("[cli] %3ds  %llu instructions  %u MIPS  speed %u  asleep %u%%  disk %u/%u  picture %ux%u #%u%s%s\n",
               s, (unsigned long long)status.instructions, status.mips, status.speed, status.asleep_percent,
               status.disk_reads, status.disk_writes, width, height, frame, status.stopped ? "  stopped: " : "",
               status.stopped ? status.why : "");
        fflush(stdout);
        if (status.stopped) {
            break;
        }
    }
    const int shot_result = shot != nullptr ? writeShot(machine, shot) : 0;
    aurora_destroy(machine);
    return shot_result == 0 ? 0 : 1;
}
