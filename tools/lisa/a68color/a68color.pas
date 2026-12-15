{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68color.pas - Aurora68 Colours for the Lisa Office System (the Lisa name: A68/COLR.TEXT): a window   }
{ drawn in LisaGraf's eight colours, which a Lisa has always had in its GrafPort and never shown.     }
{                                                                                                      }
{ Backstory (15 December 2026). The owner asked how colour could be added to Lisa OS "without breaking }
{ any existing software", and then for a prototype. LisaGraf was given colour in 1983: a GrafPort has  }
{ fgColor and bkColor, ForeColor and BackColor set them, and eight constants name them, from           }
{ whiteColor to blueColor; the Lisa printed with them (a colour ribbon) and showed black and white.    }
{ The screen stays one bit a pixel here too. Aurora68 keeps a colour plane beside it, a pair of colours }
{ for each pixel (emu68/src/lisa/lisa_board.h, LISA_CALL_COLOUR), and this tool tells it the pair it    }
{ is about to draw with, through the information call, each time it calls ForeColor and BackColor: the  }
{ pixels that change take that pair, and the tool sets black on white again when it has drawn. A Lisa   }
{ program that never asks is drawn as it always was; on a real Lisa (A68There is 0) this tool draws the }
{ same picture in black and white and says why.                                                         }
{                                                                                                      }
{ What the drawing shows, and the plane's rules it keeps to (docs/28-lisa.md, section 58): a pixel       }
{ takes the pair set while it changes, so a shape painted over another is erased first, with a call    }
{ between, or its pixels already black would keep the colour under them; a colour behind text is       }
{ painted black and erased with that colour as the plane's background (Backdrop), since erasing white  }
{ to white changes nothing. LisaGraf's own BackColor stays white (see Pair).                           }
{                                                                                                      }
{ Later the same day the owner asked for "the original apple logo on the screen in the original        }
{ colours" as a demonstration. Colours, Six Stripes draws our own shape for it (two ovals, a bite and a  }
{ leaf, drawn here and nowhere taken from) in six stripes: green, yellow, orange, red, purple and blue,   }
{ as we remember them from 1977 to 1998, not checked against any source. Six is more than LisaGraf's    }
{ eight hold, so it takes palette colours 250 to 255 (level 9, LISA_CALL_PALETTE, through A68Long) and   }
{ gives them back, grey as a reset leaves them, when the view changes or the window goes. Below level 9  }
{ the stripes are the nearest of the eight; on a real Lisa, one black shape.                           }
{                                                                                                      }
{ What a tool owes the desktop is as in a68info.pas. Lisa Pascal reads the first eight characters of   }
{ a name: every name here differs within them. Built by tools/lisa/lisa-lpcc.sh (colour), or on the     }
{ Workshop by tools/lisa/lisa-a68tools.sh.                                                             }

PROGRAM A68Color;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm;

CONST
  heapSize  = 3000;       { the menus' texts and the leaf's polygon live here }
  menuRoom  = 240;
  winWidth  = 534;
  cellWide  = 64;         { a swatch and the gap after it }
  swatchH   = 34;
  leftEdge  = 12;
  fileId    = 1;
  colourId  = 2;
  regLevel  = 0;          { lisa_board.h: the information call's registers }
  regColour = 25;         { LISA_CALL_COLOUR, level 8: 1 if the plane is offered; written, the pair }
  regWide   = 26;         { LISA_CALL_COLOURS, level 9: written, fg + 256 * bg, codes 0 to 255 }
  regPalet  = 27;         { LISA_CALL_PALETTE, level 9: written, colour * 2^24 + $RRGGBB }
  firstPal  = 250;        { the six colours Six Stripes borrows }
  viewEight = 0;
  viewSix   = 1;
  cWhite    = 0;          { the plane's codes, LisaGraf's colours in the order of their constants }
  cBlack    = 1;
  cYellow   = 2;
  cMagenta  = 3;
  cRed      = 4;
  cCyan     = 5;
  cGreen    = 6;
  cBlue     = 7;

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
  colMenu   : MenuInfo;
  menuUsed  : INTEGER;
  graf      : ARRAY [0..7] OF LONGINT;    { LisaGraf's constant for each code }
  there     : BOOLEAN;    { Aurora68's Lisa: A68Call may be made }
  offered   : BOOLEAN;    { and it offers the colour plane }
  inColour  : BOOLEAN;    { Colours: Draw in Colour }
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  winHigh   : INTEGER;
  swTop     : INTEGER;    { the swatches }
  wheelTop  : INTEGER;    { the wheel and the rings }
  bannerTop : INTEGER;
  noteTop   : INTEGER;    { the line across the foot of the window }
  level     : INTEGER;    { the information call's level, 0 when not there }
  view      : INTEGER;    { viewEight or viewSix }
  borrowed  : BOOLEAN;    { palette colours 250 to 255 hold the stripes }
  stripeRGB : ARRAY [0..5] OF LONGINT;
  stripeOld : ARRAY [0..5] OF INTEGER;  { the nearest of LisaGraf's eight, below level 9 }

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;
FUNCTION A68Long (reg: INTEGER; value: LONGINT): INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

{ ---------------- colour ---------------- }

{ the pair the next drawing is in: LisaGraf's own foreground, and Aurora68's plane told both. LisaGraf on a
  one-bit screen draws every colour but white as black, the background colour too: an erase in yellow would set
  the bits, not clear them. So LisaGraf's background stays white, and the background colour goes to the plane
  alone, which shows it where the bits are clear }
PROCEDURE Pair (fg, bg: INTEGER);
VAR r: INTEGER;
BEGIN
  ForeColor (graf[fg]);
  BackColor (graf[cWhite]);
  IF offered AND inColour THEN r := A68Call (regColour - 32767 - 1, fg + 16 * bg);
END;

PROCEDURE Plain;
BEGIN
  Pair (cBlack, cWhite);
END;

{ a pair from all 256 codes (level 9): foreground fg on white }
PROCEDURE PairWide (fg: INTEGER);
VAR r: INTEGER;
BEGIN
  ForeColor (graf[cBlack]);
  BackColor (graf[cWhite]);
  IF offered AND inColour THEN r := A68Call (regWide - 32767 - 1, fg);
END;

{ palette colours 250 to 255 set to the stripes, or given back as a reset leaves them (greys, 8 + 10 n for
  the nth after 232). Colour * 2^24 is written as (colour - 256) * 2^24, which is the same 32 bits }
PROCEDURE Borrow (take: BOOLEAN);
VAR i, r: INTEGER;
    v: LONGINT;
BEGIN
  IF offered AND (level >= 9) AND (take <> borrowed) THEN
    BEGIN
      FOR i := 0 TO 5 DO
        BEGIN
          IF take THEN v := stripeRGB[i]
          ELSE v := (8 + 10 * (firstPal + i - 232)) * 65793;
          r := A68Long (regPalet - 32767 - 1, (firstPal + i - 256) * 16777216 + v);
        END;
      borrowed := take;
    END;
END;

{ the pair for stripe i }
PROCEDURE Stripe (i: INTEGER);
BEGIN
  IF level >= 9 THEN PairWide (firstPal + i) ELSE Pair (stripeOld[i], cWhite);
END;

{ a colour behind what is drawn next in r: painted black in black on white, then erased in black on the colour, so
  that every pixel of r changes while the colour is set }
PROCEDURE Backdrop (VAR r: Rect; bg: INTEGER);
BEGIN
  Plain;
  PaintRect (r);
  Pair (cBlack, bg);
  EraseRect (r);
  Plain;
END;

{ an oval painted in a colour over what is there: erased first, so that its pixels change }
PROCEDURE PaintIn (VAR r: Rect; c: INTEGER);
BEGIN
  Plain;
  EraseOval (r);
  Pair (c, cWhite);
  PaintOval (r);
  Plain;
END;

PROCEDURE ColWord (c: INTEGER; VAR s: LineStr);
BEGIN
  CASE c OF
    cWhite: s := 'White';
    cBlack: s := 'Black';
    cYellow: s := 'Yellow';
    cMagenta: s := 'Magenta';
    cRed: s := 'Red';
    cCyan: s := 'Cyan';
    cGreen: s := 'Green';
    cBlue: s := 'Blue';
  END;
END;

{ ---------------- the drawing ---------------- }

PROCEDURE Middle (s: LineStr; x, wide, y: INTEGER);
BEGIN
  MoveTo (x + (wide - StringWidth (s)) DIV 2, y);
  DrawString (s);
END;

{ the eight colours, a swatch and its name each }
PROCEDURE Swatches;
VAR i: INTEGER;
    r: Rect;
    s: LineStr;
BEGIN
  FOR i := 0 TO 7 DO
    BEGIN
      SetRect (r, leftEdge + i * cellWide, swTop, leftEdge + i * cellWide + cellWide - 10, swTop + swatchH);
      Pair (i, cWhite);
      PaintRect (r);
      Plain;
      FrameRect (r);
      ColWord (i, s);
      IF i <> cWhite THEN Pair (i, cWhite);
      Middle (s, r.left, cellWide - 10, swTop + swatchH + lineBase + 2);
      Plain;
    END;
END;

{ a wheel of the eight, an eighth of the round each, and three rings over one another }
PROCEDURE Wheel;
VAR i: INTEGER;
    r: Rect;
BEGIN
  SetRect (r, leftEdge + 8, wheelTop, leftEdge + 8 + 150, wheelTop + 100);
  FOR i := 0 TO 7 DO
    BEGIN
      Pair (i, cWhite);
      PaintArc (r, i * 45, 45);
    END;
  Plain;
  FrameOval (r);
  SetRect (r, 210, wheelTop + 4, 310, wheelTop + 70);
  PaintIn (r, cRed);
  OffsetRect (r, 54, 0);
  PaintIn (r, cGreen);
  OffsetRect (r, -27, 30);
  PaintIn (r, cBlue);
  SetRect (r, 400, wheelTop + 8, 510, wheelTop + 92);
  Backdrop (r, cCyan);
  InsetRect (r, 22, 16);
  PaintIn (r, cYellow);
  InsetRect (r, 18, 14);
  PaintIn (r, cMagenta);
END;

PROCEDURE Banner;
VAR r: Rect;
BEGIN
  SetRect (r, leftEdge, bannerTop, winWidth - leftEdge, bannerTop + lineHigh + 8);
  Backdrop (r, cYellow);
  Pair (cBlue, cYellow);
  TextFace ([bold]);
  Middle ('Colour from the Lisa''s own ForeColor and BackColor', r.left, r.right - r.left, r.top + 4 + lineBase);
  TextFace ([]);
  Plain;
END;

{ Six Stripes: our own shape, two ovals side by side with a bite and a leaf, each stripe painted through a clip
  of its rows, so that its pixels change while its colour is set; the name and the colour beside it }
PROCEDURE SixStripes;
VAR i, x0, y0: INTEGER;
    left, right, bite, band: Rect;
    leaf: PolyHandle;
    s: LineStr;
BEGIN
  x0 := leftEdge + 40;
  y0 := swTop + 30;
  SetRect (left, x0, y0 + 2, x0 + 104, y0 + 120);
  SetRect (right, x0 + 62, y0 + 2, x0 + 166, y0 + 120);
  SetRect (bite, x0 + 142, y0 + 28, x0 + 198, y0 + 70);
  HideCursor;
  FOR i := 0 TO 5 DO
    BEGIN
      SetRect (band, x0, y0 + 20 * i, x0 + 166, y0 + 20 * i + 20);
      ClipRect (band);
      Stripe (i);
      PaintOval (left);
      PaintOval (right);
    END;
  ClipRect (myWindow^.portRect);
  Plain;
  EraseOval (bite);
  leaf := OpenPoly;
  MoveTo (x0 + 80, y0 + 2);
  LineTo (x0 + 84, y0 - 12);
  LineTo (x0 + 96, y0 - 24);
  LineTo (x0 + 114, y0 - 30);
  LineTo (x0 + 108, y0 - 16);
  LineTo (x0 + 94, y0 - 4);
  LineTo (x0 + 80, y0 + 2);
  ClosePoly;
  Stripe (0);
  PaintPoly (leaf);
  Plain;
  KillPoly (leaf);
  FOR i := 0 TO 5 DO
    BEGIN
      CASE i OF
        0: s := 'Green    $61BB46';
        1: s := 'Yellow   $FDB827';
        2: s := 'Orange   $F5821F';
        3: s := 'Red      $E03A3E';
        4: s := 'Purple   $963D97';
        5: s := 'Blue     $009DDC';
      END;
      Stripe (i);
      MoveTo (x0 + 240, y0 + 20 * i + 6 + lineBase);
      DrawString (s);
    END;
  Plain;
  ShowCursor;
END;

PROCEDURE DrawNote;
VAR s: LineStr;
    r: Rect;
BEGIN
  SetRect (r, 0, noteTop, winWidth, winHigh);
  EraseRect (r);
  IF NOT there THEN s := 'A Lisa as Apple made it shows black and white: the colours need Aurora68.'
  ELSE IF NOT offered THEN s := 'This Aurora68 has no colour plane (lisa.colour=off): black and white.'
  ELSE IF NOT inColour THEN s := 'Drawn in black and white: Draw in Colour is off.'
  ELSE IF view = viewSix THEN
    BEGIN
      IF level >= 9 THEN s := 'Six of the 256: palette colours 250 to 255, given back when you leave.'
      ELSE s := 'This Aurora68 has eight colours (level 8): the nearest of them.';
    END
  ELSE s := 'Any program can do this: one call with each ForeColor and BackColor.';
  MoveTo (leftEdge, noteTop + lineBase);
  DrawString (s);
END;

PROCEDURE DrawAll;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      Plain;
      PaintRect (myWindow^.portRect);     { every pixel changes, so that none keeps the other view's colours }
      EraseRect (myWindow^.portRect);
      TextFace ([bold]);
      MoveTo (leftEdge, 4 + lineBase);
      IF view = viewSix THEN DrawString ('Six stripes, a homage') ELSE DrawString ('LisaGraf''s eight colours');
      TextFace ([]);
      IF view = viewSix THEN
        BEGIN
          Borrow (inColour);
          SixStripes;
        END
      ELSE
        BEGIN
          Borrow (FALSE);
          Swatches;
          Wheel;
          Banner;
        END;
      DrawNote;
      Plain;
    END;
END;

PROCEDURE Measure;
VAR info: FontInfo;
BEGIN
  SetPort (myWindow);
  GetFontInfo (info);
  lineBase := info.ascent + 1;
  lineHigh := info.ascent + info.descent + info.leading + 1;
  swTop := lineHigh + 10;
  wheelTop := swTop + swatchH + lineHigh + 12;
  bannerTop := wheelTop + 108;
  noteTop := bannerTop + lineHigh + 16;
  winHigh := noteTop + lineHigh + 4;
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
  StartMenu (colMenu, colourId, 'Colours');
  PutKeyed (colMenu, 'Draw in Colour', 'K');
  PutKeyed (colMenu, 'Draw Again', 'D');
  PutBytes (colMenu, '-', TRUE);
  PutKeyed (colMenu, 'Eight Colours', 'E');
  PutKeyed (colMenu, 'Six Stripes', 'S');
  EndMenu (colMenu);
  IF NOT offered THEN DisableItem (colMenu, 1);
  DisableItem (colMenu, 3);
END;

PROCEDURE ShowMarks;
BEGIN
  CheckItem (colMenu, 1, inColour AND offered);
  CheckItem (colMenu, 4, view = viewEight);
  CheckItem (colMenu, 5, view = viewSix);
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (colMenu, 0);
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
  inColour := NOT inColour;
  ShowMarks;
  Redraw;
END;

PROCEDURE SetView (v: INTEGER);
BEGIN
  view := v;
  ShowMarks;
  Redraw;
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
  ELSE IF menu = colourId THEN
    CASE item OF
      1: SwapColour;
      2: Redraw;
      4: SetView (viewEight);
      5: SetView (viewSix);
    END;
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

PROCEDURE DoKey (c: CHAR);
BEGIN
  IF (c = 'k') OR (c = 'K') THEN
    BEGIN
      IF offered THEN SwapColour;
    END
  ELSE IF (c = 'd') OR (c = 'D') THEN Redraw
  ELSE IF (c = 'e') OR (c = 'E') THEN SetView (viewEight)
  ELSE IF (c = 's') OR (c = 'S') THEN SetView (viewSix);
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

PROCEDURE Initialize;
VAR err: INTEGER;
    name: T_Ex_Name;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  myWindow := NIL;
  inColour := TRUE;
  graf[cWhite] := 30;     { whiteColor .. blueColor, as LisaGraf numbers them }
  graf[cBlack] := 33;
  graf[cYellow] := 69;
  graf[cMagenta] := 137;
  graf[cRed] := 205;
  graf[cCyan] := 273;
  graf[cGreen] := 341;
  graf[cBlue] := 409;
  Sched_Class (err, TRUE);
  InitGraf (@thePort);
  OpenWm;
  name := 'SYS_TERMINATE';
  Declare_Excep_Hdl (err, name, @LastWishes);
  IF err <> 0 THEN HALT;
  SetPort (deskPort);
  InitHeap (@myHeap[0], @myHeap[heapSize], @HeapOver);
  view := viewEight;
  borrowed := FALSE;
  stripeRGB[0] := 6404934;      { $61BB46 }
  stripeRGB[1] := 16627751;     { $FDB827 }
  stripeRGB[2] := 16089631;     { $F5821F }
  stripeRGB[3] := 14694974;     { $E03A3E }
  stripeRGB[4] := 9846167;      { $963D97 }
  stripeRGB[5] := 40412;        { $009DDC }
  stripeOld[0] := cGreen;
  stripeOld[1] := cYellow;
  stripeOld[2] := cRed;
  stripeOld[3] := cRed;
  stripeOld[4] := cMagenta;
  stripeOld[5] := cCyan;
  there := A68There = 1;
  offered := FALSE;
  level := 0;
  IF there THEN level := A68Call (regLevel, 0);
  IF level >= 8 THEN offered := A68Call (regColour, 0) = 1;
  BuildMenus;
  started := TRUE;
END;

BEGIN
  Initialize;
  REPEAT
    GetEvent (theEvent);
    DoEvent;
  UNTIL toldToDie;
END.
