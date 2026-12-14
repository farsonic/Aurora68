#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-datecheck.sh - checks the dates of a Lisa OS kernel built from source on the Lisa itself: a
# small Pascal program, compiled, linked and run by the Workshop on the new kernel and its low-level drivers,
# turns every day the time stamps can hold into a stamp and back, and reads the clock three ways
# (docs/29-lisa-source.md, section 4).
#
# Backstory (14 December 2026): the owner asked for the dates after 2030 and after 2036 to be dealt with. The
# release's notes give 2030 as the last year of the routines that turn a date into a time stamp, and nothing
# had been run past it; and the rules for the years after 2036 (tools/lisa/edits/years-from.edits) move the
# stamps' first year, which those same routines hold. A reading of the routines said they were good to the
# stamps' end; this has the Lisa say so. The program is ours; it is linked with Apple's libraries, so like
# everything built with the Workshop it stays on the owner's computer.
#
#   tools/lisa/lisa-datecheck.sh --roms DIR --build FILE --pm FILE --out DIR [--years real|YYYY|stand-in] [--date DATE]
#                                [--cpu 68020|68030] [--ram N] [--speed N]
#
# --build is the ProFile a kernel build left (os-profile.dc42 from tools/lisa/lisa-osbuild.sh) and --pm the
# parameter memory beside it (os-pm.bin); both are copied, never written. --years is what that kernel was built
# with (real by default): it says which years the stamps hold, 1901 to 2036 or, with a year, 1929 to 2064, and
# which sixteen the clock reads. --date is the day the Lisa is started on, by default the last day of the
# sixteen years at 23:40, the far end of everything. --cpu and --ram are what the kernel was built for.
# --years stand-in is for a system with Apple's years, Apple's own or one built so (any Workshop ProFile will
# do as --build): the stamps are 1901 to 2036 and the day is the last of 1992, a leap year's, unless given.
#
# Exit status 0 when every day went there and back with a day's seconds between each and the next, and the
# clock read the date given through the drivers, through the kernel and through a time stamp.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= build= pm= out= speed=16 years=real date= cpu=68000 ram=2
while [ $# -gt 0 ]; do
    case "$1" in
    --roms) roms=$2; shift 2 ;;
    --build) build=$2; shift 2 ;;
    --pm) pm=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    --years) years=$2; shift 2 ;;
    --date) date=$2; shift 2 ;;
    --cpu) cpu=$2; shift 2 ;;
    --ram) ram=$2; shift 2 ;;
    *) echo "lisa-datecheck: unknown argument $1" >&2; exit 2 ;;
    esac
done
if [ -z "$roms" ] || [ -z "$build" ] || [ -z "$pm" ] || [ -z "$out" ]; then
    sed -n '/^#   tools\/lisa\/lisa-datecheck.sh/,/^# *\[--cpu/p' "$0" | sed 's/^# *//' >&2
    exit 2
fi
case "$years" in
real) last=2036 base=1901 ;;
stand-in) last=1992 base=1901 ;;
20[2-4][0-9]) last=$((years + 15)) base=1929 ;;
*) echo "lisa-datecheck: --years is real, stand-in or the first of sixteen years, 2022 to 2049" >&2; exit 2 ;;
esac
stampend=$((base + 135))
[ -n "$date" ] || date=$last-12-31T23:40
case "$cpu" in
68000) runcpu= ;;
68020|68030) runcpu="--cpu $cpu --cpu-compat=loader" ;;
*) echo "lisa-datecheck: --cpu is 68000, 68020 or 68030" >&2; exit 2 ;;
esac
[ "$ram" = 2 ] || runcpu="$runcpu --ram $ram"
rom() {
    found=$(ls "$roms" 2> /dev/null | grep -i -E "$1" | sort | tail -1)
    [ -n "$found" ] && echo "$roms/$found"
}
hi=$(rom '341-?0175') || true
lo=$(rom '341-?0176') || true
io=$(rom '341-?0290') || true
prom=$(rom '342-?0172') || true
if [ -z "$hi" ] || [ -z "$lo" ] || [ -z "$io" ] || [ -z "$prom" ]; then
    echo "lisa-datecheck: the ROMs 341-0175, 341-0176, 341-0290 and 342-0172 are needed in $roms" >&2
    exit 2
fi
lisarun=$top/build/lisa/lisarun
if [ ! -x "$lisarun" ] || [ "$lisarun" -ot "$top/tools/lisa/lisascript.c" ] ||
        [ "$lisarun" -ot "$top/tools/lisa/lisarun.c" ]; then
    sh "$top/tools/lisa/build.sh" "$top/build/lisa" > /dev/null
fi
py="python3 -I"
mkdir -p "$out"

# the program: Lisa Pascal reads the first eight characters of a name
cat > "$out/datechk.pas" << PAS
PROGRAM DateChk;
{ written on the host by tools/lisa/lisa-datecheck.sh: every day from $base to $stampend as a time stamp }
{ and back, and the clock read three ways. It leaves what it found in a file. }
USES {\$U SysCall.Obj} SysCall, HwInt;
VAR f: TEXT;
    d, e: DateArray;
    t, before: Seconds;
    y, n, top, err: INTEGER;
    days, wrong: LONGINT;
    started: BOOLEAN;
    now: Time_Rec;
