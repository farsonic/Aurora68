{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68clock.pas - Aurora68's clock for the Lisa Office System (the Lisa name: A68/CLOK.TEXT): a clock   }
{ face with hour, minute and second hands, the day and the date with its real year, the time in        }
{ figures, the day of the year and the week, a calendar of the month that can be turned to any other,  }
{ and the moon as it stands.                                                                           }
{                                                                                                      }
{ Backstory (14 December 2026). A Lisa's own clock chip counts sixteen years, and Apple's Lisa OS read }
{ them as 1980 to 1995; the Lisa OS built here from source the same day keeps real years (docs/28,     }
{ section 20), and the Pi sets the clock when the Lisa starts. The owner asked for "a nicer clock app  }
{ also to show off the graphics and our new time capabilities". Apple's Clock on the same disk shows   }
{ the time and the date as a line of figures; this one draws them.                                     }
{                                                                                                      }
{ A Lisa's pixels are half again as tall as wide, so the round face is an oval in pixels: 162 across   }
{ for each 108 down. The hands stand at one of sixty places, their ends from a table of sixteen sines. }
{ The second hand is drawn by exchanging black and white along its line, so that drawing it again      }
{ takes it away and nothing under it needs redrawing; the hands, needles made of lines from across the }
{ middle to the point, and the figures under them are drawn once a minute, the rim and its marks once. }
{ The time is asked of Lisa OS (Get_Time, then Convert_Time for the place's own hour) whenever nothing }
{ else is waiting; behind another window the clock goes on, asking five times a second.                }
{                                                                                                      }
{ The moon's age is the mean one: days since the new moon of 6 January 2000, 18:14, in months of       }
{ 29.531 days. The true moon runs up to half a day ahead of it or behind.                              }
{                                                                                                      }
{ Colour (15 December 2026: the owner, "update our Aurora clock to have colours!"). On an Aurora68 that     }
{ offers the colour plane (docs/28, section 58) the face is drawn in colour: on one with 256 colours a     }
{ cream face in a navy rim, navy figures and hands, red hour marks and a red second hand, a navy sky with  }
{ a pale moon; on one with sixteen, yellow and blue. The day's name and the month are navy, Saturdays and  }
{ Sundays red, today a navy box. The plane colours the pixels that change while a pair is set, so the     }
{ rules here are the plane's: a pair is set before anything is drawn and black on white again after; an   }
{ area whose background is a colour is first painted and then erased in it, with a call between, so that }
{ every pixel in it changes; and everything the second hand can cross (the figures, the name, the hands)  }
{ is in one ink, which the hand gives back when it moves on. Clock's Draw in Colour (Apple-K) draws the   }
{ window in black and white again; on a Lisa as Apple made it everything is as it was.                    }
{                                                                                                      }
{ Time zones (16 December 2026: the owner, "add a settings screen for the Aurora clock with the ability to  }
{ set the timezone using same breakdown as Linux uses"). Clock's Time Zone... turns the window into a list of }
{ the tz database's zones as Linux names them: a region on the left (Africa ... Pacific, and Etc for fixed   }
{ offsets), its places on the right, two columns to a page, Back and More between pages, a letter typed to  }
{ jump to the places that begin with it. The zones are a file that goes with the Clock (its name is the     }
{ Clock's prefix, T70 in braces, and zones), made by tools/lisa/mkzones.py: for each zone its name, the     }
{ POSIX rule in force and the rule's numbers. Use This Zone keeps the choice in a second such file (tz), so }
{ that the Clock knows its zone on any Lisa, and the time from the network takes it. On an Aurora68 of level }
{ 13 the Pi is told too (register 31, A68Zone): the Pi keeps it on the card and its own network time and    }
{ register 24 follow it from then on; when the Pi answers 2 it sets the clock itself. Otherwise the Clock   }
{ moves the Lisa's clock by the difference between the zone before, when that is known, and the new one.    }
{ ZoneAt works out summer time from the rule's numbers as mkzones.py's check does, which agrees with Python's }
{ zoneinfo every half hour of 2027 to 2036 for all but the two zones that follow Ramadan.                    }
{                                                                                                            }
{ What a tool owes the desktop is as in a68info.pas. Lisa Pascal reads the first eight characters of   }
{ a name: every name here differs within them. Built on the Workshop by tools/lisa/lisa-a68tools.sh.   }

PROGRAM A68Clock;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm, International,
     {$U A68/LTCP.OBJ} LisaTCP;

CONST
  heapSize  = 3000;       { the menus' texts live here }
  menuRoom  = 240;
  faceRX    = 162;        { the face's reach across }
  faceRY    = 108;        { and down: two thirds of it }
  faceLeft  = 10;
  panLeft   = 356;        { the words and the calendar begin here }
  cellWide  = 24;
  panWide   = 168;        { seven cells }
  winWidth  = 534;
  moonR     = 11;         { the moon's reach down }
  moonDays  = 29531;      { a month of the moon, thousandths of a day }
  moonZero  = 36529;      { 6 January 2000, a new moon, in days from 1 January 1900 }
  fileId    = 1;
  clockId   = 2;
  calId     = 3;
  netItem   = 4;          { Clock's Set the Time from the Network }
  regLevel  = 0;          { lisa_board.h: the information call's registers }
  regZone   = 24;         { LISA_CALL_ZONE, level 7: minutes east of UTC, $8000 not known }
  regColour = 25;         { LISA_CALL_COLOUR, level 8: 1 if the colour plane is offered; written, a pair }
  regWide   = 26;         { LISA_CALL_COLOURS, level 9: the same with 256 colours, a byte each }
  colItem   = 7;          { Clock's Draw in Colour }
  zoneItem  = 5;          { Clock's Time Zone... (16 December 2026) }
  regZRule  = 31;         { LISA_CALL_ZONE_RULE, level 13: the zone chosen here, to the Pi and back }
  zFile     = '{T70}zones';   { the zones, made by tools/lisa/mkzones.py }
  tzFile    = '{T70}tz';      { the zone chosen }
  zMagic    = $4136385A;  { 'A68Z' }
  tzMagic   = $41363854;  { 'A68T' }
  maxCity   = 159;        { a region's places at most: America has 144 in tzdata 2026e }
  rListW    = 112;        { the regions' list }
  cityLeft  = 136;        { the places' two columns, to 10 from the right }
  cWhite    = 0;          { the plane's colours: LisaGraf's eight first }
  cBlack    = 1;
  cYellow   = 2;
  cRed      = 4;
  cBlue     = 7;
  cCream    = 230;        { from the 256: the cube's (5, 5, 4), $FFFFCC }
  cPale     = 229;        { (5, 5, 3), $FFFF99 }
  cNavy     = 18;         { (0, 0, 2), $000066 }
  zoneNone  = -32768;

TYPE
  LineStr  = STRING[100];
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;
  ZoneRec  = RECORD                       { a zone as mkzones.py writes it: 100 bytes }
               zName: STRING[31];         { Region/City }
               zRule: STRING[47];         { the POSIX TZ rule }
               zStd, zDst: INTEGER;       { minutes east of UTC, the same with no summer time }
               zSMon, zSWeek, zSDay, zSAt: INTEGER;   { summer from: month (0 none), week (5 last), day (0 Sunday), }
               zEMon, zEWeek, zEDay, zEAt: INTEGER;   { minutes; to: the same, in summer time }
             END;
  RegRec   = RECORD rName: STRING[15]; rFirst, rCount: INTEGER; END;
  ZoneHead = RECORD                       { the file's first 256 bytes }
               hMagic: LONGINT;
               hVer, hRegs, hZones, hSize: INTEGER;
               hPad: LONGINT;
               hReg: ARRAY [0..11] OF RegRec;
             END;
  TzRec    = RECORD tMagic, tVer: LONGINT; tZone: ZoneRec; END;
  CityStr  = STRING[23];                  { a place without its region }

VAR
  asideName: Str255;      { the title File/Print's Set Aside names }
  myHeap    : ARRAY [0..heapSize] OF CHAR;
  myWindow  : WindowPtr;
  theEvent  : EventRecord;
  toldToDie : BOOLEAN;
  started   : BOOLEAN;
  fileMenu  : MenuInfo;
  clkMenu   : MenuInfo;
  calMenu   : MenuInfo;
  menuUsed  : INTEGER;
  sineOf    : ARRAY [0..15] OF INTEGER;   { thousandths, every 6 degrees to 90 }
  gmtNow    : Time_Rec;
  nowYear   : INTEGER;    { the time last read }
  nowDoy    : INTEGER;
  nowMonth  : INTEGER;
  nowDate   : INTEGER;
  nowHour   : INTEGER;
  nowMin    : INTEGER;
  nowSec    : INTEGER;
  onYear    : INTEGER;    { what the window shows: -1 nothing yet }
  onDoy     : INTEGER;
  onHour    : INTEGER;
  onMin     : INTEGER;
  onSec     : INTEGER;
  handAt    : INTEGER;    { where the second hand is drawn, -1 nowhere }
  wantHand  : BOOLEAN;    { the second hand is wanted }
  fullDay   : BOOLEAN;    { 24 hours in the figures, not twice 12 }
  sunFirst  : BOOLEAN;    { the calendar's weeks begin on Sunday }
  turned    : BOOLEAN;    { the calendar was turned away from this month }
  calYear   : INTEGER;    { the calendar's month }
  calMonth  : INTEGER;
  faceCX    : INTEGER;
  faceCY    : INTEGER;
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  winHigh   : INTEGER;
  wordTop   : INTEGER;    { the day's name }
  calTop    : INTEGER;    { the calendar's heading }
  moonTop   : INTEGER;
  noteTop   : INTEGER;    { the line across the foot of the window }
  noteText  : LineStr;    { what the network time said last }
  there     : BOOLEAN;    { Aurora68's Lisa: A68Call may be made }
  offered   : BOOLEAN;    { and it offers the colour plane }
  wide      : BOOLEAN;    { with 256 colours }
  inColour  : BOOLEAN;    { Clock's Draw in Colour }
  cFace     : INTEGER;    { the colours chosen for what the plane offers }
  cInk      : INTEGER;
  cSky      : INTEGER;
  cMoon     : INTEGER;
  zHead     : ZoneHead;   { the time zones' regions (16 December 2026) }
  zHave     : BOOLEAN;    { read, and sound }
  zChunk    : ARRAY [0..15] OF ZoneRec;
  cities    : ARRAY [0..maxCity] OF CityStr;   { the places of cityReg }
  cityN     : INTEGER;
  cityReg   : INTEGER;    { -1 none read }
  zoneOn    : BOOLEAN;    { the window shows the zones, not the clock }
  zKnown    : BOOLEAN;    { myZone is the zone in use: chosen here, or the Pi's found in the list }
  myZone    : ZoneRec;
  zBlk      : ZoneRec;    { the Pi's zone, asked for }
  zOffer    : BOOLEAN;    { the Pi takes the zone (level 13) }
  piRule    : STRING[47]; { the Pi's rule, when its zone has no name (lisa.tz= alone) }
  pickReg   : INTEGER;    { the region shown }
  pickCity  : INTEGER;    { the place chosen in it, -1 none }
  pickZone  : ZoneRec;
  cityTop   : INTEGER;    { the first place on the page }
  zRows     : INTEGER;    { rows in a list }
  listTop   : INTEGER;
  btnTop    : INTEGER;

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;
FUNCTION A68Zone (block: LONGINT; doSet: INTEGER): INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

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

PROCEDURE DayWord (n: INTEGER; VAR s: LineStr);       { 0 Monday }
BEGIN
  CASE n OF
    0: s := 'Monday';
    1: s := 'Tuesday';
    2: s := 'Wednesday';
    3: s := 'Thursday';
    4: s := 'Friday';
    5: s := 'Saturday';
    OTHERWISE s := 'Sunday';
  END;
END;

PROCEDURE MonWord (n: INTEGER; VAR s: LineStr);       { 1 January }
BEGIN
  CASE n OF
    1: s := 'January';
    2: s := 'February';
    3: s := 'March';
    4: s := 'April';
    5: s := 'May';
    6: s := 'June';
    7: s := 'July';
    8: s := 'August';
    9: s := 'September';
    10: s := 'October';
    11: s := 'November';
    OTHERWISE s := 'December';
  END;
END;

PROCEDURE PhaseWord (n: INTEGER; VAR s: LineStr);     { eighths of the moon's month }
BEGIN
  CASE n OF
    0: s := 'new moon';
    1: s := 'waxing crescent';
    2: s := 'first quarter';
    3: s := 'waxing gibbous';
    4: s := 'full moon';
    5: s := 'waning gibbous';
    6: s := 'last quarter';
    OTHERWISE s := 'waning crescent';
  END;
END;

{ ---------------- the calendar's sums ---------------- }

FUNCTION LeapYear (y: INTEGER): BOOLEAN;
BEGIN
  LeapYear := (y MOD 4 = 0) AND ((y MOD 100 <> 0) OR (y MOD 400 = 0));
END;

FUNCTION MonthLen (y, m: INTEGER): INTEGER;
BEGIN
  IF m = 2 THEN
    BEGIN
      IF LeapYear (y) THEN MonthLen := 29 ELSE MonthLen := 28;
    END
  ELSE IF (m = 4) OR (m = 6) OR (m = 9) OR (m = 11) THEN MonthLen := 30
  ELSE MonthLen := 31;
END;

{ the days from 1 January 1900, a Monday, to 1 January of a year }
FUNCTION YearDays (y: INTEGER): LONGINT;
VAR n: LONGINT;
BEGIN
  n := y - 1;
  YearDays := 365 * ORD4 (y - 1900) + n DIV 4 - n DIV 100 + n DIV 400 - 460;
END;

{ the days from 1 January of the year to the first of a month }
FUNCTION DaysTo (y, m: INTEGER): INTEGER;
VAR i, n: INTEGER;
BEGIN
  n := 0;
  FOR i := 1 TO m - 1 DO n := n + MonthLen (y, i);
  DaysTo := n;
END;

{ the day of the week, 0 Monday }
FUNCTION WeekDay (y, doy: INTEGER): INTEGER;
BEGIN
  WeekDay := (YearDays (y) + doy - 1) MOD 7;
END;

FUNCTION WeeksIn (y: INTEGER): INTEGER;
VAR first: INTEGER;
BEGIN
  first := WeekDay (y, 1);
  IF (first = 3) OR ((first = 2) AND LeapYear (y)) THEN WeeksIn := 53 ELSE WeeksIn := 52;
END;

{ the week of the year as it is counted from Mondays, the first being the one with the year's first Thursday }
FUNCTION WeekNum (y, doy: INTEGER): INTEGER;
VAR w: INTEGER;
BEGIN
  w := (doy - WeekDay (y, doy) + 9) DIV 7;
  IF w < 1 THEN w := WeeksIn (y - 1)
  ELSE IF w > WeeksIn (y) THEN w := 1;
  WeekNum := w;
END;

{ the moon's age in thousandths of a day }
FUNCTION MoonAge: LONGINT;
VAR t: LONGINT;
BEGIN
  t := (YearDays (nowYear) + nowDoy - 1 - moonZero) * 1000 + (ORD4 (nowHour) * 60 + nowMin) * 1000 DIV 1440 - 760;
  t := t MOD moonDays;
  IF t < 0 THEN t := t + moonDays;
  MoonAge := t;
END;

{ ---------------- the time ---------------- }

PROCEDURE ReadNow;
VAR err, m: INTEGER;
    here: Time_Rec;
BEGIN
  Get_Time (err, gmtNow);
  Convert_Time (err, gmtNow, here, FALSE);
  IF err <> 0 THEN here := gmtNow;
  nowYear := here.year;
  nowDoy := here.day;
  nowHour := here.hour;
  nowMin := here.minute;
  nowSec := here.second;
  IF nowYear < 1901 THEN nowYear := 1901;
  IF nowYear > 2399 THEN nowYear := 2399;
  IF nowDoy < 1 THEN nowDoy := 1;
  IF nowHour < 0 THEN nowHour := 0;
  IF nowMin < 0 THEN nowMin := 0;
  m := 1;
  WHILE (m < 12) AND (nowDoy > DaysTo (nowYear, m + 1)) DO m := m + 1;
  nowMonth := m;
  nowDate := nowDoy - DaysTo (nowYear, m);
END;

{ a fifth of a second for the others }
PROCEDURE Nap;
VAR err: INTEGER;
    span: Timestmp_Interval;
BEGIN
  span.sec := 0;
  span.msec := 200;
  Delay_Time (err, span, gmtNow);
END;

{ ---------------- colour ---------------- }

{ the pair the next drawing is given, when the window is drawn in colour: nothing is drawn differently, and on
  a Lisa without the plane nothing is asked }
PROCEDURE Pair (fg, bg: INTEGER);
VAR r, v: INTEGER;
BEGIN
  IF offered AND inColour THEN
    IF wide THEN
      BEGIN
        IF bg >= 128 THEN v := fg + (bg - 128) * 256 - 32767 - 1 ELSE v := fg + bg * 256;
        r := A68Call (regWide - 32767 - 1, v);
      END
    ELSE r := A68Call (regColour - 32767 - 1, fg + 16 * bg);
END;

PROCEDURE Plain;
BEGIN
  Pair (cBlack, cWhite);
END;

{ every pixel of r black on white again in the plane, whatever it had: painted and then erased, each looked at.
  When the window opens and when Draw in Colour changes, so that no colour is left from before }
PROCEDURE Wash (r: Rect);
VAR n: INTEGER;
BEGIN
  IF offered THEN
    BEGIN
      n := A68Call (regColour - 32767 - 1, 1);
      PaintRect (r);
      n := A68Call (regColour - 32767 - 1, 1);
      EraseRect (r);
      n := A68Call (regColour - 32767 - 1, 1);
    END
  ELSE EraseRect (r);
END;

{ ---------------- the face ---------------- }

{ the sine of a place on the face, sixty to the round, thousandths }
FUNCTION SinP (p: INTEGER): INTEGER;
BEGIN
  p := p MOD 60;
  IF p < 0 THEN p := p + 60;
  IF p <= 15 THEN SinP := sineOf[p]
  ELSE IF p <= 30 THEN SinP := sineOf[30 - p]
  ELSE IF p <= 45 THEN SinP := -sineOf[p - 30]
  ELSE SinP := -sineOf[60 - p];
END;

FUNCTION CosP (p: INTEGER): INTEGER;
BEGIN
  CosP := SinP (p + 15);
END;

{ a point at a place on the face, so far out (in pixels down, the face's own measure) }
FUNCTION AcrossAt (p, far: INTEGER): INTEGER;
BEGIN
  AcrossAt := faceCX + (ORD4 (far) * 3 * SinP (p)) DIV 2000;
END;

FUNCTION DownAt (p, far: INTEGER): INTEGER;
BEGIN
  DownAt := faceCY - (ORD4 (far) * CosP (p)) DIV 1000;
END;

{ a stroke along a place's ray with a pen so wide and so high }
PROCEDURE Stroke (p, near, far, wide, high: INTEGER);
BEGIN
  PenSize (wide, high);
  MoveTo (AcrossAt (p, near) - wide DIV 2, DownAt (p, near) - high DIV 2);
  LineTo (AcrossAt (p, far) - wide DIV 2, DownAt (p, far) - high DIV 2);
END;

{ the second hand: drawn a second time it is gone. In colour, red; taken away, what it crossed is given back in
  the face's ink }
PROCEDURE FlipHand (p: INTEGER; on: BOOLEAN);
BEGIN
  IF on THEN Pair (cRed, cFace) ELSE Pair (cInk, cFace);
  PenMode (patXor);
  Stroke (p, -18, faceRY - 16, 1, 1);
  PenMode (patCopy);
  PenSize (1, 1);
  Plain;
END;

PROCEDURE HandOff;
BEGIN
  IF (handAt >= 0) AND (myWindow <> NIL) THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      FlipHand (handAt, FALSE);
    END;
  handAt := -1;
END;

{ a hand as a needle: lines from across the middle to its point, and a short tail behind }
PROCEDURE Needle (p, far, half: INTEGER);
VAR j, bx, by: INTEGER;
BEGIN
  PenSize (2, 1);
  FOR j := -2 * half TO 2 * half DO
    BEGIN
      bx := faceCX + (ORD4 (j) * 3 * SinP (p + 15)) DIV 4000;
      by := faceCY - (ORD4 (j) * CosP (p + 15)) DIV 2000;
      MoveTo (bx - 1, by);
      LineTo (AcrossAt (p, far) - 1, DownAt (p, far));
      MoveTo (bx - 1, by);
      LineTo (AcrossAt (p, -far DIV 5) - 1, DownAt (p, -far DIV 5));
    END;
  PenSize (1, 1);
END;

{ the rim and the marks, which stay }
PROCEDURE DrawRim;
VAR r: Rect;
    p: INTEGER;
BEGIN
  SetRect (r, faceCX - faceRX - 7, faceCY - faceRY - 5, faceCX + faceRX + 7, faceCY + faceRY + 5);
  Plain;
  EraseRect (r);
  PenNormal;
  IF offered AND inColour THEN
    BEGIN
      { a rim in the ink, and the face painted and then erased in its colour, so that all of it changes }
      Pair (cInk, cWhite);
      PaintOval (r);
      InsetRect (r, 6, 4);
      Pair (cInk, cFace);
      EraseOval (r);
      Pair (cInk, cFace);
      FOR p := 0 TO 59 DO
        IF p MOD 5 <> 0 THEN Stroke (p, faceRY - 7, faceRY - 4, 1, 1);
      Pair (cRed, cFace);
      FOR p := 0 TO 11 DO Stroke (p * 5, faceRY - 12, faceRY - 4, 3, 2);
      Plain;
    END
  ELSE
    BEGIN
      PenSize (3, 2);
      FrameOval (r);
      InsetRect (r, 6, 4);
      PenSize (1, 1);
      FrameOval (r);
      FOR p := 0 TO 59 DO
        IF p MOD 5 = 0 THEN Stroke (p, faceRY - 12, faceRY - 4, 3, 2)
        ELSE Stroke (p, faceRY - 7, faceRY - 4, 1, 1);
    END;
  PenSize (1, 1);
END;

{ what is inside the marks, without the second hand: the figures, the name, the two hands }
PROCEDURE DrawFace;
VAR r: Rect;
    n: INTEGER;
    s: LineStr;
BEGIN
  SetRect (r, faceCX - ((faceRY - 13) * 3) DIV 2, faceCY - (faceRY - 13),
           faceCX + ((faceRY - 13) * 3) DIV 2 + 1, faceCY + (faceRY - 13) + 1);
  Pair (cInk, cFace);
  EraseOval (r);
  PenNormal;
  FOR n := 1 TO 12 DO
    BEGIN
      s := '';
      AddNum (s, n, 1);
      MoveTo (AcrossAt (n * 5, faceRY - 26) - StringWidth (s) DIV 2, DownAt (n * 5, faceRY - 26) + lineBase DIV 2 - 1);
      DrawString (s);
    END;
  s := 'Aurora68';
  MoveTo (faceCX - StringWidth (s) DIV 2, faceCY + faceRY DIV 2 + 2);
  DrawString (s);
  Needle ((nowHour MOD 12) * 5 + nowMin DIV 12, faceRY - 50, 6);
  Needle (nowMin, faceRY - 20, 4);
  SetRect (r, faceCX - 6, faceCY - 4, faceCX + 7, faceCY + 5);
  EraseOval (r);
  FrameOval (r);
  Plain;
  handAt := -1;
END;

{ ---------------- the words and the calendar ---------------- }

PROCEDURE Middle (s: LineStr; y: INTEGER);
BEGIN
  MoveTo (panLeft + (panWide - StringWidth (s)) DIV 2, y + lineBase);
  DrawString (s);
END;

{ the time in figures }
PROCEDURE DrawTime;
VAR s: LineStr;
    r: Rect;
    h: INTEGER;
BEGIN
  s := '';
  h := nowHour;
  IF NOT fullDay THEN
    BEGIN
      h := h MOD 12;
      IF h = 0 THEN h := 12;
    END;
  AddNum (s, h, 1);
  AddChar (s, ':');
  AddNum (s, nowMin, 2);
  AddChar (s, ':');
  AddNum (s, nowSec, 2);
  IF NOT fullDay THEN
    BEGIN
      IF nowHour < 12 THEN AddText (s, ' am') ELSE AddText (s, ' pm');
    END;
  SetRect (r, panLeft, wordTop + 2 * lineHigh, panLeft + panWide, wordTop + 3 * lineHigh);
  Plain;
  EraseRect (r);
  Pair (cRed, cWhite);
  Middle (s, wordTop + 2 * lineHigh);
  Plain;
END;

{ the square root, rounded down }
FUNCTION RootOf (n: LONGINT): INTEGER;
VAR r: INTEGER;
BEGIN
  r := 0;
  WHILE ORD4 (r + 1) * (r + 1) <= n DO r := r + 1;
  RootOf := r;
END;

{ the moon in a night sky: its lit side white, the rest grey }
PROCEDURE DrawMoon;
VAR sky, r: Rect;
    dy, w, edge, cx, cy, place: INTEGER;
    age: LONGINT;
    s: LineStr;
BEGIN
  age := MoonAge;
  place := age * 60 DIV moonDays;
  SetRect (sky, panLeft, moonTop, panLeft + 44, moonTop + 2 * moonR + 7);
  Pair (cSky, cMoon);
  PaintRect (sky);
  Pair (cSky, cMoon);
  cx := panLeft + 22;
  cy := moonTop + moonR + 3;
  FOR dy := -moonR TO moonR DO
    BEGIN
      w := RootOf ((ORD4 (moonR) * moonR - ORD4 (dy) * dy) * 9 DIV 4);
      IF w > 0 THEN
        BEGIN
          SetRect (r, cx - w, cy + dy, cx + w, cy + dy + 1);
          FillRect (r, gray);
          edge := (ORD4 (w) * CosP (place)) DIV 1000;
          IF place < 30 THEN SetRect (r, cx + edge, cy + dy, cx + w, cy + dy + 1)
          ELSE SetRect (r, cx - w, cy + dy, cx - edge, cy + dy + 1);
          EraseRect (r);
        END;
    END;
  Plain;
  s := 'The moon: day ';
  AddNum (s, age DIV 1000 + 1, 1);
  MoveTo (panLeft + 52, moonTop + lineBase);
  DrawString (s);
  PhaseWord (((age * 8 + moonDays DIV 2) DIV moonDays) MOD 8, s);
  MoveTo (panLeft + 52, moonTop + lineHigh + lineBase);
  DrawString (s);
END;

{ the calendar's column col is a Saturday or a Sunday }
FUNCTION Weekend (col: INTEGER): BOOLEAN;
VAR d: INTEGER;
BEGIN
  IF sunFirst THEN d := (col + 6) MOD 7 ELSE d := col;
  Weekend := d >= 5;
END;

PROCEDURE DrawCal;
VAR s: LineStr;
    r: Rect;
    i, col, row, first, x, y: INTEGER;
BEGIN
  MonWord (calMonth, s);
  AddChar (s, ' ');
  AddNum (s, calYear, 1);
  Pair (cInk, cWhite);
  TextFace ([bold]);
  Middle (s, calTop);
  MoveTo (panLeft + 4, calTop + lineBase);
  DrawChar ('<');
  MoveTo (panLeft + panWide - 4 - CharWidth ('>'), calTop + lineBase);
  DrawChar ('>');
  TextFace ([]);
  FOR col := 0 TO 6 DO
    BEGIN
      IF Weekend (col) THEN Pair (cRed, cWhite) ELSE Plain;
      IF sunFirst THEN DayWord ((col + 6) MOD 7, s) ELSE DayWord (col, s);
      s := COPY (s, 1, 2);
      MoveTo (panLeft + col * cellWide + (cellWide - StringWidth (s)) DIV 2, calTop + lineHigh + lineBase);
      DrawString (s);
    END;
  Pair (cInk, cWhite);
  MoveTo (panLeft, calTop + 2 * lineHigh - 1);
  LineTo (panLeft + panWide - 1, calTop + 2 * lineHigh - 1);
  first := WeekDay (calYear, DaysTo (calYear, calMonth) + 1);
  IF sunFirst THEN first := (first + 1) MOD 7;
  FOR i := 1 TO MonthLen (calYear, calMonth) DO
    BEGIN
      col := (first + i - 1) MOD 7;
      row := (first + i - 1) DIV 7;
      x := panLeft + col * cellWide;
      y := calTop + (2 + row) * lineHigh + 1;
      s := '';
      AddNum (s, i, 1);
      IF Weekend (col) THEN Pair (cRed, cWhite) ELSE Plain;
      MoveTo (x + (cellWide - StringWidth (s)) DIV 2, y + lineBase);
      DrawString (s);
      IF (i = nowDate) AND (calMonth = nowMonth) AND (calYear = nowYear) THEN
        BEGIN
          Pair (cInk, cWhite);
          SetRect (r, x + 1, y, x + cellWide - 1, y + lineHigh - 1);
          InvertRect (r);
        END;
    END;
  Plain;
END;

{ everything to the right of the face }
PROCEDURE DrawPanel;
VAR s, t: LineStr;
    r: Rect;
BEGIN
  SetRect (r, panLeft - 4, 0, winWidth, noteTop);
  Plain;
  EraseRect (r);
  PenNormal;
  DayWord (WeekDay (nowYear, nowDoy), s);
  Pair (cInk, cWhite);
  TextFace ([bold]);
  Middle (s, wordTop);
  TextFace ([]);
  Plain;
  s := '';
  AddNum (s, nowDate, 1);
  AddChar (s, ' ');
  MonWord (nowMonth, t);
  AddText (s, t);
  AddChar (s, ' ');
  AddNum (s, nowYear, 1);
  Middle (s, wordTop + lineHigh);
  DrawTime;
  s := 'Day ';
  AddNum (s, nowDoy, 1);
  AddText (s, ', week ');
  AddNum (s, WeekNum (nowYear, nowDoy), 1);
  Middle (s, wordTop + 3 * lineHigh);
  DrawCal;
  DrawMoon;
END;

{ ---------------- the window ---------------- }

{ the whole window but the second hand, as the time last read has it; washed: the plane's colours under it
  taken away first (Wash) }
PROCEDURE DrawZones; FORWARD;

PROCEDURE DrawAll (washed: BOOLEAN);
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      IF washed THEN Wash (myWindow^.portRect)
      ELSE
        BEGIN
          Plain;
          EraseRect (myWindow^.portRect);
        END;
      IF NOT turned THEN
        BEGIN
          calYear := nowYear;
          calMonth := nowMonth;
        END;
      IF zoneOn THEN DrawZones
      ELSE
        BEGIN
          DrawRim;
          DrawFace;
          DrawPanel;
        END;
      MoveTo (faceLeft, noteTop + lineBase);
      DrawString (noteText);
      onYear := nowYear;
      onDoy := nowDoy;
      onHour := nowHour;
      onMin := nowMin;
      onSec := nowSec;
    END;
END;

PROCEDURE Measure;
VAR info: FontInfo;
BEGIN
  SetPort (myWindow);
  GetFontInfo (info);
  lineBase := info.ascent + 1;
  lineHigh := info.ascent + info.descent + info.leading + 1;
  wordTop := 6;
  calTop := wordTop + 4 * lineHigh + 6;
  moonTop := calTop + 8 * lineHigh + 8;
  winHigh := moonTop + 2 * moonR + 7 + 6;
  IF winHigh < 2 * faceRY + 22 THEN winHigh := 2 * faceRY + 22;
  faceCX := faceLeft + faceRX + 7;
  faceCY := winHigh DIV 2;
  noteTop := winHigh;
  winHigh := winHigh + lineHigh + 4;
  listTop := wordTop + 2 * lineHigh + 6;    { the time zones' lists, between two lines and the buttons }
  btnTop := noteTop - lineHigh - 12;
  zRows := (btnTop - 6 - listTop) DIV lineHigh;
END;

{ what the clock does when nothing else is waiting }
PROCEDURE ClockTick;
BEGIN
  IF (myWindow <> NIL) AND NOT zoneOn THEN
    BEGIN
      ReadNow;
      IF (nowMin <> onMin) OR (nowHour <> onHour) OR (nowDoy <> onDoy) OR (nowYear <> onYear) THEN
        BEGIN
          SetPort (myWindow);
          ClipRect (myWindow^.portRect);
          DrawFace;
          { the words, the calendar and the moon once an hour: the minute needs the hands alone }
          IF (nowHour <> onHour) OR (nowDoy <> onDoy) OR (nowYear <> onYear) THEN
            BEGIN
              IF NOT turned THEN
                BEGIN
                  calYear := nowYear;
                  calMonth := nowMonth;
                END;
              DrawPanel;
            END;
          onYear := nowYear;
          onDoy := nowDoy;
          onHour := nowHour;
          onMin := nowMin;
          onSec := -1;
        END;
      IF nowSec <> onSec THEN
        BEGIN
          SetPort (myWindow);
          ClipRect (myWindow^.portRect);
          DrawTime;
          onSec := nowSec;
        END;
      IF wantHand AND (handAt <> nowSec) THEN
        BEGIN
          HandOff;
          SetPort (myWindow);
          ClipRect (myWindow^.portRect);
          FlipHand (nowSec, TRUE);
          handAt := nowSec;
        END;
    END;
END;

{ the calendar turned by so many months }
PROCEDURE TurnCal (months: INTEGER);
VAR n: LONGINT;
BEGIN
  IF months = 0 THEN
    BEGIN
      turned := FALSE;
      calYear := nowYear;
      calMonth := nowMonth;
    END
  ELSE
    BEGIN
      n := ORD4 (calYear) * 12 + calMonth - 1 + months;
      IF (n >= 1901 * 12) AND (n < 2400 * 12) THEN
        BEGIN
          calYear := n DIV 12;
          calMonth := n MOD 12 + 1;
        END;
      turned := (calYear <> nowYear) OR (calMonth <> nowMonth);
    END;
  IF (myWindow <> NIL) AND NOT zoneOn THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      DrawPanel;
    END;
END;

{ ---------------- the time from the network ---------------- }

{ Backstory (15 December 2026). The owner asked for "an NTP sync option" in this clock, "to validate     }
{ using the stack": Clock's Set the Time from the Network asks a time server through LisaTCP, the       }
{ interface every Lisa program has to the network (Riptide's docs/LISATCP.md), so it works with the Pi's }
{ network card program (T1) and with Riptide running in this program on the Lisa's own 68000 alike. It  }
{ is SNTP (RFC 4330): one datagram of 48 bytes to port 123 of pool.ntp.org, and if no answer comes, of   }
{ the router, as many home routers answer; the answer's transmit time is the time. An answer that says   }
{ its server is not synchronised (leap indicator 3, or stratum 0 or above 15) is not taken.              }
{                                                                                                        }
{ NTP gives UTC. Lisa OS keeps no zone of its own: the difference its Convert_Time would use is never    }
{ set, so the time it calls GMT is the place's own, and that is what Preferences and the Pi set. So the  }
{ zone is asked of Aurora68 (the information call's register 24, lisa.tz= on the Pi); on any other Lisa  }
{ the clock's own zone is kept, the difference between it and UTC to the nearest quarter hour, when that }
{ is under 14 hours, and otherwise the time is set as UTC and the line at the foot of the window says so. }
{ SET_TIME in Apple's Lisa OS takes only the years 1981 to 1995; the Lisa OS built here takes real ones. }
{ When the real year is refused it is set again as the year of the clock chip's sixteen with the same    }
{ four bits, which is the year Apple's Lisa OS shows for it. The clock waits for the server, a few       }
{ seconds at most; Lisa OS shows the hourglass meanwhile.                                                }

PROCEDURE DrawNote;
VAR r: Rect;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      SetRect (r, 0, noteTop, winWidth, winHigh);
      Plain;
      EraseRect (r);
      MoveTo (faceLeft, noteTop + lineBase);
      DrawString (noteText);
    END;
END;

PROCEDURE Note (s: LineStr);
BEGIN
  noteText := s;
  DrawNote;
END;

{ LisaTCP's results in words (docs/LISATCP.md, section 7) }
PROCEDURE NetWords (VAR s: LineStr; err: INTEGER);
BEGIN
  CASE err OF
    neNoProv:  AddText (s, 'there is no network here (no card, no LisaTCP.n68)');
    neTimeout: AddText (s, 'no time server answered');
    neUnreach: AddText (s, 'no way to the time server');
    neNoName:  AddText (s, 'no such name');
    neNoDNS:   AddText (s, 'no name server answered');
    neBusy:    AddText (s, 'another tool has the network');
    neNoMem:   AddText (s, 'not enough memory for the network');
    neNoNet:   AddText (s, 'no link, or no address yet');
    OTHERWISE
      BEGIN
        AddText (s, 'error ');
        IF err < 0 THEN
          BEGIN
            AddChar (s, '-');
            err := -err;
          END;
        AddNum (s, err, 1);
      END;
  END;
END;

{ +10:00, -5:30, from minutes east }
PROCEDURE ZoneWords (VAR s: LineStr; zone: INTEGER);
BEGIN
  AddText (s, 'UTC');
  IF zone <> 0 THEN
    BEGIN
      IF zone < 0 THEN
        BEGIN
          AddChar (s, '-');
          zone := -zone;
        END
      ELSE AddChar (s, '+');
      AddNum (s, zone DIV 60, 1);
      AddChar (s, ':');
      AddNum (s, zone MOD 60, 2);
    END;
END;

{ one server: the time it gives, as days from 1 January 1900 and seconds into the day, UTC }
FUNCTION NtpAsk (far: NetAddr; VAR days, secs: LONGINT; VAR msec, err: INTEGER): BOOLEAN;
VAR sock, e2, i, tries: INTEGER;
    pkt: PACKED ARRAY [0..47] OF 0..255;
    from: NetAddr;
    done, hi, lo, q: LONGINT;
    changed, got: BOOLEAN;
BEGIN
  got := FALSE;
  NetSocket (err, nkUDP, far.family, sock);
  IF err = 0 THEN
    BEGIN
      far.port := 123;
      tries := 0;
      WHILE (err = 0) AND (NOT got) AND (tries < 30) DO
        BEGIN
          IF tries MOD 10 = 0 THEN
            BEGIN                         { again each second: the first can go before the address is known }
              FOR i := 0 TO 47 DO pkt[i] := 0;
              pkt[0] := 35;               { no leap warning, version 4, a client }
              NetSendTo (err, sock, ORD (@pkt), 48, far, done);
            END;
          IF err = 0 THEN NetRecvFr (err, sock, ORD (@pkt), 48, from, done);
          tries := tries + 1;
          IF err = nwWait THEN
            BEGIN
              err := 0;
              NetWait (e2, 100, changed);
            END
          ELSE IF err = 0 THEN
            got := (done >= 48) AND (pkt[0] MOD 8 = 4) AND (pkt[0] DIV 64 <> 3) AND (pkt[1] >= 1) AND
                   (pkt[1] <= 15);
        END;
      IF (err = 0) AND NOT got THEN err := neTimeout;
      NetClose (e2, sock, TRUE);
    END;
  IF got THEN
    BEGIN
      { the transmit time, seconds from 1900 as 32 bits unsigned: divided by 86400 as 128 times 675 }
      hi := pkt[40];
      hi := hi * 256 + pkt[41];
      lo := pkt[42];
      lo := lo * 256 + pkt[43];
      q := hi * 512 + lo DIV 128;
      days := q DIV 675;
      secs := (q MOD 675) * 128 + lo MOD 128;
      IF hi < 32768 THEN
        BEGIN                             { NTP's second era, from 7 February 2036: 2^32 s further on }
          days := days + 49710;
          secs := secs + 23296;
          IF secs >= 86400 THEN
            BEGIN
              secs := secs - 86400;
              days := days + 1;
            END;
        END;
      q := pkt[44];
      msec := q * 1000 DIV 256;
    END;
  NtpAsk := got;
END;

{ the days in a year }
FUNCTION YearLen (y: INTEGER): LONGINT;
BEGIN
  YearLen := YearDays (y + 1) - YearDays (y);
END;

{ days from 1 January 1900 as a year and its day (1 on) }
PROCEDURE DayToYear (days: LONGINT; VAR y, doy: INTEGER);
BEGIN
  y := 1900 + days DIV 366;
  WHILE YearDays (y + 1) <= days DO y := y + 1;
  doy := days - YearDays (y) + 1;
END;

{ the day, from 1 January 1900, of a rule's day in a year: the week'th weekday of the month, 5 the last }
FUNCTION RuleDay (y, mon, week, wday: INTEGER): LONGINT;
VAR first: LONGINT;
    sun1, day: INTEGER;
BEGIN
  first := YearDays (y) + DaysTo (y, mon);
  sun1 := (first MOD 7 + 1) MOD 7;        { the month's first day, 0 Sunday as POSIX counts }
  day := 1 + (wday + 7 - sun1) MOD 7 + (week - 1) * 7;
  WHILE day > MonthLen (y, mon) DO day := day - 7;
  RuleDay := first + day - 1;
END;

{ a zone's minutes east of UTC at t, minutes from 1 January 1900 UTC (mkzones.py's zone_at) }
FUNCTION ZoneAt (VAR z: ZoneRec; t: LONGINT): INTEGER;
VAR y, doy: INTEGER;
    st, en: LONGINT;
    summer: BOOLEAN;
BEGIN
  IF z.zSMon = 0 THEN ZoneAt := z.zStd
  ELSE
    BEGIN
      DayToYear ((t + z.zStd) DIV 1440, y, doy);
      st := RuleDay (y, z.zSMon, z.zSWeek, z.zSDay) * 1440 + z.zSAt - z.zStd;
      en := RuleDay (y, z.zEMon, z.zEWeek, z.zEDay) * 1440 + z.zEAt - z.zDst;
      IF st < en THEN summer := (t >= st) AND (t < en)
      ELSE summer := (t >= st) OR (t < en);
      IF summer THEN ZoneAt := z.zDst ELSE ZoneAt := z.zStd;
    END;
END;

{ the clock set; when this Lisa OS refuses the real year, the year of the clock chip's sixteen with the same
  four bits, which Apple's Lisa OS shows for it (old) }
PROCEDURE PutTime (VAR rec: Time_Rec; VAR err: INTEGER; VAR old: BOOLEAN);
VAR ny: INTEGER;
BEGIN
  ny := rec.year;
  Set_Time (err, rec);
  old := FALSE;
  IF (err <> 0) AND (ny > 1995) AND ((ny - 1980) MOD 16 <> 0) THEN
    BEGIN
      rec.year := 1980 + (ny - 1980) MOD 16;   { Apple's Lisa OS: the same four bits, 1981 to 1995 }
      Set_Time (err, rec);
      old := err = 0;
    END;
END;

{ Clock's Set the Time from the Network }
PROCEDURE NtpSet;
VAR err, e2, q, n, i, zone, msec, uy, udoy, ny, ndoy: INTEGER;
    st: NetStatus;
    list: NetAList;
    changed, got, kept, asked, old: BOOLEAN;
    days, secs, d, moved: LONGINT;
    was, rec: Time_Rec;
    s: LineStr;
    from: NetShort;
BEGIN
  Note ('Asking the network for the time.');
  got := FALSE;
  from := '';
  NetStart (err, 'Aurora68 Clock');
  IF err = 0 THEN
    BEGIN
      NetInfo (err, st);
      IF (err = 0) AND ((st.link = 0) OR (st.v4.family <> nfIPv4)) THEN err := neNoNet;
      IF err = 0 THEN NetLookup (err, 'pool.ntp.org', nfIPv4, q);
      i := 0;
      n := 0;
      IF err = 0 THEN
        REPEAT
          NetFound (err, q, list, n);
          IF err = nwWait THEN NetWait (e2, 100, changed);
          i := i + 1;
        UNTIL (err <> nwWait) OR (i > 60);
      IF (err = 0) AND (n > 0) THEN
        BEGIN
          got := NtpAsk (list[1], days, secs, msec, err);
          IF (NOT got) AND (n > 1) THEN got := NtpAsk (list[2], days, secs, msec, err);
          IF got THEN from := 'pool.ntp.org';
        END;
      IF (NOT got) AND (err <> neNoNet) THEN
        BEGIN
          NetInfo (e2, st);
          IF (e2 = 0) AND (st.router.family = nfIPv4) THEN
            BEGIN
              got := NtpAsk (st.router, days, secs, msec, err);
              IF got THEN NetForm (st.router, from);
            END;
        END;
      NetStop (e2);
    END;
  IF NOT got THEN
    BEGIN
      s := 'No time from the network: ';
      NetWords (s, err);
      AddChar (s, '.');
      Note (s);
    END
  ELSE
    BEGIN
      { the zone: the one chosen in Time Zone... (16 December 2026), Aurora68's, or the clock's own }
      zone := zoneNone;
      IF zKnown THEN zone := ZoneAt (myZone, days * 1440 + secs DIV 60)
      ELSE IF there THEN
        IF A68Call (regLevel, 0) >= 7 THEN zone := A68Call (regZone, 0);
      asked := zone <> zoneNone;
      kept := FALSE;
      Get_Time (err, was);
      IF NOT asked THEN
        BEGIN
          DayToYear (days, uy, udoy);
          d := was.day - udoy;
          d := d * 1440 + was.hour * 60 + was.minute - secs DIV 60;
          IF d > 288000 THEN d := d - YearLen (was.year) * 1440
          ELSE IF d < -288000 THEN d := d + YearLen (uy) * 1440;
          IF (d > 840) OR (d < -840) THEN zone := 0
          ELSE IF d >= 0 THEN zone := ((d + 7) DIV 15) * 15
          ELSE zone := -((7 - d) DIV 15) * 15;
          kept := (d <= 840) AND (d >= -840);
        END;
      secs := secs + ORD4 (zone) * 60;
      IF secs < 0 THEN
        BEGIN
          secs := secs + 86400;
          days := days - 1;
        END
      ELSE IF secs >= 86400 THEN
        BEGIN
          secs := secs - 86400;
          days := days + 1;
        END;
      DayToYear (days, ny, ndoy);
      rec.year := ny;
      rec.day := ndoy;
      rec.hour := secs DIV 3600;
      rec.minute := (secs DIV 60) MOD 60;
      rec.second := secs MOD 60;
      rec.msec := msec;
      PutTime (rec, err, old);
      IF err <> 0 THEN
        BEGIN
          s := 'The network says ';
          AddNum (s, ny, 1);
          AddText (s, ', which this Lisa OS cannot set (error ');
          AddNum (s, err, 1);
          AddText (s, ').');
          Note (s);
        END
      ELSE
        BEGIN
          s := 'Set from ';
          AddText (s, from);
          AddText (s, ' (');
          ZoneWords (s, zone);
          IF kept THEN AddText (s, ', own zone')     { 15 December 2026: shorter, to fit the window on a stock Lisa }
          ELSE IF NOT asked THEN AddText (s, ', zone not known');
          IF old THEN AddText (s, ', Apple''s years');
          AddChar (s, ')');
          d := rec.day - was.day;
          IF ((rec.year - was.year) MOD 16 = 0) AND (d >= -1) AND (d <= 1) THEN
            BEGIN
              moved := ((d * 24 + rec.hour - was.hour) * 60 + rec.minute - was.minute) * 60 +
                       rec.second - was.second;
              AddText (s, ': ');
              IF moved < 0 THEN
                BEGIN
                  AddChar (s, '-');
                  moved := -moved;
                END
              ELSE AddChar (s, '+');
              AddNum (s, moved, 1);
              AddText (s, ' s.');
            END
          ELSE AddText (s, ': it was far out.');
          Note (s);
          ReadNow;
          turned := FALSE;
          DrawAll (FALSE);
        END;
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
  StartMenu (clkMenu, clockId, 'Clock');
  PutKeyed (clkMenu, 'Second Hand', 'S');
  PutKeyed (clkMenu, '24 Hours', 'H');
  PutBytes (clkMenu, '-', TRUE);
  PutBytes (clkMenu, 'Set the Time from the Network', TRUE);
  PutBytes (clkMenu, 'Time Zone...', TRUE);
  PutBytes (clkMenu, '-', TRUE);
  PutKeyed (clkMenu, 'Draw in Colour', 'K');
  EndMenu (clkMenu);
  DisableItem (clkMenu, 3);
  DisableItem (clkMenu, 6);
  StartMenu (calMenu, calId, 'Calendar');
  PutBytes (calMenu, 'The Month Before', TRUE);
  PutBytes (calMenu, 'The Month After', TRUE);
  PutBytes (calMenu, 'The Year Before', TRUE);
  PutBytes (calMenu, 'The Year After', TRUE);
  PutKeyed (calMenu, 'This Month', 'T');
  PutKeyed (calMenu, 'Weeks Begin on Sunday', 'W');
  EndMenu (calMenu);
END;

PROCEDURE ShowMarks;
BEGIN
  CheckItem (clkMenu, 1, wantHand);
  CheckItem (clkMenu, 2, fullDay);
  CheckItem (clkMenu, zoneItem, zoneOn);
  CheckItem (clkMenu, colItem, offered AND inColour);
  CheckItem (calMenu, 6, sunFirst);
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (clkMenu, 0);
  InsertMenu (calMenu, 0);
  ShowMarks;
  DrawMenuBar;
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  InitCursor;
END;

PROCEDURE SwapHand;
BEGIN
  wantHand := NOT wantHand;
  IF NOT wantHand THEN HandOff;
  ShowMarks;
END;

PROCEDURE SwapDay;
BEGIN
  fullDay := NOT fullDay;
  ShowMarks;
  onSec := -1;
END;

PROCEDURE SwapColour;
BEGIN
  IF offered THEN
    BEGIN
      inColour := NOT inColour;
      ShowMarks;
      HandOff;
      DrawAll (TRUE);
    END;
END;

PROCEDURE SwapWeek;
BEGIN
  sunFirst := NOT sunFirst;
  ShowMarks;
  IF (myWindow <> NIL) AND NOT zoneOn THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      DrawPanel;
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
      handAt := -1;
      TellFiler (err, docClosd, docPutBack, myWindow);
      myWindow := NIL;
    END;
END;

{ ---------------- the time zone (16 December 2026) ---------------- }

{ n bytes of the file from off to where: TRUE if all of them came }
FUNCTION GetAt (name: Pathname; where, n, off: LONGINT): BOOLEAN;
VAR err, e2, ref: INTEGER;
    got: LONGINT;
BEGIN
  GetAt := FALSE;
  OPEN (err, name, ref, [dread]);
  IF err <= 0 THEN
    BEGIN
      READ_DATA (err, ref, where, n, got, absolute, off);
      CLOSE_OBJECT (e2, ref);
      IF (err <= 0) AND (got = n) THEN GetAt := TRUE;
    END;
END;

{ written, made first if it is not there: 0, or Lisa OS's error }
FUNCTION PutFile (name: Pathname; where, n: LONGINT): INTEGER;
VAR err, e2, ref: INTEGER;
    put: LONGINT;
BEGIN
  MAKE_FILE (err, name, 0);                 { an error if it is there already: then it is opened }
  OPEN (err, name, ref, [dwrite]);
  IF err <= 0 THEN
    BEGIN
      WRITE_DATA (err, ref, where, n, put, absolute, 0);
      CLOSE_OBJECT (e2, ref);
      IF (err <= 0) AND (put <> n) THEN err := 1;
    END;
  IF err < 0 THEN err := 0;
  PutFile := err;
END;

{ the zones' regions, once }
PROCEDURE ReadHead;
VAR name: Pathname;
BEGIN
  IF NOT zHave THEN
    BEGIN
      name := zFile;
      zHave := GetAt (name, ORD4 (@zHead), 256, 0);
      IF zHave THEN
        zHave := (zHead.hMagic = zMagic) AND (zHead.hVer = 1) AND (zHead.hRegs >= 1) AND (zHead.hRegs <= 12) AND
                 (zHead.hSize = 100);
    END;
END;

{ a zone's name without its region: Argentina/Buenos_Aires }
PROCEDURE PlaceOf (full: Str255; VAR s: CityStr);
VAR i: INTEGER;
BEGIN
  s := '';
  i := POS ('/', full);
  IF (i > 0) AND (LENGTH (full) - i <= 23) THEN s := COPY (full, i + 1, LENGTH (full) - i);
END;

{ as it is shown: spaces for the underlines }
PROCEDURE Shown (VAR s: LineStr);
VAR i: INTEGER;
BEGIN
  FOR i := 1 TO LENGTH (s) DO
    IF s[i] = '_' THEN s[i] := ' ';
END;

{ the places of a region, sixteen zones a read }
PROCEDURE LoadCities (r: INTEGER);
VAR name: Pathname;
    err, e2, ref, i, k, n, first, count: INTEGER;
    got: LONGINT;
    s: CityStr;
BEGIN
  IF r <> cityReg THEN
    BEGIN
      cityN := 0;
      cityReg := -1;
      first := zHead.hReg[r].rFirst;
      count := zHead.hReg[r].rCount;
      IF count > maxCity + 1 THEN count := maxCity + 1;
      name := zFile;
      OPEN (err, name, ref, [dread]);
      IF err <= 0 THEN
        BEGIN
          i := 0;
          WHILE (err <= 0) AND (i < count) DO
            BEGIN
              n := count - i;
              IF n > 16 THEN n := 16;
              READ_DATA (err, ref, ORD4 (@zChunk), ORD4 (n) * 100, got, absolute, 256 + ORD4 (first + i) * 100);
              IF (err <= 0) AND (got = ORD4 (n) * 100) THEN
                BEGIN
                  FOR k := 0 TO n - 1 DO
                    BEGIN
                      PlaceOf (zChunk[k].zName, s);
                      cities[i + k] := s;
                    END;
                END
              ELSE err := 1;
              i := i + n;
            END;
          CLOSE_OBJECT (e2, ref);
          IF err <= 0 THEN
            BEGIN
              cityN := count;
              cityReg := r;
            END;
        END;
    END;
END;

{ a zone found by its name: its region shown, the place chosen, its numbers in pickZone }
FUNCTION FindZone (want: Str255): BOOLEAN;
VAR r, i: INTEGER;
    s: Str255;
    got: BOOLEAN;
    name: Pathname;
BEGIN
  got := FALSE;
  r := 0;
  i := 0;
  WHILE zHave AND (NOT got) AND (r < zHead.hRegs) DO
    BEGIN
      s := CONCAT (zHead.hReg[r].rName, '/');
      IF POS (s, want) = 1 THEN
        BEGIN
          LoadCities (r);
          i := 0;
          WHILE (NOT got) AND (i < cityN) DO
            BEGIN
              IF CONCAT (s, cities[i]) = want THEN got := TRUE ELSE i := i + 1;
            END;
        END;
      IF NOT got THEN r := r + 1;
    END;
  IF got THEN
    BEGIN
      name := zFile;
      got := GetAt (name, ORD4 (@pickZone), 100, 256 + ORD4 (zHead.hReg[r].rFirst + i) * 100);
    END;
  IF got THEN
    BEGIN
      pickReg := r;
      pickCity := i;
      cityTop := (i DIV (2 * zRows)) * (2 * zRows);
    END;
  FindZone := got;
END;

{ minutes from 1 January 1900 by the Lisa's clock }
FUNCTION LocalMins: LONGINT;
VAR err: INTEGER;
    now: Time_Rec;
BEGIN
  Get_Time (err, now);
  LocalMins := (YearDays (now.year) + now.day - 1) * 1440 + now.hour * 60 + now.minute;
END;

{ the zone in use now, minutes east, and UTC now: by the zone chosen here, by the Pi's, or zoneNone, the Lisa's
  time then taken as UTC }
FUNCTION ZoneNow (VAR utc: LONGINT): INTEGER;
VAR here: LONGINT;
    z: INTEGER;
BEGIN
  here := LocalMins;
  z := zoneNone;
  IF zKnown THEN z := ZoneAt (myZone, here - ZoneAt (myZone, here - myZone.zStd))
  ELSE IF there THEN
    IF A68Call (regLevel, 0) >= 7 THEN z := A68Call (regZone, 0);
  IF z = zoneNone THEN utc := here ELSE utc := here - z;
  ZoneNow := z;
END;

{ +1:00, -0:30 }
PROCEDURE ShiftWords (VAR s: LineStr; mins: INTEGER);
BEGIN
  IF mins < 0 THEN
    BEGIN
      AddChar (s, '-');
      mins := -mins;
    END
  ELSE AddChar (s, '+');
  AddNum (s, mins DIV 60, 1);
  AddChar (s, ':');
  AddNum (s, mins MOD 60, 2);
END;

{ the Lisa's clock moved by so many minutes }
PROCEDURE MoveClock (mins: INTEGER; VAR err: INTEGER);
VAR was, rec: Time_Rec;
    days, secs: LONGINT;
    y, doy: INTEGER;
    old: BOOLEAN;
BEGIN
  Get_Time (err, was);
  IF err = 0 THEN
    BEGIN
      days := YearDays (was.year) + was.day - 1;
      secs := ORD4 (was.hour) * 3600 + was.minute * 60 + was.second + ORD4 (mins) * 60;
      WHILE secs < 0 DO
        BEGIN
          secs := secs + 86400;
          days := days - 1;
        END;
      WHILE secs >= 86400 DO
        BEGIN
          secs := secs - 86400;
          days := days + 1;
        END;
      DayToYear (days, y, doy);
      rec.year := y;
      rec.day := doy;
      rec.hour := secs DIV 3600;
      rec.minute := (secs DIV 60) MOD 60;
      rec.second := secs MOD 60;
      rec.msec := was.msec;
      PutTime (rec, err, old);
    END;
END;

{ the zone chosen before, as the Clock started: told to the Pi again when the Pi's own is another (the disk
  was moved to another card) }
PROCEDURE LoadTz;
VAR name: Pathname;
    rec: TzRec;
    same: BOOLEAN;
    n: INTEGER;
BEGIN
  name := tzFile;
  zKnown := GetAt (name, ORD4 (@rec), 108, 0);
  IF zKnown THEN zKnown := (rec.tMagic = tzMagic) AND (rec.tVer = 1) AND (LENGTH (rec.tZone.zRule) > 0);
  IF zKnown THEN
    BEGIN
      myZone := rec.tZone;
      IF zOffer THEN
        BEGIN
          same := A68Zone (ORD4 (@zBlk), 0) = 1;
          IF same THEN same := (zBlk.zName = myZone.zName) AND (zBlk.zRule = myZone.zRule);
          IF NOT same THEN n := A68Zone (ORD4 (@myZone), 1);
        END;
    END;
END;

PROCEDURE ZonePort;
BEGIN
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  Plain;
  PenNormal;
END;

{ the two lines at the top: the zone in use, and the place chosen }
PROCEDURE ZoneLines;
VAR r: Rect;
    s, t: LineStr;
    utc: LONGINT;
    z, n: INTEGER;
BEGIN
  SetRect (r, 0, 0, winWidth, listTop - 2);
  EraseRect (r);
  s := 'In use: ';
  z := ZoneNow (utc);
  IF zKnown THEN
    BEGIN
      t := myZone.zName;
      Shown (t);
      AddText (s, t);
      AddText (s, ', ');
    END
  ELSE IF LENGTH (piRule) > 0 THEN
    BEGIN
      AddText (s, 'the Pi''s lisa.tz= ');
      AddText (s, piRule);
      AddText (s, ', ');
    END;
  IF z = zoneNone THEN AddText (s, 'none: the Lisa''s time is taken as it is')
  ELSE ZoneWords (s, z);
  MoveTo (faceLeft, wordTop + lineBase);
  DrawString (s);
  IF pickCity >= 0 THEN
    BEGIN
      s := pickZone.zName;
      Shown (s);
      AddText (s, ': ');
      n := ZoneAt (pickZone, utc);
      ZoneWords (s, n);
      AddText (s, ' now');
      IF pickZone.zSMon = 0 THEN AddText (s, ', all year')
      ELSE IF n = pickZone.zDst THEN
        BEGIN
          AddText (s, ' (summer time), ');
          ZoneWords (s, pickZone.zStd);
          AddText (s, ' otherwise');
        END
      ELSE
        BEGIN
          AddText (s, ', ');
          ZoneWords (s, pickZone.zDst);
          AddText (s, ' in summer time');
        END;
    END
  ELSE IF NOT zHave THEN s := 'The list of zones is not on this disk: put the Clock on it again.'
  ELSE s := 'Choose a region, then a place.';
  MoveTo (faceLeft, wordTop + lineHigh + lineBase);
  DrawString (s);
END;

PROCEDURE DrawRegs;
VAR r: Rect;
    i: INTEGER;
    s: LineStr;
BEGIN
  SetRect (r, faceLeft, listTop, faceLeft + rListW, listTop + zRows * lineHigh);
  EraseRect (r);
  IF zHave THEN
    FOR i := 0 TO zHead.hRegs - 1 DO
      IF i < zRows THEN
        BEGIN
          s := zHead.hReg[i].rName;
          MoveTo (faceLeft + 4, listTop + i * lineHigh + lineBase);
          DrawString (s);
          IF i = pickReg THEN
            BEGIN
              SetRect (r, faceLeft, listTop + i * lineHigh, faceLeft + rListW, listTop + (i + 1) * lineHigh);
              InvertRect (r);
            END;
        END;
END;

FUNCTION ColWide: INTEGER;
BEGIN
  ColWide := (winWidth - 10 - cityLeft) DIV 2;
END;

PROCEDURE DrawCities;
VAR r: Rect;
    i, k, col, row: INTEGER;
    s: LineStr;
BEGIN
  SetRect (r, cityLeft, listTop, winWidth - 10, listTop + zRows * lineHigh);
  EraseRect (r);
  FOR k := 0 TO 2 * zRows - 1 DO
    BEGIN
      i := cityTop + k;
      IF i < cityN THEN
        BEGIN
          col := k DIV zRows;
          row := k MOD zRows;
          s := cities[i];
          Shown (s);
          MoveTo (cityLeft + col * ColWide + 4, listTop + row * lineHigh + lineBase);
          DrawString (s);
          IF i = pickCity THEN
            BEGIN
              SetRect (r, cityLeft + col * ColWide, listTop + row * lineHigh, cityLeft + (col + 1) * ColWide,
                       listTop + (row + 1) * lineHigh);
              InvertRect (r);
            END;
        END;
    END;
END;

{ the buttons: 1 Back, 2 More (the places' pages), 3 Cancel, 4 Use This Zone }
PROCEDURE BtnRect (k: INTEGER; VAR r: Rect);
BEGIN
  CASE k OF
    1: SetRect (r, cityLeft, btnTop, cityLeft + 70, btnTop + lineHigh + 6);
    2: SetRect (r, cityLeft + 80, btnTop, cityLeft + 150, btnTop + lineHigh + 6);
    3: SetRect (r, winWidth - 214, btnTop, winWidth - 134, btnTop + lineHigh + 6);
    OTHERWISE SetRect (r, winWidth - 124, btnTop, winWidth - 10, btnTop + lineHigh + 6);
  END;
END;

FUNCTION BtnOn (k: INTEGER): BOOLEAN;
BEGIN
  CASE k OF
    1: BtnOn := cityTop > 0;
    2: BtnOn := cityTop + 2 * zRows < cityN;
    3: BtnOn := TRUE;
    OTHERWISE BtnOn := pickCity >= 0;
  END;
END;

{ a button, or nothing where it would be while it does nothing; the one Return gives has the heavier rim }
PROCEDURE DrawBtn (k: INTEGER);
VAR r: Rect;
    s: LineStr;
BEGIN
  BtnRect (k, r);
  EraseRect (r);
  IF BtnOn (k) THEN
    BEGIN
      CASE k OF
        1: s := 'Back';
        2: s := 'More';
        3: s := 'Cancel';
        OTHERWISE s := 'Use This Zone';
      END;
      IF k = 4 THEN PenSize (2, 2);
      FrameRoundRect (r, 12, 8);
      PenNormal;
      MoveTo (r.left + (r.right - r.left - StringWidth (s)) DIV 2, r.top + 3 + lineBase);
      DrawString (s);
    END;
END;

PROCEDURE DrawBtns;
VAR k: INTEGER;
BEGIN
  FOR k := 1 TO 4 DO DrawBtn (k);
END;

{ the window as the zones show it (DrawAll, which has erased it, draws the note under it) }
PROCEDURE DrawZones;
VAR r: Rect;
BEGIN
  Plain;
  PenNormal;
  ZoneLines;
  SetRect (r, faceLeft - 1, listTop - 1, faceLeft + rListW + 1, listTop + zRows * lineHigh + 1);
  FrameRect (r);
  SetRect (r, cityLeft - 1, listTop - 1, winWidth - 9, listTop + zRows * lineHigh + 1);
  FrameRect (r);
  DrawRegs;
  DrawCities;
  DrawBtns;
END;

PROCEDURE ChooseReg (r: INTEGER);
BEGIN
  IF zHave AND (r >= 0) AND (r < zHead.hRegs) AND (r <> pickReg) THEN
    BEGIN
      pickReg := r;
      pickCity := -1;
      cityTop := 0;
      LoadCities (r);
      DrawRegs;
      DrawCities;
      ZoneLines;
      DrawBtns;
    END;
END;

PROCEDURE PickPlace (i: INTEGER);
VAR name: Pathname;
BEGIN
  IF (i >= 0) AND (i < cityN) THEN
    BEGIN
      name := zFile;
      IF GetAt (name, ORD4 (@pickZone), 100, 256 + ORD4 (zHead.hReg[pickReg].rFirst + i) * 100) THEN
        BEGIN
          pickCity := i;
          IF (i < cityTop) OR (i >= cityTop + 2 * zRows) THEN cityTop := (i DIV (2 * zRows)) * (2 * zRows);
          DrawCities;
          ZoneLines;
          DrawBtns;
        END;
    END;
END;

{ the places' pages: -1 back, 1 on }
PROCEDURE TurnPage (dir: INTEGER);
VAR n: INTEGER;
BEGIN
  n := cityTop + dir * 2 * zRows;
  IF (n >= 0) AND (n < cityN) THEN
    BEGIN
      cityTop := n;
      DrawCities;
      DrawBtns;
    END;
END;

{ Clock's Time Zone...: the zone in use found in the list, or the Pi's }
PROCEDURE OpenZones;
VAR want: Str255;
BEGIN
  IF (myWindow <> NIL) AND NOT zoneOn THEN
    BEGIN
      ReadHead;
      piRule := '';
      pickReg := -1;
      pickCity := -1;
      cityTop := 0;
      IF zKnown THEN
        BEGIN
          want := myZone.zName;
          IF NOT FindZone (want) THEN pickCity := -1;
        END
      ELSE IF zOffer THEN
        IF A68Zone (ORD4 (@zBlk), 0) = 1 THEN
          BEGIN
            want := zBlk.zName;
            IF LENGTH (want) = 0 THEN piRule := zBlk.zRule
            ELSE IF FindZone (want) THEN
              BEGIN
                myZone := pickZone;
                zKnown := TRUE;
              END
            ELSE piRule := zBlk.zRule;
          END;
      IF (pickReg < 0) AND zHave THEN
        BEGIN
          pickReg := 0;
          LoadCities (0);
        END;
      HandOff;
      zoneOn := TRUE;
      noteText := '';
      ShowMarks;
      DrawAll (TRUE);
    END;
END;

{ Cancel, or Apple-period: the clock again }
PROCEDURE EndZones;
BEGIN
  IF zoneOn THEN
    BEGIN
      zoneOn := FALSE;
      ShowMarks;
      ReadNow;
      DrawAll (TRUE);
    END;
END;

{ Use This Zone: kept in the file, told to the Pi, the clock moved by the difference when the Pi does not }
PROCEDURE UseZone;
VAR name: Pathname;
    rec: TzRec;
    s, t: LineStr;
    err, e2, was, now, answer: INTEGER;
    utc: LONGINT;
BEGIN
  IF zoneOn AND (pickCity >= 0) THEN
    BEGIN
      was := ZoneNow (utc);
      now := ZoneAt (pickZone, utc);
      rec.tMagic := tzMagic;
      rec.tVer := 1;
      rec.tZone := pickZone;
      name := tzFile;
      err := PutFile (name, ORD4 (@rec), 108);
      myZone := pickZone;
      zKnown := TRUE;
      answer := 0;
      IF zOffer THEN answer := A68Zone (ORD4 (@myZone), 1);
      s := 'Time zone ';
      t := myZone.zName;
      Shown (t);
      AddText (s, t);
      IF answer = 2 THEN AddText (s, ': the Pi sets the clock.')
      ELSE IF was = zoneNone THEN AddText (s, ': the clock was left as it was.')
      ELSE IF now = was THEN AddText (s, ': the time is the same.')
      ELSE
        BEGIN
          MoveClock (now - was, e2);
          IF e2 = 0 THEN
            BEGIN
              AddText (s, ': the clock moved ');
              ShiftWords (s, now - was);
              AddChar (s, '.');
            END
          ELSE AddText (s, ': the clock could not be moved.');
        END;
      IF err <> 0 THEN
        BEGIN
          s := 'The zone is in use but was not kept on the disk (Lisa OS error ';
          AddNum (s, err, 1);
          AddText (s, ').');
        END;
      noteText := s;
      zoneOn := FALSE;
      ShowMarks;
      ReadNow;
      turned := FALSE;
      DrawAll (TRUE);
    END;
END;

PROCEDURE ZoneClick (pt: Point);
VAR r: Rect;
    k, hit, col, row: INTEGER;
BEGIN
  ZonePort;
  hit := 0;
  FOR k := 1 TO 4 DO
    BEGIN
      BtnRect (k, r);
      IF PtInRect (pt, r) AND BtnOn (k) THEN hit := k;
    END;
  IF hit = 1 THEN TurnPage (-1)
  ELSE IF hit = 2 THEN TurnPage (1)
  ELSE IF hit = 3 THEN EndZones
  ELSE IF hit = 4 THEN UseZone
  ELSE IF (pt.v >= listTop) AND (pt.v < listTop + zRows * lineHigh) THEN
    BEGIN
      row := (pt.v - listTop) DIV lineHigh;
      IF (pt.h >= faceLeft) AND (pt.h < faceLeft + rListW) THEN ChooseReg (row)
      ELSE IF (pt.h >= cityLeft) AND (pt.h < winWidth - 10) THEN
        BEGIN
          col := (pt.h - cityLeft) DIV ColWide;
          IF col > 1 THEN col := 1;
          IF cityTop + col * zRows + row < cityN THEN PickPlace (cityTop + col * zRows + row);
        END;
    END;
END;

{ Return or Enter: Use This Zone; , and . the pages; a letter: the first place from it on }
PROCEDURE ZoneKey (c: CHAR);
VAR i, n: INTEGER;
    s: CityStr;
    d: CHAR;
BEGIN
  ZonePort;
  IF (c = CHR (13)) OR (c = CHR (3)) THEN UseZone
  ELSE IF (c = ',') OR (c = '<') THEN TurnPage (-1)
  ELSE IF (c = '.') OR (c = '>') THEN TurnPage (1)
  ELSE
    BEGIN
      IF (c >= 'a') AND (c <= 'z') THEN c := CHR (ORD (c) - 32);
      IF (c >= 'A') AND (c <= 'Z') THEN
        BEGIN
          n := -1;
          i := 0;
          WHILE (n < 0) AND (i < cityN) DO
            BEGIN
              s := cities[i];
              IF LENGTH (s) > 0 THEN
                BEGIN
                  d := s[1];
                  IF (d >= 'a') AND (d <= 'z') THEN d := CHR (ORD (d) - 32);
                  IF d >= c THEN n := i;
                END;
              i := i + 1;
            END;
          IF n >= 0 THEN PickPlace (n);
        END;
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
  ELSE IF menu = clockId THEN
    CASE item OF
      1: SwapHand;
      2: SwapDay;
      netItem: NtpSet;
      zoneItem: OpenZones;
      colItem: SwapColour;
    END
  ELSE IF menu = calId THEN
    CASE item OF
      1: TurnCal (-1);
      2: TurnCal (1);
      3: TurnCal (-12);
      4: TurnCal (12);
      5: TurnCal (0);
      6: SwapWeek;
    END;
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

{ a click in the calendar's heading turns it: the left third back, the right third on, the middle to today }
PROCEDURE DoClick (pt: Point);
VAR r: Rect;
BEGIN
  IF zoneOn THEN ZoneClick (pt)
  ELSE
    BEGIN
      SetRect (r, panLeft, calTop, panLeft + panWide, calTop + lineHigh);
      IF PtInRect (pt, r) THEN
        BEGIN
          IF pt.h < panLeft + panWide DIV 3 THEN TurnCal (-1)
          ELSE IF pt.h >= panLeft + 2 * (panWide DIV 3) THEN TurnCal (1)
          ELSE TurnCal (0);
        END;
    END;
END;

PROCEDURE DoKey (c: CHAR);
BEGIN
  IF zoneOn THEN ZoneKey (c)
  ELSE IF (c = ',') OR (c = '<') OR (c = '-') THEN TurnCal (-1)
  ELSE IF (c = '.') OR (c = '>') OR (c = '+') OR (c = '=') THEN TurnCal (1)
  ELSE IF c = '[' THEN TurnCal (-12)
  ELSE IF c = ']' THEN TurnCal (12)
  ELSE IF (c = 't') OR (c = 'T') THEN TurnCal (0)
  ELSE IF (c = 's') OR (c = 'S') THEN SwapHand
  ELSE IF (c = 'h') OR (c = 'H') THEN SwapDay
  ELSE IF (c = 'w') OR (c = 'W') THEN SwapWeek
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
        ReadNow;
        DrawAll (TRUE);
        IF myWindow = activeFolder THEN ShowMenus;
      END;
    fcClose, fcSuspend:
      BEGIN
        handAt := -1;
        zoneOn := FALSE;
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
          IF theEvent.appleKey AND zoneOn AND (theEvent.ascii = '.') THEN EndZones
          ELSE IF theEvent.appleKey THEN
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
        { the second hand goes first, while all of the window may be drawn in: the update draws only part }
        IF theEvent.who = myWindow THEN HandOff;
        BeginUpdate (theEvent.who);
        IF theEvent.who = myWindow THEN DrawAll (FALSE);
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
  ImDying;
END;

PROCEDURE Initialize;
VAR err: INTEGER;
    name: T_Ex_Name;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  myWindow := NIL;
  wantHand := TRUE;
  fullDay := TRUE;
  sunFirst := FALSE;
  turned := FALSE;
  handAt := -1;
  onYear := -1;
  onDoy := -1;
  onHour := -1;
  onMin := -1;
  onSec := -1;
  sineOf[0] := 0;
  sineOf[1] := 105;
  sineOf[2] := 208;
  sineOf[3] := 309;
  sineOf[4] := 407;
  sineOf[5] := 500;
  sineOf[6] := 588;
  sineOf[7] := 669;
  sineOf[8] := 743;
  sineOf[9] := 809;
  sineOf[10] := 866;
  sineOf[11] := 914;
  sineOf[12] := 951;
  sineOf[13] := 978;
  sineOf[14] := 995;
  sineOf[15] := 1000;
  Sched_Class (err, TRUE);
  InitGraf (@thePort);
  OpenWm;
  name := 'SYS_TERMINATE';
  Declare_Excep_Hdl (err, name, @LastWishes);
  IF err <> 0 THEN HALT;
  SetPort (deskPort);
  InitHeap (@myHeap[0], @myHeap[heapSize], @HeapOver);
  BuildMenus;
  there := A68There = 1;
  offered := FALSE;
  wide := FALSE;
  inColour := TRUE;
  IF there THEN
    IF A68Call (regLevel, 0) >= 8 THEN
      BEGIN
        offered := A68Call (regColour, 0) = 1;
        wide := offered AND (A68Call (regLevel, 0) >= 9);
      END;
  IF wide THEN
    BEGIN
      cFace := cCream;
      cInk := cNavy;
      cSky := cNavy;
      cMoon := cPale;
    END
  ELSE
    BEGIN
      cFace := cYellow;
      cInk := cBlue;
      cSky := cBlue;
      cMoon := cYellow;
    END;
  IF NOT offered THEN DisableItem (clkMenu, colItem);
  { the time zone (16 December 2026): the Pi takes it from level 13; the one chosen before }
  zoneOn := FALSE;
  zHave := FALSE;
  cityN := 0;
  cityReg := -1;
  pickReg := 0;
  pickCity := -1;
  cityTop := 0;
  zRows := 1;
  piRule := '';
  zOffer := FALSE;
  IF there THEN
    IF A68Call (regLevel, 0) >= 13 THEN zOffer := A68Call (regZRule, 0) = 1;
  LoadTz;
  noteText := '';
  noteTop := 0;
  ReadNow;
  calYear := nowYear;
  calMonth := nowMonth;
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
        ClockTick;
        IF ImActive THEN LetOthersRun ELSE Nap;
      END;
  UNTIL toldToDie;
END.
