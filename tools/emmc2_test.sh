#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# emmc2_test.sh [BUILD_DIR] - the Pi 4's SD card driver (emu68/src/psmac/psmac_emmc2.c) on the host against a
# simulated controller and card (tools/emmc2_test/emmc2_test.c, docs/08 item 195). Run by `make -C mac check`.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
B=${1:-$ROOT/mac/build}
command -v cc > /dev/null || { echo "emmc2_test: skipped, no cc"; exit 0; }
mkdir -p "$B"
cc -std=c99 -Wall -Wextra -Werror -O1 -g -fsanitize=address,undefined -I "$ROOT/tools/emmc2_test" -I "$ROOT/emu68/src/psmac" \
   -o "$B/emmc2_test" "$ROOT/tools/emmc2_test/emmc2_test.c" "$ROOT/emu68/src/psmac/psmac_emmc2.c"
"$B/emmc2_test"
