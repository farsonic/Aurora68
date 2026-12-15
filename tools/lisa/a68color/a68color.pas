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
  heapSize  = 3000;       { the menus' texts live here }
  menuRoom  = 240;
  winWidth  = 534;
  cellWide  = 64;         { a swatch and the gap after it }
  swatchH   = 34;
  leftEdge  = 12;
  fileId    = 1;
  colourId  = 2;
  regLevel  = 0;          { lisa_board.h: the information call's registers }
  regColour = 25;         { LISA_CALL_COLOUR, level 8: 1 if the plane is offered; written, the pair }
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

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;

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

PROCEDURE DrawNote;
VAR s: LineStr;
    r: Rect;
BEGIN
  SetRect (r, 0, noteTop, winWidth, winHigh);
  EraseRect (r);
  IF NOT there THEN s := 'A Lisa as Apple made it shows black and white: the colours need Aurora68.'
  ELSE IF NOT offered THEN s := 'This Aurora68 has no colour plane (lisa.colour=off): black and white.'
  ELSE IF NOT inColour THEN s := 'Drawn in black and white: Draw in Colour is off.'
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
      EraseRect (myWindow^.portRect);
      TextFace ([bold]);
      MoveTo (leftEdge, 4 + lineBase);
      DrawString ('LisaGraf''s eight colours');
      TextFace ([]);
      Swatches;
      Wheel;
      Banner;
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
  EndMenu (colMenu);
  IF NOT offered THEN DisableItem (colMenu, 1);
END;

PROCEDURE ShowMarks;
BEGIN
  CheckItem (colMenu, 1, inColour AND offered);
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
  ELSE IF (c = 'd') OR (c = 'D') THEN Redraw;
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
  there := A68There = 1;
  offered := FALSE;
  IF there THEN
    IF A68Call (regLevel, 0) >= 8 THEN offered := A68Call (regColour, 0) = 1;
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
