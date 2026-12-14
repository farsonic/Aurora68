{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68info.pas - Aurora68's tool for the Lisa Office System (the Lisa name: A68/INFO.TEXT): a window    }
{ that shows the CPU, its speed, the memory, the computer the Lisa is running on and what the ProFile  }
{ has done, and that sets the CPU's speed from a row of boxes, a menu or the keys 1, 2, 4, 8 and F.    }
{                                                                                                      }
{ Backstory (14 December 2026). The owner had Lisa OS starting on a Raspberry Pi 3 with 8 MB, from the }
{ kernel built from source, and asked for "a Lisa Application that shows us information about the CPU, }
{ Memory etc.", then that it "slow/speed up the CPU", then that it be on the start-up disk. A Lisa has  }
{ nowhere to ask such things, so the machine answers them itself through A68Call (a68call.asm,         }
{ emu68/src/lisa/lisa_board.h). The speeds are the ones the Pi's own speed panel (F12) offers.         }
{                                                                                                      }
{ The tool is written for this project. What a tool owes the desktop is in the notes of the Office     }
{ System's FilerComm unit: open the window manager, take the window the desktop made when it says so,  }
{ answer when it asks for the window to be closed, and say goodbye in the handler for the end of the   }
{ process. The menus are made in memory in the form the Menus unit keeps them in (a title, then each   }
{ item's text and three bytes for its key, its mark and its style, then an empty item), so the tool    }
{ needs no file of its own beside its program.                                                         }
{                                                                                                      }
{ Lisa Pascal reads the first eight characters of a name: every name here differs within them.         }
{ Built on the Workshop by tools/lisa/lisa-a68info.sh.                                                 }

PROGRAM A68Info;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm, International;

CONST
  heapSize  = 3000;       { the menus' two texts live here }
  menuRoom  = 240;
  nLines    = 8;
  nSpeeds   = 5;
  leftEdge  = 12;
  valueAt   = 112;
  winWidth  = 490;
  fileId    = 1;
  speedId   = 2;

  { A68Call's registers (lisa_board.h) }
  regLevel  = 0;
  regCpu    = 1;
  regSpeed  = 2;
  regWanted = 3;
  regRam    = 4;
  regWide   = 5;
  regHost   = 6;
  regBusy   = 8;
  regSecs   = 9;
  regReads  = 11;
  regPuts   = 13;
  regName   = 32;
  regVers   = 64;

TYPE
  LineStr  = STRING[100];
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;

VAR
  myHeap    : ARRAY [0..heapSize] OF CHAR;
  myWindow  : WindowPtr;
  theEvent  : EventRecord;
  toldToDie : BOOLEAN;
  started   : BOOLEAN;
  fileMenu  : MenuInfo;
  speedMenu : MenuInfo;
  menuUsed  : INTEGER;
  shown     : ARRAY [1..nLines] OF LineStr;
  speedBox  : ARRAY [1..nSpeeds] OF Rect;
  speedVal  : ARRAY [1..nSpeeds] OF INTEGER;
  speedNam  : ARRAY [1..nSpeeds] OF STRING[12];
  boxLit    : INTEGER;        { the box shown as chosen, 0 for none }
  lastSecs  : LONGINT;
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  winHigh   : INTEGER;

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

{ ---------------- the machine's registers ---------------- }

FUNCTION Reg (r: INTEGER): LONGINT;
VAR v: LONGINT;
BEGIN
  v := A68Call (r, 0);
  IF v < 0 THEN v := v + 65536;
  Reg := v;
END;

FUNCTION Reg2 (r: INTEGER): LONGINT;
BEGIN
  Reg2 := Reg (r) + Reg (r + 1) * 65536;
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

PROCEDURE MakeLine (n: INTEGER; VAR s: LineStr);
VAR err: INTEGER;
    a, b: LONGINT;
    swap, data, code, most: LONGINT;
BEGIN
  s := '';
  CASE n OF
    1: BEGIN
         AddText (s, 'Motorola ');
         AddNum (s, 68000 + Reg (regCpu), 1);
       END;
    2: BEGIN
         a := Reg (regSpeed);
         IF a = 16 THEN AddText (s, 'a Lisa''s own, 5 MHz')
         ELSE
           BEGIN
             AddTimes (s, a);
             AddText (s, ' times a Lisa''s, ');
             b := a * 5094 DIV 1600;        { tenths of a MHz }
             AddNum (s, b DIV 10, 1);
             AddChar (s, '.');
             AddNum (s, b MOD 10, 1);
             AddText (s, ' MHz');
           END;
         IF Reg (regWanted) = 0 THEN AddText (s, ': as fast as it goes');
       END;
    3: BEGIN
         a := Reg (regRam);
         IF a MOD 8 = 0 THEN
           BEGIN
             AddNum (s, a DIV 8, 1);
             AddText (s, ' megabytes');
           END
         ELSE
           BEGIN
             AddNum (s, a * 128, 1);
             AddText (s, ' K');
           END;
         IF a > 16 THEN
           IF Reg (regWide) = 1 THEN AddText (s, ', all of it in use by Lisa OS')
           ELSE AddText (s, ', of which Lisa OS uses 2');
       END;
    4: BEGIN
         Mem_Info (err, swap, data, code, most);
         IF err = 0 THEN
           BEGIN
             AddNum (s, swap DIV 1024, 1);
             AddText (s, ' K for programs and their data');
           END
         ELSE AddText (s, 'not known');
       END;
    5: BEGIN
         AddHost (s, regName);
         IF LENGTH (s) = 0 THEN AddText (s, 'not known');
       END;
    6: BEGIN
         AddHost (s, regVers);
         a := Reg (regBusy);
         IF a <= 100 THEN
           BEGIN
             AddText (s, ', busy ');
             AddNum (s, a, 1);
             AddText (s, ' per cent');
           END;
       END;
    7: BEGIN
         AddNum (s, Reg2 (regReads), 1);
         AddText (s, ' blocks read, ');
         AddNum (s, Reg2 (regPuts), 1);
         AddText (s, ' written');
       END;
    8: BEGIN
         a := Reg2 (regSecs);
         AddNum (s, a DIV 3600, 1);
         AddChar (s, ':');
         AddNum (s, a MOD 3600 DIV 60, 2);
         AddChar (s, ':');
         AddNum (s, a MOD 60, 2);
       END;
  END;
END;

PROCEDURE LineName (n: INTEGER; VAR s: LineStr);
BEGIN
  CASE n OF
    1: s := 'Processor';
    2: s := 'Speed';
    3: s := 'Memory';
    4: s := 'Free';
    5: s := 'Running on';
    6: s := 'Aurora68';
    7: s := 'ProFile';
    8: s := 'Switched on';
  END;
END;

{ ---------------- the window ---------------- }

FUNCTION BoxChosen: INTEGER;
VAR i, found: INTEGER;
    wanted: LONGINT;
BEGIN
  wanted := Reg (regWanted);
  found := 0;
  FOR i := 1 TO nSpeeds DO
    IF speedVal[i] = wanted THEN found := i;
  BoxChosen := found;
END;

PROCEDURE DrawBoxes (all: BOOLEAN);
VAR i, now: INTEGER;
    r: Rect;
BEGIN
  now := BoxChosen;
  IF all THEN
    BEGIN
      MoveTo (leftEdge, speedBox[1].bottom - 5);
      DrawString ('Set the speed');
      FOR i := 1 TO nSpeeds DO
        BEGIN
          r := speedBox[i];
          EraseRect (r);
          FrameRect (r);
          MoveTo ((r.left + r.right - StringWidth (speedNam[i])) DIV 2, r.bottom - 5);
          DrawString (speedNam[i]);
        END;
      boxLit := 0;
    END;
  IF now <> boxLit THEN
    BEGIN
      FOR i := 1 TO nSpeeds DO
        IF (i = now) OR (i = boxLit) THEN
          BEGIN
            r := speedBox[i];
            InsetRect (r, 1, 1);
            InvertRect (r);
          END;
      FOR i := 1 TO nSpeeds DO CheckItem (speedMenu, i, i = now);
      boxLit := now;
    END;
END;

PROCEDURE DrawAll (all: BOOLEAN);
VAR i, y: INTEGER;
    s: LineStr;
    r: Rect;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      IF all THEN EraseRect (myWindow^.portRect);
      FOR i := 1 TO nLines DO
        BEGIN
          y := 6 + (i - 1) * lineHigh;
          IF all THEN
            BEGIN
              LineName (i, s);
              MoveTo (leftEdge, y + lineBase);
              DrawString (s);
            END;
          MakeLine (i, s);
          IF all OR (s <> shown[i]) THEN
            BEGIN
              SetRect (r, valueAt, y, winWidth, y + lineHigh);
              EraseRect (r);
              MoveTo (valueAt, y + lineBase);
              DrawString (s);
              shown[i] := s;
            END;
        END;
      DrawBoxes (all);
      lastSecs := Reg2 (regSecs);
    END;
END;

{ the sizes that follow from the window's font, and the window's own size }
PROCEDURE Measure;
VAR info: FontInfo;
    i, x, y, wide: INTEGER;
BEGIN
  SetPort (myWindow);
  GetFontInfo (info);
  lineBase := info.ascent + 1;
  lineHigh := info.ascent + info.descent + info.leading + 3;
  y := 6 + nLines * lineHigh + 8;
  x := valueAt;
  FOR i := 1 TO nSpeeds DO
    BEGIN
      wide := StringWidth (speedNam[i]) + 20;
      SetRect (speedBox[i], x, y, x + wide, y + lineHigh + 6);
      x := x + wide + 8;
    END;
  winHigh := y + lineHigh + 6 + 10;
END;

{ ---------------- the speed ---------------- }

PROCEDURE SetSpeed (which: INTEGER);
VAR tries: LONGINT;
    old: INTEGER;
BEGIN
  IF (which >= 1) AND (which <= nSpeeds) THEN
    BEGIN
      { bit 15 with the register's number: write it }
      old := A68Call (regWanted - 32767 - 1, speedVal[which]);
      { the machine takes it between two of its own steps: a moment }
      tries := 0;
      REPEAT
        tries := tries + 1;
      UNTIL (Reg (regWanted) = speedVal[which]) OR (tries > 30000);
      DrawAll (FALSE);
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
  PutBytes (fileMenu, 'Set Aside', TRUE);
  EndMenu (fileMenu);
  StartMenu (speedMenu, speedId, 'Speed');
  PutBytes (speedMenu, 'A Lisa''s own speed, 5 MHz', TRUE);
  PutBytes (speedMenu, '2 times a Lisa''s', TRUE);
  PutBytes (speedMenu, '4 times a Lisa''s', TRUE);
  PutBytes (speedMenu, '8 times a Lisa''s', TRUE);
  PutBytes (speedMenu, 'As fast as it goes', TRUE);
  EndMenu (speedMenu);
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (speedMenu, 0);
  DrawMenuBar;
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  InitCursor;
END;

PROCEDURE DoMenu (menu, item: INTEGER);
BEGIN
  IF menu = fileId THEN
    BEGIN
      IF item = 1 THEN DoFilingCmd (cmdClose);
    END
  ELSE IF menu = speedId THEN SetSpeed (item);
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

PROCEDURE DoClick (pt: Point);
VAR i, hit: INTEGER;
BEGIN
  hit := 0;
  FOR i := 1 TO nSpeeds DO
    IF PtInRect (pt, speedBox[i]) THEN hit := i;
  IF hit <> 0 THEN SetSpeed (hit);
END;

PROCEDURE DoKey (c: CHAR);
BEGIN
  IF c = '1' THEN SetSpeed (1)
  ELSE IF c = '2' THEN SetSpeed (2)
  ELSE IF c = '4' THEN SetSpeed (3)
  ELSE IF c = '8' THEN SetSpeed (4)
  ELSE IF (c = 'f') OR (c = 'F') THEN SetSpeed (5);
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
        Measure;
        FolderSize (myWindow, winWidth, winHigh, FALSE);
        DrawAll (TRUE);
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
        END
      ELSE IF (theEvent.who = myWindow) AND (myWindow <> NIL) THEN DoClick (theEvent.where);
    keyDown:
      IF myWindow <> NIL THEN DoKey (theEvent.ascii);
    filerEvent:
      DoFiler;
    folderActivate:
      BEGIN
        TakeControl (theEvent, FALSE, FALSE);
        IF myWindow <> NIL THEN
          BEGIN
            ShowMenus;
            DrawAll (FALSE);
          END;
      END;
    folderDeactivate:
      GiveControl (theEvent);
    folderUpdate:
      BEGIN
        BeginUpdate (theEvent.who);
        IF theEvent.who = myWindow THEN DrawAll (TRUE);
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
VAR err, i: INTEGER;
    name: T_Ex_Name;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  myWindow := NIL;
  boxLit := 0;
  lastSecs := -1;
  FOR i := 1 TO nLines DO shown[i] := '';
  speedVal[1] := 16;   speedNam[1] := '1 x';
  speedVal[2] := 32;   speedNam[2] := '2 x';
  speedVal[3] := 64;   speedNam[3] := '4 x';
  speedVal[4] := 128;  speedNam[4] := '8 x';
  speedVal[5] := 0;    speedNam[5] := 'Fastest';
  Sched_Class (err, TRUE);
  InitGraf (@thePort);
  OpenWm;
  name := 'SYS_TERMINATE';
  Declare_Excep_Hdl (err, name, @LastWishes);
  IF err <> 0 THEN HALT;
  SetPort (deskPort);
  InitHeap (@myHeap[0], @myHeap[heapSize], @HeapOver);
  BuildMenus;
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
        ELSE
          BEGIN
            IF myWindow <> NIL THEN
              IF Reg2 (regSecs) <> lastSecs THEN DrawAll (FALSE);
            LetOthersRun;
          END;
      END
    ELSE
      BEGIN
        GetEvent (theEvent);
        DoEvent;
      END;
  UNTIL toldToDie;
END.
