# SPDX-License-Identifier: MPL-2.0
#
# The engine of Aurora68's native application (aurora_engine.h) as a static library, and aurora-cli, which runs it
# without a window. The machine is emu68/src/ppcsys, the same sources the kernel compiles. Builds with Apple's
# clang on the Mac (`make`, nothing more needed than the Command Line Tools) and with GCC or clang on Linux.

EMU68 := ../../../emu68
BUILD := ../../../build/aurora-engine
CXX ?= c++
CXXFLAGS := -std=c++17 -O2 -g -Wall -Wextra -Werror -fno-exceptions -fno-rtti -fno-strict-aliasing \
            -ffp-contract=off -I$(EMU68)/include
LDLIBS := -lpthread

PPC := cpu cpu_fpu mmu unwind jit jit_translate gossamer grackle heathrow via_cuda adb i2c_devices nvram escc \
       mesh dbdma ata atapi ati_rage display_card
OBJECTS := $(patsubst %,$(BUILD)/ppc/%.o,$(PPC)) $(BUILD)/aurora_ppc.o
HEADERS := $(wildcard $(EMU68)/include/emu68/ppc/*.hpp) aurora_engine.h ../../../tools/ppchost/jit_host.hpp \
           $(EMU68)/src/psmac/psmac_ppc_card_rom.h

all: $(BUILD)/libaurora.a $(BUILD)/aurora-cli

$(BUILD)/ppc/%.o: $(EMU68)/src/ppcsys/%.cpp $(HEADERS)
	@mkdir -p $(BUILD)/ppc
	$(CXX) $(CXXFLAGS) -c -o $@ $<

$(BUILD)/aurora_ppc.o: aurora_ppc.cpp $(HEADERS)
	@mkdir -p $(BUILD)
	$(CXX) $(CXXFLAGS) -c -o $@ $<

$(BUILD)/libaurora.a: $(OBJECTS)
	ar rcs $@ $^

$(BUILD)/aurora-cli: aurora-cli.cpp $(BUILD)/libaurora.a
	$(CXX) $(CXXFLAGS) -o $@ aurora-cli.cpp $(BUILD)/libaurora.a $(LDLIBS)

.PHONY: all
