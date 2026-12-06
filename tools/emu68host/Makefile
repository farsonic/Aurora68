# SPDX-License-Identifier: MPL-2.0
#
# Aurora68 on macOS, phase 1 (docs/native/01-plan.md): Emu68's 68k translator built as a program, from the
# same emu68/src files the Pi kernel compiles. Nothing here changes the kernel's own build (CMakeLists.txt).
#
# Two builds of the same driver (emu68/src/hosted/host_main.c), freestanding with the kernel's flags:
#   build/emu68host/be/emu68-hosted   big-endian, as the kernel is      (run with qemu-aarch64_be)
#   build/emu68host/le/emu68-hosted   little-endian, as a Mac process   (run with qemu-aarch64)
# `make test` translates the test programs with both and requires the same AArch64 code from each.
# On the Mac itself: `make mac` builds build/emu68host/mac/emu68-hosted natively with Homebrew's GCC (brew install
# gcc), and `make mac-test` checks it against the results the Linux builds give (tests/mac/, made by `make mac-kit`).

.DEFAULT_GOAL := all

EMU68  := ../../emu68
BUILD  := ../../build/emu68host
CC     := aarch64-linux-gnu-gcc
AS68   ?= m68k-linux-gnu-as
LD68   ?= m68k-linux-gnu-ld
OBJCOPY68 ?= m68k-linux-gnu-objcopy

# The kernel's compile options (CMakeLists.txt add_compile_options), less the byte order and the tuning
CFLAGS := -std=gnu2x -ffreestanding -O3 -march=armv8-a+crc -fomit-frame-pointer -fno-exceptions \
          -fno-unwind-tables -fno-asynchronous-unwind-tables -fno-stack-protector -fno-pic -fno-pie \
          -fno-semantic-interposition -falign-functions=32 -Wall -Wextra -Werror -mno-outline-atomics \
          -ffixed-x12 \
          $(foreach r,19 20 21 22 23 24 25 26,-ffixed-q$(r) -ffixed-v$(r) -ffixed-d$(r))
DEFS   := -DRASPI -DPISTORM_ANY_MODEL -DPISTORM -DPSMAC -DEMU68_VERSION_MAJOR=1 -DEMU68_VERSION_MINOR=1 \
          -DEMU68_HOSTED
DEFS   += $(EXTRA_DEFS)          # e.g. make EXTRA_DEFS=-DSOMETHING BUILD=../../build/emu68host-x
INCS   := -I$(EMU68)/include -I$(BUILD)/include -I$(EMU68)/src/psmac
# Linked above 4 GB, as on a Mac (__PAGEZERO), so that the low 4 GB are free for the 68k
LDFLAGS := -nostdlib -nostartfiles -nodefaultlibs -static -Wl,--build-id=none -Wl,-e,_start -Wl,-Ttext-segment=0x200000000

# Files compiled with the 68k registers fixed, as CMakeLists.txt does; x11 is the PC here (M68k.h), so it is fixed as
# x18 is on the Pi instead of call-saved (x18 stays fixed: the system's register on macOS)
FIXED_REGS := -ffixed-x11 -ffixed-x12 -ffixed-x18 $(foreach r,13 14 15 16 17 19 20 21 22 23 24 25 26 27 28 29,-ffixed-x$(r))
SAVED_TEMPS := $(foreach r,4 5 6 7 8 9 10,-fcall-saved-x$(r))

TRANSLATOR := M68k_Translator.c M68k_SR.c M68k_MULDIV.c M68k_MOVE.c M68k_EA.c M68k_LINE0.c M68k_LINE4.c \
              M68k_LINE5.c M68k_LINE6.c M68k_LINE8.c M68k_LINE9.c M68k_LINEB.c M68k_LINEC.c M68k_LINED.c \
              M68k_LINEE.c M68k_LINEF.c M68k_Exception.c M68k_CC.c M68k_ExceptionEntry.c
