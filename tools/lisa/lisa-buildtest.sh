#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-buildtest.sh - proves that the host's files build on the Lisa: writes a small Pascal program
# onto a copy of a Workshop ProFile (tools/lisa/lisatext.py, lisaput.py), has the Workshop compile, link and run
# it (scripts/build-test.lsc), and reads back the file the program wrote (lisafs.py). docs/28-lisa.md, section 18.
#
# Backstory (14 December 2026): the step before building Lisa OS itself from source.
#
#   tools/lisa/lisa-buildtest.sh --roms DIR --profile FILE --pm FILE --out DIR [--speed N]
#
# FILE is a Workshop ProFile from tools/lisa/lisa-workshop.sh; it is copied, never written. Exit status 0 when
# the program's file says what it should.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= profile= pm= out= speed=8
while [ $# -gt 0 ]; do
    case "$1" in
    --roms) roms=$2; shift 2 ;;
    --profile) profile=$2; shift 2 ;;
    --pm) pm=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    *) echo "lisa-buildtest: unknown argument $1" >&2; exit 2 ;;
    esac
done
if [ -z "$roms" ] || [ -z "$profile" ] || [ -z "$pm" ] || [ -z "$out" ]; then
    sed -n '10p' "$0" | sed 's/^# *//' >&2
    exit 2
fi
rom() {
    found=$(ls "$roms" 2> /dev/null | grep -i -E "$1" | sort | tail -1)
    [ -n "$found" ] && echo "$roms/$found"
}
hi=$(rom '341-?0175') || true
lo=$(rom '341-?0176') || true
io=$(rom '341-?0290') || true
prom=$(rom '342-?0172') || true
if [ -z "$hi" ] || [ -z "$lo" ] || [ -z "$io" ] || [ -z "$prom" ]; then
    echo "lisa-buildtest: the ROMs 341-0175, 341-0176, 341-0290 and 342-0172 are needed in $roms" >&2
    exit 2
fi
lisarun=$top/build/lisa/lisarun
if [ ! -x "$lisarun" ] || [ "$lisarun" -ot "$top/tools/lisa/lisascript.c" ] ||
        [ "$lisarun" -ot "$top/tools/lisa/lisarun.c" ]; then
    sh "$top/tools/lisa/build.sh" "$top/build/lisa" > /dev/null
fi
mkdir -p "$out"
cat > "$out/buildtest.pas" <<'PAS'
PROGRAM BuildTest;
{ written on the host by tools/lisa/lisa-buildtest.sh; it leaves its proof in a file }
VAR f: TEXT;
    i, sum: INTEGER;
BEGIN
  sum := 0;
  FOR i := 1 TO 100 DO
    sum := sum + i;
  REWRITE(f, 'BUILDTEST.OUT.TEXT');
  WRITELN(f, 'built and run on the Lisa: ', sum);
  CLOSE(f, LOCK);
  WRITELN('BuildTest wrote BUILDTEST.OUT.TEXT');
END.
PAS
python3 -I "$top/tools/lisa/lisatext.py" to-lisa "$out/buildtest.pas" "$out/BUILDTEST.TEXT"
python3 -I "$top/tools/lisa/lisaput.py" "$profile" "$out/build-profile.dc42" "BUILDTEST.TEXT=$out/BUILDTEST.TEXT"
cp "$pm" "$out/build-pm.bin"
echo "lisa-buildtest: compiling, linking and running on the Lisa (the log in $out/build.log)"
if ! PROG=BUILDTEST OUT="$out" "$lisarun" --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" \
        --profile "$out/build-profile.dc42" --pm "$out/build-pm.bin" --date now --speed "$speed" \
        --script "$top/tools/lisa/scripts/build-test.lsc" --screen "$out/build.pbm" > "$out/build.log" 2>&1; then
    tail -n 3 "$out/build.log" >&2
    echo "lisa-buildtest: the run did not finish; the screen is $out/build.pbm" >&2
    exit 1
fi
if ! python3 -I "$top/tools/lisa/lisafs.py" "$out/build-profile.dc42" get BUILDTEST.OUT.TEXT "$out/out.TEXT"; then
    echo "lisa-buildtest: the program left no BUILDTEST.OUT.TEXT; the screens are in $out" >&2
    exit 1
fi
python3 -I "$top/tools/lisa/lisatext.py" from-lisa "$out/out.TEXT" "$out/out.txt"
echo "  the Lisa wrote: $(cat "$out/out.txt")"
if grep -q "built and run on the Lisa: *5050" "$out/out.txt"; then
    echo "lisa-buildtest: passed"
else
    echo "lisa-buildtest: the file does not say 5050" >&2
    exit 1
fi
