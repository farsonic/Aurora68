<!-- SPDX-License-Identifier: MPL-2.0 -->
# The 6502 core from Aurora65

`a65_cpu.c` and `a65_cpu.h` are Aurora65's 6502/65C02 (`src/core/`, at 0d9107a, 23 November 2026), copied
unchanged on 13 December 2026 for the Lisa's floppy controller, a 6504: an NMOS 6502 with 13 address lines
and no NMI. Aurora65 is MPL-2.0 like this tree. `../lisa_6504.c` compiles it under other names
(`lisa6504Init`, `lisa6504Step`) so it can sit in the same kernel as Aurora65's own copy.
