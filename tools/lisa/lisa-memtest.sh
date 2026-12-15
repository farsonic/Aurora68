#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# tools/lisa/lisa-memtest.sh - asks a Lisa OS how much memory it has, and uses it: writes a Pascal program onto
# a copy of a ProFile that holds the Workshop (tools/lisa/lisatext.py, lisaput.py), has the Workshop compile,
# link and run it (scripts/build-test.lsc), and reads back the file the program wrote (lisafs.py).
# docs/29-lisa-source.md, section 5.
#
# Backstory (14 December 2026): written the night the kernel built with the memory rules
# (tools/lisa/edits/mem.edits) first started on a machine with more than a Lisa's 2 MB. That the Workshop and
# the Office System ran on it said the kernel was sound, not that the added memory was any use; for that a
# program on the Lisa had to ask for more than 2 MB could hold. This one asks the OS for its figures (the system
# call that reports free memory), then makes data segments of 256 KB with no disk space behind them, which the
# OS cannot swap out and so must keep in memory, as many as its sixteen data segment numbers allow, and writes
# and reads back a word in every page of each. Later the same day, when the most memory went from 8 MB to 15,
# a second part was added so that all of it is used and not 2 MB of it: the program lets go of each segment's
# address but keeps the segment, makes more the same way until under 700 KB is free, and then takes each back
# and reads every page again. Later still, for the kernel with 32-bit page numbers
# (tools/lisa/edits/mem128.edits, to 128 MB): where the OS reports more than 20 MB the second part makes its
# segments of 896 KB, the most Lisa OS gives one private data segment (seven segment numbers; 1 MB was tried
# first and refused with error 306), then of 256 KB for what is left, 200 of them at most, and the program says
# how many pages it wrote and read.
#
#   tools/lisa/lisa-memtest.sh --roms DIR --profile FILE --pm FILE --out DIR [--ram N] [--cpu 68020|68030] [--speed N] [--big N]
#
# FILE is a ProFile with the Workshop on it and the kernel to be asked: os-profile.dc42 from
# tools/lisa/lisa-osbuild.sh, or a Workshop ProFile from tools/lisa/lisa-workshop.sh for Apple's kernel; --pm is
# the parameter memory beside it. Both are copied, never written. --ram and --cpu are the machine that kernel
# was built for. --big N is the free memory, in MB, from which the second part's segments are 896 KB and not
# 256 KB (20; 1000 for 256 KB at any size). The script prints what the Lisa wrote; exit status 0 when the program ran and every word read
# back as written.
set -e
top=$(cd "$(dirname "$0")/../.." && pwd)
roms= profile= pm= out= speed=16 ram=2 cpu=68000 big=20
while [ $# -gt 0 ]; do
    case "$1" in
    --roms) roms=$2; shift 2 ;;
    --profile) profile=$2; shift 2 ;;
    --pm) pm=$2; shift 2 ;;
    --out) out=$2; shift 2 ;;
    --speed) speed=$2; shift 2 ;;
    --ram) ram=$2; shift 2 ;;
    --cpu) cpu=$2; shift 2 ;;
    --big) big=$2; shift 2 ;;
    *) echo "lisa-memtest: unknown argument $1" >&2; exit 2 ;;
    esac
done
if [ -z "$roms" ] || [ -z "$profile" ] || [ -z "$pm" ] || [ -z "$out" ]; then
    sed -n '/^#   tools\/lisa\/lisa-memtest.sh/p' "$0" | sed 's/^# *//' >&2
    exit 2
fi
machine=
case "$cpu" in
68000) ;;
68020|68030) machine="--cpu $cpu --cpu-compat=loader" ;;
*) echo "lisa-memtest: --cpu is 68000, 68020 or 68030" >&2; exit 2 ;;
esac
case "$ram" in
2) ;;
*) if [ "$ram" -ge 3 ] 2> /dev/null && [ "$ram" -le 128 ]; then
       machine="$machine --ram $ram"
   else
       echo "lisa-memtest: --ram is 2 to 128 (MB)" >&2; exit 2
   fi ;;
esac
rom() {
    found=$(ls "$roms" 2> /dev/null | grep -i -E "$1" | sort | tail -1)
    [ -n "$found" ] && echo "$roms/$found"
}
hi=$(rom '341-?0175') || true
lo=$(rom '341-?0176') || true
io=$(rom '341-?0290') || true
prom=$(rom '342-?0172') || true
if [ -z "$hi" ] || [ -z "$lo" ] || [ -z "$io" ] || [ -z "$prom" ]; then
    echo "lisa-memtest: the ROMs 341-0175, 341-0176, 341-0290 and 342-0172 are needed in $roms" >&2
    exit 2
