<!-- SPDX-License-Identifier: MPL-2.0 -->
# Colour on an FPGA Lisa

Two SystemVerilog modules that give an FPGA Lisa the colour Aurora68's Lisa has (docs/28-lisa.md, sections 58,
60, 62 and 63): the probe, the information call (`$71A6`) with the colour registers 25 to 28, a plane of a colour
for each pixel, and a palette of 256. Written for LisaFPGA (github.com/alexthecat123/LisaFPGA, a Lisa 2 on an
Artix-7 with fx68k as its 68000 and HDMI out), 15 December 2026, when the owner asked for "a patch for Lisa FPGA
for colour". Any FPGA Lisa whose 68000's data input, bus signals and memory writes can be reached can use them.

**Not yet run.** No HDL simulator or synthesis tool was at hand. The behaviour is written twice: `a68fpga.py`, a
model in Python that `fpgatest.py` tests against a small 68000 of its own (96 checks), and the two modules, which
follow it state for state and were checked by reading. The first synthesis will find the typing mistakes a
compiler finds; the first run on a board, the timing.

| File | What it is |
|---|---|
| `a68_bus.sv` | Between the board's data bus and the CPU's data input: the probe, the call, the registers, the pair (with its 2-second lease), the palette's changes, and whether the CPU serves an interrupt. Clock: DOTCK. |
| `a68_plane.sv` | The plane (720 x 364 x 9 bits, 64 block RAMs of 36 Kb), a shadow of the screen (8 more), the palette; stamped from the memory board's SRAM pins as each write happens; read by the HDMI output three pixel clocks ahead. |
| `a68fpga.py`, `fpgatest.py` | The model and its tests: `python3 tools/lisa/fpga/fpgatest.py`. |

## How a program sees it

The same as on the Pi, and the same Lisa programs work unchanged (the Clock, the Mandelbrot set, Tetris, the
Desktop Manager's icons): `MOVE.L #'A68?',D0` then `EXG D0,D0` leaves `'A68!'`; `$71A6` with the register in D0.W
(bit 15 to write D1) leaves the answer in D0. Register 0 is 10, 6 is 3 (an FPGA, `LISA_HOST_FPGA`), 25 and 28 read
1, 26 reads 256, 32 on spell "LisaFPGA", 64 on "Aurora68 colour 1"; the others read 0. Writing 25, 26, 27 and 28
does what `lisa_board.h` says.

## How it is done without changing the CPU

- **The probe.** When the CPU fetches `$203C`, `$4136`, `$383F` from three addresses in a row, it is given
  `$3821` for the third: the immediate becomes `'A68!'`.
- **The call.** `$71A6` is an illegal instruction to a 68000, and the CPU takes the exception as it always would.
  The module watches it: the word `$71A6` fetched at B, then the exception frame with PC B written to the
  supervisor stack, then vector 4 read at `$000010`. Only then are the CPU's fetches from the handler's address
  answered with nine words of the module's own: `MOVE.L D1,-(SP)`, `MOVE.L D0,-(SP)`, `MOVE.L (SP)+,D0` (that read
  is answered with the register), `ADDQ.L #4,SP`, `ADDQ.L #2,2(SP)` and `RTE`. A `$71A6` that is an immediate or
  a displacement is never touched, the system's own handler is never run, and the condition codes come back as
  they were. The six stack words below the frame are used for the two pushes.
- **Interrupts.** From the interrupt acknowledge (FC 7) to the RTE that reads the interrupt's frame back (or
  2 ms), writes are not stamped (the pointer, which Lisa OS draws from its retrace interrupt) and the call does not
  answer data reads.

## The plane

Each pixel keeps a colour and the bit it had when it was stamped; shown, a pixel whose bit is still that bit has
its colour, any other is black or white as the Lisa draws it. A write under a pair other than the default stamps
the pixels it changes with (bit ? foreground : background). A write under the default pair makes the pixels it
changes, and the black pixels of the bytes it writes, plain. A change of the screen's page (the video address
latch) starts the plane again. Against the Pi: the Pi compares the screen at each retrace and keeps a whole pair
for each pixel; here the stamp is exact to the write but keeps one colour, so a pixel that flips after it was
stamped is black or white until it is stamped again. The pointer, drawn at interrupt time, uncovers the colours
it covered. Only ROM H's 720 x 364 screen is coloured (with the 3A ROMs the output stays black and white), and the
colours are shown at full brightness, whatever the contrast.

## Wiring it into LisaFPGA

Three of LisaFPGA's files change; LisaFPGA has no licence, so its code is not here, and the change itself was
given to the owner as a diff. In words:

1. `CPU_board.sv`: `a68_bus` takes fx68k's `FC`, `UA_CPU` (eab), `_UAS`, `UREAD`, `UD_CPU_out`, the board's
   `UD_CPU_in` and `VA_overflow`; fx68k's `iEdb` is given the module's `cpu_in` in place of `UD_CPU_in`. New
   outputs carry the pair, `plane_on`, `in_int`, the palette's writes and the screen page (`VAL_output[7:2]`); a
   new input brings `page_changed` back.
2. `HDMI_Interface.sv`: `a68_plane` takes the SRAM pins (`_CE_SRAM`, `_WE_SRAM`, `_UDS_SRAM`, `_LDS_SRAM`,
   `A_SRAM`, `DOUT_SRAM`) and the signals above; it is read with `{word_index, bit_index}` at the stage they are
   made, and answers when `pixel` is ready; the RGB is the plane's colour where `px_show` says so (not on
   scanlines).
3. `top.sv`: the wires between the two, and `DOUT_SRAM` declared before the HDMI output uses it.

The two `.sv` files are added to the Vivado project's sources.
