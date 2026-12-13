#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# lisa_mmu_test.sh [BUILD_DIR] - the Lisa MMU model (emu68/src/lisa/lisa_mmu.c, docs/28-lisa.md section 6) on the
# host: every control code, limit and page against the board's own sums, and a boot ROM's and an OS's sequences
# (tools/lisa_mmu_test.c). Run by `make -C mac check`.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
B=${1:-$ROOT/mac/build}
mkdir -p "$B"
cc -std=c99 -O1 -Wall -Wextra -Werror -I "$ROOT/emu68/src/lisa" -o "$B/lisa_mmu_test" "$ROOT/tools/lisa_mmu_test.c" \
   "$ROOT/emu68/src/lisa/lisa_mmu.c"
"$B/lisa_mmu_test" > "$B/lisa_mmu_test.log" || { cat "$B/lisa_mmu_test.log"; exit 1; }
tail -1 "$B/lisa_mmu_test.log"
