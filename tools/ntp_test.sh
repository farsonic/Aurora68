#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# ntp_test.sh [BUILD_DIR] - network time's pieces (emu68/src/psmac/psmac_ntp.c) on the host: SNTP and DNS answers,
# time zones. Run by `make -C mac check`.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
B=${1:-$ROOT/mac/build}
mkdir -p "$B"
cc -std=gnu99 -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined -I "$ROOT/emu68/src/psmac" \
   -o "$B/ntp_test" "$ROOT/tools/ntp_test.c" "$ROOT/emu68/src/psmac/psmac_ntp.c"
"$B/ntp_test"
