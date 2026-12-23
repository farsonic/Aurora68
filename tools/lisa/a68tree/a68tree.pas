{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68tree.pas - Christmas Tree for the Lisa Office System (the Lisa name: A68/TREE.TEXT): a tree under }
{ a night sky with its lights, its star and the sky's stars twinkling, snow falling, presents beneath  }
{ it, and a ribbon of every colour the plane has.                                                      }
{                                                                                                      }
{ Backstory (23 December 2026). The owner asked for "a new Lisa app that uses as many colours as we    }
{ can support (256?) to display a Christmas tree with animation, lights etc.". 256 is the plane's      }
{ palette (emu68/src/lisa/lisa_board.h, level 9): 0 to 15 named, 16 to 231 a cube of six levels of red, }
{ green and blue (colour 16 + 36 red + 6 green + blue), 232 to 255 greys. The picture is drawn in the  }
{ cube's colours, which it leaves as they are, since they are every program's: the sky in eleven bands, }
{ the tree in eight greens lit from the moon's side, the trunk, the baubles, the tinsel, the presents  }
{ and the snow. The ribbon under the greeting has all 256, two pixels each, so all of them are on the  }
{ screen at once.                                                                                       }
{                                                                                                      }
{ The animation is the palette's, as a colour Macintosh's would have been: the lights, the star, the   }
{ sky's stars and the greeting's letters are drawn once in eighteen colours borrowed from the greys    }
{ (232 to 249; 250 to 255 stay for Aurora68 Colours' Six Stripes), and each frame, eight a second, sets }
{ those eighteen to new values (LISA_CALL_PALETTE, through A68Long): the lights chase round the colours }
{ of a rainbow and some are dimmed in turn, the star brightens and fades, the sky's stars twinkle in   }
{ three groups. Nothing is drawn again for that, so it costs the 68000 next to nothing. The greys are  }
{ given back as a reset leaves them when the window is closed or set aside, and when the program ends. }
{ The snow is drawn: each frame every flake is painted back in its band of sky and drawn again a row or }
{ more lower, white, in front of the sky only (never over the tree, the moon, a star or the presents). }
{                                                                                                      }
{ The plane's rules (docs/28-lisa.md, section 58), kept as Aurora68 Colours keeps them: a pixel takes   }
{ the pair set while it changes, so every shape is erased first with black on white set and then       }
{ painted with its colour set; the pointer is hidden while flakes are drawn under it. Without the      }
{ plane (a real Lisa, lisa.colour=off, colour switched off in the Aurora68 tool, or Draw in Colour     }
{ unchecked) the same tree is drawn in black, white and greys, and its lights twinkle by being         }
{ inverted, two groups in turn.                                                                        }
{                                                                                                      }
{ What a tool owes the desktop is as in a68info.pas. Lisa Pascal reads the first eight characters of   }
{ a name: every name here differs within them. Built by tools/lisa/lisa-lpcc.sh (tree), or on the      }
{ Workshop by tools/lisa/lisa-a68tools.sh.                                                             }

PROGRAM A68Tree;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm;

CONST
  heapSize  = 3000;       { the menus' texts live here }
  menuRoom  = 240;
  winWidth  = 520;        { the picture's width, and the window's }
  picHigh   = 252;        { the picture: the sky above groundY, the snow below }
  groundY   = 220;
  bandHigh  = 20;         { the sky's eleven bands }
  nBands    = 11;
  centreX   = 260;        { the tree's middle }
  frameMs   = 120;        { a frame of the animation, in milliseconds }
  fileId    = 1;
  treeId    = 2;
  regLevel  = 0;          { lisa_board.h: the information call's registers }
  regMilli  = 17;         { LISA_CALL_MILLIS: the low word, and at 18 the high }
  regColour = 25;         { LISA_CALL_COLOUR, level 8: 1 if the plane is offered }
  regWide   = 26;         { LISA_CALL_COLOURS, level 9: written, fg + 256 * bg, codes 0 to 255 }
  regPalet  = 27;         { LISA_CALL_PALETTE, level 9: written, colour * 2^24 + $RRGGBB }
  regHidden = 28;         { LISA_CALL_COLOUR_HIDDEN, level 10: written 1, the pointer is hidden }
  regOn     = 29;         { LISA_CALL_COLOUR_ON, level 11: 2 when colour has been switched off }
  cWhite    = 0;          { the plane's codes }
  cBlack    = 1;
  firstLit  = 232;        { the lights' fourteen borrowed colours }
  nLit      = 14;
  starCol   = 246;        { the star's }
  twinkCol  = 247;        { the sky's stars', three groups }
  lastBor   = 249;        { the last borrowed; 250 to 255 are Six Stripes' }
  nHue      = 30;         { the rainbow the lights chase round }
  maxStar   = 40;
  maxFlake  = 40;
  maxLight  = 64;
  maxBaub   = 24;
  itColour  = 1;          { the Tree menu's items }
  itAgain   = 2;
  itTwink   = 4;
  itSnow    = 5;

TYPE
  LineStr  = STRING[100];
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;

VAR
  asideName: Str255;      { the title File/Print's Set Aside names }
  myHeap    : ARRAY [0..heapSize] OF CHAR;
  myWindow  : WindowPtr;
  theEvent  : EventRecord;
  toldToDie : BOOLEAN;
  started   : BOOLEAN;
  fileMenu  : MenuInfo;
  treeMenu  : MenuInfo;
  menuUsed  : INTEGER;
  there     : BOOLEAN;    { Aurora68's Lisa: A68Call may be made }
  offered   : BOOLEAN;    { and it offers the colour plane }
  level     : INTEGER;    { the information call's level, 0 when not there }
  inColour  : BOOLEAN;    { Tree: Draw in Colour }
  liveCol   : BOOLEAN;    { colour has not been switched off (level 11) }
  useCol    : BOOLEAN;    { the picture on the screen is in colour }
  animOn    : BOOLEAN;    { Tree: Twinkle }
  snowOn    : BOOLEAN;    { Tree: Snow }
  borrowed  : BOOLEAN;    { palette colours 232 to 249 are the animation's }
  phase     : INTEGER;    { the animation's frame }
  frames    : INTEGER;    { frames since colour was last asked about }
  lastMs    : LONGINT;
  lastBlink : LONGINT;   { the half second of the last blink in black and white }
  nBlink    : INTEGER;
  gmtNow    : Time_Rec;
  drawnAt   : Point;      { where the window was when it was drawn }
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  winHigh   : INTEGER;
  greetTop  : INTEGER;
  ribTop    : INTEGER;    { the ribbon of all 256 }
  seed      : LONGINT;
  hueR      : ARRAY [0..29] OF INTEGER;
  hueG      : ARRAY [0..29] OF INTEGER;
  hueB      : ARRAY [0..29] OF INTEGER;
  skyCol    : ARRAY [0..10] OF INTEGER;
  greens    : ARRAY [0..7] OF INTEGER;
  baubCol   : ARRAY [0..7] OF INTEGER;
  tTop      : ARRAY [0..3] OF INTEGER;  { the tree's four tiers: rows, and half widths at their top and foot }
  tBot      : ARRAY [0..3] OF INTEGER;
  tW0       : ARRAY [0..3] OF INTEGER;
  tW1       : ARRAY [0..3] OF INTEGER;
  garY      : ARRAY [0..3] OF INTEGER;  { each tier's tinsel: the row of its ends, and its half width }
  garH      : ARRAY [0..3] OF INTEGER;
  starX     : ARRAY [0..39] OF INTEGER;
  starY     : ARRAY [0..39] OF INTEGER;
  nStar     : INTEGER;
  flakeX    : ARRAY [0..39] OF INTEGER;
  flakeY    : ARRAY [0..39] OF INTEGER;
  flakeV    : ARRAY [0..39] OF INTEGER;
  flakeOn   : ARRAY [0..39] OF BOOLEAN; { drawn where it is }
  lightX    : ARRAY [0..63] OF INTEGER;
  lightY    : ARRAY [0..63] OF INTEGER;
  nLight    : INTEGER;
  baubX     : ARRAY [0..23] OF INTEGER;
  baubY     : ARRAY [0..23] OF INTEGER;
  baubC     : ARRAY [0..23] OF INTEGER;
  nBaub     : INTEGER;

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;
FUNCTION A68Long (reg: INTEGER; value: LONGINT): INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

{ ---------------- small things ---------------- }

{ 0 to n - 1, from a sequence of the tool's own (the same picture every time) }
FUNCTION Rand (n: INTEGER): INTEGER;
BEGIN
  seed := (seed * 75 + 74) MOD 65537;
  Rand := seed MOD n;
END;

FUNCTION Reg (r: INTEGER): LONGINT;
VAR v: INTEGER;
BEGIN
  v := A68Call (r, 0);
  IF v < 0 THEN Reg := v + 65536 ELSE Reg := v;
END;

{ the machine's milliseconds, as in a68mand.pas: without Aurora68, Lisa OS's clock }
FUNCTION Millis: LONGINT;
VAR hi, lo, again: LONGINT;
    err: INTEGER;
    now: Time_Rec;
BEGIN
  IF there THEN
    BEGIN
      REPEAT
        hi := Reg (regMilli + 1);
        lo := Reg (regMilli);
        again := Reg (regMilli + 1);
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

{ a few hundredths of a second for the others }
PROCEDURE Nap;
VAR err: INTEGER;
    span: Timestmp_Interval;
BEGIN
  span.sec := 0;
  span.msec := 30;
  Delay_Time (err, span, gmtNow);
END;

{ ---------------- colour ---------------- }

{ the pair the next drawing is in, any two of the 256: LisaGraf's own colours stay black on white }
PROCEDURE Pair (fg, bg: INTEGER);
VAR r, v: INTEGER;
BEGIN
  IF useCol THEN
    BEGIN
      IF bg >= 128 THEN v := fg + (bg - 128) * 256 - 32767 - 1 ELSE v := fg + bg * 256;
      r := A68Call (regWide - 32767 - 1, v);
    END;
END;

PROCEDURE Plain;
BEGIN
  Pair (cBlack, cWhite);
END;

PROCEDURE Ink (c: INTEGER);
BEGIN
  Pair (c, cWhite);
END;

{ palette colour c set to red, green and blue; c * 2^24 is written as (c - 256) * 2^24, the same 32 bits }
PROCEDURE SetPal (c, red, grn, blu: INTEGER);
VAR r: INTEGER;
BEGIN
  r := A68Long (regPalet - 32767 - 1, ORD4 (c - 256) * 16777216 + ORD4 (red) * 65536 + ORD4 (grn) * 256 + blu);
END;

{ the eighteen borrowed colours for this frame }
PROCEDURE Cycle;
VAR k, h, t, red, grn, blu, lv: INTEGER;
BEGIN
  FOR k := 0 TO nLit - 1 DO
    BEGIN
      h := (k * 2 + phase) MOD nHue;
      t := (k * 7 + phase * 3) MOD 19;
      red := hueR[h];
      grn := hueG[h];
      blu := hueB[h];
      IF t < 3 THEN
        BEGIN
          red := red DIV 4;
          grn := grn DIV 4;
          blu := blu DIV 4;
        END;
      SetPal (firstLit + k, red, grn, blu);
    END;
  t := phase MOD 16;
  IF t > 8 THEN t := 16 - t;
  SetPal (starCol, 255, 160 + 11 * t, 20 + 25 * t);
  FOR k := 0 TO 2 DO
    BEGIN
      t := (phase + 5 * k) MOD 14;
      IF t > 7 THEN t := 14 - t;
      lv := 60 + 27 * t;
      SetPal (twinkCol + k, lv, lv, lv + (255 - lv) DIV 3);
    END;
END;

{ colours 232 to 249 taken for the animation, or given back as a reset leaves them (greys, 8 + 10 n for the
  nth after 232) }
PROCEDURE Borrow (take: BOOLEAN);
VAR c, g: INTEGER;
BEGIN
  IF there AND offered AND (level >= 9) AND (take <> borrowed) THEN
    BEGIN
      IF take THEN Cycle
      ELSE
        FOR c := firstLit TO lastBor DO
          BEGIN
            g := 8 + 10 * (c - 232);
            SetPal (c, g, g, g);
          END;
      borrowed := take;
    END;
END;

{ colour has not been switched off in the Aurora68 tool }
FUNCTION LiveNow: BOOLEAN;
BEGIN
  LiveNow := TRUE;
  IF level >= 11 THEN
    IF A68Call (regOn, 0) = 2 THEN LiveNow := FALSE;
END;

PROCEDURE ChooseWay;
BEGIN
  useCol := there AND offered AND inColour AND liveCol AND (level >= 9);
END;

{ ---------------- the picture's shapes ---------------- }

{ the tree's half width at row y, -1 outside it: the widest of the tiers that row is in }
FUNCTION HalfW (y: INTEGER): INTEGER;
VAR i, w, best, top, bot, rise: INTEGER;
BEGIN
  best := -1;
  FOR i := 0 TO 3 DO
    BEGIN
      top := tTop[i];
      bot := tBot[i];
      IF (y >= top) AND (y <= bot) THEN
        BEGIN
          rise := tW1[i] - tW0[i];
          w := rise * (y - top);
          w := tW0[i] + w DIV (bot - top);
          IF w > best THEN best := w;
        END;
    END;
  HalfW := best;
END;

{ the green of the kth eighth of row y, 0 the darkest: lighter towards the moon, a lit edge at each tier's
  foot and a shadow under it }
FUNCTION ShadeAt (y, k: INTEGER): INTEGER;
VAR i, s: INTEGER;
BEGIN
  s := k;
  FOR i := 0 TO 2 DO
    BEGIN
      IF (y > tBot[i]) AND (y <= tBot[i] + 5) THEN s := s - 2;
      IF (y >= tBot[i] - 1) AND (y <= tBot[i]) THEN s := s + 1;
    END;
  IF s < 0 THEN s := 0;
  IF s > 7 THEN s := 7;
  ShadeAt := s;
END;

{ the row of tier i's tinsel at x from the middle: its ends at garY, sagging six rows in the middle }
FUNCTION GarRow (i, x: INTEGER): INTEGER;
VAR h: INTEGER;
BEGIN
  h := garH[i];
  GarRow := garY[i] + (h * h - x * x) DIV (h * h DIV 6 + 1);
END;

{ where the stars, the lights and the baubles are: worked out once }
PROCEDURE Place;
VAR i, j, n, x, y, w, h: INTEGER;
    ok: BOOLEAN;
BEGIN
  FOR i := 0 TO 3 DO
    BEGIN
      garY[i] := tTop[i] + (tBot[i] - tTop[i]) DIV 2 - 3;
      garH[i] := HalfW (garY[i]) - 4;
    END;
  nLight := 0;
  FOR i := 0 TO 3 DO
    BEGIN
      x := 6 - garH[i];
      WHILE (x <= garH[i] - 4) AND (nLight < maxLight) DO
        BEGIN
          lightX[nLight] := centreX + x;
          lightY[nLight] := GarRow (i, x) - 1;
          nLight := nLight + 1;
          x := x + 14;
        END;
    END;
  nBaub := 0;
  FOR i := 0 TO 3 DO
    BEGIN
      y := tBot[i] - 7;
      h := HalfW (y) - 10;
      n := 2 + i;
      FOR j := 0 TO n - 1 DO
        IF nBaub < maxBaub THEN
          BEGIN
            baubX[nBaub] := centreX - h + (2 * h) * (2 * j + 1) DIV (2 * n);
            baubY[nBaub] := y;
            baubC[nBaub] := baubCol[(i * 3 + j) MOD 8];
            nBaub := nBaub + 1;
          END;
    END;
  seed := 1225;
  nStar := 0;
  WHILE nStar < maxStar DO
    BEGIN
      x := 2 + Rand (winWidth - 6);
      y := 3 + Rand (178);
      ok := TRUE;
      w := HalfW (y);
      IF w >= 0 THEN
        IF (x >= centreX - w - 6) AND (x <= centreX + w + 6) THEN ok := FALSE;
      IF (y <= 44) AND (x >= centreX - 30) AND (x <= centreX + 30) THEN ok := FALSE;
      IF (y >= 10) AND (y <= 46) AND (x >= 436) AND (x <= 488) THEN ok := FALSE;
      IF ok THEN
        BEGIN
          starX[nStar] := x;
          starY[nStar] := y;
          nStar := nStar + 1;
        END;
    END;
  FOR i := 0 TO maxFlake - 1 DO
    BEGIN
      flakeX[i] := Rand (winWidth - 3);
      flakeY[i] := Rand (groundY - 4);
      flakeV[i] := 1 + Rand (3);
      flakeOn[i] := FALSE;
    END;
END;

PROCEDURE Box (VAR r: Rect; x1, y1, x2, y2: INTEGER);
BEGIN
  SetRect (r, x1, y1, x2, y2);
END;

{ ---------------- the picture in colour ---------------- }

PROCEDURE SkyAndSnow;
VAR b, y: INTEGER;
    r: Rect;
BEGIN
  FOR b := 0 TO nBands - 1 DO
    BEGIN
      Ink (skyCol[b]);
      Box (r, 0, b * bandHigh, winWidth, b * bandHigh + bandHigh);
      PaintRect (r);
    END;
  FOR y := groundY TO picHigh - 1 DO
    BEGIN
      IF y < groundY + 3 THEN Ink (153)              { the far snow, blue: 3, 4, 5 }
      ELSE IF y < groundY + 9 THEN Ink (189)         { 4, 4, 5 }
      ELSE Ink (231);                                { white }
      Box (r, 0, y, winWidth, y + 1);
      PaintRect (r);
    END;
  Plain;
  Box (r, -20, groundY - 12, 150, groundY + 14);    { two drifts }
  EraseOval (r);
  Box (r, 370, groundY - 14, 540, groundY + 14);
  EraseOval (r);
  Ink (189);
  Box (r, -20, groundY - 12, 150, groundY + 14);
  PaintOval (r);
  Box (r, 370, groundY - 14, 540, groundY + 14);
  PaintOval (r);
END;

PROCEDURE Moon;
VAR r: Rect;
BEGIN
  Plain;
  Box (r, 444, 14, 480, 40);
  EraseOval (r);
  Ink (230);                                         { 5, 5, 4 }
  PaintOval (r);
  Plain;
  Box (r, 452, 20, 460, 26);
  EraseOval (r);
  Box (r, 465, 28, 471, 33);
  EraseOval (r);
  Box (r, 458, 32, 463, 36);
  EraseOval (r);
  Ink (187);                                         { 4, 4, 3 }
  Box (r, 452, 20, 460, 26);
  PaintOval (r);
  Box (r, 465, 28, 471, 33);
  PaintOval (r);
  Box (r, 458, 32, 463, 36);
  PaintOval (r);
END;

PROCEDURE SkyStars;
VAR i, g: INTEGER;
    r: Rect;
BEGIN
  Plain;
  FOR i := 0 TO nStar - 1 DO
    BEGIN
      Box (r, starX[i], starY[i], starX[i] + 2, starY[i] + 1);
      EraseRect (r);
    END;
  FOR g := 0 TO 2 DO
    BEGIN
      Ink (twinkCol + g);
      FOR i := 0 TO nStar - 1 DO
        IF i MOD 3 = g THEN
          BEGIN
            Box (r, starX[i], starY[i], starX[i] + 2, starY[i] + 1);
            PaintRect (r);
          END;
    END;
END;

PROCEDURE Trunk;
VAR r: Rect;
BEGIN
  Plain;
  Box (r, centreX - 11, 194, centreX + 12, groundY + 8);
  EraseRect (r);
  Ink (52);                                          { 1, 0, 0 }
  Box (r, centreX - 11, 194, centreX - 4, groundY + 8);
  PaintRect (r);
  Ink (94);                                          { 2, 1, 0 }
  Box (r, centreX - 4, 194, centreX + 5, groundY + 8);
  PaintRect (r);
  Ink (130);                                         { 3, 1, 0 }
  Box (r, centreX + 5, 194, centreX + 12, groundY + 8);
  PaintRect (r);
END;

{ the tree: its rows erased, then each green's eighths of every row painted while that green is set }
PROCEDURE TreeCol;
VAR y, s, k, hw, wid, left: INTEGER;
    r: Rect;
BEGIN
  Plain;
  FOR y := tTop[0] TO tBot[3] DO
    BEGIN
      hw := HalfW (y);
      IF hw >= 0 THEN
        BEGIN
          Box (r, centreX - hw, y, centreX + hw + 1, y + 1);
          EraseRect (r);
        END;
    END;
  FOR s := 0 TO 7 DO
    BEGIN
      Ink (greens[s]);
      FOR y := tTop[0] TO tBot[3] DO
        BEGIN
          hw := HalfW (y);
          IF hw >= 0 THEN
            BEGIN
              wid := 2 * hw + 1;
              left := centreX - hw;
              FOR k := 0 TO 7 DO
                IF ShadeAt (y, k) = s THEN
                  BEGIN
                    Box (r, left + wid * k DIV 8, y, left + wid * (k + 1) DIV 8, y + 1);
                    PaintRect (r);
                  END;
            END;
        END;
    END;
END;

{ the tinsel, gold and yellow by turns, a dot every three pixels }
PROCEDURE Tinsel;
VAR i, x, pass: INTEGER;
    r: Rect;
BEGIN
  FOR pass := 0 TO 2 DO
    BEGIN
      IF pass = 0 THEN Plain
      ELSE IF pass = 1 THEN Ink (221)                { 5, 4, 1 }
      ELSE Ink (226);                                { 5, 5, 0 }
      FOR i := 0 TO 3 DO
        BEGIN
          x := -garH[i];
          WHILE x <= garH[i] DO
            BEGIN
              IF (pass = 0) OR (((x + garH[i]) DIV 3) MOD 2 = pass - 1) THEN
                BEGIN
                  Box (r, centreX + x, GarRow (i, x), centreX + x + 2, GarRow (i, x) + 1);
                  IF pass = 0 THEN EraseRect (r) ELSE PaintRect (r);
                END;
              x := x + 3;
            END;
        END;
    END;
END;

PROCEDURE Baubles;
VAR i, c: INTEGER;
    r: Rect;
BEGIN
  Plain;
  FOR i := 0 TO nBaub - 1 DO
    BEGIN
      Box (r, baubX[i] - 5, baubY[i] - 4, baubX[i] + 5, baubY[i] + 4);
      EraseOval (r);
    END;
  FOR c := 0 TO 7 DO
    BEGIN
      Ink (baubCol[c]);
      FOR i := 0 TO nBaub - 1 DO
        IF baubC[i] = baubCol[c] THEN
          BEGIN
            Box (r, baubX[i] - 5, baubY[i] - 4, baubX[i] + 5, baubY[i] + 4);
            PaintOval (r);
          END;
    END;
  Plain;
  FOR i := 0 TO nBaub - 1 DO
    BEGIN
      Box (r, baubX[i] - 3, baubY[i] - 3, baubX[i] - 1, baubY[i] - 2);
      EraseRect (r);
    END;
  Ink (231);
  FOR i := 0 TO nBaub - 1 DO
    BEGIN
      Box (r, baubX[i] - 3, baubY[i] - 3, baubX[i] - 1, baubY[i] - 2);
      PaintRect (r);
    END;
END;

PROCEDURE Lights;
VAR i, c: INTEGER;
    r: Rect;
BEGIN
  Plain;
  FOR i := 0 TO nLight - 1 DO
    BEGIN
      Box (r, lightX[i] - 2, lightY[i] - 2, lightX[i] + 3, lightY[i] + 2);
      EraseOval (r);
    END;
  FOR c := 0 TO nLit - 1 DO
    BEGIN
      Ink (firstLit + c);
      FOR i := 0 TO nLight - 1 DO
        IF i MOD nLit = c THEN
          BEGIN
            Box (r, lightX[i] - 2, lightY[i] - 2, lightX[i] + 3, lightY[i] + 2);
            PaintOval (r);
          END;
    END;
END;

{ the star on the top: a tall diamond and a wide one across it, a row at a time }
PROCEDURE StarRow (y: INTEGER; VAR r: Rect; VAR ok: BOOLEAN);
VAR dy, hv, hh: INTEGER;
BEGIN
  dy := ABS (y - 22);
  hv := 7 - dy * 7 DIV 17;
  hh := -1;
  IF dy <= 4 THEN hh := 22 - dy * 22 DIV 5;
  IF hh > hv THEN hv := hh;
  ok := hv >= 0;
  Box (r, centreX - hv, y, centreX + hv + 1, y + 1);
END;

PROCEDURE TopStar;
VAR y, pass: INTEGER;
    r: Rect;
    ok: BOOLEAN;
BEGIN
  FOR pass := 0 TO 1 DO
    BEGIN
      IF pass = 0 THEN Plain ELSE Ink (starCol);
      FOR y := 6 TO 38 DO
        BEGIN
          StarRow (y, r, ok);
          IF ok THEN
            IF pass = 0 THEN EraseRect (r) ELSE PaintRect (r);
        END;
    END;
END;

{ a present: the box, a lighter lid, a ribbon each way and a bow }
PROCEDURE Gift (x1, y1, x2, y2, body, lid, rib: INTEGER);
VAR r, s: Rect;
    mx, my: INTEGER;
BEGIN
  mx := (x1 + x2) DIV 2;
  my := (y1 + y2) DIV 2;
  Plain;
  Box (r, x1, y1, x2, y2);
  EraseRect (r);
  Ink (body);
  PaintRect (r);
  Plain;
  Box (r, x1, y1, x2, y1 + 5);
  EraseRect (r);
  Ink (lid);
  PaintRect (r);
  Plain;
  Box (r, mx - 2, y1, mx + 2, y2);
  Box (s, x1, my, x2, my + 3);
  EraseRect (r);
  EraseRect (s);
  Box (r, mx - 9, y1 - 6, mx, y1 + 1);
  EraseOval (r);
  Box (r, mx, y1 - 6, mx + 9, y1 + 1);
  EraseOval (r);
  Ink (rib);
  Box (r, mx - 2, y1, mx + 2, y2);
  PaintRect (r);
  PaintRect (s);
  Box (r, mx - 9, y1 - 6, mx, y1 + 1);
  PaintOval (r);
  Box (r, mx, y1 - 6, mx + 9, y1 + 1);
  PaintOval (r);
END;

PROCEDURE Gifts;
BEGIN
  Gift (132, 212, 162, groundY + 12, 34, 40, 196);   { green, red ribbon }
  Gift (168, 206, 212, groundY + 12, 160, 196, 220); { red, gold ribbon }
  Gift (300, 200, 348, groundY + 12, 26, 33, 188);   { blue, silver ribbon }
  Gift (352, 212, 384, groundY + 12, 92, 128, 41);   { purple, green ribbon }
END;

PROCEDURE PicColour;
BEGIN
  SkyAndSnow;
  Moon;
  SkyStars;
  Trunk;
  TreeCol;
  Tinsel;
  Baubles;
  Lights;
  TopStar;
  Gifts;
END;

{ ---------------- the picture in black and white ---------------- }

{ a present in black and white: white, light grey or grey, framed, with a black ribbon each way and a bow }
PROCEDURE PlainGift (x1, y1, x2, y2, shade: INTEGER);
VAR r: Rect;
    mx, my: INTEGER;
BEGIN
  mx := (x1 + x2) DIV 2;
  my := (y1 + y2) DIV 2;
  Box (r, x1, y1, x2, y2);
  EraseRect (r);
  IF shade = 1 THEN FillRect (r, ltGray)
  ELSE IF shade = 2 THEN FillRect (r, gray);
  FrameRect (r);
  Box (r, mx - 2, y1, mx + 2, y2);
  PaintRect (r);
  Box (r, x1, my, x2, my + 3);
  PaintRect (r);
  Box (r, mx - 9, y1 - 6, mx, y1 + 1);
  EraseOval (r);
  FrameOval (r);
  Box (r, mx, y1 - 6, mx + 9, y1 + 1);
  EraseOval (r);
  FrameOval (r);
END;

PROCEDURE PicPlain;
VAR i, y, hw: INTEGER;
    r: Rect;
    ok: BOOLEAN;
BEGIN
  MoveTo (0, groundY);
  LineTo (winWidth, groundY);
  Box (r, 444, 14, 480, 40);
  FillOval (r, ltGray);
  FrameOval (r);
  FOR i := 0 TO nStar - 1 DO
    BEGIN
      Box (r, starX[i], starY[i], starX[i] + 2, starY[i] + 1);
      PaintRect (r);
    END;
  Box (r, centreX - 11, 194, centreX + 12, groundY + 8);
  PaintRect (r);
  FOR y := tTop[0] TO tBot[3] DO
    BEGIN
      hw := HalfW (y);
      IF hw >= 0 THEN
        BEGIN
          Box (r, centreX - hw, y, centreX + hw + 1, y + 1);
          IF ShadeAt (y, 4) <> 4 THEN PaintRect (r) ELSE FillRect (r, gray);
        END;
    END;
  FOR i := 0 TO nBaub - 1 DO
    BEGIN
      Box (r, baubX[i] - 5, baubY[i] - 4, baubX[i] + 5, baubY[i] + 4);
      EraseOval (r);
      FrameOval (r);
    END;
  FOR i := 0 TO nLight - 1 DO
    BEGIN
      Box (r, lightX[i] - 2, lightY[i] - 2, lightX[i] + 3, lightY[i] + 2);
      PaintOval (r);
    END;
  FOR y := 6 TO 38 DO
    BEGIN
      StarRow (y, r, ok);
      IF ok THEN PaintRect (r);
    END;
  PlainGift (132, 212, 162, groundY + 12, 0);
  PlainGift (168, 206, 212, groundY + 12, 1);
  PlainGift (300, 200, 348, groundY + 12, 2);
  PlainGift (352, 212, 384, groundY + 12, 0);
END;

{ the lights inverted, one group of two at a time }
PROCEDURE Blink;
VAR i, g: INTEGER;
    r: Rect;
BEGIN
  nBlink := (nBlink + 1) MOD 2;
  g := nBlink;
  FOR i := 0 TO nLight - 1 DO
    IF i MOD 2 = g THEN
      BEGIN
        Box (r, lightX[i] - 2, lightY[i] - 2, lightX[i] + 3, lightY[i] + 2);
        InvertOval (r);
      END;
END;

{ ---------------- the words, the ribbon and the window ---------------- }

{ the greeting, each letter in one of the lights' colours, so that it changes with them }
PROCEDURE Greeting;
VAR s: LineStr;
    one: STRING[1];
    i, x: INTEGER;
    r: Rect;
BEGIN
  s := 'Merry Christmas and a Happy New Year from Aurora68';
  Plain;
  Box (r, 0, greetTop, winWidth, greetTop + lineHigh + 2);
  EraseRect (r);
  TextFace ([bold]);
  x := (winWidth - StringWidth (s)) DIV 2;
  IF useCol THEN
    BEGIN
      one := ' ';
      FOR i := 1 TO LENGTH (s) DO
        BEGIN
          one[1] := s[i];
          IF s[i] <> ' ' THEN Ink (firstLit + i MOD nLit);
          MoveTo (x, greetTop + 1 + lineBase);
          DrawString (one);
          x := x + StringWidth (one);
        END;
      Plain;
    END
  ELSE
    BEGIN
      MoveTo (x, greetTop + 1 + lineBase);
      DrawString (s);
    END;
  TextFace ([]);
END;

{ all 256 colours, two pixels each, in the palette's order }
PROCEDURE Ribbon;
VAR c: INTEGER;
    r: Rect;
BEGIN
  IF useCol THEN
    FOR c := 0 TO 255 DO
      BEGIN
        Ink (c);
        Box (r, 4 + 2 * c, ribTop, 6 + 2 * c, ribTop + 6);
        PaintRect (r);
      END;
  Plain;
END;

PROCEDURE DrawAll;
VAR i: INTEGER;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      liveCol := LiveNow;
      ChooseWay;
      Plain;
      PaintRect (myWindow^.portRect);     { every pixel changes, so that none keeps an earlier picture's colours }
      EraseRect (myWindow^.portRect);
      HideCursor;
      IF useCol THEN
        BEGIN
          Borrow (TRUE);
          PicColour;
        END
      ELSE
        BEGIN
          Borrow (FALSE);
          PicPlain;
        END;
      FOR i := 0 TO maxFlake - 1 DO flakeOn[i] := FALSE;
      Greeting;
      Ribbon;
      Plain;
      ShowCursor;
      drawnAt := myWindow^.portBits.bounds.topLeft;
    END;
END;

{ ---------------- the snow ---------------- }

{ a flake may be drawn at x, y: on the sky, clear of everything drawn on it }
FUNCTION ClearAt (x, y: INTEGER): BOOLEAN;
VAR ok: BOOLEAN;
    w, k: INTEGER;
BEGIN
  ok := y <= groundY - 3;
  w := HalfW (y);
  IF w >= 0 THEN
    IF (x + 1 >= centreX - w - 1) AND (x <= centreX + w + 1) THEN ok := FALSE;
  IF (y <= 40) AND (x + 1 >= centreX - 24) AND (x <= centreX + 24) THEN ok := FALSE;
  IF (y >= 12) AND (y <= 42) AND (x + 1 >= 442) AND (x <= 482) THEN ok := FALSE;
  IF (y >= 192) AND (x + 1 >= 128) AND (x <= 388) THEN ok := FALSE;
  IF (y >= groundY - 15) AND ((x < 152) OR (x > 368)) THEN ok := FALSE;
  IF ok THEN
    FOR k := 0 TO nStar - 1 DO
      IF starY[k] = y THEN
        IF (x + 1 >= starX[k]) AND (x <= starX[k] + 1) THEN ok := FALSE;
  ClearAt := ok;
END;

{ every flake painted back in its band of sky, moved, and drawn again where it is clear: white is the
  background of the pair set, so a flake is erased into the sky }
PROCEDURE SnowStep;
VAR b, i: INTEGER;
    first, hid: BOOLEAN;
    r, pic: Rect;
    pt: Point;
BEGIN
  hid := FALSE;
  GetMouse (pt);
  Box (pic, 0, 0, winWidth, picHigh);
  IF PtInRect (pt, pic) THEN
    BEGIN
      HideCursor;
      hid := TRUE;
    END;
  FOR b := 0 TO nBands - 1 DO
    BEGIN
      first := TRUE;
      FOR i := 0 TO maxFlake - 1 DO
        IF flakeOn[i] THEN
          IF flakeY[i] DIV bandHigh = b THEN
            BEGIN
              IF first THEN Ink (skyCol[b]);
              first := FALSE;
              Box (r, flakeX[i], flakeY[i], flakeX[i] + 2, flakeY[i] + 1);
              PaintRect (r);
            END;
    END;
  FOR i := 0 TO maxFlake - 1 DO
    BEGIN
      flakeY[i] := flakeY[i] + flakeV[i];
      IF (phase + i) MOD 5 = 0 THEN flakeX[i] := flakeX[i] + i MOD 3 - 1;
      IF (flakeY[i] > groundY - 3) OR (flakeX[i] < 0) OR (flakeX[i] > winWidth - 3) THEN
        BEGIN
          flakeY[i] := Rand (12);
          flakeX[i] := Rand (winWidth - 3);
          flakeV[i] := 1 + Rand (3);
        END;
    END;
  first := TRUE;
  FOR i := 0 TO maxFlake - 1 DO
    BEGIN
      flakeOn[i] := ClearAt (flakeX[i], flakeY[i]);
      IF flakeOn[i] THEN
        BEGIN
          IF first THEN Pair (cBlack, 231);
          first := FALSE;
          Box (r, flakeX[i], flakeY[i], flakeX[i] + 2, flakeY[i] + 1);
          EraseRect (r);
        END;
    END;
  Plain;
  IF hid THEN ShowCursor;
END;

{ one frame: the palette's colours, the snow, and now and then whether colour was switched on or off. In black
  and white the lights blink by the clock, each half second: Lisa OS's own clock, all a Lisa without Aurora68
  has, moved in whole seconds in lisarun --stock, so frames come once a second there }
PROCEDURE StepAnim;
VAR at: Point;
    was: BOOLEAN;
    now: LONGINT;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      phase := (phase + 1) MOD 3600;
      frames := frames + 1;
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      at := myWindow^.portBits.bounds.topLeft;
      was := liveCol;
      IF frames >= 16 THEN
        BEGIN
          frames := 0;
          IF there THEN was := LiveNow;
        END;
      IF (at.h <> drawnAt.h) OR (at.v <> drawnAt.v) OR (was <> liveCol) THEN DrawAll
      ELSE IF useCol THEN
        BEGIN
          IF animOn THEN Cycle;
          IF snowOn THEN SnowStep;
        END
      ELSE IF animOn THEN
        BEGIN
          now := Millis DIV 500;
          IF now <> lastBlink THEN
            BEGIN
              lastBlink := now;
              Blink;
            END;
        END;
    END;
END;

PROCEDURE Measure;
VAR info: FontInfo;
BEGIN
  SetPort (myWindow);
  GetFontInfo (info);
  lineBase := info.ascent + 1;
  lineHigh := info.ascent + info.descent + info.leading + 1;
  greetTop := picHigh + 4;
  ribTop := greetTop + lineHigh + 5;
  winHigh := ribTop + 10;
END;

{ ---------------- menus ---------------- }

{$R-}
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
BEGIN
  StartMenu (fileMenu, fileId, 'File/Print');
  PutBytes (fileMenu, 'Set Aside Everything', TRUE);
  PutBytes (fileMenu, 'Set Aside', TRUE);
  PutBytes (fileMenu, '-', TRUE);
  PutBytes (fileMenu, 'Save & Put Away', TRUE);
  EndMenu (fileMenu);
  DisableItem (fileMenu, 3);
  asideName := '';
  StartMenu (treeMenu, treeId, 'Tree');
  PutKeyed (treeMenu, 'Draw in Colour', 'K');
  PutKeyed (treeMenu, 'Draw Again', 'D');
  PutBytes (treeMenu, '-', TRUE);
  PutKeyed (treeMenu, 'Twinkle', 'T');
  PutKeyed (treeMenu, 'Snow', 'S');
  EndMenu (treeMenu);
  IF NOT (offered AND (level >= 9)) THEN
    BEGIN
      DisableItem (treeMenu, itColour);
      DisableItem (treeMenu, itSnow);
    END;
  DisableItem (treeMenu, 3);
END;

PROCEDURE ShowMarks;
BEGIN
  CheckItem (treeMenu, itColour, inColour AND offered AND (level >= 9));
  CheckItem (treeMenu, itTwink, animOn);
  CheckItem (treeMenu, itSnow, snowOn AND offered AND (level >= 9));
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (treeMenu, 0);
  ShowMarks;
  DrawMenuBar;
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  InitCursor;
END;

PROCEDURE Redraw;
BEGIN
  IF myWindow <> NIL THEN DrawAll;
END;

PROCEDURE SwapColour;
BEGIN
  IF offered AND (level >= 9) THEN
    BEGIN
      inColour := NOT inColour;
      ShowMarks;
      Redraw;
    END;
END;

PROCEDURE SwapTwink;
BEGIN
  animOn := NOT animOn;
  ShowMarks;
  Redraw;
END;

{ the flakes go with the picture drawn again }
PROCEDURE SwapSnow;
BEGIN
  IF offered AND (level >= 9) THEN
    BEGIN
      snowOn := NOT snowOn;
      ShowMarks;
      Redraw;
    END;
END;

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

PROCEDURE PutAway;
VAR err: INTEGER;
BEGIN
  Borrow (FALSE);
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
  ELSE IF menu = treeId THEN
    CASE item OF
      itColour: SwapColour;
      itAgain: Redraw;
      itTwink: SwapTwink;
      itSnow: SwapSnow;
    END;
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

PROCEDURE DoKey (c: CHAR);
BEGIN
  IF (c = 'k') OR (c = 'K') THEN SwapColour
  ELSE IF (c = 'd') OR (c = 'D') THEN Redraw
  ELSE IF (c = 't') OR (c = 'T') THEN SwapTwink
  ELSE IF (c = 's') OR (c = 'S') THEN SwapSnow;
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
      END;
    fcClose, fcSuspend:
      BEGIN
        Borrow (FALSE);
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
        END;
    keyDown:
      IF myWindow <> NIL THEN
        BEGIN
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
    OTHERWISE
      ;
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
  IF NOT started THEN TellFiler (err, initFailed, internalError, NIL);
  Borrow (FALSE);
  ImDying;
END;

{ the rainbow the lights chase round: six stretches of five, red to yellow to green to cyan to blue to
  magenta and back to red }
PROCEDURE MakeHues;
VAR i, f, part: INTEGER;
BEGIN
  FOR i := 0 TO nHue - 1 DO
    BEGIN
      part := i DIV 5;
      f := (i MOD 5) * 51;
      CASE part OF
        0: BEGIN hueR[i] := 255; hueG[i] := f; hueB[i] := 0; END;
        1: BEGIN hueR[i] := 255 - f; hueG[i] := 255; hueB[i] := 0; END;
        2: BEGIN hueR[i] := 0; hueG[i] := 255; hueB[i] := f; END;
        3: BEGIN hueR[i] := 0; hueG[i] := 255 - f; hueB[i] := 255; END;
        4: BEGIN hueR[i] := f; hueG[i] := 0; hueB[i] := 255; END;
        5: BEGIN hueR[i] := 255; hueG[i] := 0; hueB[i] := 255 - f; END;
      END;
    END;
END;

PROCEDURE SetTiers (i, top, bot, w0, w1: INTEGER);
BEGIN
  tTop[i] := top;
  tBot[i] := bot;
  tW0[i] := w0;
  tW1[i] := w1;
END;

PROCEDURE Initialize;
VAR err: INTEGER;
    name: T_Ex_Name;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  myWindow := NIL;
  inColour := TRUE;
  animOn := TRUE;
  snowOn := TRUE;
  borrowed := FALSE;
  useCol := FALSE;
  liveCol := TRUE;
  phase := 0;
  frames := 0;
  Sched_Class (err, TRUE);
  InitGraf (@thePort);
  OpenWm;
  name := 'SYS_TERMINATE';
  Declare_Excep_Hdl (err, name, @LastWishes);
  IF err <> 0 THEN HALT;
  SetPort (deskPort);
  InitHeap (@myHeap[0], @myHeap[heapSize], @HeapOver);
  { the sky from the top down, 16 + 36 red + 6 green + blue: night blue to a lilac horizon }
  skyCol[0] := 17;  skyCol[1] := 18;  skyCol[2] := 24;  skyCol[3] := 60;
  skyCol[4] := 61;  skyCol[5] := 97;  skyCol[6] := 98;  skyCol[7] := 104;
  skyCol[8] := 140; skyCol[9] := 146; skyCol[10] := 147;
  { the greens, darkest first: 0 1 0, 0 2 0, 0 2 1, 0 3 1, 1 3 1, 1 4 1, 1 4 2, 2 5 2 }
  greens[0] := 22;  greens[1] := 28;  greens[2] := 29;  greens[3] := 35;
  greens[4] := 71;  greens[5] := 77;  greens[6] := 78;  greens[7] := 120;
  { the baubles: red, gold, blue, magenta, silver, orange, cyan, pink }
  baubCol[0] := 196; baubCol[1] := 220; baubCol[2] := 33;  baubCol[3] := 200;
  baubCol[4] := 188; baubCol[5] := 208; baubCol[6] := 45;  baubCol[7] := 212;
  SetTiers (0, 32, 85, 5, 50);
  SetTiers (1, 66, 130, 18, 72);
  SetTiers (2, 108, 170, 28, 92);
  SetTiers (3, 150, 202, 38, 108);
  MakeHues;
  Place;
  seed := 2512;
  there := A68There = 1;
  offered := FALSE;
  level := 0;
  IF there THEN level := A68Call (regLevel, 0);
  IF level >= 8 THEN offered := A68Call (regColour, 0) = 1;
  lastMs := Millis;
  lastBlink := 0;
  nBlink := 0;
  BuildMenus;
  started := TRUE;
END;

BEGIN
  Initialize;
  REPEAT
    IF myWindow = NIL THEN
      BEGIN
        GetEvent (theEvent);
        DoEvent;
      END
    ELSE IF EventAvail THEN
      BEGIN
        GetEvent (theEvent);
        DoEvent;
      END
    ELSE
      BEGIN
        IF (Millis - lastMs >= frameMs) OR (Millis < lastMs) THEN
          BEGIN
            lastMs := Millis;
            StepAnim;
          END
        ELSE Nap;
      END;
  UNTIL toldToDie;
END.
