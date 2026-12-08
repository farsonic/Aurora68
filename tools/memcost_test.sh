#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
# memcost_test.sh [BUILD_DIR] - mac.accel='s instruction costs (emu68/src/psmac/psmac_memcost.c, docs/08 item 187) on
# the host: the 68000's against Motorola's tables, the cards' against the period's ratios. Run by `make -C mac check`.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
B=${1:-$ROOT/mac/build}
mkdir -p "$B"
S=$ROOT/emu68/src/psmac
cc -std=c99 -O1 -Wall -Wextra -Werror -DSE_CONT_Q8=256 -DMEMCOST_EXACT -I "$S" -o "$B/memcost_test_000" \
    "$ROOT/tools/memcost_test.c" "$S/psmac_memcost.c"
"$B/memcost_test_000"
cc -std=c99 -O1 -Wall -Wextra -Werror -I "$S" -o "$B/memcost_test" "$ROOT/tools/memcost_test.c" "$S/psmac_memcost.c"
"$B/memcost_test"
