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
{ What a tool owes the desktop is as in a68info.pas. Lisa Pascal reads the first eight characters of   }
{ a name: every name here differs within them. Built on the Workshop by tools/lisa/lisa-a68tools.sh.   }

PROGRAM A68Clock;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm, International;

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

{ the second hand: drawn a second time it is gone }
PROCEDURE FlipHand (p: INTEGER);
BEGIN
  PenMode (patXor);
  Stroke (p, -18, faceRY - 16, 1, 1);
  PenMode (patCopy);
  PenSize (1, 1);
END;

PROCEDURE HandOff;
BEGIN
  IF (handAt >= 0) AND (myWindow <> NIL) THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      FlipHand (handAt);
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
  EraseRect (r);
  PenNormal;
  PenSize (3, 2);
  FrameOval (r);
  InsetRect (r, 6, 4);
  PenSize (1, 1);
  FrameOval (r);
  FOR p := 0 TO 59 DO
    IF p MOD 5 = 0 THEN Stroke (p, faceRY - 12, faceRY - 4, 3, 2)
    ELSE Stroke (p, faceRY - 7, faceRY - 4, 1, 1);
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
  EraseRect (r);
  Middle (s, wordTop + 2 * lineHigh);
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
  PaintRect (sky);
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
  s := 'The moon: day ';
  AddNum (s, age DIV 1000 + 1, 1);
  MoveTo (panLeft + 52, moonTop + lineBase);
  DrawString (s);
  PhaseWord (((age * 8 + moonDays DIV 2) DIV moonDays) MOD 8, s);
  MoveTo (panLeft + 52, moonTop + lineHigh + lineBase);
  DrawString (s);
END;

PROCEDURE DrawCal;
VAR s: LineStr;
    r: Rect;
    i, col, row, first, x, y: INTEGER;
BEGIN
  MonWord (calMonth, s);
  AddChar (s, ' ');
  AddNum (s, calYear, 1);
  TextFace ([bold]);
  Middle (s, calTop);
  MoveTo (panLeft + 4, calTop + lineBase);
  DrawChar ('<');
  MoveTo (panLeft + panWide - 4 - CharWidth ('>'), calTop + lineBase);
  DrawChar ('>');
  TextFace ([]);
  FOR col := 0 TO 6 DO
    BEGIN
      IF sunFirst THEN DayWord ((col + 6) MOD 7, s) ELSE DayWord (col, s);
      s := COPY (s, 1, 2);
      MoveTo (panLeft + col * cellWide + (cellWide - StringWidth (s)) DIV 2, calTop + lineHigh + lineBase);
      DrawString (s);
    END;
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
      MoveTo (x + (cellWide - StringWidth (s)) DIV 2, y + lineBase);
      DrawString (s);
      IF (i = nowDate) AND (calMonth = nowMonth) AND (calYear = nowYear) THEN
        BEGIN
          SetRect (r, x + 1, y, x + cellWide - 1, y + lineHigh - 1);
          InvertRect (r);
        END;
    END;
END;

{ everything to the right of the face }
PROCEDURE DrawPanel;
VAR s, t: LineStr;
    r: Rect;
BEGIN
  SetRect (r, panLeft - 4, 0, winWidth, winHigh);
  EraseRect (r);
  PenNormal;
  DayWord (WeekDay (nowYear, nowDoy), s);
  TextFace ([bold]);
  Middle (s, wordTop);
  TextFace ([]);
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

{ the whole window but the second hand, as the time last read has it }
PROCEDURE DrawAll;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      EraseRect (myWindow^.portRect);
      IF NOT turned THEN
        BEGIN
          calYear := nowYear;
          calMonth := nowMonth;
        END;
      DrawRim;
      DrawFace;
      DrawPanel;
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
END;

{ what the clock does when nothing else is waiting }
PROCEDURE ClockTick;
BEGIN
  IF myWindow <> NIL THEN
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
          FlipHand (nowSec);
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
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      DrawPanel;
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
  EndMenu (clkMenu);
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

PROCEDURE SwapWeek;
BEGIN
  sunFirst := NOT sunFirst;
  ShowMarks;
  IF myWindow <> NIL THEN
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
  SetRect (r, panLeft, calTop, panLeft + panWide, calTop + lineHigh);
  IF PtInRect (pt, r) THEN
    BEGIN
      IF pt.h < panLeft + panWide DIV 3 THEN TurnCal (-1)
      ELSE IF pt.h >= panLeft + 2 * (panWide DIV 3) THEN TurnCal (1)
      ELSE TurnCal (0);
    END;
END;

PROCEDURE DoKey (c: CHAR);
BEGIN
  IF (c = ',') OR (c = '<') OR (c = '-') THEN TurnCal (-1)
  ELSE IF (c = '.') OR (c = '>') OR (c = '+') OR (c = '=') THEN TurnCal (1)
  ELSE IF c = '[' THEN TurnCal (-12)
  ELSE IF c = ']' THEN TurnCal (12)
  ELSE IF (c = 't') OR (c = 'T') THEN TurnCal (0)
  ELSE IF (c = 's') OR (c = 'S') THEN SwapHand
  ELSE IF (c = 'h') OR (c = 'H') THEN SwapDay
  ELSE IF (c = 'w') OR (c = 'W') THEN SwapWeek;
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
        DrawAll;
        IF myWindow = activeFolder THEN ShowMenus;
      END;
    fcClose, fcSuspend:
      BEGIN
        handAt := -1;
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
        { the second hand goes first, while all of the window may be drawn in: the update draws only part }
        IF theEvent.who = myWindow THEN HandOff;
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