BEGIN
  days := 0;
  wrong := 0;
  started := FALSE;
  FOR y := $base TO $stampend DO
    BEGIN
      IF y MOD 4 = 0 THEN top := 366 ELSE top := 365;
      FOR n := 1 TO top DO
        BEGIN
          d.year := y;
          d.day := n;
          d.hour := 12;
          d.minute := 34;
          d.second := 56;
          DateToTime (d, t);
          IF started THEN
            IF t - before <> 86400 THEN wrong := wrong + 1;
          TimeToDate (t, e);
          IF (e.year <> y) OR (e.day <> n) OR (e.hour <> 12) OR (e.minute <> 34) OR (e.second <> 56)
          THEN wrong := wrong + 1;
          before := t;
          started := TRUE;
          days := days + 1;
        END;
    END;
  REWRITE (f, 'DATECHK.OUT.TEXT');
  WRITELN (f, 'days ', days:1, ' wrong ', wrong:1);
  DateTime (d);
  WRITELN (f, 'clock ', d.year:1, ' ', d.day:1);
  Get_Time (err, now);
  WRITELN (f, 'system ', err:1, ' ', now.year:1, ' ', now.day:1);
  TimeToDate (TimeStamp, e);
  WRITELN (f, 'stamp ', e.year:1, ' ', e.day:1);
  CLOSE (f, LOCK);
  WRITELN ('DateChk wrote DATECHK.OUT.TEXT');
END.
PAS
$py "$top/tools/lisa/lisatext.py" to-lisa "$out/datechk.pas" "$out/DATECHK.TEXT"
$py "$top/tools/lisa/lisaput.py" "$build" "$out/date-profile.dc42" "DATECHK.TEXT=$out/DATECHK.TEXT" | tail -1
cp "$pm" "$out/date-pm.bin"

# the Workshop's orders: compile, link with the two libraries the units are in, run, quit
cat > "$out/datechk.lsc" << 'LSC'
# written by tools/lisa/lisa-datecheck.sh
busy 300
idle 5 900
log Pascal DATECHK
type P
idle 3 300
type DATECHK\n
idle 3 300
type \n
idle 3 300
type \n
idle 4 900
shot ${OUT}/date-1-compiled.pbm
log Linker DATECHK IOSPASLIB SYS1LIB
type L
idle 3 300
type DATECHK\n
idle 3 300
type IOSPASLIB\n
idle 3 300
type SYS1LIB\n
idle 3 300
type \n
idle 3 300
type \n
idle 3 300
type DATECHK\n
idle 4 900
shot ${OUT}/date-2-linked.pbm
log Run DATECHK
type R
idle 3 300
type DATECHK\n
idle 4 1800
shot ${OUT}/date-3-ran.pbm
log Quit, Yes, Power_off
type Q
idle 3 300
type Y
idle 3 300
type P
off 300
end
LSC
echo "lisa-datecheck: the Lisa is started on $date and compiles, links and runs the check (the log in $out/date.log)"
# shellcheck disable=SC2086 # $runcpu holds lisarun options (the chip, the memory)
if ! OUT="$out" "$lisarun" $runcpu --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" \
        --profile "$out/date-profile.dc42" --pm "$out/date-pm.bin" --date "$date" --years "$years" --speed "$speed" \
        --script "$out/datechk.lsc" --screen "$out/date.pbm" > "$out/date.log" 2>&1; then
    tail -n 3 "$out/date.log" >&2
    echo "lisa-datecheck: the run did not finish; the screens are in $out" >&2
    exit 1
fi
if ! $py "$top/tools/lisa/lisafs.py" "$out/date-profile.dc42" get DATECHK.OUT.TEXT "$out/out.TEXT"; then
    echo "lisa-datecheck: the program left no DATECHK.OUT.TEXT; the screens are in $out" >&2
    exit 1
fi
$py "$top/tools/lisa/lisatext.py" from-lisa "$out/out.TEXT" "$out/out.txt"
rm -f "$out/date-profile.dc42" "$out/out.TEXT"
sed 's/^/  the Lisa wrote: /' "$out/out.txt"

# what it should say: 136 years of days, none wrong, and the day it was started on, three times
year=${date%%-*}
rest=${date#*-}
month=${rest%%-*}
mday=${rest#*-}
mday=${mday%%T*}
yday=$($py -c 'import datetime, sys; print(datetime.date(int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])).timetuple().tm_yday)' \
    "$year" "$month" "$mday")
days=$($py -c 'import sys; b = int(sys.argv[1]); print(sum(366 if y % 4 == 0 else 365 for y in range(b, b + 136)))' "$base")
failed=0
want() {
    if ! grep -q -x "$1" "$out/out.txt"; then
        echo "lisa-datecheck: the Lisa did not write \"$1\"" >&2
        failed=1
    fi
}
want "days $days wrong 0"
want "clock $year $yday"
want "system 0 $year $yday"
want "stamp $year $yday"
if [ "$failed" != 0 ]; then
    exit 1
fi
echo "lisa-datecheck: passed: every day from $base to $stampend goes into a time stamp and back, and the clock reads $date"
