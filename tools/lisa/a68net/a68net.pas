{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68net.pas - Aurora68's network tool for the Lisa Office System (the Lisa name: A68/NET.TEXT): a      }
{ window of 24 lines of 80 characters with a command line of its own: ping and ping6, telnet, lookup   }
{ and the network's addresses.                                                                         }
{                                                                                                      }
{ Backstory. 14 December 2026: the owner asked for "a basic TCP stack based on Riptide working in this  }
{ system, telnet, ping etc." Riptide runs as a network card's own program on the Pi's ARM              }
{ (emu68/src/lisa/lisacard.h), and this window was first that card's terminal: every command and word  }
{ came from the card. 15 December 2026: the owner asked for a standard way for Lisa programs to use     }
{ TCP/IP (Riptide's docs/LISATCP.md), and then that the kernel carry it and that this tool's ping and   }
{ telnet move onto it. So the commands are now this program's own, written in Pascal on the LisaTCP     }
{ unit (tools/lisa/lisatcp): the card is a provider any number of Lisa programs share, and this is one  }
{ of them, the way a program for a real or an FPGA Lisa with another card would be written. ping6       }
{ pings over IPv6 only.                                                                                }
{ The same day, for the owner's SLIP to "a linux machine with serial interface": the serial command     }
{ (and Network's Serial Line Settings, which puts it on the command line to be edited) keeps the       }
{ settings of LisaTCP's serial line in the file LisaTCP.slip beside LisaTCP.n68, and starts the        }
{ network again with them; see the LisaTCP unit, LtSlRead.                                             }
{                                                                                                      }
{ The screen is a glass teletype in the Lisa's 15-pitch type: return, line feed, backspace, tab and    }
{ form feed (clear) are obeyed, printable characters are shown, the rest is dropped; a telnet server's  }
{ option offers are answered as a plain terminal's. A Lisa has no                                      }
{ Control key: in a telnet session the Apple key with a letter sends that control character. Apple-     }
{ period stops a ping or a lookup and ends a telnet session. The network is looked after while this    }
{ window is the active one; NetWait sleeps between looks, so other processes run.                      }
{                                                                                                      }
{ 16 December 2026: the owner reached a BBS and wrote "Going to need ASCII colours in the terminal for   }
{ BBS support" and "Command history also". A telnet session now obeys the ANSI escape sequences BBSes   }
{ send (ECMA-48 as the PC's ANSI.SYS and VT100 took it up): colours, the sixteen and xterm's 256,       }
{ bold and reverse (SGR), the cursor moved and placed, the screen and the line erased, the cursor's    }
{ place saved, restored and reported. It says it is an ANSI terminal of 80 by 24 (telnet's TTYPE and   }
{ NAWS options, RFC 1091 and RFC 1073). The colours are the colour plane's (docs/28, section 58), set   }
{ the way the Clock sets them: a pair, the cells' rectangle painted, the pair again, erased, the text   }
{ drawn, black on white again. A cell given no colour is black on white as before; one given a colour   }
{ takes a BBS's defaults for the rest, light grey on black. On a Lisa without the plane the text is    }
{ shown without colour. The PC's line-drawing characters (code page 437) become + - | and #. On the    }
{ command line the numeric pad's up and down arrows (a PC keyboard's arrows on the Pi) bring back the   }
{ last eight commands; in a session the four arrows are sent as a VT100's.                             }
{                                                                                                      }
{ Later the same day the owner's photograph showed the desktop's "The Aurora68 Network tool is having   }
{ technical difficulties displaying" over the new window, empty. The network was started inside the    }
{ desktop's open request, before the tool went back to its events; on the Pi the card's first start    }
{ can take seconds, and the desktop waits only so long for a window to be drawn. The window is now      }
{ drawn and the request answered first; the network is started on the next turn of the main loop.     }
{                                                                                                      }
{ The owner's next photograph showed the same alert, and again after typing info. Answering the open   }
{ request is not the window drawn: the desktop sends the window's update afterwards, and the next turn  }
{ of the loop came before it, so the update waited behind the network's start as before. The network   }
{ is now started (StartLate) only after that update has been answered, or after yieldMax turns given    }
{ to the others; info, a command that finds the network down and Start Again wait their turn the same  }
{ way, a few turns to the others first, and never start the network inside an event.                    }
{                                                                                                      }
{ Lisa Pascal reads the first eight characters of a name: every name here differs within them.         }
{ Built on the Workshop by tools/lisa/lisa-a68tools.sh. What a tool owes the desktop is as in          }
{ a68info.pas.                                                                                         }

PROGRAM A68Net;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm, International,
     {$U A68/LTCP.OBJ} LisaTCP;

CONST
  heapSize  = 3000;       { the menus' texts live here }
  menuRoom  = 240;
  nCols     = 80;
  nRows     = 24;
  lastRow   = 23;
  scrBytes  = 1920;       { nCols times nRows }
  leftEdge  = 4;
  topEdge   = 4;
  fileId    = 1;
  netId     = 2;
  rxMax     = 1024;
  txMax     = 256;

  { what the window is doing }
  mdLine    = 0;          { the command line: keys are edited here }
  mdLook    = 1;          { a name being looked up, for lookup or ping }
  mdPing    = 2;
  mdConn    = 3;          { telnet: connecting }
  mdTel     = 4;          { telnet: a session; keys go to the far end }
  mdStart   = 5;          { the network to be started once the window has been drawn (StartLate) }
  yieldMax  = 200;        { turns given to the others before the network is started without that }

  regMillis = 17;         { lisa_board.h, LISA_CALL_MILLIS: milliseconds the machine has run, low and high }
  regLevel  = 0;          { LISA_CALL_VERSION_LEVEL }
  regColour = 25;         { LISA_CALL_COLOUR, level 8: 1 if the colour plane is offered; written, a pair }
  regWide   = 26;         { LISA_CALL_COLOURS, level 9: a pair of any two of 256 colours }
  histMax   = 8;          { the commands kept }
  kcLeft    = 34;         { the numeric pad's arrows, as keyCap gives them (row times 16 plus column) }
  kcRight   = 35;
  kcUp      = 39;
  kcDown    = 43;
  slFile    = 'LisaTCP.slip';
  slMagic   = $4C534C50;  { 'LSLP' }

TYPE
  LineStr  = STRING[100];
  { LisaTCP.slip: nine longs (the LisaTCP unit reads it) }
  SlSet    = RECORD
               magic, version, on, port, baud, local, peer, dns, mtu: LONGINT;
             END;
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;

VAR
  asideName: Str255;      { the title File/Print's Set Aside names }
  myHeap    : ARRAY [0..heapSize] OF CHAR;
  scr       : PACKED ARRAY [0..scrBytes] OF CHAR;
  { each cell's colours: 0 none, 1 to 16 ANSI's colours 0 to 15, 17 to 255 xterm's (ANSI, above) }
  cellFg    : PACKED ARRAY [0..scrBytes] OF CHAR;
  cellBg    : PACKED ARRAY [0..scrBytes] OF CHAR;
  rowCol    : ARRAY [0..lastRow] OF BOOLEAN;    { the row was last drawn with colours }
  colOK     : BOOLEAN;    { the colour plane is offered }
  colWide   : BOOLEAN;    { with 256 colours }
  ansiFg    : INTEGER;    { as the far end set them (SGR) }
  ansiBg    : INTEGER;
  ansiBold  : BOOLEAN;
  ansiRev   : BOOLEAN;
  penFg     : INTEGER;    { what the next character is given }
  penBg     : INTEGER;
  escArg    : ARRAY [0..7] OF INTEGER;
  escN      : INTEGER;    { the arguments so far, less one }
  escPriv   : BOOLEAN;    { ESC [ ? ... }
  saveRow   : INTEGER;
  saveCol   : INTEGER;
  sbOpt     : INTEGER;    { a telnet subnegotiation: its option, its first byte, the bytes so far }
  sbCmd     : INTEGER;
  sbLen     : INTEGER;
  histText  : ARRAY [0..7] OF LineStr;
  histN     : INTEGER;
  histAt    : INTEGER;
  dirty     : ARRAY [0..lastRow] OF BOOLEAN;
  myWindow  : WindowPtr;
  theEvent  : EventRecord;
  toldToDie : BOOLEAN;
  started   : BOOLEAN;
  fileMenu  : MenuInfo;
  netMenu   : MenuInfo;
  menuUsed  : INTEGER;
  there     : BOOLEAN;    { Aurora68's Lisa: A68Call may be made (a68call.asm, A68There) }
  netUp     : BOOLEAN;    { NetStart has made this program LisaTCP's client }
  mode      : INTEGER;    { md... }
  cmdText   : LineStr;    { the command line as typed so far }
  curRow    : INTEGER;
  curCol    : INTEGER;    { nCols: the line is full, the next character starts a new one }
  topRow    : INTEGER;    { which of the rows in scr is the screen's first }
  anyDirty  : BOOLEAN;
  breakNow  : BOOLEAN;
  everOpen  : BOOLEAN;
  netLater  : BOOLEAN;    { the network is to be started by the main loop (StartLate) }
  netShown  : BOOLEAN;    { the desktop's update of the window has been answered since it opened }
  netYield  : INTEGER;    { turns given to the others since StartSoon }
  netAgain  : BOOLEAN;    { a command waited for the network: it is to be typed again }
  cellWide  : INTEGER;
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  winWide   : INTEGER;
  winHigh   : INTEGER;
  { lookup and ping }
  lookQ     : INTEGER;
  lookName  : NetText;
  lookFor   : INTEGER;    { mdLine: show the addresses; mdPing: ping the first }
  pingFam   : INTEGER;    { nfAny, or nfIPv6 for ping6 }
  pingTo    : NetAddr;
  pingQ     : INTEGER;
  pingOut   : BOOLEAN;    { an echo is on its way }
  pingLeft  : INTEGER;
  pingSent  : INTEGER;
  pingGot   : INTEGER;
  pingNext  : LONGINT;    { the machine's milliseconds at which the next one goes }
  { telnet }
  telSock   : INTEGER;
  telName   : LineStr;
  telEcho   : BOOLEAN;    { the far end echoes what is typed }
  iacState  : INTEGER;
  iacCmd    : INTEGER;
  escState  : INTEGER;
  rxBuf     : PACKED ARRAY [0..rxMax] OF CHAR;
  txBuf     : PACKED ARRAY [0..txMax] OF CHAR;
  txLen     : INTEGER;

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;
FUNCTION SlRead (VAR c: SlSet): BOOLEAN; FORWARD;
PROCEDURE AnsiReset; FORWARD;

{ ---------------- the screen's characters ---------------- }

FUNCTION Place (row, col: INTEGER): INTEGER;
BEGIN
  Place := ((topRow + row) MOD nRows) * nCols + col;
END;

PROCEDURE WipeRow (row: INTEGER);
VAR i, at: INTEGER;
BEGIN
  at := Place (row, 0);
  FOR i := 0 TO nCols - 1 DO
    BEGIN
      scr[at + i] := ' ';
      cellFg[at + i] := CHR (0);
      cellBg[at + i] := CHR (0);
    END;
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
      n := Place (curRow, curCol);
      scr[n] := c;
      cellFg[n] := CHR (penFg);
      cellBg[n] := CHR (penBg);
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

{ the plane's colour for a cell's code (cellFg, above); fore: the text's, else the ground's. ANSI's sixteen
  are the VGA's, from the 256's cube and greys; xterm's 16 to 255 are the plane's own numbers (lisa_board.c,
  colourPaletteDefault: the same cube of six by six by six and the same greys). With sixteen colours only,
  the nearest of LisaGraf's eight and the other eight }
FUNCTION PlaneOf (v: INTEGER; fore: BOOLEAN): INTEGER;
VAR c: INTEGER;
BEGIN
  IF v = 0 THEN
    BEGIN
      IF fore THEN c := 1 ELSE c := 0;
    END
  ELSE IF v > 16 THEN
    BEGIN
      IF colWide THEN c := v ELSE c := 13;
    END
  ELSE IF colWide THEN
    CASE v OF
      1: c := 1;      2: c := 124;    3: c := 34;     4: c := 136;
      5: c := 19;     6: c := 127;    7: c := 37;     8: c := 248;
      9: c := 240;    10: c := 203;   11: c := 83;    12: c := 227;
      13: c := 63;    14: c := 207;   15: c := 87;    16: c := 0;
    END
  ELSE
    CASE v OF
      1: c := 1;      2: c := 4;      3: c := 10;     4: c := 11;
      5: c := 7;      6: c := 9;      7: c := 5;      8: c := 13;
      9: c := 14;     10: c := 4;     11: c := 6;     12: c := 2;
      13: c := 7;     14: c := 3;     15: c := 5;     16: c := 0;
    END;
  PlaneOf := c;
END;

{ the pair the next drawing is given (as the Clock's Pair) }
PROCEDURE SetPair (fg, bg: INTEGER);
VAR r, v: INTEGER;
BEGIN
  IF colOK THEN
    IF colWide THEN
      BEGIN
        IF bg >= 128 THEN v := fg + (bg - 128) * 256 - 32767 - 1 ELSE v := fg + bg * 256;
        r := A68Call (regWide - 32767 - 1, v);
      END
    ELSE r := A68Call (regColour - 32767 - 1, fg + 16 * bg);
END;

{$R-}
PROCEDURE DrawRow (row: INTEGER);
VAR s: LineStr;
    i, j, k, n, at, f, b: INTEGER;
    r, c: Rect;
    some: BOOLEAN;
BEGIN
  at := Place (row, 0);
  n := nCols;
  WHILE (n > 0) AND (scr[at + n - 1] = ' ') AND (ORD (cellBg[at + n - 1]) = 0) DO n := n - 1;
  some := FALSE;
  IF colOK THEN
    FOR i := 0 TO n - 1 DO
      IF (ORD (cellFg[at + i]) <> 0) OR (ORD (cellBg[at + i]) <> 0) THEN some := TRUE;
  SetRect (r, 0, topEdge + row * lineHigh, winWide, topEdge + (row + 1) * lineHigh);
  IF some OR rowCol[row] THEN
    BEGIN
      { black on white again under the whole row first, painted and then erased }
      SetPair (1, 0);
      PaintRect (r);
      SetPair (1, 0);
    END;
  EraseRect (r);
  rowCol[row] := some;
  i := 0;
  WHILE i < n DO
    BEGIN
      f := ORD (cellFg[at + i]);
      b := ORD (cellBg[at + i]);
      j := i + 1;
      WHILE (j < n) AND (ORD (cellFg[at + j]) = f) AND (ORD (cellBg[at + j]) = b) DO j := j + 1;
      FOR k := i TO j - 1 DO s[k - i + 1] := scr[at + k];
      s[0] := CHR (j - i);
      IF some AND ((f <> 0) OR (b <> 0)) THEN
        BEGIN
          SetRect (c, leftEdge + i * cellWide, topEdge + row * lineHigh,
                   leftEdge + j * cellWide, topEdge + (row + 1) * lineHigh);
          SetPair (PlaneOf (f, TRUE), PlaneOf (b, FALSE));
          PaintRect (c);
          SetPair (PlaneOf (f, TRUE), PlaneOf (b, FALSE));
          EraseRect (c);
          MoveTo (leftEdge + i * cellWide, topEdge + row * lineHigh + lineBase);
          DrawString (s);
          SetPair (1, 0);
        END
      ELSE
        BEGIN
          MoveTo (leftEdge + i * cellWide, topEdge + row * lineHigh + lineBase);
          DrawString (s);
        END;
      i := j;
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

{ ---------------- the network, through LisaTCP ---------------- }

{ 15 December 2026: without Aurora68 (a real Lisa, or lisarun --stock) this was 0 for ever, and an echo
  never sent its second packet; there the library's clock is used }
FUNCTION Millis: LONGINT;
VAR lo, hi: LONGINT;
BEGIN
  Millis := NetMillis;
  IF there THEN
    BEGIN
      lo := A68Call (regMillis, 0);
      hi := A68Call (regMillis + 1, 0);
      IF lo < 0 THEN lo := lo + 65536;
      Millis := hi * 65536 + lo;
    END;
END;

PROCEDURE Prompt;
BEGIN
  mode := mdLine;
  cmdText := '';
  histAt := histN;
  IF curCol > 0 THEN
    BEGIN
      TermOut (CHR (13));
      TermOut (CHR (10));
    END;
  TermOut ('>');
  TermOut (' ');
END;

{ LisaTCP's results in words (docs/LISATCP.md, section 7) }
PROCEDURE ErrWords (VAR s: LineStr; err: INTEGER);
BEGIN
  CASE err OF
    neNoProv:  s := CONCAT (s, 'there is no network here');
    neNoSock:  s := CONCAT (s, 'no more connections for this program');
    neBadAddr: s := CONCAT (s, 'not an address this network can use');
    neRefused: s := CONCAT (s, 'the far end refused');
    neReset:   s := CONCAT (s, 'the far end broke the connection');
    neTimeout: s := CONCAT (s, 'no answer in time');
    neUnreach: s := CONCAT (s, 'no way there');
    neNoName:  s := CONCAT (s, 'no such name');
    neNoDNS:   s := CONCAT (s, 'no name server answered');
    neNoCap:   s := CONCAT (s, 'the network cannot do that');
    neBusy:    s := CONCAT (s, 'another tool has the network');
    neNoMem:   s := CONCAT (s, 'not enough memory for the network');
    neNoNet:   s := CONCAT (s, 'no link, or no address yet');
    neGone:    s := CONCAT (s, 'the network card started again');
    OTHERWISE
      BEGIN
        s := CONCAT (s, 'error ');
        AddNum (s, err);
      END;
  END;
END;

PROCEDURE SayErr (what: LineStr; err: INTEGER);
VAR s: LineStr;
BEGIN
  s := CONCAT (what, ': ');
  ErrWords (s, err);
  s := CONCAT (s, '.');
  Say (s);
  IF err = neGone THEN netUp := FALSE;
END;

PROCEDURE AddAddr (VAR s: LineStr; a: NetAddr);
VAR t: NetShort;
BEGIN
  NetForm (a, t);
  s := CONCAT (s, t);
END;

PROCEDURE NetOpen;
VAR err: INTEGER;
    st: NetStatus;
    s: LineStr;
    i: INTEGER;
    c: SlSet;
BEGIN
  IF NOT netUp THEN
    BEGIN
      NetStart (err, 'Aurora68 Network');
      IF err = 0 THEN netUp := TRUE
      ELSE IF err = neNoProv THEN
        BEGIN
          { 15 December 2026: with no card the unit runs Riptide in this program from LisaTCP.n68 }
          IF there THEN Say ('No network: no network card''s program, and no LisaTCP.n68 here.')
          ELSE Say ('No network: this Lisa has no LisaTCP.n68 on its startup disk.');
          Say ('Both come from Riptide: lisa-net.a68 on the Pi''s SD card, LisaTCP.n68 on the Lisa''s disk.');
        END
      ELSE IF (err = neNoNet) AND SlRead (c) THEN
        BEGIN
          IF c.on = 1 THEN
            BEGIN
              s := 'No network: the serial port would not open (Lisa OS error ';
              AddNum (s, NetLinkOS);
              s := CONCAT (s, ').');
              Say (s);
            END
          ELSE SayErr ('No network', err);
        END
      ELSE SayErr ('No network', err);
    END;
  IF netUp THEN
    BEGIN
      NetInfo (err, st);
      IF err <> 0 THEN SayErr ('The network', err)
      ELSE
        BEGIN
          s := 'Network: ';
          s := CONCAT (s, st.provider);
          IF st.medium = 3 THEN s := CONCAT (s, ', over SLIP');
          Say (s);
          IF (st.link = 0) OR (st.v4.family = nfNone) THEN
            Say ('No link or no address yet: info shows them when they come.')
          ELSE
            BEGIN
              s := 'Address ';
              AddAddr (s, st.v4);
              s := CONCAT (s, ', mask ');
              AddAddr (s, st.mask);
              s := CONCAT (s, ', router ');
              AddAddr (s, st.router);
              Say (s);
            END;
          IF st.dns.family <> nfNone THEN
            BEGIN
              s := 'Name server ';
              AddAddr (s, st.dns);
              Say (s);
            END;
          FOR i := 1 TO st.nv6 DO
            BEGIN
              s := 'IPv6 ';
              AddAddr (s, st.v6[i]);
              Say (s);
            END;
        END;
    END;
END;

{ 16 December 2026: the network is started by the main loop, never inside an event. A start can take
  seconds (on the Pi the card's program is loaded and started while the 68000 waits; on a Lisa alone
  LisaTCP waits up to five seconds for an address), and the desktop waits only so long for a window's
  update to be answered: the update is answered first. again: say the command is to be typed again }
PROCEDURE StartSoon (again: BOOLEAN);
BEGIN
  netLater := TRUE;
  netYield := 0;
  netAgain := again;
  mode := mdStart;
  IF anyDirty THEN Repaint;
END;

{ the main loop's turn while netLater: a few turns to the others first, so that the desktop can send the
  window's update and have it answered; after an open, until that update came (or yieldMax turns) }
PROCEDURE StartLate;
BEGIN
  IF (netYield < 3) OR ((NOT netShown) AND (netYield < yieldMax)) THEN
    BEGIN
      netYield := netYield + 1;
      LetOthersRun;
    END
  ELSE
    BEGIN
      netLater := FALSE;
      NetOpen;
      IF netUp AND netAgain THEN Say ('The network is back: type the command again.');
      Prompt;
      Repaint;
    END;
END;

PROCEDURE Help;
BEGIN
  Say ('ping NAME [COUNT]   an echo to NAME, over IPv4 or IPv6, COUNT times (4)');
  Say ('ping6 NAME [COUNT]  the same over IPv6 only');
  Say ('telnet NAME [PORT]  a terminal on NAME (port 23); Apple-period ends it');
  Say ('lookup NAME         the addresses NAME has');
  Say ('info                this Lisa''s addresses');
  Say ('serial              the serial line (SLIP), when there is no other network');
  Say ('clear               an empty window');
  Say ('Apple-period stops a ping or a lookup. The up and down arrows bring back earlier commands.');
END;

{ the first word of line, taken off it }
PROCEDURE NextWord (VAR line, w: LineStr);
VAR i: INTEGER;
BEGIN
  WHILE (LENGTH (line) > 0) AND (line[1] = ' ') DO DELETE (line, 1, 1);
  i := POS (' ', line);
  IF i = 0 THEN
    BEGIN
      w := line;
      line := '';
    END
  ELSE
    BEGIN
      w := COPY (line, 1, i - 1);
      DELETE (line, 1, i);
    END;
END;

FUNCTION Number (w: LineStr; dflt: LONGINT): LONGINT;
VAR i: INTEGER;
    v: LONGINT;
BEGIN
  v := 0;
  IF LENGTH (w) = 0 THEN v := dflt;
  FOR i := 1 TO LENGTH (w) DO
    IF (v >= 0) AND (w[i] >= '0') AND (w[i] <= '9') AND (v < 100000) THEN v := v * 10 + ORD (w[i]) - ORD ('0')
    ELSE v := -1;
  Number := v;
END;

PROCEDURE PingStart;
VAR s: LineStr;
BEGIN
  s := 'Pinging ';
  s := CONCAT (s, lookName);
  IF lookName <> '' THEN s := CONCAT (s, ' (');
  AddAddr (s, pingTo);
  IF lookName <> '' THEN s := CONCAT (s, ')');
  s := CONCAT (s, ':');
  Say (s);
  pingOut := FALSE;
  pingSent := 0;
  pingGot := 0;
  pingNext := Millis;
  mode := mdPing;
END;

PROCEDURE PingEnd;
VAR s: LineStr;
BEGIN
  s := '';
  AddNum (s, pingSent);
  s := CONCAT (s, ' sent, ');
  AddNum (s, pingGot);
  s := CONCAT (s, ' answered.');
  Say (s);
  Prompt;
END;

{ a name to look up, or an address as it is }
PROCEDURE LookStart (name: LineStr; family, after: INTEGER);
VAR err: INTEGER;
    a: NetAddr;
BEGIN
  lookFor := after;
  NetParse (err, name, a);
  IF (err = 0) AND ((family = nfAny) OR (family = a.family)) THEN
    BEGIN
      lookName := '';
      IF after = mdPing THEN
        BEGIN
          pingTo := a;
          PingStart;
        END
      ELSE
        BEGIN
          Say (name);
          Prompt;
        END;
    END
  ELSE IF err = 0 THEN
    BEGIN
      Say ('ping6 takes an IPv6 address or a name.');
      Prompt;
    END
  ELSE
    BEGIN
      lookName := name;
      NetLookup (err, lookName, family, lookQ);
      IF err <> 0 THEN
        BEGIN
          SayErr (name, err);
          Prompt;
        END
      ELSE mode := mdLook;
    END;
END;

PROCEDURE LookNow;
VAR err, n, i: INTEGER;
    list: NetAList;
    s: LineStr;
BEGIN
  NetFound (err, lookQ, list, n);
  IF err = nwWait THEN
    BEGIN
      IF breakNow THEN
        BEGIN
          Say ('Stopped.');
          Prompt;
        END;
    END
  ELSE IF (err <> 0) OR (n = 0) THEN
    BEGIN
      IF err = 0 THEN err := neNoName;
      SayErr (lookName, err);
      Prompt;
    END
  ELSE IF lookFor = mdPing THEN
    BEGIN
      pingTo := list[1];
      PingStart;
    END
  ELSE
    BEGIN
      FOR i := 1 TO n DO
        BEGIN
          s := '  ';
          AddAddr (s, list[i]);
          Say (s);
        END;
      Prompt;
    END;
END;

PROCEDURE PingNow;
VAR err, ttl: INTEGER;
    ms: LONGINT;
    s: LineStr;
BEGIN
  IF breakNow THEN PingEnd
  ELSE IF pingOut THEN
    BEGIN
      NetPingRes (err, pingQ, ms, ttl);
      IF err <> nwWait THEN
        BEGIN
          pingOut := FALSE;
          pingNext := Millis + 1000;
          IF err = 0 THEN
            BEGIN
              pingGot := pingGot + 1;
              s := 'Answer from ';
              AddAddr (s, pingTo);
              s := CONCAT (s, ': ');
              AddNum (s, ms);
              s := CONCAT (s, ' ms');
              IF ttl > 0 THEN                   { 0: the provider did not see it (this machine's own) }
                BEGIN
                  s := CONCAT (s, ', hop limit ');
                  AddNum (s, ttl);
                END;
              Say (s);
            END
          ELSE IF err = neTimeout THEN Say ('No answer.')
          ELSE SayErr ('ping', err);
        END;
    END
  ELSE IF pingLeft <= 0 THEN PingEnd
  ELSE IF Millis - pingNext >= 0 THEN
    BEGIN
      NetPing (err, pingTo, 56, pingQ);
      IF err <> 0 THEN
        BEGIN
          SayErr ('ping', err);
          PingEnd;
        END
      ELSE
        BEGIN
          pingOut := TRUE;
          pingSent := pingSent + 1;
          pingLeft := pingLeft - 1;
        END;
    END;
END;

{ ---- telnet ---- }

PROCEDURE TelEnd (why: LineStr);
VAR err: INTEGER;
BEGIN
  NetClose (err, telSock, FALSE);
  telSock := 0;
  AnsiReset;
  IF why <> '' THEN Say (why);
  Prompt;
END;

PROCEDURE TelPut (n: INTEGER);
BEGIN
  IF txLen < txMax THEN
    BEGIN
      txBuf[txLen] := CHR (n);
      txLen := txLen + 1;
    END;
END;

{ an option the far end offers or asks for: a plain terminal's answers. The far end may echo and may stop
  waiting for go-aheads (options 1 and 3); this end does nothing more. }
PROCEDURE TelOpt (cmd, opt: INTEGER);
BEGIN
  IF cmd = 251 THEN                                       { WILL }
    BEGIN
      TelPut (255);
      IF (opt = 1) OR (opt = 3) THEN TelPut (253) ELSE TelPut (254);
      TelPut (opt);
      IF opt = 1 THEN telEcho := TRUE;
    END
  ELSE IF cmd = 253 THEN                                  { DO }
    BEGIN
      TelPut (255);
      IF (opt = 24) OR (opt = 31) THEN TelPut (251) ELSE TelPut (252);   { the terminal's type and size }
      TelPut (opt);
      IF opt = 31 THEN
        BEGIN                                             { 80 by 24 }
          TelPut (255); TelPut (250); TelPut (31);
          TelPut (0); TelPut (nCols); TelPut (0); TelPut (nRows);
          TelPut (255); TelPut (240);
        END;
    END
  ELSE IF (cmd = 252) AND (opt = 1) THEN telEcho := FALSE;   { WONT echo }
END;

{ ---- ANSI's escape sequences (above) ---- }

{ the next characters' colours, from what the far end set: with none set, black on white as the program's
  own text; with any, a BBS's defaults for the rest (light grey on black), bold bright, reverse swapped }
PROCEDURE AnsiPen;
VAR f, b: INTEGER;
BEGIN
  f := ansiFg;
  b := ansiBg;
  IF (f <> 0) OR (b <> 0) OR ansiBold OR ansiRev THEN
    BEGIN
      IF f = 0 THEN f := 8;
      IF b = 0 THEN b := 1;
      IF ansiBold AND (f >= 1) AND (f <= 8) THEN f := f + 8;
      IF ansiRev THEN
        BEGIN
          penFg := b;
          penBg := f;
        END
      ELSE
        BEGIN
          penFg := f;
          penBg := b;
        END;
    END
  ELSE
    BEGIN
      penFg := 0;
      penBg := 0;
    END;
END;

PROCEDURE AnsiReset;
BEGIN
  ansiFg := 0;
  ansiBg := 0;
  ansiBold := FALSE;
  ansiRev := FALSE;
  escState := 0;
  AnsiPen;
END;

{ cells c0 to c1 of a row emptied, in the pen's ground as ANSI erases }
PROCEDURE AnsiWipe (row, c0, c1: INTEGER);
VAR i, at: INTEGER;
BEGIN
  at := Place (row, 0);
  FOR i := c0 TO c1 DO
    BEGIN
      scr[at + i] := ' ';
      cellFg[at + i] := CHR (penFg);
      cellBg[at + i] := CHR (penBg);
    END;
  dirty[row] := TRUE;
  anyDirty := TRUE;
END;

{ the cursor to row, col, kept on the screen }
PROCEDURE AnsiGo (row, col: INTEGER);
BEGIN
  dirty[curRow] := TRUE;
  IF row < 0 THEN row := 0;
  IF row > lastRow THEN row := lastRow;
  IF col < 0 THEN col := 0;
  IF col > nCols - 1 THEN col := nCols - 1;
  curRow := row;
  curCol := col;
  dirty[curRow] := TRUE;
  anyDirty := TRUE;
END;

{ the arguments of SGR, Select Graphic Rendition: 0 all off, 1 bold, 7 reverse, 30 to 37 and 40 to 47 the
  eight colours, 90 to 97 and 100 to 107 the bright ones, 38;5;N and 48;5;N one of xterm's 256 }
PROCEDURE AnsiSgr;
VAR k, a, v: INTEGER;
BEGIN
  k := 0;
  WHILE k <= escN DO
    BEGIN
      a := escArg[k];
      IF a = 0 THEN
        BEGIN
          ansiFg := 0;
          ansiBg := 0;
          ansiBold := FALSE;
          ansiRev := FALSE;
        END
      ELSE IF a = 1 THEN ansiBold := TRUE
      ELSE IF a = 22 THEN ansiBold := FALSE
      ELSE IF a = 7 THEN ansiRev := TRUE
      ELSE IF a = 27 THEN ansiRev := FALSE
      ELSE IF (a >= 30) AND (a <= 37) THEN ansiFg := a - 29
      ELSE IF a = 39 THEN ansiFg := 0
      ELSE IF (a >= 40) AND (a <= 47) THEN ansiBg := a - 39
      ELSE IF a = 49 THEN ansiBg := 0
      ELSE IF (a >= 90) AND (a <= 97) THEN ansiFg := a - 81
      ELSE IF (a >= 100) AND (a <= 107) THEN ansiBg := a - 91
      ELSE IF ((a = 38) OR (a = 48)) AND (k + 2 <= escN) THEN
        BEGIN
          IF escArg[k + 1] = 5 THEN
            BEGIN
              v := escArg[k + 2];
              IF (v >= 0) AND (v <= 255) THEN
                BEGIN
                  IF v < 16 THEN v := v + 1
                  ELSE IF v = 16 THEN v := 1;             { xterm's first black is ANSI's }
                  IF a = 38 THEN ansiFg := v ELSE ansiBg := v;
                END;
            END;
          k := k + 2;
        END;
      k := k + 1;
    END;
  AnsiPen;
END;

{ ESC [ arguments and the final byte c }
PROCEDURE AnsiCsi (c: CHAR);
VAR a, i: INTEGER;
BEGIN
  a := escArg[0];
  IF a < 1 THEN a := 1;
  IF escPriv THEN                                         { ESC [ ? ...: the cursor shown or not; nothing here }
  ELSE IF c = 'm' THEN AnsiSgr
  ELSE IF (c = 'H') OR (c = 'f') THEN AnsiGo (escArg[0] - 1, escArg[1] - 1)
  ELSE IF c = 'A' THEN AnsiGo (curRow - a, curCol)
  ELSE IF c = 'B' THEN AnsiGo (curRow + a, curCol)
  ELSE IF c = 'C' THEN AnsiGo (curRow, curCol + a)
  ELSE IF c = 'D' THEN AnsiGo (curRow, curCol - a)
  ELSE IF c = 'G' THEN AnsiGo (curRow, a - 1)
  ELSE IF c = 'd' THEN AnsiGo (a - 1, curCol)
  ELSE IF c = 'J' THEN
    BEGIN
      IF escArg[0] = 2 THEN
        BEGIN
          FOR i := 0 TO lastRow DO AnsiWipe (i, 0, nCols - 1);
          AnsiGo (0, 0);                                  { as ANSI.SYS did, which BBSes expect }
        END
      ELSE IF escArg[0] = 1 THEN
        BEGIN
          FOR i := 0 TO curRow - 1 DO AnsiWipe (i, 0, nCols - 1);
          IF curCol < nCols THEN AnsiWipe (curRow, 0, curCol);
        END
      ELSE
        BEGIN
          IF curCol < nCols THEN AnsiWipe (curRow, curCol, nCols - 1);
          FOR i := curRow + 1 TO lastRow DO AnsiWipe (i, 0, nCols - 1);
        END;
    END
  ELSE IF c = 'K' THEN
    BEGIN
      IF escArg[0] = 2 THEN AnsiWipe (curRow, 0, nCols - 1)
      ELSE IF escArg[0] = 1 THEN
        BEGIN
          IF curCol < nCols THEN AnsiWipe (curRow, 0, curCol) ELSE AnsiWipe (curRow, 0, nCols - 1);
        END
      ELSE IF curCol < nCols THEN AnsiWipe (curRow, curCol, nCols - 1);
    END
  ELSE IF c = 's' THEN
    BEGIN
      saveRow := curRow;
      saveCol := curCol;
    END
  ELSE IF c = 'u' THEN AnsiGo (saveRow, saveCol)
  ELSE IF (c = 'n') AND (escArg[0] = 6) THEN
    BEGIN                                                 { where the cursor is: ESC [ row ; col R }
      TelPut (27);
      TelPut (91);
      a := curRow + 1;
      IF a >= 10 THEN TelPut (48 + a DIV 10);
      TelPut (48 + a MOD 10);
      TelPut (59);
      a := curCol + 1;
      IF a > nCols THEN a := nCols;
      IF a >= 10 THEN TelPut (48 + a DIV 10);
      TelPut (48 + a MOD 10);
      TelPut (82);
    END;
END;

{ the PC's code page 437 above 127: its lines and corners as + - |, its blocks and shades as # }
FUNCTION PcChar (n: INTEGER): INTEGER;
BEGIN
  IF (n = 179) OR (n = 186) THEN PcChar := 124
  ELSE IF (n = 196) OR (n = 205) THEN PcChar := 45
  ELSE IF (n >= 180) AND (n <= 218) THEN PcChar := 43
  ELSE IF ((n >= 176) AND (n <= 178)) OR ((n >= 219) AND (n <= 223)) THEN PcChar := 35
  ELSE IF (n = 249) OR (n = 250) THEN PcChar := 46
  ELSE IF n = 254 THEN PcChar := 35
  ELSE PcChar := 63;
END;

{ a byte for the screen: ESC [ sequences obeyed (AnsiCsi), ESC and one more byte left out }
PROCEDURE TelShow (n: INTEGER);
BEGIN
  IF escState = 0 THEN
    BEGIN
      IF n = 27 THEN escState := 1
      ELSE IF n >= 128 THEN TermOut (CHR (PcChar (n)))
      ELSE TermOut (CHR (n));
    END
  ELSE IF escState = 1 THEN
    BEGIN
      IF n = 91 THEN
        BEGIN
          escState := 2;
          escN := 0;
          escArg[0] := 0;
          escArg[1] := 0;
          escPriv := FALSE;
        END
      ELSE
        BEGIN
          IF n = 55 THEN                                  { ESC 7 and ESC 8: the cursor's place kept }
            BEGIN
              saveRow := curRow;
              saveCol := curCol;
            END
          ELSE IF n = 56 THEN AnsiGo (saveRow, saveCol);
          escState := 0;
        END;
    END
  ELSE IF (n >= 48) AND (n <= 57) THEN
    BEGIN
      IF escArg[escN] < 1000 THEN escArg[escN] := escArg[escN] * 10 + n - 48;
    END
  ELSE IF n = 59 THEN
    BEGIN
      IF escN < 7 THEN
        BEGIN
          escN := escN + 1;
          escArg[escN] := 0;
          IF escN < 7 THEN escArg[escN + 1] := 0;
        END;
    END
  ELSE IF n = 63 THEN escPriv := TRUE
  ELSE IF (n >= 64) AND (n <= 126) THEN
    BEGIN
      escState := 0;
      AnsiCsi (CHR (n));
    END
  ELSE IF n = 24 THEN escState := 0                       { CAN }
  ELSE IF n = 27 THEN escState := 1;
END;

{ a subnegotiation ended: the far end asked the terminal's type (TTYPE SEND): ANSI }
PROCEDURE TelSb;
BEGIN
  IF (sbOpt = 24) AND (sbCmd = 1) THEN
    BEGIN
      TelPut (255); TelPut (250); TelPut (24); TelPut (0);
      TelPut (65); TelPut (78); TelPut (83); TelPut (73);
      TelPut (255); TelPut (240);
    END;
END;

PROCEDURE TelByte (n: INTEGER);
BEGIN
  CASE iacState OF
    0: IF n = 255 THEN iacState := 1 ELSE TelShow (n);
    1: IF (n >= 251) AND (n <= 254) THEN
         BEGIN
           iacCmd := n;
           iacState := 2;
         END
       ELSE IF n = 250 THEN
         BEGIN
           iacState := 3;
           sbLen := 0;
         END
       ELSE iacState := 0;
    2: BEGIN
         TelOpt (iacCmd, n);
         iacState := 0;
       END;
    3: IF n = 255 THEN iacState := 4                      { inside SB ... IAC SE }
       ELSE
         BEGIN
           IF sbLen = 0 THEN sbOpt := n ELSE IF sbLen = 1 THEN sbCmd := n;
           sbLen := sbLen + 1;
         END;
    4: IF n = 240 THEN
         BEGIN
           iacState := 0;
           TelSb;
         END
       ELSE iacState := 3;
  END;
END;

PROCEDURE TelSend;
VAR err, i: INTEGER;
    done: LONGINT;
BEGIN
  IF txLen > 0 THEN
    BEGIN
      NetSend (err, telSock, ORD4 (@txBuf), txLen, done);
      IF (err = 0) AND (done > 0) THEN
        BEGIN
          FOR i := done TO txLen - 1 DO txBuf[i - done] := txBuf[i];
          txLen := txLen - done;
        END;
    END;
END;

PROCEDURE TelStart (name: LineStr; port: LONGINT);
VAR err: INTEGER;
    s: LineStr;
BEGIN
  NetSocket (err, nkTCP, nfAny, telSock);
  IF err = 0 THEN NetConnName (err, telSock, name, port, nfAny);
  IF (err <> 0) AND (err <> nwWait) THEN
    BEGIN
      SayErr (name, err);
      IF telSock <> 0 THEN NetClose (err, telSock, TRUE);
      telSock := 0;
      Prompt;
    END
  ELSE
    BEGIN
      telName := name;
      s := 'Trying ';
      s := CONCAT (s, name);
      s := CONCAT (s, '...');
      Say (s);
      telEcho := FALSE;
      iacState := 0;
      AnsiReset;
      txLen := 0;
      mode := mdConn;
    END;
END;

PROCEDURE TelNow;
VAR err, i: INTEGER;
    got: LONGINT;
    st: NetSock;
    s: LineStr;
BEGIN
  IF breakNow THEN TelEnd ('Connection closed.')
  ELSE IF mode = mdConn THEN
    BEGIN
      NetState (err, telSock, st);
      IF err <> 0 THEN
        BEGIN
          SayErr (telName, err);
          TelEnd ('');
        END
      ELSE IF st.state = nsFailed THEN
        BEGIN
          SayErr (telName, st.error);
          TelEnd ('');
        END
      ELSE IF st.state = nsOpen THEN
        BEGIN
          s := 'Connected to ';
          AddAddr (s, st.peer);
          s := CONCAT (s, '. Apple-period ends the session.');
          Say (s);
          mode := mdTel;
        END;
    END
  ELSE
    BEGIN
      NetRecv (err, telSock, ORD4 (@rxBuf), rxMax, got);
      FOR i := 0 TO got - 1 DO TelByte (ORD (rxBuf[i]));
      TelSend;
      IF err = nwClosed THEN TelEnd ('Connection closed by the far end.')
      ELSE IF (err <> 0) AND (err <> nwWait) THEN
        BEGIN
          SayErr (telName, err);
          TelEnd ('Connection closed.');
        END;
    END;
END;

{ ---- the command line ---- }

{ ---------------- the serial line's settings ---------------- }

{ LisaTCP.slip read: TRUE if it is there and sound }
FUNCTION SlRead { (VAR c: SlSet): BOOLEAN };
VAR err, e2, ref: INTEGER;
    got: LONGINT;
    path: Pathname;
BEGIN
  SlRead := FALSE;
  path := slFile;
  OPEN (err, path, ref, [dread]);
  IF err <= 0 THEN
    BEGIN
      READ_DATA (err, ref, ORD4 (@c), 36, got, absolute, 0);
      CLOSE_OBJECT (e2, ref);
      IF (err <= 0) AND (got = 36) AND (c.magic = slMagic) AND (c.version = 1) THEN SlRead := TRUE;
    END;
END;

{ written, made first if it is not there: 0, or Lisa OS's error }
FUNCTION SlWrite (VAR c: SlSet): INTEGER;
VAR err, e2, ref: INTEGER;
    put: LONGINT;
    path: Pathname;
BEGIN
  path := slFile;
  MAKE_FILE (err, path, 0);                 { an error if it is there already: then it is opened }
  OPEN (err, path, ref, [dwrite]);
  IF err <= 0 THEN
    BEGIN
      WRITE_DATA (err, ref, ORD4 (@c), 36, put, absolute, 0);
      CLOSE_OBJECT (e2, ref);
      IF (err <= 0) AND (put <> 36) THEN err := 1;
    END;
  IF err < 0 THEN err := 0;
  SlWrite := err;
END;

{ an IPv4 address as written, as a long; FALSE if it is not one }
FUNCTION SlAddr (w: LineStr; VAR v: LONGINT): BOOLEAN;
VAR err, hi: INTEGER;
    a: NetAddr;
    t: NetText;
BEGIN
  t := w;
  NetParse (err, t, a);
  SlAddr := FALSE;
  IF (err = 0) AND (a.family = nfIPv4) THEN
    BEGIN
      hi := a.bytes[0];
      IF hi >= 128 THEN hi := hi - 256;
      v := ((ORD4 (hi) * 256 + a.bytes[1]) * 256 + a.bytes[2]) * 256 + a.bytes[3];
      SlAddr := TRUE;
    END;
END;

PROCEDURE SlAdd (VAR s: LineStr; v: LONGINT);
VAR a: NetAddr;
    i, b: INTEGER;
    t: NetShort;
BEGIN
  a.family := nfIPv4;
  a.port := 0;
  FOR i := 0 TO 15 DO a.bytes[i] := 0;
  FOR i := 3 DOWNTO 0 DO
    BEGIN
      b := v MOD 256;
      IF b < 0 THEN b := b + 256;
      a.bytes[i] := b;
      v := (v - b) DIV 256;
    END;
  NetForm (a, t);
  s := CONCAT (s, t);
END;

{ the settings as the serial command that makes them }
PROCEDURE SlLine (VAR c: SlSet; VAR s: LineStr);
BEGIN
  s := 'serial ';
  IF c.port = 1 THEN s := CONCAT (s, 'a ') ELSE s := CONCAT (s, 'b ');
  AddNum (s, c.baud);
  s := CONCAT (s, ' ');
  SlAdd (s, c.local);
  s := CONCAT (s, ' ');
  SlAdd (s, c.peer);
  IF c.dns <> 0 THEN
    BEGIN
      s := CONCAT (s, ' ');
      SlAdd (s, c.dns);
    END;
END;

PROCEDURE SlHelp;
BEGIN
  Say ('serial a|b BAUD LISA PEER [DNS]  the network over Serial A or B, SLIP to PEER');
  Say ('serial off                       the network as before (Aurora68''s, or none)');
END;

PROCEDURE SlShow;
VAR c: SlSet;
    s: LineStr;
BEGIN
  IF NOT SlRead (c) THEN Say ('No serial line is set.')
  ELSE
    BEGIN
      SlLine (c, s);
      IF c.on = 1 THEN Say (CONCAT ('The serial line: ', s))
      ELSE Say (CONCAT ('The serial line is off; it was: ', s));
    END;
END;

{ the network again with what was just saved }
PROCEDURE SlAgain;
VAR err: INTEGER;
BEGIN
  IF netUp THEN NetStop (err);
  netUp := FALSE;
  telSock := 0;
  NetOpen;
END;

{ serial, serial off, serial a|b BAUD LISA PEER [DNS] }
PROCEDURE SlCmd (line: LineStr);
VAR c: SlSet;
    w, a3, a4, a5: LineStr;
    baud, local, peer, dns: LONGINT;
    ok: BOOLEAN;
    err: INTEGER;
BEGIN
  NextWord (line, w);
  IF w = '' THEN
    BEGIN
      SlShow;
      SlHelp;
    END
  ELSE IF w = 'off' THEN
    BEGIN
      IF NOT SlRead (c) THEN Say ('No serial line is set.')
      ELSE
        BEGIN
          c.on := 0;
          err := SlWrite (c);
          IF err <> 0 THEN SayErr ('LisaTCP.slip was not written', err)
          ELSE
            BEGIN
              Say ('The serial line is off.');
              SlAgain;
            END;
        END;
    END
  ELSE
    BEGIN
      NextWord (line, a3);
      baud := Number (a3, 0);
      NextWord (line, a3);
      NextWord (line, a4);
      NextWord (line, a5);
      dns := 0;
      ok := TRUE;
      IF (w <> 'a') AND (w <> 'b') THEN ok := FALSE
      ELSE IF (baud <> 300) AND (baud <> 600) AND (baud <> 1200) AND (baud <> 2400) AND (baud <> 4800)
              AND (baud <> 9600) AND (baud <> 19200) THEN
        BEGIN
          Say ('The baud rate is one of 300, 600, 1200, 2400, 4800, 9600 and 19200.');
          ok := FALSE;
          w := '';
        END
      ELSE IF NOT SlAddr (a3, local) THEN ok := FALSE
      ELSE IF NOT SlAddr (a4, peer) THEN ok := FALSE
      ELSE IF a5 <> '' THEN IF NOT SlAddr (a5, dns) THEN ok := FALSE;
      IF NOT ok THEN
        BEGIN
          IF w <> '' THEN SlHelp;
        END
      ELSE
        BEGIN
          c.magic := slMagic;
          c.version := 1;
          c.on := 1;
          IF w = 'a' THEN c.port := 1 ELSE c.port := 2;
          c.baud := baud;
          c.local := local;
          c.peer := peer;
          c.dns := dns;
          c.mtu := 0;
          err := SlWrite (c);
          IF err <> 0 THEN SayErr ('LisaTCP.slip was not written', err)
          ELSE
            BEGIN
              SlShow;
              SlAgain;
            END;
        END;
    END;
END;

{ Network's Serial Line Settings: the settings now, and the command that makes them on the command line,
  to be changed and sent with Return }
PROCEDURE SlMenu;
VAR c: SlSet;
    s: LineStr;
    i: INTEGER;
BEGIN
  IF mode = mdLine THEN
    BEGIN
      SlShow;
      IF NOT SlRead (c) THEN
        BEGIN
          SlHelp;
          s := 'serial b 19200 10.68.76.2 10.68.76.1';
        END
      ELSE SlLine (c, s);
      Prompt;
      cmdText := s;
      FOR i := 1 TO LENGTH (s) DO TermOut (s[i]);
    END;
END;

PROCEDURE RunLine;
VAR line, w, a1, a2: LineStr;
    n: LONGINT;
BEGIN
  line := cmdText;
  NextWord (line, w);
  NextWord (line, a1);
  NextWord (line, a2);
  IF w = '' THEN Prompt
  ELSE IF w = 'help' THEN
    BEGIN
      Help;
      Prompt;
    END
  ELSE IF w = 'clear' THEN
    BEGIN
      ClearScr;
      Prompt;
    END
  ELSE IF w = 'serial' THEN
    BEGIN
      line := cmdText;
      NextWord (line, w);
      SlCmd (line);
      Prompt;
    END
  ELSE IF (NOT netUp) OR (w = 'info') THEN
    BEGIN
      IF NOT netUp THEN Say ('Starting the network...');
      StartSoon (w <> 'info');
    END
  ELSE IF (w = 'ping') OR (w = 'ping6') OR (w = 'lookup') THEN
    BEGIN
      n := Number (a2, 4);
      IF a1 = '' THEN
        BEGIN
          Say ('Which name or address?');
          Prompt;
        END
      ELSE IF (n < 1) OR (n > 1000) THEN
        BEGIN
          Say ('The count is a number from 1 to 1000.');
          Prompt;
        END
      ELSE IF w = 'lookup' THEN LookStart (a1, nfAny, mdLine)
      ELSE
        BEGIN
          pingLeft := n;
          IF w = 'ping6' THEN pingFam := nfIPv6 ELSE pingFam := nfAny;
          LookStart (a1, pingFam, mdPing);
        END;
    END
  ELSE IF w = 'telnet' THEN
    BEGIN
      n := Number (a2, 23);
      IF a1 = '' THEN
        BEGIN
          Say ('Which name or address?');
          Prompt;
        END
      ELSE IF (n < 1) OR (n > 65535) THEN
        BEGIN
          Say ('The port is a number from 1 to 65535.');
          Prompt;
        END
      ELSE TelStart (a1, n);
    END
  ELSE
    BEGIN
      Say ('Not a command here: help lists them.');
      Prompt;
    END;
END;

{ what the window does while nothing else happens }
PROCEDURE NetTurn;
VAR err: INTEGER;
    changed: BOOLEAN;
BEGIN
  NetWait (err, 100, changed);
  IF mode = mdLook THEN LookNow
  ELSE IF mode = mdPing THEN PingNow
  ELSE IF (mode = mdConn) OR (mode = mdTel) THEN TelNow;
  breakNow := FALSE;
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
  PutBytes (netMenu, 'Start the Network Again', TRUE);
  PutBytes (netMenu, 'Serial Line Settings', TRUE);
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
VAR err: INTEGER;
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
           IF mode = mdLine THEN Prompt;
           Repaint;
         END;
      3: BEGIN
           { the provider forgets this program and every socket it had; NetOpen makes it a client again }
           IF mode <> mdLine THEN Say ('Stopped.');
           IF netUp THEN NetStop (err);
           netUp := FALSE;
           telSock := 0;
           Say ('Starting the network...');
           StartSoon (FALSE);
         END;
      4: BEGIN
           SlMenu;
           Repaint;
         END;
    END;
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

{ ---- the commands typed before ---- }

PROCEDURE HistKeep;
VAR i: INTEGER;
BEGIN
  IF LENGTH (cmdText) > 0 THEN
    IF (histN = 0) OR (histText[histN - 1] <> cmdText) THEN
      BEGIN
        IF histN = histMax THEN
          BEGIN
            FOR i := 1 TO histMax - 1 DO histText[i - 1] := histText[i];
            histN := histMax - 1;
          END;
        histText[histN] := cmdText;
        histN := histN + 1;
      END;
  histAt := histN;
END;

{ the line typed so far replaced by t }
PROCEDURE HistShow (t: LineStr);
VAR i: INTEGER;
BEGIN
  FOR i := 1 TO LENGTH (cmdText) DO
    BEGIN
      TermOut (CHR (8));
      TermOut (' ');
      TermOut (CHR (8));
    END;
  cmdText := t;
  FOR i := 1 TO LENGTH (t) DO TermOut (t[i]);
END;

{ an arrow key (keyCap, above): on the command line up and down go through the commands kept; in a telnet
  session the four go to the far end as a VT100's (ESC [ A to D) }
PROCEDURE DoArrow (k: INTEGER);
BEGIN
  IF mode = mdTel THEN
    BEGIN
      TelPut (27);
      TelPut (91);
      IF k = kcUp THEN TelPut (65)
      ELSE IF k = kcDown THEN TelPut (66)
      ELSE IF k = kcRight THEN TelPut (67)
      ELSE TelPut (68);
      TelSend;
    END
  ELSE IF mode = mdLine THEN
    BEGIN
      IF (k = kcUp) AND (histAt > 0) THEN
        BEGIN
          histAt := histAt - 1;
          HistShow (histText[histAt]);
        END
      ELSE IF (k = kcDown) AND (histAt < histN) THEN
        BEGIN
          histAt := histAt + 1;
          IF histAt = histN THEN HistShow ('') ELSE HistShow (histText[histAt]);
        END;
    END;
  IF anyDirty THEN Repaint;
END;

PROCEDURE DoKey (c: CHAR; apple: BOOLEAN);
VAR n: INTEGER;
BEGIN
  n := ORD (c);
  IF apple AND (c = '.') THEN breakNow := TRUE
  ELSE IF mode = mdTel THEN
    BEGIN
      IF apple THEN
        BEGIN
          IF (n >= 97) AND (n <= 122) THEN TelPut (n - 96)          { a to z }
          ELSE IF (n >= 64) AND (n <= 95) THEN TelPut (n - 64);     { @ A to Z [ \ ] ^ _ }
        END
      ELSE IF n = 13 THEN
        BEGIN
          TelPut (13);
          TelPut (10);
          IF NOT telEcho THEN
            BEGIN
              TermOut (CHR (13));
              TermOut (CHR (10));
            END;
        END
      ELSE IF n < 128 THEN
        BEGIN
          TelPut (n);
          IF n = 255 THEN TelPut (255);
          IF NOT telEcho THEN TermOut (c);
        END;
      TelSend;
    END
  ELSE IF (mode = mdLine) AND NOT apple THEN
    BEGIN
      IF n = 8 THEN
        BEGIN
          IF LENGTH (cmdText) > 0 THEN
            BEGIN
              DELETE (cmdText, LENGTH (cmdText), 1);
              TermOut (CHR (8));
              TermOut (' ');
              TermOut (CHR (8));
            END;
        END
      ELSE IF n = 13 THEN
        BEGIN
          HistKeep;
          TermOut (CHR (13));
          TermOut (CHR (10));
          RunLine;
        END
      ELSE IF (n >= 32) AND (n < 127) AND (LENGTH (cmdText) < 76) THEN
        BEGIN
          cmdText := CONCAT (cmdText, ' ');
          cmdText[LENGTH (cmdText)] := c;
          TermOut (c);
        END;
    END;
  IF anyDirty THEN Repaint;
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
        netShown := FALSE;
        NameAside;
        Measure;
        FolderSize (myWindow, winWide, winHigh, FALSE);
        DrawAll;
        IF myWindow = activeFolder THEN ShowMenus;
        IF NOT everOpen THEN
          BEGIN
            everOpen := TRUE;
            Say ('Aurora68 Network. Type help for the commands.');
            Say ('Starting the network...');
            StartSoon (FALSE);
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
            control characters in a telnet session and go to DoKey }
          menu := 0;
          IF theEvent.appleKey THEN MenuKey (theEvent.ascii, menu, item);
          IF menu <> 0 THEN DoMenu (menu, item)
          ELSE IF (NOT theEvent.appleKey) AND ((ORD (theEvent.keyCap) = kcUp) OR (ORD (theEvent.keyCap) = kcDown)
                  OR (ORD (theEvent.keyCap) = kcLeft) OR (ORD (theEvent.keyCap) = kcRight)) THEN
            DoArrow (ORD (theEvent.keyCap))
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
        IF theEvent.who = myWindow THEN
          BEGIN
            DrawAll;
            netShown := TRUE;
          END;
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
  { the provider would see this program gone by itself in time; telling it frees the sockets now }
  IF netUp THEN NetStop (err);
  netUp := FALSE;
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
  netLater := FALSE;
  netShown := FALSE;
  netYield := 0;
  netAgain := FALSE;
  myWindow := NIL;
  netUp := FALSE;
  mode := mdLine;
  cmdText := '';
  telSock := 0;
  txLen := 0;
  there := A68There = 1;
  breakNow := FALSE;
  { the colour plane, for a BBS's colours (above) }
  colOK := FALSE;
  colWide := FALSE;
  IF there THEN
    IF A68Call (regLevel, 0) >= 8 THEN
      BEGIN
        colOK := A68Call (regColour, 0) = 1;
        colWide := colOK AND (A68Call (regLevel, 0) >= 9);
      END;
  FOR err := 0 TO lastRow DO rowCol[err] := FALSE;
  histN := 0;
  histAt := 0;
  saveRow := 0;
  saveCol := 0;
  iacState := 0;
  AnsiReset;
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
        ELSE IF netLater AND (myWindow <> NIL) THEN StartLate
        ELSE IF (mode <> mdLine) AND (myWindow <> NIL) THEN NetTurn   { NetWait lets the others run }
        ELSE LetOthersRun;
      END
    ELSE
      BEGIN
        GetEvent (theEvent);
        DoEvent;
      END;
  UNTIL toldToDie;
END.
