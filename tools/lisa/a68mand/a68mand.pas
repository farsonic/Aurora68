{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68mand.pas - Aurora68's Mandelbrot tool for the Lisa Office System (the Lisa name: A68/MAND.TEXT):  }
{ the Mandelbrot set in a window, drawn by the 68000 at whatever speed it is set to, or by the Pi's    }
{ ARM, with the time each took, so that the two can be seen side by side. A click in the picture       }
{ zooms in there.                                                                                      }
{                                                                                                      }
{ Backstory (14 December 2026). The owner, with the Lisa's 68000 running at up to many times its own   }
{ speed on a Raspberry Pi, asked "what is a good useful app or game we could make to show off the new  }
{ CPU speed" and for the Pi's ARM to be reachable from the Lisa as it is from the Macintosh. This is   }
{ both: the picture every computer of the time was timed with, and the first Lisa program that hands   }
{ work to the ARM. The 68000's half is M68Row (mandrow.asm), 16-bit sums with 12 bits after the point; }
{ the ARM's is an image the program carries as data (mandarm.c, made into ArmImage by lisaarm.py) and  }
{ gives to the Pi through A68Nativ (a68call.asm, emu68/src/lisa/lisa_board.h). The ARM works in double }
{ precision, so it goes on zooming where the 68000's numbers run out.                                  }
{                                                                                                      }
{ Points are kept as 32 bits with 28 after the point. The picture is 512 by 224 pixels, a Lisa's       }
{ pixels being half again as tall as wide. What a tool owes the desktop is as in a68info.pas.          }
{                                                                                                      }
{ In colour (15 December 2026: the owner, "might as well update the mandelbrot demo for colour. Can we }
{ do more than 8 colours?"). Where the machine offers the colour plane of 256 colours                  }
{ (docs/28-lisa.md, sections 58 and 60), the picture is drawn in bands of colour: the 68000 (M68Cnt)   }
{ and the ARM (selector 2) leave a byte a pixel, the rounds a point stayed, in a data segment of the   }
{ tool's own, and each row is erased and then painted colour by colour, every pixel black and its pair }
{ the colour on white, with the pointer hidden meanwhile. View's Draw in Colour (Apple-K) goes back to }
{ black and white; on a real Lisa the picture is black and white as before. Times are the sums alone,  }
{ as before.                                                                                           }
{                                                                                                      }
{ Lisa Pascal reads the first eight characters of a name: every name here differs within them.         }
{ Built on the Workshop by tools/lisa/lisa-a68tools.sh.                                                }

PROGRAM A68Mand;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm, International;

CONST
  heapSize  = 3000;       { the menus' texts live here }
  menuRoom  = 240;
  picWide   = 512;
  picHigh   = 224;
  rowBytes  = 64;
  picBytes  = 14336;      { rowBytes times picHigh }
  picLeft   = 8;
  picTop    = 8;
  nSpeeds   = 5;
  nLines    = 4;          { lines of words under the picture }
  armBand   = 56;         { rows the ARM draws in one call }
  homeStep  = 2097152;    { 4 across the picture: 1/128, 28 bits after the point }
  homeX     = -201326592; { -0.75 }
  least68   = 65536;      { the smallest step the 68000's 16-bit numbers hold }
  winWidth  = 528;
  fileId    = 1;
  drawId    = 2;
  viewId    = 3;
  speedId   = 4;

  regLevel  = 0;
  regColour = 25;         { LISA_CALL_COLOUR: 1 when the colour plane is offered }
  regWide   = 26;         { LISA_CALL_COLOURS, level 9: a pair of any of 256 colours }
  cWhite    = 0;
  cBlack    = 1;
  colItem   = 4;          { View's Draw in Colour }
  bandBytes = 114688;     { a byte a pixel: picWide times picHigh }
  rampLen   = 29;
  ldsnFree  = 303;        { INFO_LDSN: nothing is bound to that number }
  regCpu    = 1;
  regSpeed  = 2;
  regWanted = 3;
  regHost   = 6;
  regNative = 16;
  regMillis = 17;
  regName   = 32;

  natMagic  = $4136384E;
  opLoad    = 1;
  opCall    = 2;
  opFree    = 3;

  { what is being drawn }
  doNone      = 0;
  do68    = 1;
  doArm   = 2;

TYPE
  LineStr  = STRING[100];
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;
  BandRow  = PACKED ARRAY [0..511] OF 0..255;
  BandPtr  = ^BandRow;
  NatBlock = RECORD
               magic  : LONGINT;
               op     : INTEGER;
               status : INTEGER;
               handle : LONGINT;
               sel    : LONGINT;
               arg    : ARRAY [0..5] OF LONGINT;
               resHi  : LONGINT;
               resLo  : LONGINT;
               timeUs : LONGINT;
               spare  : ARRAY [0..2] OF LONGINT;
             END;

VAR
  asideName: Str255;      { the title File/Print's Set Aside names }
  myHeap    : ARRAY [0..heapSize] OF CHAR;
  dots      : PACKED ARRAY [1..picBytes] OF CHAR;
  myWindow  : WindowPtr;
  theEvent  : EventRecord;
  toldToDie : BOOLEAN;
  started   : BOOLEAN;
  fileMenu  : MenuInfo;
  drwMenu  : MenuInfo;
  viewMenu  : MenuInfo;
  speedMenu : MenuInfo;
  menuUsed  : INTEGER;
  speedVal  : ARRAY [1..nSpeeds] OF INTEGER;
  nat       : NatBlock;
  haveArm   : BOOLEAN;
  there     : BOOLEAN;    { Aurora68's Lisa: A68Call and A68Nativ may be made (a68call.asm, A68There) }
  armHandle : LONGINT;
  midX      : LONGINT;    { the picture's middle }
  midY      : LONGINT;
  step      : LONGINT;
  zoom      : LONGINT;    { 1 the whole set, doubled at each click }
  doing     : INTEGER;    { doNone, do68 or doArm }
  thenArm   : BOOLEAN;    { the ARM follows the 68000: "both" }
  nextRow   : INTEGER;
  ms68      : LONGINT;    { the 68000's time for this picture, -1 not drawn }
  speed68   : LONGINT;    { the speed it ran at, 16ths }
  usArm     : LONGINT;    { the ARM's, -1 not drawn }
  armErr    : INTEGER;    { what the Pi answered when it stopped the ARM's work, 0 nothing }
  runMs     : LONGINT;
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  winHigh   : INTEGER;
  textTop   : INTEGER;
  everDrew  : BOOLEAN;    { the first picture is drawn when the window first opens }
  offered   : BOOLEAN;    { the colour plane, 256 colours, and the counts' segment made }
  inColour  : BOOLEAN;    { View's Draw in Colour }
  bandBase  : LONGINT;    { the counts' data segment, a byte a pixel; 0 none }
  bandRef   : INTEGER;
  bandSeg   : Pathname;
  ready     : INTEGER;    { the rows of the counts that belong to this picture }
  drawnAt   : Point;      { where the window was when the colours were painted }
  ramp      : ARRAY [0..255] OF INTEGER;      { a count's colour }
  rampCol   : ARRAY [0..rampLen] OF INTEGER;
  runFrom   : ARRAY [0..511] OF INTEGER;      { a row's runs of one colour }
  runTo     : ARRAY [0..511] OF INTEGER;
  runNext   : ARRAY [0..511] OF INTEGER;
  runHead   : ARRAY [0..255] OF INTEGER;      { each colour's first run, -1 none }
  usedCol   : ARRAY [0..511] OF INTEGER;

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;
FUNCTION A68Nativ (block: LONGINT): INTEGER; EXTERNAL;
FUNCTION ArmImage: LONGINT; EXTERNAL;
FUNCTION ArmBytes: LONGINT; EXTERNAL;
PROCEDURE M68Row (dst: LONGINT; x0, y0, step, count, most: INTEGER); EXTERNAL;
PROCEDURE M68Cnt (dst: LONGINT; x0, y0, step, count, most: INTEGER); EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

{ ---------------- the machine's registers ---------------- }

{ 14 December 2026, for real Lisas: A68Call is an instruction only Aurora68's Lisa has, and Lisa OS ends a  }
{ program that runs it anywhere else. So the tool asks A68There first; on another Lisa every register reads 0 }
{ (no ARM, no speeds to set) and the picture is drawn by the 68000 and timed by Lisa OS's own clock.          }
FUNCTION Reg (r: INTEGER): LONGINT;
VAR v: LONGINT;
BEGIN
  v := 0;
  IF there THEN v := A68Call (r, 0);
  IF v < 0 THEN v := v + 65536;
  Reg := v;
END;

{ the machine's milliseconds: two words, read until the high one holds still. Without Aurora68, Lisa OS's }
{ clock: the day (of twenty), the hour, the minute, the second and the milliseconds it gives             }
FUNCTION Millis: LONGINT;
VAR hi, lo, again: LONGINT;
    err: INTEGER;
    now: Time_Rec;
BEGIN
  IF there THEN
    BEGIN
      REPEAT
        hi := Reg (regMillis + 1);
        lo := Reg (regMillis);
        again := Reg (regMillis + 1);
      UNTIL hi = again;
      Millis := (hi MOD 32768) * 65536 + lo;
    END
  ELSE
    BEGIN
      Get_Time (err, now);
      hi := now.day MOD 20;
      hi := hi * 24 + now.hour;
      hi := hi * 60 + now.minute;
      hi := hi * 60 + now.second;
      Millis := hi * 1000 + now.msec;
    END;
END;

{ ---------------- texts ---------------- }

PROCEDURE AddChar (VAR s: LineStr; c: CHAR);
BEGIN
  IF LENGTH (s) < 99 THEN
    BEGIN
      s := CONCAT (s, ' ');
      s[LENGTH (s)] := c;
    END;
END;

PROCEDURE AddText (VAR s: LineStr; t: LineStr);
BEGIN
  IF LENGTH (s) + LENGTH (t) < 100 THEN s := CONCAT (s, t);
END;

PROCEDURE AddNum (VAR s: LineStr; n: LONGINT; least: INTEGER);
VAR d: STRING[14];
    digit: INTEGER;
BEGIN
  IF n < 0 THEN n := 0;
  d := '';
  REPEAT
    digit := n MOD 10;
    n := n DIV 10;
    d := CONCAT (' ', d);
    d[1] := CHR (ORD ('0') + digit);
  UNTIL n = 0;
  WHILE LENGTH (d) < least DO d := CONCAT ('0', d);
  AddText (s, d);
END;

{ a text of the host's, two characters a register, to a zero }
{ the Lisa's processor by its number: 68000, or the 68020 or 68030 the computer runs in its place }
PROCEDURE AddChip (VAR s: LineStr);
BEGIN
  AddNum (s, 68000 + Reg (regCpu), 1);
END;

PROCEDURE AddHost (VAR s: LineStr; first: INTEGER);
VAR i, hi, lo: INTEGER;
    w: LONGINT;
    done: BOOLEAN;
BEGIN
  i := 0;
  done := FALSE;
  WHILE (i < 31) AND NOT done DO
    BEGIN
      w := Reg (first + i);
      hi := w DIV 256;
      lo := w MOD 256;
      IF hi = 0 THEN done := TRUE
      ELSE
        BEGIN
          AddChar (s, CHR (hi));
          IF lo = 0 THEN done := TRUE ELSE AddChar (s, CHR (lo));
        END;
      i := i + 1;
    END;
END;

{ a speed in 16ths of the Lisa's own, as "4" or "12.5" }
PROCEDURE AddTimes (VAR s: LineStr; speed: LONGINT);
VAR tenths: LONGINT;
BEGIN
  tenths := speed * 10 DIV 16;
  AddNum (s, tenths DIV 10, 1);
  IF tenths MOD 10 <> 0 THEN
    BEGIN
      AddChar (s, '.');
      AddNum (s, tenths MOD 10, 1);
    END;
END;

{ thousandths as "12.345" }
PROCEDURE AddThou (VAR s: LineStr; n: LONGINT);
BEGIN
  AddNum (s, n DIV 1000, 1);
  AddChar (s, '.');
  AddNum (s, n MOD 1000, 3);
END;

PROCEDURE MakeLine (n: INTEGER; VAR s: LineStr);
VAR t: LONGINT;
BEGIN
  s := '';
  CASE n OF
    1: BEGIN
         AddText (s, 'The ');
         AddChip (s);
         IF step < least68 THEN
           AddText (s, ': too fine for its 16-bit sums, which stop at 32 times')
         ELSE IF (doing = do68) OR (ms68 >= 0) THEN
           BEGIN
             AddText (s, ' at ');
             AddTimes (s, speed68);
             AddText (s, ' times a Lisa''s speed: ');
             IF doing = do68 THEN
               BEGIN
                 AddText (s, 'row ');
                 AddNum (s, nextRow, 1);
                 AddText (s, ', ');
                 AddThou (s, runMs);
                 AddText (s, ' seconds');
               END
             ELSE
               BEGIN
                 AddThou (s, ms68);
                 AddText (s, ' seconds');
               END;
           END
         ELSE AddText (s, ': not drawn yet');
       END;
    2: BEGIN
         IF NOT haveArm THEN AddText (s, 'The ARM: this computer offers none to Lisa programs')
         ELSE
           BEGIN
             IF Reg (regHost) = 2 THEN
               BEGIN
                 AddText (s, 'The ARM of the ');
                 AddHost (s, regName);
               END
             ELSE AddText (s, 'This computer''s own processor');
             IF usArm >= 0 THEN
               BEGIN
                 AddText (s, ': ');
                 AddThou (s, (usArm + 500) DIV 1000);
                 AddText (s, ' seconds');
               END
             ELSE IF armErr <> 0 THEN
               BEGIN
                 AddText (s, ': stopped by the Pi (number ');
                 AddNum (s, -armErr, 1);
                 AddText (s, ')');
               END
             ELSE AddText (s, ': not drawn yet');
           END;
       END;
    3: IF (ms68 > 0) AND (usArm >= 0) AND (doing = doNone) THEN
         BEGIN
           t := usArm;
           IF t < 1 THEN t := 1;
           { ms68 times 1000 would not fit for a long picture: divide the smaller way }
           IF ms68 < 2000000 THEN t := ms68 * 1000 DIV t ELSE t := ms68 DIV ((t + 999) DIV 1000);
           IF Reg (regHost) = 2 THEN AddText (s, 'The ARM was ') ELSE AddText (s, 'It was ');
           AddNum (s, t, 1);
           AddText (s, ' times as fast as the ');
           AddChip (s);
           AddChar (s, '.');
         END;
    4: BEGIN
         IF zoom = 1 THEN AddText (s, 'The whole set')
         ELSE
           BEGIN
             AddText (s, 'Enlarged ');
             AddNum (s, zoom, 1);
             AddText (s, ' times');
           END;
         AddText (s, '. Click in the picture to go closer there.');
       END;
  END;
END;

{ ---------------- colour ---------------- }

{ the pair the next drawing is given: fg on bg, any of the 256 }
PROCEDURE Pair (fg, bg: INTEGER);
VAR r, v: INTEGER;
BEGIN
  IF offered THEN
    BEGIN
      IF bg >= 128 THEN v := fg + (bg - 128) * 256 - 32767 - 1 ELSE v := fg + bg * 256;
      r := A68Call (regWide - 32767 - 1, v);
    END;
END;

PROCEDURE Plain;
BEGIN
  Pair (cBlack, cWhite);
END;

{ the colours, from the plane's cube of 6 by 6 by 6 (colour 16 + 36 red + 6 green + blue): from deep blue
  through cyan to white, yellow, orange and red, and back down to blue; a point still inside is black. The
  palette is not changed: it is every program's }
PROCEDURE SetRamp;
VAR i, k: INTEGER;

  PROCEDURE Put (r, g, b: INTEGER);
  BEGIN
    rampCol[i] := 16 + 36 * r + 6 * g + b;
    i := i + 1;
  END;

BEGIN
  i := 0;
  FOR k := 1 TO 5 DO Put (0, 0, k);
  FOR k := 1 TO 5 DO Put (0, k, 5);
  FOR k := 1 TO 5 DO Put (k, 5, 5);
  FOR k := 4 DOWNTO 0 DO Put (5, 5, k);
  FOR k := 4 DOWNTO 0 DO Put (5, k, 0);
  FOR k := 4 DOWNTO 1 DO Put (k, 0, 1);
  ramp[0] := cBlack;
  FOR k := 1 TO 255 DO ramp[k] := rampCol[(k - 1) MOD rampLen];
  FOR k := 0 TO 255 DO runHead[k] := -1;
END;

FUNCTION FreeLdsn: INTEGER;
VAR l, err, ref: INTEGER;
BEGIN
  FreeLdsn := 0;
  l := 16;
  WHILE l >= 1 DO
    BEGIN
      INFO_LDSN (err, l, ref);
      IF err = ldsnFree THEN
        BEGIN
          FreeLdsn := l;
          l := 0;
        END
      ELSE l := l - 1;
    END;
END;

PROCEDURE AddHex (n: LONGINT; VAR s: Pathname);
VAR d: INTEGER;
    hx: STRING [16];
BEGIN
  hx := '0123456789ABCDEF';
  IF n < 0 THEN n := -n;
  REPEAT
    d := n MOD 16;
    s := CONCAT (s, COPY (hx, d + 1, 1));
    n := n DIV 16;
  UNTIL n = 0;
END;

{ the counts' data segment, named for this process: one a program left behind when it ended is taken away first }
PROCEDURE MakeBands;
VAR err, ldsn: INTEGER;
    ptr: LONGINT;
BEGIN
  bandBase := 0;
  bandSeg := 'A68Mand';
  AddHex (My_ID, bandSeg);
  KILL_DATASEG (err, bandSeg);
  ldsn := FreeLdsn;
  IF ldsn <> 0 THEN
    BEGIN
      MAKE_DATASEG (err, bandSeg, bandBytes, bandBytes, bandRef, ptr, ldsn, ds_private);
      IF err <= 0 THEN bandBase := ptr;
    END;
END;

PROCEDURE FreeBands;
VAR err: INTEGER;
BEGIN
  IF bandBase <> 0 THEN
    BEGIN
      CLOSE_DATASEG (err, bandRef);
      KILL_DATASEG (err, bandSeg);
      bandBase := 0;
    END;
END;

{ one row in its colours: its runs gathered by colour, then each colour's pair set and its runs painted. The
  row was erased first, so every pixel changes and takes its colour. The pair is the colour on white: every
  pixel of the picture is black and shows the colour, and the pointer's white edge shows over it }
PROCEDURE PaintRow (row: INTEGER);
VAR x, x2, c, k, i, nRuns, nUsed, y: INTEGER;
    p: BandPtr;
    r: Rect;
    more: BOOLEAN;
BEGIN
  p := POINTER (bandBase + ORD4 (row) * picWide);
  nRuns := 0;
  nUsed := 0;
  x := 0;
  WHILE x < picWide DO
    BEGIN
      c := ramp[p^[x]];
      x2 := x + 1;
      more := TRUE;
      WHILE more DO
        IF x2 >= picWide THEN more := FALSE
        ELSE IF ramp[p^[x2]] <> c THEN more := FALSE
        ELSE x2 := x2 + 1;
      IF runHead[c] < 0 THEN
        BEGIN
          usedCol[nUsed] := c;
          nUsed := nUsed + 1;
        END;
      runFrom[nRuns] := x;
      runTo[nRuns] := x2;
      runNext[nRuns] := runHead[c];
      runHead[c] := nRuns;
      nRuns := nRuns + 1;
      x := x2;
    END;
  y := picTop + row;
  FOR k := 0 TO nUsed - 1 DO
    BEGIN
      c := usedCol[k];
      Pair (c, cWhite);
      i := runHead[c];
      WHILE i >= 0 DO
        BEGIN
          SetRect (r, picLeft + runFrom[i], y, picLeft + runTo[i], y + 1);
          PaintRect (r);
          i := runNext[i];
        END;
      runHead[c] := -1;
    END;
END;

{ the pointer is taken off the screen while the rows are painted: drawn over them, its pixels would not
  change while the picture's did beneath it, and would keep the colours they had }
PROCEDURE ColourRows (first, last: INTEGER);
VAR r: Rect;
    row: INTEGER;
BEGIN
  Plain;
  HideCursor;
  SetRect (r, picLeft, picTop + first, picLeft + picWide, picTop + last + 1);
  EraseRect (r);
  FOR row := first TO last DO
    IF row < ready THEN PaintRow (row);
  Plain;
  ShowCursor;
  drawnAt := myWindow^.portBits.bounds.topLeft;
END;

{ ---------------- the window ---------------- }

PROCEDURE PutLines;
VAR i, y: INTEGER;
    s: LineStr;
    r: Rect;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      FOR i := 1 TO nLines DO
        BEGIN
          y := textTop + (i - 1) * lineHigh;
          MakeLine (i, s);
          SetRect (r, 0, y, winWidth, y + lineHigh);
          EraseRect (r);
          MoveTo (picLeft, y + lineBase);
          DrawString (s);
        END;
    END;
END;

{ rows first to last of the picture's bytes, onto the window }
PROCEDURE ShowRows (first, last: INTEGER);
VAR src: BitMap;
    from, onto: Rect;
BEGIN
  IF (myWindow <> NIL) AND (last >= first) THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      IF inColour THEN ColourRows (first, last)
      ELSE
        BEGIN
          src.baseAddr := POINTER (ORD4 (@dots));
          src.rowBytes := rowBytes;
          SetRect (src.bounds, 0, 0, picWide, picHigh);
          SetRect (from, 0, first, picWide, last + 1);
          SetRect (onto, picLeft, picTop + first, picLeft + picWide, picTop + last + 1);
          CopyBits (src, myWindow^.portBits, from, onto, srcCopy, NIL);
        END;
    END;
END;

PROCEDURE DrawAll;
VAR r: Rect;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      IF offered THEN Plain;
      EraseRect (myWindow^.portRect);
      SetRect (r, picLeft - 1, picTop - 1, picLeft + picWide + 1, picTop + picHigh + 1);
      FrameRect (r);
      ShowRows (0, picHigh - 1);
      PutLines;
    END;
END;

PROCEDURE Measure;
VAR info: FontInfo;
BEGIN
  SetPort (myWindow);
  GetFontInfo (info);
  lineBase := info.ascent + 1;
  lineHigh := info.ascent + info.descent + info.leading + 3;
  textTop := picTop + picHigh + 6;
  winHigh := textTop + nLines * lineHigh + 4;
END;

{ ---------------- drawing the set ---------------- }

PROCEDURE ClearPic;
VAR i: INTEGER;
BEGIN
  ready := 0;
  IF NOT inColour THEN FOR i := 1 TO picBytes DO dots[i] := CHR (0);
END;

{ the rounds a point is given: more the closer the view }
FUNCTION Rounds: INTEGER;
VAR n, z: LONGINT;
BEGIN
  n := 64;
  z := zoom;
  WHILE (z > 1) AND (n < 400) DO
    BEGIN
      n := n + 24;
      z := z DIV 2;
    END;
  Rounds := n;
END;

PROCEDURE StartPic (how: INTEGER; both: BOOLEAN);
BEGIN
  IF (how = do68) AND (step < least68) THEN how := doArm;
  IF (how = doArm) AND NOT haveArm THEN how := doNone;
  doing := how;
  thenArm := both AND haveArm AND (how = do68);
  nextRow := 0;
  runMs := 0;
  IF how = doArm THEN armErr := 0;
  IF how <> doNone THEN
    BEGIN
      ClearPic;
      ShowRows (0, picHigh - 1);
    END;
  IF how = do68 THEN
    BEGIN
      ms68 := -1;
      speed68 := Reg (regSpeed);
      IF NOT there THEN speed68 := 16;
    END;
  IF how = doArm THEN usArm := -1;
  PutLines;
END;

{ one row by the 68000 }
PROCEDURE Row68;
VAR x0, y0: LONGINT;
    before: LONGINT;
BEGIN
  x0 := (midX - (picWide DIV 2) * step) DIV 65536;
  y0 := (midY + (nextRow - picHigh DIV 2) * step) DIV 65536;
  before := Millis;
  IF inColour THEN
    BEGIN
      M68Cnt (bandBase + ORD4 (nextRow) * picWide, x0, y0, step DIV 65536, picWide, Rounds);
      runMs := runMs + (Millis - before);
      ready := nextRow + 1;
    END
  ELSE
    BEGIN
      M68Row (ORD4 (@dots) + ORD4 (nextRow) * rowBytes, x0, y0, step DIV 65536, picWide, Rounds);
      runMs := runMs + (Millis - before);
    END;
  ShowRows (nextRow, nextRow);
  nextRow := nextRow + 1;
  IF nextRow MOD 8 = 0 THEN PutLines;
  IF nextRow >= picHigh THEN
    BEGIN
      ms68 := runMs;
      IF thenArm THEN StartPic (doArm, FALSE)
      ELSE
        BEGIN
          doing := doNone;
          PutLines;
        END;
    END;
END;

{ a band of rows by the ARM }
PROCEDURE BandArm;
VAR rows, err: INTEGER;
BEGIN
  rows := picHigh - nextRow;
  IF rows > armBand THEN rows := armBand;
  nat.magic := natMagic;
  nat.op := opCall;
  nat.handle := armHandle;
  IF inColour THEN
    BEGIN
      nat.sel := 2;
      nat.arg[0] := bandBase + ORD4 (nextRow) * picWide;
    END
  ELSE
    BEGIN
      nat.sel := 1;
      nat.arg[0] := ORD4 (@dots) + ORD4 (nextRow) * rowBytes;
    END;
  nat.arg[1] := ORD4 (rows) * 65536 + picWide;
  nat.arg[2] := midX - (picWide DIV 2) * step;
  nat.arg[3] := midY + (nextRow - picHigh DIV 2) * step;
  nat.arg[4] := step;
  nat.arg[5] := Rounds;
  err := A68Nativ (ORD4 (@nat));
  IF (err <> 0) OR (nat.resLo <> 0) THEN
    BEGIN
      { the Pi stopped it, or took the calls away: no ARM for this picture }
      doing := doNone;
      usArm := -1;
      IF err <> 0 THEN armErr := err ELSE armErr := -1;
      IF err = -7 THEN haveArm := FALSE;
      PutLines;
    END
  ELSE
    BEGIN
      runMs := runMs + nat.timeUs;
      IF inColour THEN ready := nextRow + rows;
      ShowRows (nextRow, nextRow + rows - 1);
      nextRow := nextRow + rows;
      IF nextRow >= picHigh THEN
        BEGIN
          usArm := runMs;
          doing := doNone;
          PutLines;
        END;
    END;
END;

PROCEDURE NewView (x, y, s, z: LONGINT);
BEGIN
  midX := x;
  midY := y;
  step := s;
  zoom := z;
  ms68 := -1;
  usArm := -1;
  armErr := 0;
  IF haveArm THEN StartPic (doArm, FALSE) ELSE StartPic (do68, FALSE);
END;

PROCEDURE ZoomOut;
BEGIN
  IF zoom > 1 THEN NewView (midX, midY, step * 2, zoom DIV 2);
END;

PROCEDURE LoadArm;
VAR err: INTEGER;
BEGIN
  haveArm := FALSE;
  armHandle := 0;
  IF Reg (regNative) = 1 THEN
    BEGIN
      nat.magic := natMagic;
      nat.op := opLoad;
      nat.arg[0] := ArmImage;
      nat.arg[1] := ArmBytes;
      err := A68Nativ (ORD4 (@nat));
      IF err = 0 THEN
        BEGIN
          haveArm := TRUE;
          armHandle := nat.handle;
        END;
    END;
END;

PROCEDURE FreeArm;
VAR err: INTEGER;
BEGIN
  IF armHandle <> 0 THEN
    BEGIN
      nat.magic := natMagic;
      nat.op := opFree;
      nat.handle := armHandle;
      err := A68Nativ (ORD4 (@nat));
      armHandle := 0;
      haveArm := FALSE;
    END;
END;

{ ---------------- the speed ---------------- }

PROCEDURE ShowSpeed;
VAR i: INTEGER;
    wanted: LONGINT;
BEGIN
  wanted := Reg (regWanted);
  FOR i := 1 TO nSpeeds DO CheckItem (speedMenu, i, speedVal[i] = wanted);
END;

PROCEDURE SetSpeed (which: INTEGER);
VAR tries: LONGINT;
    old: INTEGER;
BEGIN
  IF there AND (which >= 1) AND (which <= nSpeeds) THEN
    BEGIN
      old := A68Call (regWanted - 32767 - 1, speedVal[which]);
      tries := 0;
      REPEAT
        tries := tries + 1;
      UNTIL (Reg (regWanted) = speedVal[which]) OR (tries > 30000);
      ShowSpeed;
      { a picture under way is begun again, so that its time is one speed's }
      IF doing = do68 THEN StartPic (do68, thenArm);
    END;
END;

{ ---------------- the menus ---------------- }

{$R-}   { the text's length byte is read as its character 0 }
PROCEDURE PutBytes (VAR menu: MenuInfo; s: Str255; extra: BOOLEAN);
VAR p: RunPtr;
    i: INTEGER;
BEGIN
  p := POINTER (ORD (menu.menuData^));
  FOR i := 0 TO LENGTH (s) DO
    BEGIN
      p^[menuUsed] := s[i];
      menuUsed := menuUsed + 1;
    END;
  IF extra THEN
    BEGIN
      p^[menuUsed] := ' ';                  { no key }
      p^[menuUsed + 1] := CHR (noMark);
      p^[menuUsed + 2] := ' ';              { plain }
      menuUsed := menuUsed + 3;
    END;
END;

{ an item with an Apple-key equivalent: the key, a capital as MenuKey looks for it, in the first of the item's three
  bytes, and the menu shows it beside the item }
PROCEDURE PutKeyed (VAR menu: MenuInfo; s: Str255; key: CHAR);
VAR p: RunPtr;
BEGIN
  PutBytes (menu, s, TRUE);
  p := POINTER (ORD (menu.menuData^));
  p^[menuUsed - 3] := key;
END;
{$R+}

PROCEDURE StartMenu (VAR menu: MenuInfo; id: INTEGER; title: Str255);
VAR i: INTEGER;
BEGIN
  menu.menuId := id;
  menu.drawProc := @DrawTxtMenu;
  menu.chooseProc := @ChooseTxtItem;
  FOR i := 0 TO maxItem DO menu.enableFlags[i] := TRUE;
  menu.menuData := NewHandle (menuRoom);
  menuUsed := 0;
  PutBytes (menu, title, FALSE);
END;

PROCEDURE EndMenu (VAR menu: MenuInfo);
BEGIN
  PutBytes (menu, '', TRUE);
  SetSize (menu.menuData, menuUsed);
  CalcMenuSize (menu);
END;

PROCEDURE BuildMenus;
VAR chip: LineStr;
BEGIN
  { File/Print as Apple's own desk tools have it: everything aside, this window aside (NameAside adds its
    title), a line, and Save & Put Away }
  StartMenu (fileMenu, fileId, 'File/Print');
  PutBytes (fileMenu, 'Set Aside Everything', TRUE);
  PutBytes (fileMenu, 'Set Aside', TRUE);
  PutBytes (fileMenu, '-', TRUE);
  PutBytes (fileMenu, 'Save & Put Away', TRUE);
  EndMenu (fileMenu);
  DisableItem (fileMenu, 3);
  asideName := '';
  StartMenu (drwMenu, drawId, 'Draw');
  chip := 'With the ';
  AddChip (chip);
  PutKeyed (drwMenu, chip, '6');
  PutKeyed (drwMenu, 'With the ARM', 'A');
  chip := 'With Both, the ';
  AddChip (chip);
  AddText (chip, ' First');
  PutKeyed (drwMenu, chip, 'B');
  PutKeyed (drwMenu, 'Stop', '.');
  EndMenu (drwMenu);
  StartMenu (viewMenu, viewId, 'View');
  PutKeyed (viewMenu, 'Step Back', 'O');
  PutKeyed (viewMenu, 'The Whole Set', 'W');
  PutBytes (viewMenu, '-', TRUE);
  PutKeyed (viewMenu, 'Draw in Colour', 'K');
  EndMenu (viewMenu);
  DisableItem (viewMenu, 3);
  StartMenu (speedMenu, speedId, 'Speed');
  PutKeyed (speedMenu, 'A Lisa''s own speed, 5 MHz', '1');
  PutKeyed (speedMenu, '2 times a Lisa''s', '2');
  PutKeyed (speedMenu, '4 times a Lisa''s', '4');
  PutKeyed (speedMenu, '8 times a Lisa''s', '8');
  PutKeyed (speedMenu, 'As fast as it goes', 'F');
  EndMenu (speedMenu);
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (drwMenu, 0);
  InsertMenu (viewMenu, 0);
  IF there THEN InsertMenu (speedMenu, 0);
  ShowSpeed;
  CheckItem (viewMenu, colItem, inColour);
  DrawMenuBar;
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  InitCursor;
END;

PROCEDURE StopPic;
BEGIN
  IF doing <> doNone THEN
    BEGIN
      doing := doNone;
      PutLines;
    END;
END;

{ Draw in Colour: the picture is drawn again the other way }
PROCEDURE SwapColour;
BEGIN
  IF offered THEN
    BEGIN
      inColour := NOT inColour;
      CheckItem (viewMenu, colItem, inColour);
      NewView (midX, midY, step, zoom);
    END;
END;

{ File/Print's second item names the window it sets aside, by the title its icon has now }
PROCEDURE NameAside;
VAR title, text: Str255;
BEGIN
  GetFldrTitle (myWindow, title);
  IF LENGTH (title) > 40 THEN title := COPY (title, 1, 40);
  IF (LENGTH (title) > 0) AND (title <> asideName) THEN
    BEGIN
      asideName := title;
      text := CONCAT ('Set Aside "', title, '"');
      SetItem (fileMenu, 2, @text);
    END;
END;

{ Save & Put Away: the window closes and the tool's icon goes back to where it was taken from }
PROCEDURE PutAway;
VAR err: INTEGER;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      TellFiler (err, docClosd, docPutBack, myWindow);
      myWindow := NIL;
    END;
END;

PROCEDURE DoMenu (menu, item: INTEGER);
BEGIN
  IF menu = fileId THEN
    BEGIN
      IF item = 1 THEN DoFilingCmd (cmdClosAll)
      ELSE IF item = 2 THEN DoFilingCmd (cmdClose)
      ELSE IF item = 4 THEN PutAway;
    END
  ELSE IF menu = drawId THEN
    CASE item OF
      1: StartPic (do68, FALSE);
      2: StartPic (doArm, FALSE);
      3: StartPic (do68, TRUE);
      4: StopPic;
    END
  ELSE IF menu = viewId THEN
    CASE item OF
      1: ZoomOut;
      2: NewView (homeX, 0, homeStep, 1);
      4: SwapColour;
    END
  ELSE IF menu = speedId THEN SetSpeed (item);
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

PROCEDURE DoClick (pt: Point);
VAR r: Rect;
BEGIN
  SetRect (r, picLeft, picTop, picLeft + picWide, picTop + picHigh);
  IF PtInRect (pt, r) AND (step >= 32) THEN
    NewView (midX + (pt.h - picLeft - picWide DIV 2) * step, midY + (pt.v - picTop - picHigh DIV 2) * step,
             step DIV 2, zoom * 2);
END;

PROCEDURE DoKey (c: CHAR);
BEGIN
  IF c = '1' THEN SetSpeed (1)
  ELSE IF c = '2' THEN SetSpeed (2)
  ELSE IF c = '4' THEN SetSpeed (3)
  ELSE IF c = '8' THEN SetSpeed (4)
  ELSE IF (c = 'f') OR (c = 'F') THEN SetSpeed (5)
  ELSE IF c = '6' THEN StartPic (do68, FALSE)
  ELSE IF (c = 'a') OR (c = 'A') THEN StartPic (doArm, FALSE)
  ELSE IF (c = 'b') OR (c = 'B') THEN StartPic (do68, TRUE)
  ELSE IF (c = 's') OR (c = 'S') THEN StopPic
  ELSE IF (c = 'o') OR (c = 'O') THEN ZoomOut
  ELSE IF (c = 'w') OR (c = 'W') THEN NewView (homeX, 0, homeStep, 1)
  ELSE IF (c = 'k') OR (c = 'K') THEN SwapColour;
END;

PROCEDURE DoFiler;
VAR ext: FilerExt;
    err: INTEGER;
BEGIN
  GetAddParms (err, theEvent, ext);
  CASE ext.theFlrOp OF
    fcNone, fcResume:
      BEGIN
        TakeWindow (theEvent.who);
        myWindow := theEvent.who;
        NameAside;
        Measure;
        FolderSize (myWindow, winWidth, winHigh, FALSE);
        DrawAll;
        IF myWindow = activeFolder THEN ShowMenus;
        IF NOT everDrew THEN
          BEGIN
            everDrew := TRUE;
            NewView (homeX, 0, homeStep, 1);
          END;
      END;
    fcClose, fcSuspend:
      BEGIN
        { a picture half drawn stays half drawn: the rows go on when the window is opened again }
        TellFiler (err, docClosd, allOk, myWindow);
        myWindow := NIL;
      END;
    fcTerminate:
      toldToDie := TRUE;
    OTHERWISE
      TellFiler (err, docClosd, internalError, theEvent.who);
  END;
END;

PROCEDURE DoEvent;
VAR menu, item: INTEGER;
BEGIN
  CASE theEvent.what OF
    buttonDown:
      IF theEvent.who = menuFolder THEN
        BEGIN
          MenuSelect (theEvent.where, menu, item);
          DoMenu (menu, item);
        END
      ELSE IF (theEvent.who = myWindow) AND (myWindow <> NIL) THEN DoClick (theEvent.where);
    keyDown:
      IF myWindow <> NIL THEN
        BEGIN
          { with the Apple key, the menu item that shows this key; a key alone is the tool's own }
          IF theEvent.appleKey THEN
            BEGIN
              MenuKey (theEvent.ascii, menu, item);
              IF menu <> 0 THEN DoMenu (menu, item);
            END
          ELSE DoKey (theEvent.ascii);
        END;
    filerEvent:
      DoFiler;
    folderActivate:
      BEGIN
        TakeControl (theEvent, FALSE, FALSE);
        IF myWindow <> NIL THEN ShowMenus;
      END;
    folderDeactivate:
      GiveControl (theEvent);
    folderUpdate:
      BEGIN
        BeginUpdate (theEvent.who);
        IF theEvent.who = myWindow THEN DrawAll;
        EndUpdate (theEvent.who);
      END;
    abortEvent:
      { Apple-period: Lisa OS hands it over as an event of its own, never as a key }
      StopPic;
    OTHERWISE
      ;
  END;
END;

{ a window moved on the screen takes its bits with it but not their colours (the machine sees pixels change
  under the default pair): the colours are painted again where the window now is }
FUNCTION Moved: BOOLEAN;
VAR at: Point;
BEGIN
  Moved := FALSE;
  IF inColour AND (myWindow <> NIL) THEN
    BEGIN
      at := myWindow^.portBits.bounds.topLeft;
      IF (at.h <> drawnAt.h) OR (at.v <> drawnAt.v) THEN Moved := TRUE;
    END;
END;

{ ---------------- the start and the end ---------------- }

FUNCTION HeapOver (hz: THz; bytesNeeded: INTEGER): INTEGER;
BEGIN
  HeapOver := 0;        { the heap does not grow }
END;

PROCEDURE LastWishes { (environPtr: P_env_blk; excepDataPtr: P_ex_data) };
VAR err: INTEGER;
BEGIN
  FreeArm;
  FreeBands;
  IF NOT started THEN TellFiler (err, initFailed, internalError, NIL);
  ImDying;
END;

PROCEDURE Initialize;
VAR err: INTEGER;
    name: T_Ex_Name;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  everDrew := FALSE;
  myWindow := NIL;
  doing := doNone;
  thenArm := FALSE;
  nextRow := 0;
  runMs := 0;
  ms68 := -1;
  usArm := -1;
  armErr := 0;
  speed68 := 16;
  midX := homeX;
  midY := 0;
  step := homeStep;
  zoom := 1;
  armHandle := 0;
  haveArm := FALSE;
  there := A68There = 1;
  speedVal[1] := 16;
  speedVal[2] := 32;
  speedVal[3] := 64;
  speedVal[4] := 128;
  speedVal[5] := 0;
  offered := FALSE;
  inColour := FALSE;
  bandBase := 0;
  ready := 0;
  drawnAt.h := 0;
  drawnAt.v := 0;
  ClearPic;
  Sched_Class (err, TRUE);
  InitGraf (@thePort);
  OpenWm;
  name := 'SYS_TERMINATE';
  Declare_Excep_Hdl (err, name, @LastWishes);
  IF err <> 0 THEN HALT;
  SetPort (deskPort);
  InitHeap (@myHeap[0], @myHeap[heapSize], @HeapOver);
  BuildMenus;
  LoadArm;
  SetRamp;
  IF there THEN
    IF A68Call (regLevel, 0) >= 9 THEN
      IF A68Call (regColour, 0) = 1 THEN
        BEGIN
          MakeBands;
          offered := bandBase <> 0;
        END;
  inColour := offered;
  IF NOT offered THEN DisableItem (viewMenu, colItem);
  started := TRUE;
END;

BEGIN
  Initialize;
  REPEAT
    IF ImActive THEN
      BEGIN
        IF EventAvail THEN
          BEGIN
            GetEvent (theEvent);
            DoEvent;
          END
        ELSE IF Moved THEN ShowRows (0, picHigh - 1)
        ELSE IF (doing = do68) AND (myWindow <> NIL) THEN Row68
        ELSE IF (doing = doArm) AND (myWindow <> NIL) THEN BandArm
        ELSE LetOthersRun;
      END
    ELSE
      BEGIN
        GetEvent (theEvent);
        DoEvent;
      END;
  UNTIL toldToDie;
END.
