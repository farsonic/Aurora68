{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68net.pas - Aurora68 Network, for the Lisa Office System (the Lisa name: A68/NET.TEXT): the network's }
{ settings and its state, in one window. The settings: the connection (the Aurora68 network card, or   }
{ a serial line with SLIP, its port and speed) and the IPv4 address (by DHCP, or by hand: the address,  }
{ the mask, the router and a name server). The state: the provider, the link, the addresses as they    }
{ are now, looked at again every few seconds. Apply puts the settings to use; Test sends an echo to the }
{ router (or the serial line's other end) and says whether it came back.                               }
{                                                                                                      }
{ Backstory. From 14 December 2026 this tool was a terminal: ping, telnet, lookup and the serial        }
{ command, typed on a command line of its own (that history is at the top of a68term.pas, which is     }
{ that terminal now). 16 December 2026, the owner: "perhaps it needs to be a tool that just shows the   }
{ IP address details from DHCP or allow static assignment and device, SLIP or Aurora NIC and another    }
{ app for the terminal interactivity?", then "Build the split". So Aurora68 Terminal (tool 74) took the }
{ commands, and this tool became a settings window in the manner of the Lisa's own Preferences: choices }
{ are boxes clicked, addresses are typed in fields, nothing happens until Apply.                        }
{                                                                                                      }
{ Where the settings live. Two files on the startup disk, beside LisaTCP.n68, which the LisaTCP unit   }
{ reads in every program's NetStart (tools/lisa/lisatcp; Riptide's docs/LISATCP.md, sections 11.2 and   }
{ 11.3): LisaTCP.slip, nine longs ('LSLP', version 1, on, port, speed, the Lisa's address, the other   }
{ end's, a name server, the MTU), and LisaTCP.addr, seven longs ('LADR', version 1, how: 1 DHCP or 2 by }
{ hand, then the address, mask, router and name server, 0 for none). A serial line switched on comes    }
{ before the card. An address by hand is LisaTCP's CONFIG (opcode 27): on the card it is the card's,   }
{ for every program, and every program's NetStart sends it again from LisaTCP.addr, which changes       }
{ nothing when it is already so; on a Lisa alone each program's own stack takes it at its start.        }
{                                                                                                      }
{ Apply: a change of connection, or of the serial line's settings, starts the network again (the       }
{ serial line is opened when the provider starts). A change of address on the card is sent as CONFIG   }
{ first and written to LisaTCP.addr only if the provider took it, so the file never holds what was     }
{ refused. A serial line's addresses are set at both ends by hand: SLIP has no DHCP.                    }
{                                                                                                      }
{ The start keeps what the terminal learned the same day (a68term.pas, "technical difficulties"): the   }
{ network is started by the main loop, after the desktop's first update of the window has been          }
{ answered (StartSoon, StartLate), never inside an event.                                               }
{                                                                                                      }
{ Lisa Pascal reads the first eight characters of a name: every name here differs within them.         }
{ Built on the Workshop by tools/lisa/lisa-a68tools.sh, or by lisa-lpcc.sh. What a tool owes the        }
{ desktop is as in a68info.pas.                                                                         }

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
  leftEdge  = 8;
  fileId    = 1;
  netId     = 2;
  yieldMax  = 200;        { turns given to the others before the network is started without that }
  lookMs    = 3000;       { the state is looked at again this often }
  testMs    = 6000;       { an echo not back by then has no answer }
  nStat     = 10;         { the state's lines; the last is the note }
  setRows   = 8;          { the settings' rows: the serial line's are the most }
  fieldMax  = 15;         { 255.255.255.255 }

  regMillis = 17;         { lisa_board.h, LISA_CALL_MILLIS: milliseconds the machine has run, low and high }

  slFile    = 'LisaTCP.slip';
  slMagic   = $4C534C50;  { 'LSLP' }
  adFile    = 'LisaTCP.addr';
  adMagic   = $4C414452;  { 'LADR' }

TYPE
  LineStr  = STRING[100];
  FieldStr = STRING[15];
  { LisaTCP.slip: nine longs }
  SlSet    = RECORD
               magic, version, on, port, baud, local, peer, dns, mtu: LONGINT;
             END;
  { LisaTCP.addr: seven longs }
  AdSet    = RECORD
               magic, version, how, addr, mask, router, dns: LONGINT;
             END;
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
  netMenu   : MenuInfo;
  menuUsed  : INTEGER;
  there     : BOOLEAN;    { Aurora68's Lisa: A68Call may be made (a68call.asm, A68There) }
  netUp     : BOOLEAN;    { NetStart has made this program LisaTCP's client }
  everOpen  : BOOLEAN;
  netLater  : BOOLEAN;    { the network is to be started by the main loop (StartLate) }
  netShown  : BOOLEAN;    { the desktop's update of the window has been answered since it opened }
  netYield  : INTEGER;    { turns given to the others since StartSoon }
  cellWide  : INTEGER;
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  rowHigh   : INTEGER;    { a row of the settings }
  statTop   : INTEGER;    { where the state's lines begin }
  winWide   : INTEGER;
  winHigh   : INTEGER;
  { the settings as shown; fText 1 to 4 the card's address, mask, router, name server; 5 to 7 the serial
    line's: the Lisa's address, the other end's, a name server }
  useSlip   : BOOLEAN;
  byHand    : BOOLEAN;
  serPort   : INTEGER;    { 1 Serial A, 2 Serial B }
  serBaud   : LONGINT;
  fText     : ARRAY [1..7] OF FieldStr;
  fActive   : INTEGER;    { the field typed into, 1 to the fields shown; 0 none }
  speeds    : ARRAY [1..7] OF LONGINT;
  { as the files have them }
  oldSl     : SlSet;
  haveSl    : BOOLEAN;
  oldAd     : AdSet;
  haveAd    : BOOLEAN;
  { where things are drawn, for clicks; an empty rectangle is not shown }
  cardBox   : Rect;
  slipBox   : Rect;
  portBox   : ARRAY [1..2] OF Rect;
  baudBox   : ARRAY [1..7] OF Rect;
  dhcpBox   : Rect;
  handBox   : Rect;
  fieldBox  : ARRAY [1..4] OF Rect;
  testBox   : Rect;
  applyBox  : Rect;
  { the state }
  stText    : ARRAY [1..nStat] OF LineStr;
  stShown   : ARRAY [1..nStat] OF LineStr;
  lastSt    : NetStatus;
  haveSt    : BOOLEAN;
  nextLook  : LONGINT;
  { Test }
  testing   : BOOLEAN;
  testQ     : INTEGER;
  testTo    : NetAddr;
  testEnd   : LONGINT;
  breakNow  : BOOLEAN;

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

{ ---------------- words and numbers ---------------- }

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

PROCEDURE AddAddr (VAR s: LineStr; a: NetAddr);
VAR t: NetShort;
BEGIN
  IF a.family = nfNone THEN s := CONCAT (s, 'none')
  ELSE
    BEGIN
      NetForm (a, t);
      s := CONCAT (s, t);
    END;
END;

PROCEDURE HexAdd (VAR s: LineStr; b: INTEGER);
VAR d: STRING[16];
BEGIN
  d := '0123456789abcdef';
  s := CONCAT (s, '  ');
  s[LENGTH (s) - 1] := d[b DIV 16 + 1];
  s[LENGTH (s)] := d[b MOD 16 + 1];
END;

{ LisaTCP's results in words (docs/LISATCP.md, section 7) }
PROCEDURE ErrWords (VAR s: LineStr; err: INTEGER);
BEGIN
  CASE err OF
    neNoProv:  s := CONCAT (s, 'there is no network here');
    neBadAddr: s := CONCAT (s, 'not an address this network can use');
    neTimeout: s := CONCAT (s, 'no answer in time');
    neUnreach: s := CONCAT (s, 'no way there');
    neNoCap:   s := CONCAT (s, 'the network cannot do that');
    neBusy:    s := CONCAT (s, 'another tool has the network');
    neNoMem:   s := CONCAT (s, 'not enough memory for the network');
    neNoNet:   s := CONCAT (s, 'no link, or no address yet');
    neGone:    s := CONCAT (s, 'the network card started again');
    neBadArg:  s := CONCAT (s, 'the provider does not know that setting');
    OTHERWISE
      BEGIN
        s := CONCAT (s, 'error ');
        AddNum (s, err);
      END;
  END;
END;

{ ---------------- addresses as text, as NetAddr and as the files' longs ---------------- }

{ an IPv4 address as a long, as the files keep it; 0 for none }
FUNCTION AddrLong (a: NetAddr): LONGINT;
VAR hi: INTEGER;
BEGIN
  AddrLong := 0;
  IF a.family = nfIPv4 THEN
    BEGIN
      hi := a.bytes[0];
      IF hi >= 128 THEN hi := hi - 256;
      AddrLong := ((ORD4 (hi) * 256 + a.bytes[1]) * 256 + a.bytes[2]) * 256 + a.bytes[3];
    END;
END;

PROCEDURE LongAddr (v: LONGINT; VAR a: NetAddr);
VAR i, b: INTEGER;
BEGIN
  a.port := 0;
  FOR i := 0 TO 15 DO a.bytes[i] := 0;
  IF v = 0 THEN a.family := nfNone
  ELSE
    BEGIN
      a.family := nfIPv4;
      FOR i := 3 DOWNTO 0 DO
        BEGIN
          b := v MOD 256;
          IF b < 0 THEN b := b + 256;
          a.bytes[i] := b;
          v := (v - b) DIV 256;
        END;
    END;
END;

PROCEDURE LongText (v: LONGINT; VAR t: FieldStr);
VAR a: NetAddr;
    s: NetShort;
BEGIN
  t := '';
  IF v <> 0 THEN
    BEGIN
      LongAddr (v, a);
      NetForm (a, s);
      IF LENGTH (s) <= fieldMax THEN t := s;
    END;
END;

{ a field as an address: TRUE if it is an IPv4 address, or empty (nfNone) }
FUNCTION TextAddr (t: FieldStr; VAR a: NetAddr): BOOLEAN;
VAR err, i: INTEGER;
    n: NetText;
BEGIN
  TextAddr := TRUE;
  a.family := nfNone;
  a.port := 0;
  FOR i := 0 TO 15 DO a.bytes[i] := 0;
  IF LENGTH (t) > 0 THEN
    BEGIN
      n := t;
      NetParse (err, n, a);
      IF (err <> 0) OR (a.family <> nfIPv4) THEN
        BEGIN
          TextAddr := FALSE;
          a.family := nfNone;
        END;
    END;
END;

{ ---------------- the two files ---------------- }

{ n bytes at where from the file: TRUE if all of them came }
FUNCTION GetFile (name: Pathname; where, n: LONGINT): BOOLEAN;
VAR err, e2, ref: INTEGER;
    got: LONGINT;
BEGIN
  GetFile := FALSE;
  OPEN (err, name, ref, [dread]);
  IF err <= 0 THEN
    BEGIN
      READ_DATA (err, ref, where, n, got, absolute, 0);
      CLOSE_OBJECT (e2, ref);
      IF (err <= 0) AND (got = n) THEN GetFile := TRUE;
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

{ the settings as the files have them, or the defaults: the card, by DHCP; for the serial line Serial B
  at 19200 baud, as the SLIP floppy's instructions have it (docs/28) }
PROCEDURE LoadSet;
VAR name: Pathname;
    i: INTEGER;
BEGIN
  FOR i := 1 TO 7 DO fText[i] := '';
  useSlip := FALSE;
  byHand := FALSE;
  serPort := 2;
  serBaud := 19200;
  name := slFile;
  haveSl := GetFile (name, ORD4 (@oldSl), 36);
  IF haveSl THEN
    haveSl := (oldSl.magic = slMagic) AND (oldSl.version = 1) AND (oldSl.port >= 1) AND (oldSl.port <= 2);
  IF haveSl THEN
    BEGIN
      useSlip := oldSl.on = 1;
      serPort := oldSl.port;
      serBaud := oldSl.baud;
      LongText (oldSl.local, fText[5]);
      LongText (oldSl.peer, fText[6]);
      LongText (oldSl.dns, fText[7]);
    END;
  name := adFile;
  haveAd := GetFile (name, ORD4 (@oldAd), 28);
  IF haveAd THEN
    haveAd := (oldAd.magic = adMagic) AND (oldAd.version = 1) AND (oldAd.how >= 1) AND (oldAd.how <= 2);
  IF haveAd THEN
    BEGIN
      byHand := oldAd.how = 2;
      LongText (oldAd.addr, fText[1]);
      LongText (oldAd.mask, fText[2]);
      LongText (oldAd.router, fText[3]);
      LongText (oldAd.dns, fText[4]);
    END;
END;

{ ---------------- the window ---------------- }

{ the fields shown now: 4 the card's by hand, 3 the serial line's, 0 with DHCP }
FUNCTION NFields: INTEGER;
BEGIN
  IF useSlip THEN NFields := 3
  ELSE IF byHand THEN NFields := 4
  ELSE NFields := 0;
END;

{ field i as shown, in fText }
FUNCTION FieldAt (i: INTEGER): INTEGER;
BEGIN
  IF useSlip THEN FieldAt := i + 4 ELSE FieldAt := i;
END;

{ the window's size: the settings' eight rows, then the state's ten lines; it fits a Lisa's own screen }
PROCEDURE Measure;
VAR info: FontInfo;
BEGIN
  SetPort (myWindow);
  TextFont (p12Tile);
  GetFontInfo (info);
  cellWide := CharWidth ('M');
  IF cellWide < 4 THEN cellWide := 7;
  lineBase := info.ascent;
  lineHigh := info.ascent + info.descent + info.leading;
  IF lineHigh < 8 THEN lineHigh := 12;
  rowHigh := lineHigh + 7;
  statTop := 6 + setRows * rowHigh + 8;
  winWide := leftEdge * 2 + 62 * cellWide;
  winHigh := statTop + 4 + nStat * (lineHigh + 1) + 4;
END;

{ s cut, with '...', to fit in w pixels }
PROCEDURE Fit (VAR s: LineStr; w: INTEGER);
BEGIN
  IF StringWidth (s) > w THEN
    BEGIN
      WHILE (LENGTH (s) > 0) AND (StringWidth (CONCAT (s, '...')) > w) DO
        Delete (s, LENGTH (s), 1);
      s := CONCAT (s, '...');
    END;
END;

{ a choice at x on the row at y: framed, and inverted if it is the one chosen; x moves past it }
PROCEDURE DrawPick (VAR r: Rect; VAR x: INTEGER; y: INTEGER; s: LineStr; on: BOOLEAN);
BEGIN
  SetRect (r, x, y, x + StringWidth (s) + 2 * cellWide, y + lineHigh + 3);
  EraseRect (r);
  FrameRect (r);
  MoveTo (x + cellWide, y + lineBase + 2);
  DrawString (s);
  IF on THEN
    BEGIN
      InsetRect (r, 1, 1);
      InvertRect (r);
      InsetRect (r, -1, -1);
    END;
  x := r.right + cellWide;
END;

PROCEDURE DrawBox (r: Rect; s: LineStr; heavy: BOOLEAN);
BEGIN
  EraseRect (r);
  FrameRoundRect (r, 10, 10);
  IF heavy THEN
    BEGIN
      InsetRect (r, -2, -2);
      PenSize (2, 2);
      FrameRoundRect (r, 14, 14);
      PenSize (1, 1);
      InsetRect (r, 2, 2);
    END;
  MoveTo ((r.left + r.right - StringWidth (s)) DIV 2, r.top + lineBase + 3);
  DrawString (s);
END;

{ a row's name, at the left }
PROCEDURE Caption (y: INTEGER; s: LineStr);
BEGIN
  MoveTo (leftEdge, y + lineBase + 2);
  DrawString (s);
END;

{ the settings, above the state }
PROCEDURE DrawSets;
VAR r: Rect;
    x, y, i, k, fx: INTEGER;
    s: LineStr;
BEGIN
  SetRect (r, 0, 0, winWide, statTop - 2);
  EraseRect (r);
  SetRect (portBox[1], 0, 0, 0, 0);
  portBox[2] := portBox[1];
  FOR i := 1 TO 7 DO baudBox[i] := portBox[1];
  dhcpBox := portBox[1];
  handBox := portBox[1];
  FOR i := 1 TO 4 DO fieldBox[i] := portBox[1];
  fx := leftEdge + 14 * cellWide;
  y := 6;
  TextFace ([bold]);
  Caption (y, 'Connection');
  TextFace ([]);
  x := fx;
  DrawPick (cardBox, x, y, 'Aurora68 network card', NOT useSlip);
  DrawPick (slipBox, x, y, 'Serial line (SLIP)', useSlip);
  y := y + rowHigh;
  IF useSlip THEN
    BEGIN
      Caption (y, 'Port');
      x := fx;
      DrawPick (portBox[1], x, y, 'Serial A', serPort = 1);
      DrawPick (portBox[2], x, y, 'Serial B', serPort = 2);
      y := y + rowHigh;
      Caption (y, 'Speed (baud)');
      x := fx;
      FOR i := 1 TO 7 DO
        BEGIN
          s := '';
          AddNum (s, speeds[i]);
          DrawPick (baudBox[i], x, y, s, serBaud = speeds[i]);
        END;
      y := y + rowHigh;
    END;
  TextFace ([bold]);
  Caption (y, 'IPv4 address');
  TextFace ([]);
  IF useSlip THEN
    BEGIN
      MoveTo (fx, y + lineBase + 2);
      DrawString ('by hand, at both ends of the line');
    END
  ELSE
    BEGIN
      x := fx;
      DrawPick (dhcpBox, x, y, 'By DHCP', NOT byHand);
      DrawPick (handBox, x, y, 'By hand', byHand);
    END;
  y := y + rowHigh;
  FOR i := 1 TO NFields DO
    BEGIN
      IF useSlip THEN
        CASE i OF
          1: s := 'This Lisa';
          2: s := 'Other end';
          3: s := 'Name server';
        END
      ELSE
        CASE i OF
          1: s := 'Address';
          2: s := 'Mask';
          3: s := 'Router';
          4: s := 'Name server';
        END;
      Caption (y, s);
      SetRect (fieldBox[i], fx, y, fx + 18 * cellWide, y + lineHigh + 3);
      FrameRect (fieldBox[i]);
      k := FieldAt (i);
      MoveTo (fx + 3, y + lineBase + 2);
      DrawString (fText[k]);
      IF i = fActive THEN
        BEGIN
          { the insertion point, after the last character }
          x := fx + 3 + StringWidth (fText[k]);
          MoveTo (x, y + 2);
          LineTo (x, y + lineHigh);
        END;
      IF ((i = 3) AND (NOT useSlip)) OR ((i = NFields) AND (i >= 3)) THEN
        BEGIN
          MoveTo (fieldBox[i].right + cellWide, y + lineBase + 2);
          DrawString ('(empty: none)');
        END;
      y := y + rowHigh;
    END;
  { Test and Apply, at the foot of the settings, on the right }
  y := statTop - 8 - rowHigh;
  SetRect (applyBox, winWide - leftEdge - 12 * cellWide, y, winWide - leftEdge, y + lineHigh + 5);
  DrawBox (applyBox, 'Apply', TRUE);
  SetRect (testBox, applyBox.left - 14 * cellWide, y, applyBox.left - 2 * cellWide, y + lineHigh + 5);
  DrawBox (testBox, 'Test', FALSE);
  MoveTo (0, statTop - 4);
  LineTo (winWide, statTop - 4);
  MoveTo (0, statTop - 3);
  LineTo (winWide, statTop - 3);
END;

{ one of the state's lines }
PROCEDURE DrawStat (i: INTEGER);
VAR r: Rect;
    y: INTEGER;
    s: LineStr;
BEGIN
  y := statTop + 4 + (i - 1) * (lineHigh + 1);
  SetRect (r, 0, y, winWide, y + lineHigh + 1);
  EraseRect (r);
  s := stText[i];
  Fit (s, winWide - 2 * leftEdge);
  IF i = 1 THEN TextFace ([bold]);
  MoveTo (leftEdge, y + lineBase);
  DrawString (s);
  TextFace ([]);
  stShown[i] := stText[i];
END;

{ the lines that changed since they were drawn }
PROCEDURE DrawLook;
VAR i: INTEGER;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      TextFont (p12Tile);
      FOR i := 1 TO nStat DO
        IF stText[i] <> stShown[i] THEN DrawStat (i);
    END;
END;

PROCEDURE DrawAll;
VAR i: INTEGER;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      TextFont (p12Tile);
      EraseRect (myWindow^.portRect);
      DrawSets;
      FOR i := 1 TO nStat DO DrawStat (i);
    END;
END;

{ the settings again, after a click or a key }
PROCEDURE Redraw;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      TextFont (p12Tile);
      DrawSets;
    END;
END;

{ the note: the line at the foot, what the last Apply or Test came to }
PROCEDURE SetNote (s: LineStr);
BEGIN
  stText[nStat] := s;
  DrawLook;
END;

PROCEDURE NoteErr (what: LineStr; err: INTEGER);
VAR s: LineStr;
BEGIN
  s := CONCAT (what, ': ');
  ErrWords (s, err);
  s := CONCAT (s, '.');
  SetNote (s);
END;

{ ---------------- the network's state ---------------- }

{ 15 December 2026 (in the terminal): without Aurora68 the library's clock }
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

PROCEDURE NoState (s: LineStr);
VAR i: INTEGER;
BEGIN
  stText[1] := s;
  FOR i := 2 TO nStat - 1 DO stText[i] := '';
  haveSt := FALSE;
END;

{ the state as the provider gives it now, in the lines; drawn where it changed }
PROCEDURE Look;
VAR err, i, k: INTEGER;
    st: NetStatus;
    s: LineStr;
    any: BOOLEAN;
BEGIN
  nextLook := Millis + lookMs;
  IF netUp THEN
    BEGIN
      NetInfo (err, st);
      IF err <> 0 THEN
        BEGIN
          IF err = neGone THEN netUp := FALSE;
          s := 'The network: ';
          ErrWords (s, err);
          IF err = neGone THEN s := CONCAT (s, '; Start the Network Again in the Network menu');
          NoState (s);
        END
      ELSE
        BEGIN
          lastSt := st;
          haveSt := TRUE;
          stText[1] := CONCAT ('Network: ', st.provider);
          s := 'Link: ';
          IF st.link = 0 THEN s := CONCAT (s, 'none')
          ELSE
            BEGIN
              s := CONCAT (s, 'up');
              CASE st.medium OF
                1: s := CONCAT (s, ', Ethernet');
                2: s := CONCAT (s, ', WiFi');
                3: s := CONCAT (s, ', a serial line (SLIP)');
                OTHERWISE ;
              END;
            END;
          stText[2] := s;
          s := 'Address: ';
          IF st.v4.family = nfNone THEN s := CONCAT (s, 'none yet')
          ELSE AddAddr (s, st.v4);
          CASE st.how OF
            nhDHCP:   s := CONCAT (s, ', by DHCP');
            nhHand:   s := CONCAT (s, ', set by hand');
            nhSerial: s := CONCAT (s, ', the serial line''s');
            OTHERWISE ;
          END;
          stText[3] := s;
          s := 'Mask: ';
          AddAddr (s, st.mask);
          s := CONCAT (s, '    Router: ');
          AddAddr (s, st.router);
          stText[4] := s;
          s := 'Name server: ';
          AddAddr (s, st.dns);
          stText[5] := s;
          any := FALSE;
          FOR i := 0 TO 5 DO
            IF st.hw[i] <> 0 THEN any := TRUE;
          s := '';
          IF any THEN
            BEGIN
              s := 'Hardware address: ';
              FOR i := 0 TO 5 DO
                BEGIN
                  IF i > 0 THEN s := CONCAT (s, ':');
                  HexAdd (s, st.hw[i]);
                END;
            END;
          stText[6] := s;
          k := st.nv6;
          IF k > 3 THEN k := 3;
          FOR i := 1 TO 3 DO
            BEGIN
              s := '';
              IF i <= k THEN
                BEGIN
                  s := 'IPv6: ';
                  AddAddr (s, st.v6[i]);
                END;
              stText[6 + i] := s;
            END;
        END;
    END;
  DrawLook;
END;

PROCEDURE NetOpen;
VAR err: INTEGER;
    s: LineStr;
BEGIN
  IF NOT netUp THEN
    BEGIN
      NetStart (err, 'Aurora68 Network');
      IF err = 0 THEN netUp := TRUE
      ELSE
        BEGIN
          NoState ('Network: none');
          IF err = neNoProv THEN
            BEGIN
              IF there THEN s := 'No network card''s program (lisa-net.a68), and no LisaTCP.n68 on this disk.'
              ELSE s := 'No LisaTCP.n68 on this Lisa''s startup disk.';
              SetNote (s);
            END
          ELSE IF (err = neNoNet) AND useSlip AND (NetLinkOS <> 0) THEN
            BEGIN
              s := 'The serial port would not open (Lisa OS error ';
              AddNum (s, NetLinkOS);
              s := CONCAT (s, ').');
              SetNote (s);
            END
          ELSE NoteErr ('No network', err);
        END;
    END;
  Look;
END;

{ 16 December 2026: the network is started by the main loop, never inside an event (a68term.pas has why) }
PROCEDURE StartSoon;
BEGIN
  netLater := TRUE;
  netYield := 0;
  NoState ('Network: starting...');
  DrawLook;
END;

{ the main loop's turn while netLater: a few turns to the others first; after an open, until the
  window's update came (or yieldMax turns) }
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
    END;
END;

{ the provider forgets this program; StartLate makes it a client again, with the files' settings }
PROCEDURE NetAgain;
VAR err: INTEGER;
BEGIN
  testing := FALSE;
  IF netUp THEN NetStop (err);
  netUp := FALSE;
  StartSoon;
END;

{ ---------------- Apply and Test ---------------- }

{ the settings shown, checked, written and put to use }
PROCEDURE Apply;
VAR a: ARRAY [1..7] OF NetAddr;
    i, err, bad, lo, hi: INTEGER;
    sl: SlSet;
    ad: AdSet;
    name: Pathname;
    again, slChange: BOOLEAN;
    s: LineStr;
BEGIN
  testing := FALSE;
  FOR i := 1 TO 7 DO
    IF NOT TextAddr (fText[i], a[i]) THEN a[i].family := nfNone;
  { the fields that count: the serial line's, the card's by hand, or none }
  lo := 1;
  hi := 0;
  IF useSlip THEN
    BEGIN
      lo := 5;
      hi := 7;
    END
  ELSE IF byHand THEN hi := 4;
  bad := 0;
  FOR i := hi DOWNTO lo DO
    IF NOT TextAddr (fText[i], a[i]) THEN bad := i;
  IF bad = 0 THEN
    IF useSlip THEN
      BEGIN
        IF a[5].family = nfNone THEN bad := 5
        ELSE IF a[6].family = nfNone THEN bad := 6;
      END
    ELSE IF byHand THEN
      BEGIN
        IF a[1].family = nfNone THEN bad := 1
        ELSE IF a[2].family = nfNone THEN bad := 2;
      END;
  IF bad <> 0 THEN
    BEGIN
      CASE bad OF
        1, 5: s := 'This Lisa''s address';
        2:    s := 'The mask';
        3:    s := 'The router';
        4, 7: s := 'The name server';
        6:    s := 'The other end''s address';
      END;
      s := CONCAT (s, ' is not an IPv4 address (four numbers 0 to 255, with dots).');
      IF bad > 4 THEN fActive := bad - 4 ELSE fActive := bad;
      Redraw;
      SetNote (s);
    END
  ELSE
    BEGIN
      { the serial line's file: on, with what is shown; off, keeping what it had }
      sl.magic := slMagic;
      sl.version := 1;
      sl.on := 0;
      sl.port := serPort;
      sl.baud := serBaud;
      sl.local := AddrLong (a[5]);
      sl.peer := AddrLong (a[6]);
      sl.dns := AddrLong (a[7]);
      sl.mtu := 0;
      IF useSlip THEN sl.on := 1
      ELSE IF haveSl THEN
        BEGIN
          sl := oldSl;
          sl.on := 0;
        END;
      IF haveSl THEN
        slChange := (sl.on <> oldSl.on)
                    OR ((sl.on = 1) AND ((sl.port <> oldSl.port) OR (sl.baud <> oldSl.baud)
                        OR (sl.local <> oldSl.local) OR (sl.peer <> oldSl.peer) OR (sl.dns <> oldSl.dns)))
      ELSE slChange := useSlip;
      ad.magic := adMagic;
      ad.version := 1;
      IF byHand THEN ad.how := 2 ELSE ad.how := 1;
      ad.addr := AddrLong (a[1]);
      ad.mask := AddrLong (a[2]);
      ad.router := AddrLong (a[3]);
      ad.dns := AddrLong (a[4]);
      err := 0;
      again := slChange OR (NOT netUp);
      { the card's address: CONFIG first, the file only if it was taken }
      IF (NOT useSlip) AND (NOT again) THEN
        BEGIN
          IF byHand THEN NetConfig (err, nhHand, a[1], a[2], a[3], a[4])
          ELSE NetConfig (err, nhDHCP, a[1], a[2], a[3], a[4]);
          IF err = neGone THEN
            BEGIN
              netUp := FALSE;
              again := TRUE;
              err := 0;
            END
          ELSE IF err <> 0 THEN NoteErr ('Not applied', err);
        END;
      IF err = 0 THEN
        BEGIN
          IF NOT useSlip THEN
            BEGIN
              name := adFile;
              err := PutFile (name, ORD4 (@ad), 28);
              IF err = 0 THEN
                BEGIN
                  oldAd := ad;
                  haveAd := TRUE;
                END;
            END;
          IF (err = 0) AND (slChange OR haveSl) THEN
            BEGIN
              name := slFile;
              err := PutFile (name, ORD4 (@sl), 36);
              IF err = 0 THEN
                BEGIN
                  oldSl := sl;
                  haveSl := TRUE;
                END;
            END;
          IF err <> 0 THEN
            BEGIN
              s := 'The settings were not written (Lisa OS error ';
              AddNum (s, err);
              s := CONCAT (s, ').');
              SetNote (s);
            END
          ELSE IF again THEN
            BEGIN
              SetNote ('Applied: the network starts again with these settings.');
              NetAgain;
            END
          ELSE IF useSlip THEN SetNote ('Nothing has changed.')
          ELSE IF byHand THEN
            BEGIN
              SetNote ('Applied: the address set by hand.');
              Look;
            END
          ELSE
            BEGIN
              SetNote ('Applied: the address by DHCP, which can take a few seconds.');
              Look;
            END;
        END;
    END;
END;

{ an echo to the router, or the serial line's other end, or the name server }
PROCEDURE Test;
VAR err: INTEGER;
    s: LineStr;
BEGIN
  testing := FALSE;
  IF NOT netUp THEN SetNote ('Test: the network has not started.')
  ELSE
    BEGIN
      Look;
      testTo.family := nfNone;
      IF haveSt THEN
        BEGIN
          IF lastSt.router.family <> nfNone THEN testTo := lastSt.router
          ELSE IF lastSt.dns.family <> nfNone THEN testTo := lastSt.dns;
        END;
      IF useSlip AND (testTo.family = nfNone) THEN
        IF NOT TextAddr (fText[6], testTo) THEN testTo.family := nfNone;
      IF testTo.family = nfNone THEN SetNote ('Test: there is no router or name server to try.')
      ELSE
        BEGIN
          NetPing (err, testTo, 56, testQ);
          IF err <> 0 THEN NoteErr ('Test', err)
          ELSE
            BEGIN
              testing := TRUE;
              breakNow := FALSE;
              testEnd := Millis + testMs;
              s := 'Test: an echo to ';
              AddAddr (s, testTo);
              s := CONCAT (s, '...');
              SetNote (s);
            END;
        END;
    END;
END;

{ the echo's answer, if it has come }
PROCEDURE TestNow;
VAR err, ttl: INTEGER;
    ms: LONGINT;
    s: LineStr;
BEGIN
  NetPingRes (err, testQ, ms, ttl);
  IF (err <> nwWait) OR breakNow OR (Millis - testEnd >= 0) THEN
    BEGIN
      testing := FALSE;
      s := 'Test: ';
      AddAddr (s, testTo);
      IF err = 0 THEN
        BEGIN
          s := CONCAT (s, ' answered in ');
          AddNum (s, ms);
          s := CONCAT (s, ' ms.');
        END
      ELSE IF breakNow THEN s := CONCAT (s, ': stopped.')
      ELSE IF (err = nwWait) OR (err = neTimeout) THEN s := CONCAT (s, ' did not answer.')
      ELSE
        BEGIN
          s := CONCAT (s, ': ');
          ErrWords (s, err);
          s := CONCAT (s, '.');
        END;
      SetNote (s);
    END;
  breakNow := FALSE;
END;

{ what the window does while nothing else happens }
PROCEDURE NetTurn;
VAR err: INTEGER;
    moved: BOOLEAN;
BEGIN
  NetWait (err, 100, moved);
  IF testing THEN TestNow;
  IF netUp AND (Millis - nextLook >= 0) THEN Look;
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
  { File/Print as Apple's own desk tools have it }
  StartMenu (fileMenu, fileId, 'File/Print');
  PutBytes (fileMenu, 'Set Aside Everything', TRUE);
  PutBytes (fileMenu, 'Set Aside', TRUE);
  PutBytes (fileMenu, '-', TRUE);
  PutBytes (fileMenu, 'Save & Put Away', TRUE);
  EndMenu (fileMenu);
  DisableItem (fileMenu, 3);
  asideName := '';
  StartMenu (netMenu, netId, 'Network');
  PutBytes (netMenu, 'Apply the Settings', TRUE);
  PutBytes (netMenu, 'Test the Network', TRUE);
  PutKeyed (netMenu, 'Stop the Test', '.');
  PutBytes (netMenu, '-', TRUE);
  PutBytes (netMenu, 'Undo the Changes', TRUE);
  PutBytes (netMenu, 'Start the Network Again', TRUE);
  EndMenu (netMenu);
  DisableItem (netMenu, 4);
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
      1: BEGIN
           Apply;
           Redraw;
         END;
      2: Test;
      3: breakNow := TRUE;
      5: BEGIN
           LoadSet;
           fActive := 0;
           IF NFields > 0 THEN fActive := 1;
           Redraw;
           SetNote ('The settings as they were last applied.');
         END;
      6: BEGIN
           SetNote ('');
           NetAgain;
         END;
    END;
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

{ a choice changed: the first field is the one typed into }
PROCEDURE Changed;
BEGIN
  fActive := 0;
  IF NFields > 0 THEN fActive := 1;
  Redraw;
  SetNote ('Not applied yet: Apply puts the settings to use.');
END;

PROCEDURE DoClick (pt: Point);
VAR i: INTEGER;
BEGIN
  IF PtInRect (pt, applyBox) THEN
    BEGIN
      InvertRect (applyBox);
      Apply;
      Redraw;
    END
  ELSE IF PtInRect (pt, testBox) THEN
    BEGIN
      InvertRect (testBox);
      Test;
      Redraw;
    END
  ELSE IF PtInRect (pt, cardBox) THEN
    BEGIN
      IF useSlip THEN
        BEGIN
          useSlip := FALSE;
          Changed;
        END;
    END
  ELSE IF PtInRect (pt, slipBox) THEN
    BEGIN
      IF NOT useSlip THEN
        BEGIN
          useSlip := TRUE;
          Changed;
        END;
    END
  ELSE IF PtInRect (pt, dhcpBox) THEN
    BEGIN
      IF byHand THEN
        BEGIN
          byHand := FALSE;
          Changed;
        END;
    END
  ELSE IF PtInRect (pt, handBox) THEN
    BEGIN
      IF NOT byHand THEN
        BEGIN
          byHand := TRUE;
          { empty fields begin with what DHCP gave, to be changed }
          IF haveSt AND (LENGTH (fText[1]) = 0) AND (lastSt.v4.family = nfIPv4) THEN
            BEGIN
              LongText (AddrLong (lastSt.v4), fText[1]);
              LongText (AddrLong (lastSt.mask), fText[2]);
              LongText (AddrLong (lastSt.router), fText[3]);
              LongText (AddrLong (lastSt.dns), fText[4]);
            END;
          Changed;
        END;
    END
  ELSE
    BEGIN
      FOR i := 1 TO 2 DO
        IF PtInRect (pt, portBox[i]) AND (serPort <> i) THEN
          BEGIN
            serPort := i;
            Changed;
          END;
      FOR i := 1 TO 7 DO
        IF PtInRect (pt, baudBox[i]) AND (serBaud <> speeds[i]) THEN
          BEGIN
            serBaud := speeds[i];
            Changed;
          END;
      FOR i := 1 TO NFields DO
        IF PtInRect (pt, fieldBox[i]) THEN
          BEGIN
            fActive := i;
            Redraw;
          END;
    END;
END;

{ typing: Tab the next field, Backspace, Return or Enter is Apply; an address has digits and dots, and no
  more than fifteen characters }
PROCEDURE DoKey (c: CHAR);
VAR n, k: INTEGER;
    t: FieldStr;
BEGIN
  n := ORD (c);
  IF (n = 13) OR (n = 3) THEN
    BEGIN
      Apply;
      Redraw;
    END
  ELSE IF fActive > 0 THEN
    BEGIN
      k := FieldAt (fActive);
      t := fText[k];
      IF n = 9 THEN
        BEGIN
          fActive := fActive + 1;
          IF fActive > NFields THEN fActive := 1;
        END
      ELSE IF n = 8 THEN
        BEGIN
          IF LENGTH (t) > 0 THEN DELETE (t, LENGTH (t), 1);
        END
      ELSE IF (((c >= '0') AND (c <= '9')) OR (c = '.')) AND (LENGTH (t) < fieldMax) THEN
        BEGIN
          t := CONCAT (t, ' ');
          t[LENGTH (t)] := c;
        END;
      IF t <> fText[k] THEN
        BEGIN
          fText[k] := t;
          stText[nStat] := 'Not applied yet: Apply puts the settings to use.';
        END;
      Redraw;
      DrawLook;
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
        netShown := FALSE;
        NameAside;
        Measure;
        FolderSize (myWindow, winWide, winHigh, FALSE);
        IF NOT everOpen THEN
          BEGIN
            LoadSet;
            IF NFields > 0 THEN fActive := 1;
          END;
        DrawAll;
        IF myWindow = activeFolder THEN ShowMenus;
        IF NOT everOpen THEN
          BEGIN
            everOpen := TRUE;
            StartSoon;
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
  IF netUp THEN NetStop (err);
  netUp := FALSE;
  IF NOT started THEN TellFiler (err, initFailed, internalError, NIL);
  ImDying;
END;

PROCEDURE Initialize;
VAR err, i: INTEGER;
    name: T_Ex_Name;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  everOpen := FALSE;
  netLater := FALSE;
  netShown := FALSE;
  netYield := 0;
  myWindow := NIL;
  netUp := FALSE;
  testing := FALSE;
  breakNow := FALSE;
  haveSt := FALSE;
  haveSl := FALSE;
  haveAd := FALSE;
  fActive := 0;
  nextLook := 0;
  there := A68There = 1;
  speeds[1] := 300;
  speeds[2] := 600;
  speeds[3] := 1200;
  speeds[4] := 2400;
  speeds[5] := 4800;
  speeds[6] := 9600;
  speeds[7] := 19200;
  useSlip := FALSE;
  byHand := FALSE;
  serPort := 2;
  serBaud := 19200;
  FOR i := 1 TO 7 DO fText[i] := '';
  FOR i := 1 TO nStat DO
    BEGIN
      stText[i] := '';
      stShown[i] := '';
    END;
  cellWide := 7;
  lineHigh := 12;
  lineBase := 9;
  rowHigh := 19;
  statTop := 170;
  winWide := 450;
  winHigh := 300;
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
        ELSE IF netUp AND (myWindow <> NIL) THEN NetTurn   { NetWait lets the others run }
        ELSE LetOthersRun;
      END
    ELSE
      BEGIN
        GetEvent (theEvent);
        DoEvent;
      END;
  UNTIL toldToDie;
END.
