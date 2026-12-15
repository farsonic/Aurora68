#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-lpcc-get.sh - makes sure the Lisa Pascal cross compiler is there for the build, and fetches it
# when it is not: prints the folder of the checkout to use.
#
#   tools/lisa/lisa-lpcc-get.sh [--dir DIR] [--check]
#
# DIR is where the checkout is kept (build/lpcc in this repository by default). With --check nothing is fetched:
# the exit status says whether a usable checkout is there.
#
# Backstory (15 December 2026): the owner asked for the build to use the cross compiler and to install it when it
# is missing. It is TorZidan's LisaPascalCrossCompiler (github.com/TorZidan/LisaPascalCrossCompiler, GPL-3.0):
# Python 3.10 or later and its standard library, nothing to compile. It is a separate program the build starts
# (tools/lisa/lisahost.py), never copied into this repository. The build is pinned to the commit it was checked
# with (below), which made every kernel object the same, byte for byte, as the Workshop does; a newer one is
# taken by changing the line after checking it the same way (docs/29-lisa-source.md, section 11). Only its
# compiler, assembler and linker are checked out (git's sparse checkout, the files of that commit only); its
# copies of Apple's libraries and its tests stay on the server. A folder given with --dir that already holds a
# checkout of another commit is left as it is and used, with a note: it is the owner's own.
set -e
LPCC_URL=https://github.com/TorZidan/LisaPascalCrossCompiler.git
LPCC_COMMIT=2e5f1f23fad515623be514be52c31495fb9da61f
top=$(cd "$(dirname "$0")/../.." && pwd)
dir= check=0
while [ $# -gt 0 ]; do
    case "$1" in
    --dir) dir=$2; shift 2 ;;
    --check) check=1; shift ;;
    *) echo "usage: lisa-lpcc-get.sh [--dir DIR] [--check]" >&2; exit 2 ;;
    esac
done
[ -n "$dir" ] || dir=$top/build/lpcc

usable() {
    [ -f "$1/pascal/lpc.py" ] && [ -f "$1/assembler/assembler.py" ] && [ -f "$1/linker/lisalinker.py" ]
}
python_ok() {
    python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))' 2> /dev/null
}

if ! python_ok; then
    echo "lisa-lpcc-get: the cross compiler needs Python 3.10 or later; python3 here is $(python3 -V 2>&1)" >&2
    exit 2
fi
if usable "$dir"; then
    if [ -d "$dir/.git" ]; then
        have=$(git -C "$dir" rev-parse HEAD 2> /dev/null || echo unknown)
        if [ "$have" != "$LPCC_COMMIT" ]; then
            echo "lisa-lpcc-get: note: $dir is at $have, not the commit the build was checked with ($LPCC_COMMIT)" >&2
        fi
    fi
    (cd "$dir" && pwd)
    exit 0
fi
if [ "$check" = 1 ]; then
    exit 1
fi
if [ -e "$dir" ] && [ -n "$(ls -A "$dir" 2> /dev/null)" ]; then
    echo "lisa-lpcc-get: $dir is there but is not a checkout of the cross compiler; move it aside or give --dir" >&2
    exit 2
fi
if ! command -v git > /dev/null 2>&1; then
    echo "lisa-lpcc-get: git is needed to fetch the cross compiler ($LPCC_URL)" >&2
    exit 2
fi
echo "lisa-lpcc-get: fetching the Lisa Pascal cross compiler (GPL-3.0) at ${LPCC_COMMIT%"${LPCC_COMMIT#???????}"} into $dir" >&2
mkdir -p "$dir"
git init -q "$dir"
git -C "$dir" remote add origin "$LPCC_URL"
git -C "$dir" config core.sparseCheckout true
git -C "$dir" sparse-checkout set --cone pascal assembler linker > /dev/null
if ! git -C "$dir" fetch -q --depth 1 --filter=blob:none origin "$LPCC_COMMIT" ||
        ! git -C "$dir" checkout -q FETCH_HEAD; then
    echo "lisa-lpcc-get: the cross compiler could not be fetched from $LPCC_URL" >&2
    exit 1
fi
if ! usable "$dir"; then
    echo "lisa-lpcc-get: the checkout in $dir has no compiler, assembler or linker where the build looks" >&2
    exit 1
fi
(cd "$dir" && pwd)