BASE       := support.c cache.c globals.c tlsf.c md5.c aarch64/RegisterAllocator64.c
MATH       := $(patsubst $(EMU68)/src/%,%,$(wildcard $(EMU68)/src/math/*.c))
# The Macintosh's parts the translator emits code for: the exact FPU and the helper-call frame (psmac_mmufault.c)
PSMAC      := psmac/psmac_mmufault.c psmac/psmac_fpu.c psmac/psmac_fpu_math.c
SOFTFLOAT  := $(shell sed -n 's|^    src/\(psmac/third_party/softfloat/.*\.c\)$$|\1|p' $(EMU68)/src/psmac/third_party/softfloat/files.cmake)
HOSTED     := hosted/host_main.c hosted/host_stubs.c hosted/host_emit.c
HOSTED_ASM := hosted/host_run.S
SRCS       := $(TRANSLATOR) $(BASE) $(MATH) $(PSMAC) $(SOFTFLOAT) $(HOSTED) hosted/host_linux.c

SF_INCS    := -I$(EMU68)/src/psmac/third_party/softfloat -I$(EMU68)/src/psmac/third_party/softfloat/include \
              -I$(EMU68)/src/psmac/third_party/softfloat/68881

# Per-file options, as CMakeLists.txt sets them
FLAGS_M68k_ExceptionEntry.c   := $(SAVED_TEMPS) $(FIXED_REGS)
FLAGS_math/96bit.c            := $(SAVED_TEMPS) $(FIXED_REGS)
FLAGS_math/__rem_pio2_large.c := -Wno-error=maybe-uninitialized $(SAVED_TEMPS) $(FIXED_REGS)
FLAGS_math/__rem_pio2.c       := -Wno-error=maybe-uninitialized $(SAVED_TEMPS) $(FIXED_REGS)
FLAGS_psmac/psmac_fpu.c       := -mgeneral-regs-only $(SF_INCS)
FLAGS_psmac/psmac_fpu_math.c  := -mgeneral-regs-only $(SF_INCS)
$(foreach f,$(SOFTFLOAT),$(eval FLAGS_$(f) := -mgeneral-regs-only -Wno-unused-label -Wno-implicit-fallthrough -Wno-sign-compare $(SF_INCS)))

define variant
$(BUILD)/$(1)/%.o: $(EMU68)/src/%.c $(BUILD)/include/version.h
	@mkdir -p $$(dir $$@)
	$(CC) $(CFLAGS) -m$(2)-endian $(DEFS) $(INCS) $$(FLAGS_$$*.c) -MMD -MP -c -o $$@ $$<

$(BUILD)/$(1)/%.o: $(EMU68)/src/%.S
	@mkdir -p $$(dir $$@)
	$(CC) -m$(2)-endian -MMD -MP -c -o $$@ $$<

$(BUILD)/$(1)/emu68-hosted: $(addprefix $(BUILD)/$(1)/,$(SRCS:.c=.o) $(HOSTED_ASM:.S=.o))
	$(CC) -m$(2)-endian $(LDFLAGS) $(3) -o $$@ $$^
endef

BE_LDFLAGS := -Wl,-EB
$(eval $(call variant,be,big,$(BE_LDFLAGS)))
$(eval $(call variant,le,little,))

# The Mac: the same sources and options, built on the Mac by Homebrew's GCC (Apple's Clang cannot reserve v19-v26),
# with host_darwin.c for host_linux.c. Mach-O is position-independent and has no -static, -Ttext or _start.
MAC_CC     ?= $(lastword $(shell ls /opt/homebrew/bin/gcc-[0-9]* /usr/local/bin/gcc-[0-9]* 2>/dev/null | sort -t- -k2 -n))
# Apple's ABI makes a plain char signed; the kernel's (and Linux's) AArch64 ABI makes it unsigned, as the code expects.
MAC_CFLAGS := $(filter-out -fno-pic -fno-pie,$(CFLAGS)) -funsigned-char
MAC_SRCS   := $(filter-out hosted/host_linux.c,$(SRCS)) hosted/host_darwin.c

$(BUILD)/mac/%.o: $(EMU68)/src/%.c $(BUILD)/include/version.h
	@mkdir -p $(dir $@)
	$(MAC_CC) $(MAC_CFLAGS) $(DEFS) $(INCS) $(FLAGS_$*.c) -MMD -MP -c -o $@ $<

$(BUILD)/mac/%.o: $(EMU68)/src/%.S
	@mkdir -p $(dir $@)
	$(MAC_CC) -MMD -MP -c -o $@ $<

$(BUILD)/mac/emu68-hosted: $(addprefix $(BUILD)/mac/,$(MAC_SRCS:.c=.o) $(HOSTED_ASM:.S=.o))
	$(MAC_CC) -o $@ $^

mac:
	@test -n "$(MAC_CC)" || { echo "no GCC found: brew install gcc (or make mac MAC_CC=gcc-15)"; exit 1; }
	$(MAKE) $(BUILD)/mac/emu68-hosted

mac-test: mac
	tests/mac-test.sh $(BUILD)/mac/emu68-hosted tests/mac

# the headers each object was compiled from (-MMD), so that a changed header rebuilds what uses it
-include $(shell find $(BUILD)/be $(BUILD)/le $(BUILD)/mac -name '*.d' 2>/dev/null)

all: $(BUILD)/be/emu68-hosted $(BUILD)/le/emu68-hosted

$(BUILD)/include/version.h: $(EMU68)/include/version.h.in
	@mkdir -p $(dir $@)
	sed -e 's/@VERSTRING@/$$VER: Emu68 hosted/' -e 's/@GIT_SHA@/hosted/' -e 's/@VARIANT@/hosted/' \
	    -e 's/@CMAKE_PROJECT_VERSION_MAJOR@/1/' -e 's/@CMAKE_PROJECT_VERSION_MINOR@/1/' \
	    -e 's/@CMAKE_PROJECT_VERSION_PATCH@/0/' $< > $@

# The translation tests (m68k-linux-gnu binutils), flat binaries loaded at 0x10000. The run tests (tests/run_*.s,
# with wrap_linux.s for the reference) are built by tests/run.sh.
TESTS := $(patsubst tests/%.s,$(BUILD)/tests/%.bin,$(filter-out tests/run_%.s tests/wrap_%.s,$(wildcard tests/*.s)))

$(BUILD)/tests/%.bin: tests/%.s
	@mkdir -p $(dir $@)
	$(AS68) -m68040 -o $(BUILD)/tests/$*.o $<
	$(LD68) -Ttext=0x10000 -o $(BUILD)/tests/$*.elf $(BUILD)/tests/$*.o
	$(OBJCOPY68) -O binary $(BUILD)/tests/$*.elf $@

test: all $(TESTS)
	./compare.sh $(BUILD)
	tests/run.sh $(BUILD)
	tests/mac-kit.sh $(BUILD) tests/mac --check

# the Mac's expected results (tests/mac/), from the little-endian Linux build and qemu-m68k
mac-kit: all $(TESTS)
	tests/run.sh $(BUILD)
	tests/mac-kit.sh $(BUILD) tests/mac

.PHONY: all test mac mac-test mac-kit