fi
lisarun=$top/build/lisa/lisarun
if [ ! -x "$lisarun" ] || [ "$lisarun" -ot "$top/tools/lisa/lisascript.c" ] ||
        [ "$lisarun" -ot "$top/tools/lisa/lisarun.c" ]; then
    sh "$top/tools/lisa/build.sh" "$top/build/lisa" > /dev/null
fi
mkdir -p "$out"
cat > "$out/memtest.pas" <<'PAS'
PROGRAM MemTest;
{ written on the host by tools/lisa/lisa-memtest.sh; it leaves what it found in a file }
USES {$U SYSCALL.OBJ} SysCall;
CONST segbytes = 262144;   { two data segment numbers' worth }
TYPE  wordptr = ^INTEGER;
VAR f: TEXT;
    e, ldsn, made, ref, i, held: INTEGER;
    swap, data, cur, max, base, a, wrong, fillbytes, big, pages: LONGINT;
    name: PathName;
    segs, lens: ARRAY [1..200] OF LONGINT;
    refs: ARRAY [1..200] OF INTEGER;
    p: wordptr;
BEGIN
  REWRITE(f, 'MEMTEST.OUT.TEXT');
  Mem_Info(e, swap, data, cur, max);
  WRITELN(f, 'at the start: swap space ', swap, ', data space ', data, ' (error ', e, ')');
  made := 0;
  ldsn := 1;
  WHILE ldsn <= 15 DO
    BEGIN
      name := 'MEMTESTSEG00';
      name[11] := CHR(ORD('0') + ldsn DIV 10);
      name[12] := CHR(ORD('0') + ldsn MOD 10);
      Make_DataSeg(e, name, segbytes, 0, ref, base, ldsn, ds_private);
      IF e <= 0 THEN
        BEGIN
          made := made + 1;
          segs[made] := base;
          refs[made] := ref;
        END
      ELSE
        WRITELN(f, 'no segment at number ', ldsn, ': error ', e);
      ldsn := ldsn + 2;
    END;
  FOR i := 1 TO made DO
    BEGIN
      a := 0;
      WHILE a < segbytes DO
        BEGIN
          p := POINTER(segs[i] + a);
          p^ := i * 1000 + a DIV 512;
          a := a + 512;
        END;
    END;
  wrong := 0;
  FOR i := 1 TO made DO
    BEGIN
      a := 0;
      WHILE a < segbytes DO
        BEGIN
          p := POINTER(segs[i] + a);
          IF p^ <> i * 1000 + a DIV 512 THEN wrong := wrong + 1;
          a := a + 512;
        END;
    END;
  WRITELN(f, 'segments of 256 KB kept in memory: ', made, ', pages read back wrong: ', wrong);
  Mem_Info(e, swap, data, cur, max);
  WRITELN(f, 'with them: swap space ', swap, ', data space ', data, ' (error ', e, ')');
  { the whole memory: the eight are let go of their addresses but kept, and more are made at the first
    segment number, written and let go in turn, until little memory is left; then each is taken back and read }
  FOR i := 1 TO made DO Unbind_DataSeg(e, refs[i]);
  held := made;
  e := 0;
  fillbytes := segbytes;
  IF swap > 20000000 THEN fillbytes := 917504;
  big := fillbytes;
  pages := made * (segbytes DIV 512);
  WHILE (held < 200) AND (swap > 700000) AND (e <= 0) DO
    BEGIN
      IF swap <= 700000 + fillbytes - segbytes THEN fillbytes := segbytes;
      name := 'MEMFILLSG000';
      name[10] := CHR(ORD('0') + held DIV 100);
      name[11] := CHR(ORD('0') + (held DIV 10) MOD 10);
      name[12] := CHR(ORD('0') + held MOD 10);
      Make_DataSeg(e, name, fillbytes, 0, ref, base, 1, ds_private);
      IF e <= 0 THEN
        BEGIN
          held := held + 1;
          segs[held] := base;
          refs[held] := ref;
          lens[held] := fillbytes;
          pages := pages + fillbytes DIV 512;
          a := 0;
          WHILE a < fillbytes DO
            BEGIN
              p := POINTER(base + a);
              p^ := (ORD4(held) * 521 + a DIV 512) MOD 32000;
              a := a + 512;
            END;
          Unbind_DataSeg(e, ref);
          IF e > 0 THEN WRITELN(f, 'segment ', held, ' not let go: error ', e);
          e := 0;
          Mem_Info(e, swap, data, cur, max);
        END
      ELSE
        WRITELN(f, 'no segment after ', held, ': error ', e);
    END;
  Mem_Info(e, swap, data, cur, max);
  WRITELN(f, 'with all of them: swap space ', swap, ', data space ', data, ' (error ', e, ')');
  wrong := 0;
  FOR i := 1 TO held DO
    BEGIN
      Bind_DataSeg(e, refs[i]);
      IF e > 0 THEN
        BEGIN
          WRITELN(f, 'segment ', i, ' not taken back: error ', e);
          wrong := wrong + 512;
        END
      ELSE
        BEGIN
          a := 0;
          WHILE ((i <= made) AND (a < segbytes)) OR ((i > made) AND (a < lens[i])) DO
            BEGIN
              p := POINTER(segs[i] + a);
              IF i <= made THEN
                BEGIN
                  IF p^ <> i * 1000 + a DIV 512 THEN wrong := wrong + 1;
                END
              ELSE
                IF p^ <> (ORD4(i) * 521 + a DIV 512) MOD 32000 THEN wrong := wrong + 1;
              a := a + 512;
            END;
          Unbind_DataSeg(e, refs[i]);
        END;
    END;
  WRITELN(f, 'pages written and read in them: ', pages, ' (the later segments ', big DIV 1024, ' KB at most)');
  WRITELN(f, 'segments held at once: ', held, ', pages read back wrong: ', wrong);
  CLOSE(f, LOCK);
  WRITELN('MemTest wrote MEMTEST.OUT.TEXT');
END.
PAS
if [ "$big" != 20 ]; then
    sed "s/swap > 20000000/swap > ${big}000000/" "$out/memtest.pas" > "$out/memtest.tmp"
    mv "$out/memtest.tmp" "$out/memtest.pas"
fi
python3 -I "$top/tools/lisa/lisatext.py" to-lisa "$out/memtest.pas" "$out/MEMTEST.TEXT"
python3 -I "$top/tools/lisa/lisaput.py" "$profile" "$out/mem-profile.dc42" "MEMTEST.TEXT=$out/MEMTEST.TEXT" > /dev/null
cp "$pm" "$out/mem-pm.bin"
echo "lisa-memtest: compiling, linking and running on the Lisa, a $cpu with $ram MB (the log in $out/mem.log)"
# shellcheck disable=SC2086 # $machine holds lisarun options (the chip, the memory)
if ! PROG=MEMTEST OUT="$out" "$lisarun" $machine --hi "$hi" --lo "$lo" --io "$io" --prom "$prom" \
        --profile "$out/mem-profile.dc42" --pm "$out/mem-pm.bin" --date now --years real --speed "$speed" \
        --script "$top/tools/lisa/scripts/build-test.lsc" --screen "$out/mem.pbm" > "$out/mem.log" 2>&1; then
    tail -n 3 "$out/mem.log" >&2
    echo "lisa-memtest: the run did not finish; the screen is $out/mem.pbm" >&2
    exit 1
fi
if ! python3 -I "$top/tools/lisa/lisafs.py" "$out/mem-profile.dc42" get MEMTEST.OUT.TEXT "$out/out.TEXT"; then
    echo "lisa-memtest: the program left no MEMTEST.OUT.TEXT; the screens are in $out" >&2
    exit 1
fi
python3 -I "$top/tools/lisa/lisatext.py" from-lisa "$out/out.TEXT" "$out/out.txt"
rm -f "$out/mem-profile.dc42"
echo "  the Lisa wrote:"
sed 's/^/    /' "$out/out.txt"
grep "^lisarun: memory" "$out/mem.log" | sed 's/^lisarun: /  the machine: /' || true
if grep -q "kept in memory: *[1-9].*wrong: *0\$" "$out/out.txt" &&
        grep -q "held at once: *[1-9].*wrong: *0\$" "$out/out.txt"; then
    echo "lisa-memtest: passed"
else
    echo "lisa-memtest: no segment was made, or a page did not read back" >&2
    exit 1
fi
