#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# apm_test.sh [BUILD_DIR] - the disk image scanner (emu68/src/psmac/psmac_apm.c) on the host against images built in
# memory (tools/apm_test/apm_test.c, docs/08 item 198). Run by `make -C mac check`.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
B=${1:-$ROOT/mac/build}
command -v cc > /dev/null || { echo "apm_test: skipped, no cc"; exit 0; }
mkdir -p "$B"
cc -std=c99 -Wall -Wextra -Werror -O1 -g -fsanitize=address,undefined -I "$ROOT/emu68/src/psmac" \
   -o "$B/apm_test" "$ROOT/tools/apm_test/apm_test.c" "$ROOT/emu68/src/psmac/psmac_apm.c"
"$B/apm_test"
