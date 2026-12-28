{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68snd.pas - Aurora68 Sound for the Lisa Office System (the Lisa name: A68/SND.TEXT): plays the      }
{ sounds put on the disk beside it through Aurora68's sound card.                                      }
{                                                                                                      }
{ Backstory (28 December 2026). The owner asked "Can we create a sound card for the Lisa so we can     }
{ play audio", then "Could adapt the one for the SE we have?" and "This would need to be seen as an    }
{ expansion card". The card is in one of the Lisa's slots, where Lisa OS finds it as it finds any      }
{ card (emu68/src/lisa/lisa_board.h, level 15, LISA_CALL_SOUND), and the Pi plays what it is given    }
{ as the SE's card plays Aurora68 Play's streams: MP3, FLAC, Ogg Vorbis and PCM, decoded on the Pi's   }
{ own core and played on HDMI or the jack. This tool does no decoding: tools/lisa/mksnd.py prepares    }
{ each sound on the PC, a header of 512 bytes saying what it is, then the bytes for the card, and the  }
{ build puts them on the disk as tool 78's files snd1, snd2 and so on (build-lisa-os.sh --sounds). The }
{ tool reads a sound a piece at a time and hands each piece to the card, which keeps up to two         }
{ megabytes ahead on the Pi: the music goes on while the tool is behind another window, which still    }
{ feeds the card five times a second, as the Clock still ticks.                                        }
{                                                                                                      }
{ On a Lisa without the card the tool opens and lists its sounds, and says why it cannot play them.    }
{ What a tool owes the desktop is as in a68info.pas. Lisa Pascal reads the first eight characters of   }
{ a name: every name here differs within them. Built by tools/lisa/lisa-lpcc.sh (snd), or on the       }
{ Workshop by tools/lisa/lisa-a68tools.sh.                                                             }

PROGRAM A68Sound;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm;

CONST
  heapSize  = 3000;       { the menus' texts live here }
  menuRoom  = 240;
  fileId    = 1;
  sndId     = 2;
  itPlay    = 1;          { the Sound menu's items }
  itPause   = 2;
  itStop    = 3;
  itNext    = 5;
  itPrev    = 6;
  itLouder  = 8;
  itSofter  = 9;
  regLevel  = 0;          { lisa_board.h: the information call's registers }
  regColour = 25;         { LISA_CALL_COLOUR, level 8: 1 if the plane is offered; written, fg + 16 * bg }
  regOn     = 29;         { LISA_CALL_COLOUR_ON, level 11: 2 when colour has been switched off }
  regSound  = 97;         { LISA_CALL_SOUND, level 15: the card's slot, 0 none }
  opStatus  = 1;          { LISA_SOUND_* }
  opStart   = 2;
  opWrite   = 3;
  opEnd     = 4;
  opStop    = 5;
  opPause   = 6;
  opResume  = 7;
  opVolume  = 8;
  stPlaying = 1;          { LISA_SOUND_S_* }
  stPaused  = 2;
  stEnded   = 3;
  stError   = 4;
  cWhite    = 0;
  cBlack    = 1;
  cBlue     = 7;
  headLen   = 512;        { mksnd.py: the file's header }
  chunk     = 8192;       { LISA_SOUND_CHUNK: the most one write takes }
  turnMax   = 8;          { writes at most in one turn of the main loop }
  maxSnd    = 40;
  margin    = 8;
  fullVol   = 256;

TYPE
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;
  HeadBuf  = PACKED ARRAY [0..63] OF CHAR;
  Title31  = STRING [31];
  SndBlock = RECORD
               w: ARRAY [0..31] OF INTEGER;
             END;

VAR
  asideName: Str255;      { the title File/Print's Set Aside names }
  myHeap    : ARRAY [0..heapSize] OF CHAR;
  myWindow  : WindowPtr;
  theEvent  : EventRecord;
  toldToDie : BOOLEAN;
  started   : BOOLEAN;
  fileMenu  : MenuInfo;
  sndMenu   : MenuInfo;
  menuUsed  : INTEGER;
  there     : BOOLEAN;    { Aurora68's Lisa: A68Call may be made }
  slot      : INTEGER;    { the sound card's slot, 0 none }
  colOk     : BOOLEAN;    { the colour plane is offered }
  level     : INTEGER;
  nSnds     : INTEGER;    { the tool's files snd1 to sndN are on the disk }
  titles    : ARRAY [1..maxSnd] OF Title31;
  lengths   : ARRAY [1..maxSnd] OF LONGINT;
  kinds     : ARRAY [1..maxSnd] OF INTEGER;
  current   : INTEGER;    { the one chosen, 1 to nSnds }
  head      : HeadBuf;
  blk       : SndBlock;
  buf       : PACKED ARRAY [0..8191] OF CHAR;
  playing   : BOOLEAN;    { a sound has been started and not stopped }
  sndRef    : INTEGER;    { its file, open while it plays }
  sndOpen   : BOOLEAN;
  total     : LONGINT;    { its bytes for the card }
  sent      : LONGINT;    { and how many the card has taken }
  endSent   : BOOLEAN;
  volume    : INTEGER;    { 0 to 256 }
  state     : INTEGER;    { the card's, at the last status }
  sError    : INTEGER;
  posMs     : LONGINT;
  lenMs     : LONGINT;
  sRate     : LONGINT;
  sChans    : INTEGER;
  kbits     : INTEGER;
  outKind   : INTEGER;
  shownSec  : LONGINT;    { what the status line last said: the second, and the state }
  shownSt   : INTEGER;
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  listTop   : INTEGER;
  winWidth  : INTEGER;
  winHigh   : INTEGER;
  message   : Str255;     { why the last sound did not play, or empty }

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;
FUNCTION A68Snd (block: LONGINT; op: INTEGER): INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

{ ---------------- colour ---------------- }

FUNCTION LiveNow: BOOLEAN;
BEGIN
  LiveNow := colOk;
  IF colOk AND (level >= 11) THEN
    IF A68Call (regOn, 0) = 2 THEN LiveNow := FALSE;
END;

PROCEDURE Pair (fg, bg: INTEGER);
VAR r: INTEGER;
BEGIN
  IF LiveNow THEN r := A68Call (regColour - 32767 - 1, fg + 16 * bg);
END;

PROCEDURE Plain;
BEGIN
  Pair (cBlack, cWhite);
END;

{ ---------------- numbers and names ---------------- }

PROCEDURE NumStr (n: LONGINT; VAR s: Str255);
VAR d: STRING[1];
BEGIN
  s := '';
  d := ' ';
  IF n < 0 THEN n := 0;
  REPEAT
    d[1] := CHR (ORD ('0') + n MOD 10);
    s := CONCAT (d, s);
    n := n DIV 10;
  UNTIL n = 0;
END;

{ milliseconds as minutes and seconds, 3:07 }
PROCEDURE TimeStr (ms: LONGINT; VAR s: Str255);
VAR t: Str255;
    secs: LONGINT;
BEGIN
  secs := ms DIV 1000;
  NumStr (secs DIV 60, s);
  NumStr (secs MOD 60, t);
  IF LENGTH (t) < 2 THEN t := CONCAT ('0', t);
  s := CONCAT (s, ':', t);
END;

PROCEDURE SndName (n: INTEGER; VAR name: Pathname);
VAR s: Str255;
BEGIN
  NumStr (n, s);
  name := CONCAT ('{T78}snd', s);
END;

PROCEDURE KindStr (k: INTEGER; VAR s: Str255);
BEGIN
  IF k = 1 THEN s := 'MP3'
  ELSE IF k = 2 THEN s := 'PCM'
  ELSE IF k = 3 THEN s := 'FLAC'
  ELSE IF k = 4 THEN s := 'Ogg Vorbis'
  ELSE s := '?';
END;

FUNCTION HeadWord (p: INTEGER): LONGINT;
BEGIN
  HeadWord := ORD4 (ORD (head[p])) * 256 + ORD (head[p + 1]);
END;

FUNCTION HeadLong (p: INTEGER): LONGINT;
BEGIN
  HeadLong := HeadWord (p) * 65536 + HeadWord (p + 2);
END;

FUNCTION ReadAt (name: Pathname; where, n, off: LONGINT): LONGINT;
VAR err, e2, ref: INTEGER;
    got: LONGINT;
BEGIN
  ReadAt := -1;
  OPEN (err, name, ref, [dread]);
  IF err <= 0 THEN
    BEGIN
      READ_DATA (err, ref, where, n, got, absolute, off);
      CLOSE_OBJECT (e2, ref);
      IF got > 0 THEN ReadAt := got;
    END;
END;

{ the name of a function inside it is a call of it, not its value: the answer is kept in ok }
FUNCTION GoodHead: BOOLEAN;
VAR ok: BOOLEAN;
BEGIN
  ok := (head[0] = 'A') AND (head[1] = '6') AND (head[2] = '8') AND (head[3] = 'S');
  IF ok THEN ok := HeadWord (4) = 1;
  GoodHead := ok;
END;

{ the sounds on the disk: snd1, snd2 and on until one is missing, each one's title, length and kind }
PROCEDURE CountSnds;
VAR name: Pathname;
    more: BOOLEAN;
    i, k: INTEGER;
    t: Title31;
BEGIN
  nSnds := 0;
  more := TRUE;
  WHILE more AND (nSnds < maxSnd) DO
    BEGIN
      SndName (nSnds + 1, name);
      IF ReadAt (name, ORD4 (@head), 64, 0) = 64 THEN
        BEGIN
          nSnds := nSnds + 1;
          t := '';
          IF GoodHead THEN
            BEGIN
              k := ORD (head[28]);
              IF k > 31 THEN k := 31;
              FOR i := 1 TO k DO t := CONCAT (t, ' ');
              FOR i := 1 TO k DO t[i] := head[28 + i];
              lengths[nSnds] := HeadLong (24);
              kinds[nSnds] := HeadWord (6);
            END
          ELSE
            BEGIN
              t := 'not a sound this tool plays';
              lengths[nSnds] := 0;
              kinds[nSnds] := 0;
            END;
          titles[nSnds] := t;
        END
      ELSE more := FALSE;
    END;
END;

{ ---------------- the card ---------------- }

PROCEDURE PutWord (i: INTEGER; v: LONGINT);
BEGIN
  IF v > 32767 THEN v := v - 65536;
  blk.w[i] := v;
END;

PROCEDURE PutLong (i: INTEGER; v: LONGINT);
BEGIN
  PutWord (i, v DIV 65536);
  PutWord (i + 1, v MOD 65536);
END;

FUNCTION BlkWord (i: INTEGER): LONGINT;
VAR v: LONGINT;
BEGIN
  v := blk.w[i];
  IF v < 0 THEN v := v + 65536;
  BlkWord := v;
END;

FUNCTION BlkLong (i: INTEGER): LONGINT;
BEGIN
  BlkLong := BlkWord (i) * 65536 + BlkWord (i + 1);
END;

PROCEDURE ClearBlk;
VAR i: INTEGER;
BEGIN
  FOR i := 0 TO 31 DO blk.w[i] := 0;
END;

FUNCTION Card (op: INTEGER): BOOLEAN;
BEGIN
  Card := FALSE;
  IF slot > 0 THEN Card := A68Snd (ORD4 (@blk), op) = 1;
END;

PROCEDURE AskCard;
BEGIN
  ClearBlk;
  IF Card (opStatus) THEN
    BEGIN
      state := blk.w[0];
      sError := blk.w[1];
      posMs := BlkLong (2);
      lenMs := BlkLong (4);
      sRate := BlkLong (6);
      sChans := blk.w[8];
      kbits := blk.w[9];
      outKind := blk.w[14];
    END;
END;

PROCEDURE SendVol;
VAR ok: BOOLEAN;
BEGIN
  ClearBlk;
  blk.w[12] := volume;
  blk.w[13] := volume;
  ok := Card (opVolume);
END;

PROCEDURE CloseSnd;
VAR err: INTEGER;
BEGIN
  IF sndOpen THEN
    BEGIN
      CLOSE_OBJECT (err, sndRef);
      sndOpen := FALSE;
    END;
END;

PROCEDURE StopSnd;
VAR ok: BOOLEAN;
BEGIN
  IF playing THEN ok := Card (opStop);
  playing := FALSE;
  CloseSnd;
END;

{ sound n started: its header read, the card told what comes, the file left open for the bytes }
PROCEDURE StartSnd (n: INTEGER);
VAR name: Pathname;
    err, i, k, hi, lo: INTEGER;
    got: LONGINT;
    ok: BOOLEAN;
BEGIN
  StopSnd;
  message := '';
  IF (n >= 1) AND (n <= nSnds) THEN
    BEGIN
      current := n;
      SndName (n, name);
      OPEN (err, name, sndRef, [dread]);
      IF err > 0 THEN message := 'This sound could not be opened.'
      ELSE
        BEGIN
          sndOpen := TRUE;
          READ_DATA (err, sndRef, ORD4 (@head), 64, got, absolute, 0);
          ok := (err <= 0) AND (got = 64);
          IF ok THEN ok := GoodHead;
          IF NOT ok THEN message := 'This sound cannot be read: make it again with tools/lisa/mksnd.py.'
          ELSE IF slot = 0 THEN message := 'This Lisa has no Aurora68 sound card.'
          ELSE
            BEGIN
              ClearBlk;
              blk.w[4] := HeadWord (6);
              blk.w[5] := HeadWord (8);
              PutLong (6, HeadLong (16));
              blk.w[8] := HeadWord (10);
              blk.w[9] := HeadWord (12);
              total := HeadLong (20);
              PutLong (10, total);
              blk.w[12] := volume;
              blk.w[13] := volume;
              { the title, a Pascal string at byte 28: two of its bytes to a word }
              k := ORD (head[28]);
              IF k > 31 THEN k := 31;
              FOR i := 0 TO 15 DO
                BEGIN
                  hi := 0;
                  lo := 0;
                  IF 2 * i <= k THEN hi := ORD (head[28 + 2 * i]);
                  IF 2 * i + 1 <= k THEN lo := ORD (head[29 + 2 * i]);
                  PutWord (14 + i, ORD4 (hi) * 256 + lo);
                END;
              IF Card (opStart) THEN
                BEGIN
                  playing := TRUE;
                  sent := 0;
                  endSent := FALSE;
                  state := stPlaying;
                  posMs := 0;
                  lenMs := HeadLong (24);
                END
              ELSE message := 'The sound card did not take this sound.';
            END;
        END;
      IF NOT playing THEN CloseSnd;
    END;
END;

{ as much of the sound as the card takes now, a piece at a time: true when some was taken }
FUNCTION Feed: BOOLEAN;
VAR err, turn: INTEGER;
    n, got, took: LONGINT;
    more, ok: BOOLEAN;
BEGIN
  Feed := FALSE;
  more := playing AND sndOpen;
  turn := 0;
  WHILE more DO
    BEGIN
      n := total - sent;
      IF n > chunk THEN n := chunk;
      IF n <= 0 THEN more := FALSE
      ELSE
        BEGIN
          READ_DATA (err, sndRef, ORD4 (@buf), n, got, absolute, headLen + sent);
          IF (err > 0) OR (got <= 0) THEN
            BEGIN
              total := sent;
              more := FALSE;
            END
          ELSE
            BEGIN
              ClearBlk;
              PutLong (0, ORD4 (@buf));
              PutLong (2, got);
              took := 0;
              IF Card (opWrite) THEN took := BlkLong (2);
              sent := sent + took;
              IF took > 0 THEN Feed := TRUE;
              IF took < got THEN more := FALSE;
              turn := turn + 1;
              IF turn >= turnMax THEN more := FALSE;
            END;
        END;
    END;
  IF playing AND (sent >= total) AND NOT endSent THEN
    BEGIN
      ClearBlk;
      endSent := Card (opEnd);
      CloseSnd;
    END;
END;

{ ---------------- drawing ---------------- }

PROCEDURE Say (x, y: INTEGER; s: Str255);
BEGIN
  MoveTo (x, y);
  DrawString (s);
END;

PROCEDURE CardLine (VAR s: Str255);
VAR t: Str255;
BEGIN
  IF slot = 0 THEN
    s := 'No Aurora68 sound card: it is part of Aurora68''s Lisa on a Raspberry Pi.'
  ELSE
    BEGIN
      NumStr (slot, t);
      s := CONCAT ('The sound card is in slot ', t);
      IF outKind = 1 THEN s := CONCAT (s, ' and plays on HDMI.')
      ELSE IF outKind = 2 THEN s := CONCAT (s, ' and plays on the headphone jack.')
      ELSE IF outKind = 3 THEN s := CONCAT (s, ' and plays into a file.')
      ELSE s := CONCAT (s, ' but has no output: no HDMI or jack sound, or mac.audio=off.');
    END;
END;

{ the line under the list: what plays, how far, and the volume }
PROCEDURE StatusStr (VAR s: Str255);
VAR t: Str255;
BEGIN
  IF message <> '' THEN s := message
  ELSE IF NOT playing THEN s := 'Stopped.'
  ELSE
    BEGIN
      IF state = stPaused THEN s := 'Paused: '
      ELSE IF state = stEnded THEN s := 'Played: '
      ELSE IF state = stError THEN s := 'The card could not play: '
      ELSE s := 'Playing: ';
      s := CONCAT (s, titles[current], '   ');
      TimeStr (posMs, t);
      s := CONCAT (s, t);
      IF lenMs > 0 THEN
        BEGIN
          TimeStr (lenMs, t);
          s := CONCAT (s, ' of ', t);
        END;
      IF kbits > 0 THEN
        BEGIN
          NumStr (kbits, t);
          s := CONCAT (s, '   ', t, ' kbit/s');
        END;
      IF sRate > 0 THEN
        BEGIN
          NumStr (sRate, t);
          s := CONCAT (s, '   ', t, ' Hz');
          IF sChans = 1 THEN s := CONCAT (s, ' mono') ELSE IF sChans = 2 THEN s := CONCAT (s, ' stereo');
        END;
    END;
  NumStr ((ORD4 (volume) * 100 + 128) DIV fullVol, t);
  s := CONCAT (s, '   volume ', t, '%');
END;

FUNCTION StatusTop: INTEGER;
BEGIN
  StatusTop := listTop + (nSnds + 1) * lineHigh;
END;

{ the status line and the bar under it }
PROCEDURE DrawStatus;
VAR r, bar: Rect;
    s: Str255;
    w: LONGINT;
    y: INTEGER;
BEGIN
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  r := myWindow^.portRect;
  y := StatusTop;
  SetRect (bar, r.left, y, r.right, y + 2 * lineHigh + 8);
  Plain;
  EraseRect (bar);
  StatusStr (s);
  Say (margin, y + lineBase, s);
  SetRect (bar, margin, y + lineHigh + 2, r.right - margin, y + lineHigh + 10);
  FrameRect (bar);
  IF playing AND (lenMs > 0) THEN
    BEGIN
      w := ORD4 (bar.right - bar.left - 2) * (posMs DIV 100) DIV (lenMs DIV 100 + 1);
      IF w > bar.right - bar.left - 2 THEN w := bar.right - bar.left - 2;
      IF w > 0 THEN
        BEGIN
          SetRect (bar, bar.left + 1, bar.top + 1, bar.left + 1 + w, bar.bottom - 1);
          Pair (cBlue, cWhite);
          PaintRect (bar);
          Plain;
        END;
    END;
  shownSec := posMs DIV 1000;
  shownSt := state;
END;

PROCEDURE DrawRow (n: INTEGER);
VAR r: Rect;
    s: Str255;
    y: INTEGER;
BEGIN
  r := myWindow^.portRect;
  y := listTop + (n - 1) * lineHigh;
  SetRect (r, r.left, y, r.right, y + lineHigh);
  Plain;
  EraseRect (r);
  IF (n = current) AND playing THEN Say (margin, y + lineBase, '>');
  Say (margin + 14, y + lineBase, titles[n]);
  IF lengths[n] > 0 THEN
    BEGIN
      TimeStr (lengths[n], s);
      Say (winWidth - 150, y + lineBase, s);
    END;
  KindStr (kinds[n], s);
  Say (winWidth - 100, y + lineBase, s);
  IF n = current THEN
    BEGIN
      InsetRect (r, margin DIV 2, 0);
      InvertRect (r);
    END;
END;

PROCEDURE DrawAll;
VAR s: Str255;
    i: INTEGER;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      Plain;
      EraseRect (myWindow^.portRect);
      CardLine (s);
      Say (margin, margin + lineBase, s);
      IF nSnds = 0 THEN
        BEGIN
          Say (margin, listTop + lineBase, 'There are no sounds on this disk.');
          Say (margin, listTop + lineBase + lineHigh, 'tools/lisa/mksnd.py makes them from MP3, FLAC, Ogg, WAV and AIFF');
          Say (margin, listTop + lineBase + 2 * lineHigh, 'files, and build-lisa-os.sh --sounds puts them beside this tool.');
        END
      ELSE
        BEGIN
          FOR i := 1 TO nSnds DO DrawRow (i);
          DrawStatus;
        END;
    END;
END;

PROCEDURE Measure;
VAR info: FontInfo;
    r: Rect;
    h: LONGINT;
    n: INTEGER;
BEGIN
  SetPort (myWindow);
  GetFontInfo (info);
  lineBase := info.ascent + 1;
  lineHigh := info.ascent + info.descent + info.leading + 3;
  listTop := margin + 2 * lineHigh;
  r := deskPort^.portRect;
  n := nSnds;
  IF n < 3 THEN n := 3;
  winWidth := 600;
  h := listTop + ORD4 (n + 4) * lineHigh + margin;
  IF winWidth > r.right - r.left - 40 THEN winWidth := r.right - r.left - 40;
  IF h > r.bottom - r.top - 60 THEN h := r.bottom - r.top - 60;
  winHigh := h;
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
  StartMenu (sndMenu, sndId, 'Sound');
  PutKeyed (sndMenu, 'Play', 'P');
  PutKeyed (sndMenu, 'Pause', 'R');
  PutKeyed (sndMenu, 'Stop', '.');
  PutBytes (sndMenu, '-', TRUE);
  PutKeyed (sndMenu, 'Next Sound', 'N');
  PutKeyed (sndMenu, 'Previous Sound', 'B');
  PutBytes (sndMenu, '-', TRUE);
  PutKeyed (sndMenu, 'Louder', 'U');
  PutKeyed (sndMenu, 'Softer', 'D');
  EndMenu (sndMenu);
  DisableItem (sndMenu, 4);
  DisableItem (sndMenu, 7);
  IF nSnds < 2 THEN
    BEGIN
      DisableItem (sndMenu, itNext);
      DisableItem (sndMenu, itPrev);
    END;
  IF (slot = 0) OR (nSnds = 0) THEN
    BEGIN
      DisableItem (sndMenu, itPlay);
      DisableItem (sndMenu, itPause);
      DisableItem (sndMenu, itStop);
    END;
END;

PROCEDURE ShowMarks;
BEGIN
  CheckItem (sndMenu, itPause, playing AND (state = stPaused));
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (sndMenu, 0);
  ShowMarks;
  DrawMenuBar;
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  InitCursor;
END;

PROCEDURE PlayNow (n: INTEGER);
BEGIN
  IF (slot > 0) AND (nSnds > 0) THEN
    BEGIN
      StartSnd (n);
      ShowMarks;
      DrawAll;
    END;
END;

PROCEDURE Pause;
VAR ok: BOOLEAN;
BEGIN
  IF playing THEN
    BEGIN
      { the card's own state follows when the Pi has carried the command out: the mark goes by what was asked }
      IF state = stPaused THEN
        BEGIN
          ok := Card (opResume);
          state := stPlaying;
        END
      ELSE
        BEGIN
          ok := Card (opPause);
          state := stPaused;
        END;
      ShowMarks;
      DrawStatus;
    END;
END;

PROCEDURE StopNow;
BEGIN
  StopSnd;
  ShowMarks;
  DrawAll;
END;

PROCEDURE Turn (by: INTEGER);
VAR n: INTEGER;
BEGIN
  IF nSnds > 1 THEN
    BEGIN
      n := current + by;
      IF n > nSnds THEN n := 1;
      IF n < 1 THEN n := nSnds;
      IF playing THEN PlayNow (n)
      ELSE
        BEGIN
          current := n;
          DrawAll;
        END;
    END;
END;

PROCEDURE Loudness (by: INTEGER);
BEGIN
  volume := volume + by;
  IF volume > fullVol THEN volume := fullVol;
  IF volume < 0 THEN volume := 0;
  SendVol;
  IF myWindow <> NIL THEN DrawStatus;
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
  StopSnd;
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
  ELSE IF menu = sndId THEN
    CASE item OF
      itPlay: PlayNow (current);
      itPause: Pause;
      itStop: StopNow;
      itNext: Turn (1);
      itPrev: Turn (-1);
      itLouder: Loudness (32);
      itSofter: Loudness (-32);
    END;
  HiliteMenu (0);
END;

{ the card asked how it goes; the row and the line drawn again when something there changed }
PROCEDURE Tick;
VAR was, fed: BOOLEAN;
BEGIN
  IF playing THEN
    BEGIN
      fed := Feed;
      was := state = stEnded;
      AskCard;
      IF myWindow <> NIL THEN
        IF (posMs DIV 1000 <> shownSec) OR (state <> shownSt) THEN DrawStatus;
      IF (state = stEnded) AND endSent AND NOT was THEN
        BEGIN
          { the next sound, as a record player goes on to the next track; after the last, silence }
          IF current < nSnds THEN StartSnd (current + 1)
          ELSE
            BEGIN
              StopSnd;
              message := 'Played to the end.';
            END;
          ShowMarks;
          DrawAll;
        END;
    END;
END;

{ ---------------- events ---------------- }

PROCEDURE DoKey (c: CHAR);
BEGIN
  IF (c = 'n') OR (c = 'N') THEN Turn (1)
  ELSE IF (c = 'b') OR (c = 'B') THEN Turn (-1)
  ELSE IF c = ' ' THEN Pause
  ELSE IF (c = 'p') OR (c = 'P') OR (c = CHR (13)) THEN PlayNow (current)
  ELSE IF c = '.' THEN StopNow
  ELSE IF (c = '+') OR (c = '=') THEN Loudness (32)
  ELSE IF c = '-' THEN Loudness (-32);
END;

{ a click on a sound's row plays it }
PROCEDURE DoClick (pt: Point);
VAR n: INTEGER;
BEGIN
  IF (nSnds > 0) AND (pt.v >= listTop) THEN
    BEGIN
      n := (pt.v - listTop) DIV lineHigh + 1;
      IF n <= nSnds THEN PlayNow (n);
    END;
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
        CountSnds;
        AskCard;
        Measure;
        FolderSize (myWindow, winWidth, winHigh, FALSE);
        DrawAll;
        IF myWindow = activeFolder THEN ShowMenus;
      END;
    fcClose, fcSuspend:
      BEGIN
        StopSnd;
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

PROCEDURE Nap;
VAR err: INTEGER;
    span: Timestmp_Interval;
    woke: Time_Rec;
BEGIN
  span.sec := 0;
  span.msec := 200;
  Delay_Time (err, span, woke);
END;

FUNCTION HeapOver (hz: THz; bytesNeeded: INTEGER): INTEGER;
BEGIN
  HeapOver := 0;        { the heap does not grow }
END;

PROCEDURE LastWishes { (environPtr: P_env_blk; excepDataPtr: P_ex_data) };
VAR err: INTEGER;
BEGIN
  IF NOT started THEN TellFiler (err, initFailed, internalError, NIL);
  StopSnd;
  ImDying;
END;

PROCEDURE Initialize;
VAR err: INTEGER;
    name: T_Ex_Name;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  myWindow := NIL;
  nSnds := 0;
  current := 1;
  playing := FALSE;
  sndOpen := FALSE;
  total := 0;
  sent := 0;
  endSent := FALSE;
  volume := 192;
  state := 0;
  sError := 0;
  posMs := 0;
  lenMs := 0;
  sRate := 0;
  sChans := 0;
  kbits := 0;
  outKind := 0;
  shownSec := -1;
  shownSt := -1;
  message := '';
  lineHigh := 12;
  lineBase := 9;
  listTop := 32;
  winWidth := 600;
  Sched_Class (err, TRUE);
  InitGraf (@thePort);
  OpenWm;
  name := 'SYS_TERMINATE';
  Declare_Excep_Hdl (err, name, @LastWishes);
  IF err <> 0 THEN HALT;
  SetPort (deskPort);
  InitHeap (@myHeap[0], @myHeap[heapSize], @HeapOver);
  there := A68There = 1;
  level := 0;
  slot := 0;
  colOk := FALSE;
  IF there THEN level := A68Call (regLevel, 0);
  IF level >= 8 THEN colOk := A68Call (regColour, 0) = 1;
  IF level >= 15 THEN slot := A68Call (regSound, 0);
  IF (slot < 1) OR (slot > 3) THEN slot := 0;
  CountSnds;
  BuildMenus;
  started := TRUE;
END;

BEGIN
  Initialize;
  { while a sound plays the card is fed between events, five times a second while another tool is in front,
    as the Clock ticks (docs/28-lisa.md section 95); with nothing playing the tool waits for its events }
  REPEAT
    IF (myWindow = NIL) OR NOT playing THEN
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
        Tick;
        IF ImActive THEN LetOthersRun ELSE Nap;
      END;
  UNTIL toldToDie;
  StopSnd;
END.
