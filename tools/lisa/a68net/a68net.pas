{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68net.pas - Aurora68's network terminal for the Lisa Office System (the Lisa name: A68/NET.TEXT):   }
{ a window of 24 lines of 80 characters that is the screen and keyboard of the Lisa's network card.    }
{                                                                                                      }
{ Backstory (14 December 2026). The owner asked for "a basic TCP stack based on Riptide working in     }
{ this system, telnet, ping etc." Riptide, the owner's own TCP/IP stack, is too much for a 68000 and   }
{ Lisa OS's segments, so it runs as a network card's own program on the Pi's ARM, as the cards of the  }
{ Lisa's time ran their protocols on a processor of their own (emu68/src/lisa/lisacard.h tells it in   }
{ full). This program is the Lisa's side and knows nothing of networks: it loads the card's program    }
{ through the native call, then takes turns with it. Each turn hands the card what was typed, in an    }
{ exchange block in this program's memory, and shows the bytes the card left there. The prompt, the    }
{ commands (ping, telnet and the rest) and their words all come from the card.                         }
{                                                                                                      }
{ The screen is a glass teletype in the Lisa's 15-pitch type: return, line feed, backspace, tab and    }
{ form feed (clear) are obeyed, printable characters are shown, the rest is dropped. A Lisa has no     }
{ Control key: the Apple key with a letter sends that control character, and Apple-period stops the    }
{ card's running command. The card is given turns while this window is the active one.                 }
{                                                                                                      }
{ Lisa Pascal reads the first eight characters of a name: every name here differs within them.         }
{ Built on the Workshop by tools/lisa/lisa-a68tools.sh. What a tool owes the desktop is as in          }
{ a68info.pas.                                                                                         }

PROGRAM A68Net;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm, International;

CONST
  heapSize  = 3000;       { the menus' texts live here }
  menuRoom  = 240;
  nCols     = 80;
  nRows     = 24;
  lastRow   = 23;
  scrBytes  = 1920;       { nCols times nRows }
  leftEdge  = 4;
  topEdge   = 4;
  keyMax    = 64;
  maxTurns  = 4;          { turns in one pass of the event loop }
  fileId    = 1;
  netId     = 2;

  regNative = 16;
  regCard   = 19;

  natMagic  = $4136384E;
  opLoad    = 1;
  opCall    = 2;
  opFree    = 3;
  opResume  = 4;
  asks      = 1;          { the native call's answer while the card waits for its next turn }

  cbMagic   = $4C4E4554;  { 'LNET' }
  cbVersn   = 1;
  cbBytes   = 7264;
  selRun    = 1;
  romAddr   = -1500774400;  { $A68C0000 as a signed number: lisacard.h's LISACARD_ROM }
  endNow    = 1;

TYPE
  LineStr  = STRING[100];
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;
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
  { the exchange block, emu68/src/lisa/lisacard.h's struct lisacard_block field for field }
  CardBlk  = RECORD
               magic   : LONGINT;
               version : INTEGER;
               tFlags  : INTEGER;
               cols    : INTEGER;
               rows    : INTEGER;
               inLen   : INTEGER;
               hFlags  : INTEGER;
               hwAddr  : PACKED ARRAY [0..5] OF CHAR;
               rxLen   : INTEGER;
               cFlags  : INTEGER;
               outLen  : INTEGER;
               txLen   : INTEGER;
               unused  : INTEGER;
               keysIn  : PACKED ARRAY [0..63] OF CHAR;
               bytesOut: PACKED ARRAY [0..1023] OF CHAR;
               framesIn: PACKED ARRAY [0..3071] OF CHAR;
               framesTx: PACKED ARRAY [0..3071] OF CHAR;
             END;

VAR
  asideName: Str255;      { the title File/Print's Set Aside names }
  myHeap    : ARRAY [0..heapSize] OF CHAR;
  scr       : PACKED ARRAY [0..scrBytes] OF CHAR;
  dirty     : ARRAY [0..lastRow] OF BOOLEAN;
  myWindow  : WindowPtr;
  theEvent  : EventRecord;
  toldToDie : BOOLEAN;
  started   : BOOLEAN;
  fileMenu  : MenuInfo;
  netMenu   : MenuInfo;
  menuUsed  : INTEGER;
  nat       : NatBlock;
  cb        : CardBlk;
  there     : BOOLEAN;    { Aurora68's Lisa: A68Call and A68Nativ may be made (a68call.asm, A68There) }
  cardOn    : BOOLEAN;    { the card's program runs and waits for its next turn }
  cardHand  : LONGINT;    { its handle, 0 not loaded }
  curRow    : INTEGER;
  curCol    : INTEGER;    { nCols: the line is full, the next character starts a new one }
  topRow    : INTEGER;    { which of the rows in scr is the screen's first }
  anyDirty  : BOOLEAN;
  keyBuf    : PACKED ARRAY [0..keyMax] OF CHAR;
  keyCount  : INTEGER;
  breakNow  : BOOLEAN;
  everOpen  : BOOLEAN;
  cellWide  : INTEGER;
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  winWide   : INTEGER;
  winHigh   : INTEGER;

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;
FUNCTION A68Nativ (block: LONGINT): INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

{ ---------------- the screen's characters ---------------- }

FUNCTION Place (row, col: INTEGER): INTEGER;
BEGIN
  Place := ((topRow + row) MOD nRows) * nCols + col;
END;

PROCEDURE WipeRow (row: INTEGER);
VAR i, at: INTEGER;
BEGIN
  at := Place (row, 0);
  FOR i := 0 TO nCols - 1 DO scr[at + i] := ' ';
  dirty[row] := TRUE;
  anyDirty := TRUE;
END;

PROCEDURE ClearScr;
VAR i: INTEGER;
BEGIN
  topRow := 0;
  FOR i := 0 TO lastRow DO WipeRow (i);
  curRow := 0;
  curCol := 0;
END;

PROCEDURE NewLine;
VAR i: INTEGER;
BEGIN
  IF curRow < lastRow THEN curRow := curRow + 1
  ELSE
    BEGIN
      { the first row becomes the last, emptied: every row has moved }
      topRow := (topRow + 1) MOD nRows;
      WipeRow (lastRow);
      FOR i := 0 TO lastRow DO dirty[i] := TRUE;
    END;
END;

PROCEDURE TermOut (c: CHAR);
VAR n: INTEGER;
BEGIN
  n := ORD (c);
  dirty[curRow] := TRUE;        { the cursor leaves it }
  anyDirty := TRUE;
  IF n = 13 THEN curCol := 0
  ELSE IF n = 10 THEN NewLine
  ELSE IF n = 8 THEN
    BEGIN
      IF curCol > 0 THEN curCol := curCol - 1;
    END
  ELSE IF n = 12 THEN ClearScr
  ELSE IF n = 9 THEN
    BEGIN
      curCol := (curCol DIV 8 + 1) * 8;
      IF curCol > nCols - 1 THEN curCol := nCols - 1;
    END
  ELSE IF (n >= 32) AND (n <= 126) THEN
    BEGIN
      IF curCol >= nCols THEN
        BEGIN
          curCol := 0;
          NewLine;
        END;
      scr[Place (curRow, curCol)] := c;
      curCol := curCol + 1;
    END;
  dirty[curRow] := TRUE;
END;

{ words of this program's own, on a line of their own }
PROCEDURE Say (s: LineStr);
VAR i: INTEGER;
BEGIN
  IF curCol > 0 THEN
    BEGIN
      TermOut (CHR (13));
      TermOut (CHR (10));
    END;
  FOR i := 1 TO LENGTH (s) DO TermOut (s[i]);
  TermOut (CHR (13));
  TermOut (CHR (10));
END;

PROCEDURE AddNum (VAR s: LineStr; n: LONGINT);
VAR d: ARRAY [1..12] OF CHAR;
    k: INTEGER;
BEGIN
  IF n < 0 THEN
    BEGIN
      s := CONCAT (s, '-');
      n := -n;
    END;
  k := 0;
  REPEAT
    k := k + 1;
    d[k] := CHR (ORD ('0') + n MOD 10);
    n := n DIV 10;
  UNTIL n = 0;
  WHILE k > 0 DO
    BEGIN
      s := CONCAT (s, ' ');
      s[LENGTH (s)] := d[k];
      k := k - 1;
    END;
END;

{ ---------------- the window ---------------- }

{$R-}
PROCEDURE DrawRow (row: INTEGER);
VAR s: LineStr;
    i, n, at: INTEGER;
    r: Rect;
BEGIN
  at := Place (row, 0);
  n := nCols;
  WHILE (n > 0) AND (scr[at + n - 1] = ' ') DO n := n - 1;
  FOR i := 1 TO n DO s[i] := scr[at + i - 1];
  s[0] := CHR (n);
  SetRect (r, 0, topEdge + row * lineHigh, winWide, topEdge + (row + 1) * lineHigh);
  EraseRect (r);
  IF n > 0 THEN
    BEGIN
      MoveTo (leftEdge, topEdge + row * lineHigh + lineBase);
      DrawString (s);
    END;
  dirty[row] := FALSE;
END;
{$R+}

{ the rows that changed, and the cursor }
PROCEDURE Repaint;
VAR i, col: INTEGER;
    r: Rect;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      TextFont (p15Tile);
      FOR i := 0 TO lastRow DO
        IF dirty[i] THEN
          BEGIN
            DrawRow (i);
            IF i = curRow THEN
              BEGIN
                col := curCol;
                IF col > nCols - 1 THEN col := nCols - 1;
                SetRect (r, leftEdge + col * cellWide, topEdge + i * lineHigh,
                         leftEdge + (col + 1) * cellWide, topEdge + (i + 1) * lineHigh);
                InvertRect (r);
              END;
          END;
      anyDirty := FALSE;
    END;
END;

PROCEDURE DrawAll;
VAR i: INTEGER;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      EraseRect (myWindow^.portRect);
      FOR i := 0 TO lastRow DO dirty[i] := TRUE;
      Repaint;
    END;
END;

PROCEDURE Measure;
VAR info: FontInfo;
BEGIN
  SetPort (myWindow);
  TextFont (p15Tile);
  GetFontInfo (info);
  cellWide := CharWidth ('M');
  IF cellWide < 4 THEN cellWide := 6;
  lineBase := info.ascent;
  lineHigh := info.ascent + info.descent + info.leading;
  IF lineHigh < 6 THEN lineHigh := 8;
  winWide := leftEdge * 2 + nCols * cellWide;
  winHigh := topEdge * 2 + nRows * lineHigh;
END;

{ ---------------- the card ---------------- }

{ 14 December 2026, for real Lisas: A68Call is an instruction only Aurora68's Lisa has, and Lisa OS ends a }
{ program that runs it anywhere else. A68There says which Lisa this is; on another one every register     }
{ reads 0, the card is never started, and the window says why.                                             }
FUNCTION Reg (r: INTEGER): INTEGER;
BEGIN
  IF there THEN Reg := A68Call (r, 0) ELSE Reg := 0;
END;

{ what the terminal writes in the block before a turn }
PROCEDURE FillTurn;
VAR i: INTEGER;
BEGIN
  cb.magic := cbMagic;
  cb.version := cbVersn;
  cb.tFlags := 0;
  IF breakNow THEN cb.tFlags := 1;
  breakNow := FALSE;
  cb.cols := nCols;
  cb.rows := nRows;
  FOR i := 0 TO keyCount - 1 DO cb.keysIn[i] := keyBuf[i];
  cb.inLen := keyCount;
  keyCount := 0;
  cb.outLen := 0;
  cb.cFlags := 0;
END;

{ the answer to a CALL or a RESUME: the card's bytes shown, or the card gone }
PROCEDURE AfterTurn (err: INTEGER);
VAR i, n: INTEGER;
    s: LineStr;
BEGIN
  IF err = asks THEN
    BEGIN
      n := cb.outLen;
      IF n > 1024 THEN n := 1024;
      FOR i := 0 TO n - 1 DO TermOut (cb.bytesOut[i]);
    END
  ELSE
    BEGIN
      cardOn := FALSE;
      IF err = 0 THEN Say ('The network card''s program has ended.')
      ELSE
        BEGIN
          s := 'The network card''s program was stopped by the Pi (';
          AddNum (s, err);
          s := CONCAT (s, ').');
          Say (s);
        END;
      Say ('Network > Start the Card Again starts it afresh.');
    END;
END;

PROCEDURE CardShut;
VAR err: INTEGER;
BEGIN
  IF cardOn THEN
    BEGIN
      nat.magic := natMagic;
      nat.op := opResume;
      nat.handle := cardHand;
      nat.arg[0] := endNow;
      err := A68Nativ (ORD4 (@nat));
      cardOn := FALSE;
    END;
  IF cardHand <> 0 THEN
    BEGIN
      nat.magic := natMagic;
      nat.op := opFree;
      nat.handle := cardHand;
      err := A68Nativ (ORD4 (@nat));
      cardHand := 0;
    END;
END;

PROCEDURE CardOpen;
VAR err: INTEGER;
    s: LineStr;
BEGIN
  CardShut;
  IF NOT there THEN
    BEGIN
      Say ('No network card: this Lisa is not Aurora68''s.');
      Say ('The card is a program on a Raspberry Pi; a Lisa of its own has none.');
    END
  ELSE IF Reg (regNative) <> 1 THEN
    Say ('No network card: this computer does not run programs on a Pi''s ARM.')
  ELSE IF NOT ODD (Reg (regCard)) THEN
    BEGIN
      Say ('No network card: its program is not here.');
      Say ('On the Pi it is the file lisa-net.a68 on the SD card, from Riptide.');
    END
  ELSE
    BEGIN
      nat.magic := natMagic;
      nat.op := opLoad;
      nat.handle := 0;
      nat.arg[0] := romAddr;
      nat.arg[1] := 0;
      err := A68Nativ (ORD4 (@nat));
      IF err <> 0 THEN
        BEGIN
          s := 'The network card''s program could not be loaded (';
          AddNum (s, err);
          s := CONCAT (s, ').');
          Say (s);
        END
      ELSE
        BEGIN
          cardHand := nat.handle;
          FillTurn;
          nat.magic := natMagic;
          nat.op := opCall;
          nat.handle := cardHand;
          nat.sel := selRun;
          nat.arg[0] := ORD4 (@cb);
          nat.arg[1] := cbBytes;
          cardOn := TRUE;
          AfterTurn (A68Nativ (ORD4 (@nat)));
        END;
    END;
  IF anyDirty THEN Repaint;
END;

PROCEDURE CardTurn;
VAR rounds: INTEGER;
    more: BOOLEAN;
BEGIN
  rounds := 0;
  REPEAT
    FillTurn;
    nat.magic := natMagic;
    nat.op := opResume;
    nat.handle := cardHand;
    nat.arg[0] := 0;
    AfterTurn (A68Nativ (ORD4 (@nat)));
    rounds := rounds + 1;
    more := cardOn AND (ODD (cb.cFlags) OR ODD (cb.hFlags DIV 4));
  UNTIL (NOT more) OR (rounds >= maxTurns);
  IF anyDirty THEN Repaint;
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
  StartMenu (netMenu, netId, 'Network');
  PutKeyed (netMenu, 'Stop the Command', '.');
  PutBytes (netMenu, 'Clear the Window', TRUE);
  PutBytes (netMenu, 'Start the Card Again', TRUE);
  EndMenu (netMenu);
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (netMenu, 0);
  DrawMenuBar;
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  InitCursor;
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
  ELSE IF menu = netId THEN
    CASE item OF
      1: breakNow := TRUE;
      2: BEGIN
           ClearScr;
           keyBuf[0] := CHR (13);       { a fresh prompt from the card }
           keyCount := 1;
           IF NOT cardOn THEN Repaint;
         END;
      3: CardOpen;
    END;
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

PROCEDURE AddKey (c: CHAR);
BEGIN
  IF keyCount < keyMax THEN
    BEGIN
      keyBuf[keyCount] := c;
      keyCount := keyCount + 1;
    END;
END;

PROCEDURE DoKey (c: CHAR; apple: BOOLEAN);
VAR n: INTEGER;
BEGIN
  n := ORD (c);
  IF apple THEN
    BEGIN
      IF c = '.' THEN breakNow := TRUE
      ELSE IF (n >= 97) AND (n <= 122) THEN AddKey (CHR (n - 96))       { a to z }
      ELSE IF (n >= 64) AND (n <= 95) THEN AddKey (CHR (n - 64));       { @ A to Z [ \ ] ^ _ }
    END
  ELSE IF n < 128 THEN AddKey (c);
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
        FolderSize (myWindow, winWide, winHigh, FALSE);
        DrawAll;
        IF myWindow = activeFolder THEN ShowMenus;
        IF NOT everOpen THEN
          BEGIN
            everOpen := TRUE;
            CardOpen;
          END;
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
          { Apple-period is the Network menu's Stop the Command; the other Apple keys are the far end's
            control characters and go to DoKey }
          menu := 0;
          IF theEvent.appleKey THEN MenuKey (theEvent.ascii, menu, item);
          IF menu <> 0 THEN DoMenu (menu, item)
          ELSE DoKey (theEvent.ascii, theEvent.appleKey);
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
      breakNow := TRUE;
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
  CardShut;
  IF NOT started THEN TellFiler (err, initFailed, internalError, NIL);
  ImDying;
END;

PROCEDURE Initialize;
VAR err: INTEGER;
    name: T_Ex_Name;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  everOpen := FALSE;
  myWindow := NIL;
  cardOn := FALSE;
  cardHand := 0;
  there := A68There = 1;
  keyCount := 0;
  breakNow := FALSE;
  cellWide := 6;
  lineHigh := 8;
  lineBase := 6;
  winWide := 488;
  winHigh := 200;
  ClearScr;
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
        ELSE IF cardOn AND (myWindow <> NIL) THEN
          BEGIN
            CardTurn;
            LetOthersRun;
          END
        ELSE LetOthersRun;
      END
    ELSE
      BEGIN
        GetEvent (theEvent);
        DoEvent;
      END;
  UNTIL toldToDie;
END.
