{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68pic.pas - Aurora68 Pictures for the Lisa Office System (the Lisa name: A68/PIC.TEXT): shows the   }
{ pictures put on the disk beside it, in 256 colours where Aurora68's colour plane is, and dithered    }
{ black and white on any other Lisa.                                                                   }
{                                                                                                      }
{ Backstory (28 December 2026). The owner asked: "Create an app to show images. Let's use this         }
{ attached image as an example and use as many colours as we possibly can". The plane shows 256       }
{ colours at once (emu68/src/lisa/lisa_board.h, level 9): 0 to 15 fixed, 16 to 255 a palette a program }
{ may set. tools/lisa/mkpic.py makes a picture on the PC: 240 colours chosen for it beside the fixed    }
{ sixteen, each pixel one of the 256 (error-diffused), and a black and white copy (Atkinson's dither). }
{ The pictures go on the disk as tool 77's files pic1, pic2 and so on (build-lisa-os.sh --pictures).   }
{                                                                                                      }
{ A picture is drawn a band of rows at a time. The band's black and white bits are a bitmap off the    }
{ screen and its colours a byte a pixel beside them, both in a data segment of the tool's own; the     }
{ board is told which bitmap that is and where the bytes are (level 14, LISA_CALL_COLOUR_PIXELS, with  }
{ A68Pix), and one CopyBits then gives every pixel of the band its colour, clipped as LisaGraf clips.  }
{ Without the plane the same CopyBits shows the black and white copy.                                  }
{                                                                                                      }
{ A picture is shown at its own size, in the middle of the window, never made larger or smaller: a    }
{ CopyBits that stretched or shrank a band ended the tool (docs/28-lisa.md, section 94), so the build  }
{ makes each picture no larger than the desktop it is for.                                              }
{                                                                                                      }
{ The palette is every program's, so the picture's 240 colours are set while its window is the front   }
{ one and given back as a reset leaves them when it is not, as a colour Macintosh gave the front       }
{ window its colours. mkpic.py puts the picture's least used colours last, at 232 to 255, which the    }
{ Christmas Tree and Aurora68 Colours borrow for themselves.                                            }
{                                                                                                      }
{ What a tool owes the desktop is as in a68info.pas. Lisa Pascal reads the first eight characters of   }
{ a name: every name here differs within them. Built by tools/lisa/lisa-lpcc.sh (pic), or on the       }
{ Workshop by tools/lisa/lisa-a68tools.sh.                                                             }

PROGRAM A68Pic;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm;

CONST
  heapSize  = 3000;       { the menus' texts live here }
  menuRoom  = 240;
  fileId    = 1;
  picId     = 2;
  itNext    = 1;          { the Pictures menu's items }
  itPrev    = 2;
  itColour  = 4;
  regLevel  = 0;          { lisa_board.h: the information call's registers }
  regColour = 25;         { LISA_CALL_COLOUR, level 8: 1 if the plane is offered }
  regWide   = 26;         { LISA_CALL_COLOURS, level 9: written, fg + 256 * bg, codes 0 to 255 }
  regPalet  = 27;         { LISA_CALL_PALETTE, level 9: written, colour * 2^24 + $RRGGBB }
  regOn     = 29;         { LISA_CALL_COLOUR_ON, level 11: 2 when colour has been switched off }
  regPixels = 96;         { LISA_CALL_COLOUR_PIXELS, level 14: 1 if offered }
  cWhite    = 0;
  cBlack    = 1;
  headLen   = 1024;       { mkpic.py: the file's header }
  maxPic    = 99;
  bandBytes = 65536;      { the band's segment: room, its bits, its colours, room }
  bandRoom  = 64;         { bytes left free before the bits and after the colours: CopyBits reads a word on each
                            side of a row when it shifts it, and the word before the segment's first byte is
                            outside it (28 December 2026: the tool then stopped dead, docs/28 section 94) }
  ldsnFree  = 303;        { INFO_LDSN: nothing is bound to that number }
  margin    = 6;
  maxWide   = 1900;       { the window at most, before the screen's own size limits it }
  maxHigh   = 1000;

TYPE
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;
  HeadBuf  = PACKED ARRAY [0..1023] OF CHAR;

VAR
  asideName: Str255;      { the title File/Print's Set Aside names }
  myHeap    : ARRAY [0..heapSize] OF CHAR;
  myWindow  : WindowPtr;
  theEvent  : EventRecord;
  toldToDie : BOOLEAN;
  started   : BOOLEAN;
  fileMenu  : MenuInfo;
  picMenu   : MenuInfo;
  menuUsed  : INTEGER;
  there     : BOOLEAN;    { Aurora68's Lisa: A68Call may be made }
  offered   : BOOLEAN;    { and it offers the colour plane with pictures' colours (level 14) }
  level     : INTEGER;
  inColour  : BOOLEAN;    { Pictures: Draw in Colour }
  useCol    : BOOLEAN;    { the picture on the screen is in colour }
  palTaken  : BOOLEAN;    { palette 16 to 255 are the picture's }
  nPics     : INTEGER;    { the tool's files pic1 to picN are on the disk }
  current   : INTEGER;    { the one shown, 1 to nPics }
  loaded    : BOOLEAN;    { its header read and whole }
  head      : HeadBuf;
  picW      : INTEGER;
  picH      : INTEGER;
  rowBytes  : INTEGER;
  nColours  : INTEGER;
  picTitle  : Str255;
  bandBase  : LONGINT;    { the band's data segment; 0 none }
  bandRef   : INTEGER;
  bandSeg   : Pathname;
  block     : ARRAY [0..7] OF INTEGER;     { lisa_board.h, LISA_PIXELS_BLOCK: 16 bytes }
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  winWidth  : INTEGER;
  winHigh   : INTEGER;
  shownAt   : Rect;       { where the picture is drawn in the window }
  nextRow   : INTEGER;    { the picture's next band starts here; picH when it is all drawn }
  picRef    : INTEGER;    { the picture's file, open while it is drawn }
  picOpen   : BOOLEAN;

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;
FUNCTION A68Long (reg: INTEGER; value: LONGINT): INTEGER; EXTERNAL;
FUNCTION A68Pix (blk: LONGINT; doSet: INTEGER): INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

{ ---------------- colour ---------------- }

PROCEDURE Plain;
VAR r: INTEGER;
BEGIN
  IF useCol THEN r := A68Call (regWide - 32767 - 1, cBlack + cWhite * 256);
END;

{ palette colour c set to red, green and blue: c in the top byte. From 128 up c * 2^24 is past a LONGINT and is
  written as (c - 256) * 2^24, the same 32 bits; below 128 that would be past it the other way (the first build
  wrote it so for every colour, and the long multiply's overflow ended the tool as its window opened) }
PROCEDURE SetPal (c, red, grn, blu: INTEGER);
VAR r: INTEGER;
    top: LONGINT;
BEGIN
  IF c >= 128 THEN top := ORD4 (c - 256) * 16777216
  ELSE top := ORD4 (c) * 16777216;
  r := A68Long (regPalet - 32767 - 1, top + ORD4 (red) * 65536 + ORD4 (grn) * 256 + blu);
END;

FUNCTION LiveNow: BOOLEAN;
BEGIN
  LiveNow := TRUE;
  IF level >= 11 THEN
    IF A68Call (regOn, 0) = 2 THEN LiveNow := FALSE;
END;

PROCEDURE ChooseWay;
BEGIN
  useCol := offered AND inColour AND loaded;
  IF useCol THEN useCol := LiveNow;
END;

{ the picture's 240 colours into the palette, or the palette as a reset leaves it: 16 + 36 red + 6 green +
  blue a cube of six levels, 232 to 255 greys }
PROCEDURE Palette (take: BOOLEAN);
VAR c, k, p, g: INTEGER;
BEGIN
  IF offered AND (take <> palTaken) THEN
    BEGIN
      IF take THEN
        FOR c := 16 TO 255 DO
          BEGIN
            p := 64 + 3 * (c - 16);
            SetPal (c, ORD (head[p]), ORD (head[p + 1]), ORD (head[p + 2]));
          END
      ELSE
        BEGIN
          FOR c := 16 TO 231 DO
            BEGIN
              k := c - 16;
              SetPal (c, (k DIV 36) * 51, ((k DIV 6) MOD 6) * 51, (k MOD 6) * 51);
            END;
          FOR c := 232 TO 255 DO
            BEGIN
              g := 8 + 10 * (c - 232);
              SetPal (c, g, g, g);
            END;
        END;
      palTaken := take;
    END;
END;

{ the picture's colours taken while its window is the front one and it is drawn in colour }
PROCEDURE PalFront;
BEGIN
  IF myWindow <> NIL THEN
    Palette (useCol AND (myWindow = activeFolder))
  ELSE Palette (FALSE);
END;

{ ---------------- files ---------------- }

PROCEDURE NumStr (n: INTEGER; VAR s: Str255);
VAR d: STRING[1];
BEGIN
  s := '';
  d := ' ';
  REPEAT
    d[1] := CHR (ORD ('0') + n MOD 10);
    s := CONCAT (d, s);
    n := n DIV 10;
  UNTIL n = 0;
END;

PROCEDURE PicName (n: INTEGER; VAR name: Pathname);
VAR s: Str255;
BEGIN
  NumStr (n, s);
  name := CONCAT ('{T77}pic', s);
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

FUNCTION HeadWord (p: INTEGER): INTEGER;
BEGIN
  HeadWord := ORD (head[p]) * 256 + ORD (head[p + 1]);
END;

{ how many pictures there are: pic1, pic2 and on until one is missing }
PROCEDURE CountPics;
VAR name: Pathname;
    one: PACKED ARRAY [0..3] OF CHAR;
    more: BOOLEAN;
BEGIN
  nPics := 0;
  more := TRUE;
  WHILE more AND (nPics < maxPic) DO
    BEGIN
      PicName (nPics + 1, name);
      IF ReadAt (name, ORD4 (@one), 4, 0) = 4 THEN nPics := nPics + 1
      ELSE more := FALSE;
    END;
END;

{ picture n's header; loaded when it is one this tool reads }
PROCEDURE LoadPic (n: INTEGER);
VAR name: Pathname;
    i, k: INTEGER;
BEGIN
  loaded := FALSE;
  picTitle := '';
  IF (n >= 1) AND (n <= nPics) THEN
    BEGIN
      PicName (n, name);
      IF ReadAt (name, ORD4 (@head), headLen, 0) = headLen THEN
        IF (head[0] = 'A') AND (head[1] = '6') AND (head[2] = '8') AND (head[3] = 'P') THEN
          BEGIN
            picW := HeadWord (6);
            picH := HeadWord (8);
            rowBytes := HeadWord (10);
            nColours := HeadWord (48);
            loaded := (HeadWord (4) = 1) AND (picW > 0) AND (picH > 0) AND (rowBytes >= (picW + 7) DIV 8);
            IF loaded THEN loaded := ORD4 (rowBytes) + picW <= bandBytes - 2 * bandRoom;
            k := ORD (head[16]);
            IF k > 31 THEN k := 31;
            FOR i := 1 TO k DO picTitle := CONCAT (picTitle, COPY (' ', 1, 1));
            FOR i := 1 TO k DO picTitle[i] := head[16 + i];
          END;
    END;
  current := n;
  ChooseWay;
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

{ the band's data segment, named for this process: one a program left behind when it ended is taken away first }
PROCEDURE MakeBand;
VAR err, ldsn: INTEGER;
    ptr: LONGINT;
BEGIN
  bandBase := 0;
  bandSeg := 'A68Pic';
  AddHex (My_ID, bandSeg);
  KILL_DATASEG (err, bandSeg);
  ldsn := FreeLdsn;
  IF ldsn <> 0 THEN
    BEGIN
      MAKE_DATASEG (err, bandSeg, bandBytes, bandBytes, bandRef, ptr, ldsn, ds_private);
      IF err <= 0 THEN bandBase := ptr;
    END;
END;

PROCEDURE FreeBand;
VAR err: INTEGER;
BEGIN
  IF bandBase <> 0 THEN
    BEGIN
      CLOSE_DATASEG (err, bandRef);
      KILL_DATASEG (err, bandSeg);
      bandBase := 0;
    END;
END;

{ ---------------- drawing ---------------- }

PROCEDURE PutLong (i: INTEGER; v: LONGINT);
BEGIN
  block[i] := v DIV 65536;
  v := v MOD 65536;
  IF v > 32767 THEN v := v - 65536;
  block[i + 1] := v;
END;

{ where the picture goes in the window: in its middle, or from the top left when it is larger than the window }
PROCEDURE PlaceIt;
VAR availW, availH: INTEGER;
    r: Rect;
BEGIN
  r := myWindow^.portRect;
  availW := r.right - r.left - 2 * margin;
  availH := r.bottom - r.top - lineHigh - 2 * margin;
  shownAt.left := r.left + margin;
  shownAt.top := r.top + lineHigh + margin;
  IF availW > picW THEN shownAt.left := shownAt.left + (availW - picW) DIV 2;
  IF availH > picH THEN shownAt.top := shownAt.top + (availH - picH) DIV 2;
  shownAt.right := shownAt.left + picW;
  shownAt.bottom := shownAt.top + picH;
END;

{ the picture is drawn a band at a time from the main loop, between events, as the Mandelbrot draws its rows
  (28 December 2026: at first it was drawn all at once in answer to the desktop's opening the window) }
PROCEDURE StopPic;
VAR err, r: INTEGER;
BEGIN
  IF picOpen THEN
    BEGIN
      CLOSE_OBJECT (err, picRef);
      picOpen := FALSE;
    END;
  IF useCol THEN r := A68Pix (0, 0);
  nextRow := picH;
END;

{ a picture that could not be read says so, with the Operating System's error number }
PROCEDURE ReadFail (what: Str255; err: INTEGER);
VAR s: Str255;
BEGIN
  NumStr (err, s);
  MoveTo (shownAt.left, shownAt.top + lineBase);
  DrawString (CONCAT ('This picture could not be ', what, ' (error ', s, ').'));
END;

PROCEDURE StartPic;
VAR name: Pathname;
    err: INTEGER;
BEGIN
  StopPic;
  PicName (current, name);
  OPEN (err, name, picRef, [dread]);
  IF err <= 0 THEN
    BEGIN
      picOpen := TRUE;
      nextRow := 0;
    END
  ELSE ReadFail ('opened', err);
END;

{ the next band: its bits and colours read into the segment, the board told, one copy }
PROCEDURE OneBand;
VAR err, band, top, n, r: INTEGER;
    got, bitsAt, colsAt: LONGINT;
    src: BitMap;
    from, onto: Rect;
    ok: BOOLEAN;
BEGIN
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  band := (bandBytes - 2 * bandRoom) DIV (rowBytes + picW);
  top := nextRow;
  n := band;
  IF top + n > picH THEN n := picH - top;
  bitsAt := headLen + ORD4 (top) * rowBytes;
  READ_DATA (err, picRef, bandBase + bandRoom, ORD4 (n) * rowBytes, got, absolute, bitsAt);
  ok := err <= 0;
  IF ok AND useCol THEN
    BEGIN
      colsAt := headLen + ORD4 (picH) * rowBytes + ORD4 (top) * picW;
      READ_DATA (err, picRef, bandBase + bandRoom + ORD4 (n) * rowBytes, ORD4 (n) * picW, got, absolute, colsAt);
      ok := err <= 0;
    END;
  IF ok THEN
    BEGIN
      src.baseAddr := POINTER (bandBase + bandRoom);
      src.rowBytes := rowBytes;
      SetRect (src.bounds, 0, top, picW, top + n);
      IF useCol THEN
        BEGIN
          PutLong (0, bandBase + bandRoom);
          block[2] := top;
          block[3] := 0;
          block[4] := top + n;
          block[5] := picW;
          PutLong (6, bandBase + bandRoom + ORD4 (n) * rowBytes);
          r := A68Pix (ORD4 (@block), 1);
        END;
      SetRect (from, 0, top, picW, top + n);
      SetRect (onto, shownAt.left, shownAt.top + top, shownAt.right, shownAt.top + top + n);
      CopyBits (src, myWindow^.portBits, from, onto, srcCopy, NIL);
      nextRow := top + n;
    END;
  IF NOT ok THEN ReadFail ('read', err);
  IF (NOT ok) OR (nextRow >= picH) THEN StopPic;
END;

PROCEDURE Say (y: INTEGER; s: Str255);
BEGIN
  MoveTo (margin, y);
  DrawString (s);
END;

{ the line above the picture: its title, which of how many, and its size }
PROCEDURE Caption;
VAR s, t: Str255;
BEGIN
  s := picTitle;
  IF nPics > 1 THEN
    BEGIN
      NumStr (current, t);
      s := CONCAT (s, '   ', t, ' of ');
      NumStr (nPics, t);
      s := CONCAT (s, t);
    END;
  NumStr (picW, t);
  s := CONCAT (s, '   ', t, ' by ');
  NumStr (picH, t);
  s := CONCAT (s, t);
  IF useCol THEN
    BEGIN
      NumStr (nColours, t);
      s := CONCAT (s, ', ', t, ' colours');
    END;
  Say (lineBase + 2, s);
END;

PROCEDURE DrawAll;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      StopPic;
      ChooseWay;
      Plain;
      EraseRect (myWindow^.portRect);
      IF nPics = 0 THEN
        BEGIN
          Say (lineBase + 4, 'There are no pictures on this disk.');
          Say (lineBase + 4 + lineHigh, 'tools/lisa/mkpic.py makes them from JPEG, PNG and PPM files, and');
          Say (lineBase + 4 + 2 * lineHigh, 'build-lisa-os.sh --pictures puts them beside this tool.');
        END
      ELSE IF NOT loaded THEN
        Say (lineBase + 4, 'This picture cannot be read: make it again with tools/lisa/mkpic.py.')
      ELSE IF bandBase = 0 THEN
        Say (lineBase + 4, 'There is not enough memory for a picture.')
      ELSE
        BEGIN
          PalFront;
          Caption;
          PlaceIt;
          StartPic;
        END;
    END;
END;

PROCEDURE Measure;
VAR info: FontInfo;
    r: Rect;
    w, h: LONGINT;
BEGIN
  SetPort (myWindow);
  GetFontInfo (info);
  lineBase := info.ascent + 1;
  lineHigh := info.ascent + info.descent + info.leading + 3;
  r := deskPort^.portRect;
  w := 400;
  h := 120;
  IF loaded THEN
    BEGIN
      w := picW + 2 * margin;
      h := picH + lineHigh + 2 * margin;
    END;
  IF w > maxWide THEN w := maxWide;
  IF h > maxHigh THEN h := maxHigh;
  IF w > r.right - r.left - 40 THEN w := r.right - r.left - 40;
  IF h > r.bottom - r.top - 60 THEN h := r.bottom - r.top - 60;
  winWidth := w;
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
  StartMenu (picMenu, picId, 'Pictures');
  PutKeyed (picMenu, 'Next Picture', 'N');
  PutKeyed (picMenu, 'Previous Picture', 'P');
  PutBytes (picMenu, '-', TRUE);
  PutKeyed (picMenu, 'Draw in Colour', 'K');
  EndMenu (picMenu);
  DisableItem (picMenu, 3);
  IF nPics < 2 THEN
    BEGIN
      DisableItem (picMenu, itNext);
      DisableItem (picMenu, itPrev);
    END;
  IF NOT offered THEN DisableItem (picMenu, itColour);
END;

PROCEDURE ShowMarks;
BEGIN
  CheckItem (picMenu, itColour, inColour AND offered);
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (picMenu, 0);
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

{ another picture: the palette given back first, so that the new one's colours are set as it is drawn }
PROCEDURE Turn (by: INTEGER);
VAR n: INTEGER;
BEGIN
  IF nPics > 1 THEN
    BEGIN
      n := current + by;
      IF n > nPics THEN n := 1;
      IF n < 1 THEN n := nPics;
      StopPic;
      Palette (FALSE);
      LoadPic (n);
      Redraw;
    END;
END;

PROCEDURE SwapColour;
BEGIN
  IF offered THEN
    BEGIN
      inColour := NOT inColour;
      ShowMarks;
      ChooseWay;
      PalFront;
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
  StopPic;
  Palette (FALSE);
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
  ELSE IF menu = picId THEN
    CASE item OF
      itNext: Turn (1);
      itPrev: Turn (-1);
      itColour: SwapColour;
    END;
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

PROCEDURE DoKey (c: CHAR);
BEGIN
  IF (c = 'n') OR (c = 'N') OR (c = ' ') THEN Turn (1)
  ELSE IF (c = 'p') OR (c = 'P') THEN Turn (-1)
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
        CountPics;
        LoadPic (1);
        Measure;
        FolderSize (myWindow, winWidth, winHigh, FALSE);
        DrawAll;
        IF myWindow = activeFolder THEN ShowMenus;
      END;
    fcClose, fcSuspend:
      BEGIN
        StopPic;
        Palette (FALSE);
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
        IF myWindow <> NIL THEN
          BEGIN
            ShowMenus;
            ChooseWay;
            Palette (useCol);
          END;
      END;
    folderDeactivate:
      BEGIN
        Palette (FALSE);
        GiveControl (theEvent);
      END;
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
  StopPic;
  Palette (FALSE);
  FreeBand;
  ImDying;
END;

PROCEDURE Initialize;
VAR err: INTEGER;
    name: T_Ex_Name;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  myWindow := NIL;
  inColour := TRUE;
  palTaken := FALSE;
  useCol := FALSE;
  loaded := FALSE;
  nPics := 0;
  current := 1;
  picW := 0;
  picH := 0;
  nextRow := 0;
  picOpen := FALSE;
  bandBase := 0;
  lineHigh := 12;
  lineBase := 9;
  Sched_Class (err, TRUE);
  InitGraf (@thePort);
  OpenWm;
  name := 'SYS_TERMINATE';
  Declare_Excep_Hdl (err, name, @LastWishes);
  IF err <> 0 THEN HALT;
  SetPort (deskPort);
  InitHeap (@myHeap[0], @myHeap[heapSize], @HeapOver);
  there := A68There = 1;
  offered := FALSE;
  level := 0;
  IF there THEN level := A68Call (regLevel, 0);
  IF level >= 14 THEN offered := A68Call (regPixels, 0) = 1;
  MakeBand;
  CountPics;
  BuildMenus;
  started := TRUE;
END;

BEGIN
  Initialize;
  { a band between events only while the tool is the active one, as the Mandelbrot does; while active it does
    not wait in GetEvent but lets the others run when it has nothing to draw, as the Mandelbrot does too
    (docs/28-lisa.md section 94) }
  REPEAT
    IF ImActive THEN
      BEGIN
        IF EventAvail THEN
          BEGIN
            GetEvent (theEvent);
            DoEvent;
          END
        ELSE IF picOpen AND (myWindow <> NIL) THEN OneBand
        ELSE LetOthersRun;
      END
    ELSE
      BEGIN
        GetEvent (theEvent);
        DoEvent;
      END;
  UNTIL toldToDie;
  StopPic;
  Palette (FALSE);
  FreeBand;
END.
