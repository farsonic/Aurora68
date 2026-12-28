{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68radio.pas - Aurora68 Radio for the Lisa Office System (the Lisa name: A68/RAD.TEXT): internet     }
{ radio through LisaTCP and Aurora68's sound card.                                                     }
{                                                                                                      }
{ Backstory (28 December 2026). The owner asked "Can we port our Mac Audio player to the lisa with      }
{ internet radio". The Macintosh's Aurora68 Play (mac/piplay/radio.c, docs/09 "Internet radio in        }
{ Aurora68 Play") fetches a station's MP3 stream over plain http with MacTCP, takes the station's       }
{ titles out of it (Shoutcast's and Icecast's ICY metadata) and pours the rest into the sound card's    }
{ stream, which the Pi decodes. This is the same on the Lisa: the stream comes through LisaTCP          }
{ (tools/lisa/lisatcp, Riptide's docs/LISATCP.md), the card is the Lisa's (docs/28 section 95), and     }
{ the tool does what a Lisa of 1983 could: TCP and a little parsing, never decoding. What is ported, in }
{ Lisa Pascal and in the tool's own words: the request (HTTP/1.0 with "Icy-MetaData: 1"), the answer's  }
{ status line (HTTP or ICY) and headers, redirections (three at most, plain http only), a playlist's    }
{ first http:// stream (.pls, .m3u), the metadata blocks and their StreamTitle in UTF-8 or Latin-1 made }
{ into the Lisa's characters (the table is play/core/icy.c's), the card started paused and let go once  }
{ about three seconds are in hand, and a lost station asked for again after 1, 2, 4 ... 30 seconds      }
{ while the card plays what it holds. Not ported: HTTP/1.1's chunks (the request is HTTP/1.0, so a      }
{ server does not send them), the Library and music videos. The station list is Aurora68 Play's, made   }
{ into the file stations beside the tool by tools/lisa/mkstations.py: its [Group] headings are the      }
{ Stations menu (the Lisa's menus have no submenus), the window lists the group chosen.                 }
{                                                                                                      }
{ The stream is fed between events, five times a second while another tool is in front (Nap), as the  }
{ Clock ticks; the card holds up to two megabytes on the Pi, so the music goes on through a held menu.  }
{ The network is LisaTCP's and only one tool has it at a time: the tool starts it for a station and     }
{ lets it go when the radio stops. Lisa Pascal reads the first eight characters of a name: every name   }
{ here differs within them. Built by tools/lisa/lisa-lpcc.sh (radio). What a tool owes the desktop is   }
{ as in a68info.pas.                                                                                   }

PROGRAM A68Radio;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm,
     {$U A68/LTCP.OBJ} LisaTCP;

CONST
  heapSize  = 2000;       { the menus' texts live here: 4,000 bytes, as CHARs are two }
  menuRoom  = 900;
  fileId    = 1;
  radId     = 2;
  staId     = 3;
  itPlay    = 1;          { the Radio menu's items }
  itPause   = 2;
  itStop    = 3;
  itNext    = 5;
  itPrev    = 6;
  itOpen    = 8;
  itLouder  = 10;
  itSofter  = 11;
  regLevel  = 0;          { lisa_board.h: the information call's registers }
  regColour = 25;         { LISA_CALL_COLOUR, level 8 }
  regOn     = 29;         { LISA_CALL_COLOUR_ON, level 11 }
  regSound  = 97;         { LISA_CALL_SOUND, level 15: the card's slot, 0 none }
  opStatus  = 1;          { LISA_SOUND_* }
  opStart   = 2;
  opWrite   = 3;
  opStop    = 5;
  opPause   = 6;
  opResume  = 7;
  opVolume  = 8;
  fmtMpeg   = 1;
  cWhite    = 0;
  cBlack    = 1;
  cBlue     = 7;
  rxMax     = 4096;       { LisaTCP's largest exchange }
  turnMax   = 12;         { receives at most in one turn of the main loop }
  stMax     = 6143;       { the station file: mkstations.py MAX_BYTES less one }
  plMax     = 1023;       { a playlist: its first stream is near its start }
  maxSta    = 128;        { as Aurora68 Play }
  maxGrp    = 24;
  rowsMax   = 14;
  margin    = 8;
  fullVol   = 256;
  rsOff     = 0;          { the radio's state }
  rsConn    = 1;          { connecting }
  rsSend    = 2;          { sending the request }
  rsHead    = 3;          { reading the answer's status and headers }
  rsBody    = 4;          { the stream }
  rsList    = 5;          { a playlist's text }
  rsRetry   = 6;          { lost, and waiting to ask again }
  rsNet     = 7;          { the network started, waiting for its address }
  waitConn  = 30000;      { milliseconds: as Aurora68 Play }
  waitData  = 10000;
  waitPre   = 20000;
  waitNet   = 20000;      { for an address: the card's DHCP may still be under way when the network starts }
  meterSec  = 30;         { the buffer meter is full at 30 seconds, as Aurora68 Play's }

TYPE
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;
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
  radMenu   : MenuInfo;
  staMenu   : MenuInfo;
  menuUsed  : INTEGER;
  there     : BOOLEAN;    { Aurora68's Lisa: A68Call may be made }
  slot      : INTEGER;    { the sound card's slot, 0 none }
  colOk     : BOOLEAN;
  level     : INTEGER;

  { the station list: the file's bytes, and where each name and address is in them }
  stText    : PACKED ARRAY [0..stMax] OF CHAR;
  stBytes   : INTEGER;
  nSta      : INTEGER;
  nGrp      : INTEGER;
  staName, staNLen, staUrl, staULen, staGrp: ARRAY [1..maxSta] OF INTEGER;
  grpName, grpNLen, grpCount: ARRAY [1..maxGrp] OF INTEGER;
  selGrp    : INTEGER;    { the group the window shows }
  selSta    : INTEGER;    { the station chosen in it, 1 to its count }
  topRow    : INTEGER;    { the rows above the window's first }
  playGrp   : INTEGER;    { what plays: its group and place, 0 for an address typed }
  playSta   : INTEGER;
  listNote  : Str255;

  { the card }
  blk       : SndBlock;
  volume    : INTEGER;
  cState    : INTEGER;
  cKbits    : INTEGER;
  cBuffer   : LONGINT;    { bytes the card holds, not yet heard }
  outKind   : INTEGER;
  cardOn    : BOOLEAN;    { a stream has been started on the card }
  preBuf    : BOOLEAN;    { started paused, until enough is in hand }
  userPause : BOOLEAN;
  written   : LONGINT;    { bytes the card has taken since it started }
  tCard     : LONGINT;

  { the network and the station's answer }
  netOn     : BOOLEAN;    { NetStart has made this program LisaTCP's client }
  rs        : INTEGER;
  sock      : INTEGER;
  peerFam   : INTEGER;
  baseUrl   : Str255;     { the station's address as chosen; curUrl after redirections }
  curUrl    : Str255;
  hostName  : Str255;
  hostHdr   : Str255;
  urlPath   : Str255;
  hostPort  : LONGINT;
  redirs    : INTEGER;
  connGen   : INTEGER;    { one more for each connection, so that a receive's answer is not taken for the next's }
  gotAudio  : BOOLEAN;    { this station has played: a loss is asked for again }
  backoff   : LONGINT;
  retryAt   : LONGINT;
  tState    : LONGINT;
  tData     : LONGINT;
  farEnd    : BOOLEAN;    { the station closed the connection; what came before it is still to go }
  blocked   : BOOLEAN;    { the card took less than it was given: the rest waits in rxBuf }
  txBuf     : PACKED ARRAY [0..511] OF CHAR;
  txLen     : INTEGER;
  txDone    : LONGINT;
  rxBuf     : PACKED ARRAY [0..4095] OF CHAR;
  rxPos     : INTEGER;
  rxLen     : INTEGER;
  hLine     : Str255;
  hState    : INTEGER;    { 0 the status line, 1 the headers }
  hBytes    : LONGINT;
  hStatus   : INTEGER;
  hReason   : Str255;
  hType     : Str255;
  hLoc      : Str255;
  chunked   : BOOLEAN;
  metaint   : LONGINT;
  icyBr     : INTEGER;
  icyName   : Str255;
  aLeft     : LONGINT;    { audio bytes before the next metadata block }
  mState    : INTEGER;    { 1 inside a metadata block }
  mNeed     : INTEGER;
  mGot      : INTEGER;
  mtBuf     : PACKED ARRAY [0..255] OF CHAR;
  plBuf     : PACKED ARRAY [0..plMax] OF CHAR;
  plLen     : INTEGER;
  l1Mac     : PACKED ARRAY [0..95] OF CHAR;   { Latin-1's upper half in the Lisa's characters }
  nowTitle  : Str255;
  stName    : Str255;     { the station's name, or the address typed }
  message   : Str255;     { why the radio stopped, or empty }
  lostWhy   : Str255;

  { an address being typed }
  adOn      : BOOLEAN;
  adText    : Str255;

  { the window }
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  listTop   : INTEGER;
  rows      : INTEGER;
  winWidth  : INTEGER;
  winHigh   : INTEGER;
  shownSec  : LONGINT;
  dirty     : BOOLEAN;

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

{ ---------------- text ---------------- }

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

PROCEDURE AddCh (VAR s: Str255; c: CHAR);
VAR n: INTEGER;
BEGIN
  n := LENGTH (s);
  IF n < 255 THEN
    BEGIN
      s := CONCAT (s, ' ');
      s[n + 1] := c;
    END;
END;

PROCEDURE AddNum (VAR s: Str255; n: LONGINT);
VAR t: Str255;
BEGIN
  NumStr (n, t);
  s := CONCAT (s, t);
END;

FUNCTION LowCh (c: CHAR): CHAR;
BEGIN
  IF (c >= 'A') AND (c <= 'Z') THEN LowCh := CHR (ORD (c) + 32) ELSE LowCh := c;
END;

PROCEDURE LowStr (VAR s: Str255);
VAR i: INTEGER;
BEGIN
  FOR i := 1 TO LENGTH (s) DO s[i] := LowCh (s[i]);
END;

{ s from its from-th character on }
PROCEDURE TailOf (VAR d: Str255; s: Str255; from: INTEGER);
VAR i: INTEGER;
BEGIN
  d := '';
  FOR i := from TO LENGTH (s) DO AddCh (d, s[i]);
END;

{ s's first n characters }
PROCEDURE HeadOf (VAR d: Str255; s: Str255; n: INTEGER);
VAR i: INTEGER;
BEGIN
  d := '';
  IF n > LENGTH (s) THEN n := LENGTH (s);
  FOR i := 1 TO n DO AddCh (d, s[i]);
END;

{ without the spaces and tabs around it }
PROCEDURE TrimSp (VAR s: Str255);
VAR a, e, i: INTEGER;
    t: Str255;
    go: BOOLEAN;
BEGIN
  a := 1;
  e := LENGTH (s);
  go := TRUE;
  WHILE go DO
    IF a > e THEN go := FALSE
    ELSE IF (s[a] = ' ') OR (s[a] = CHR (9)) THEN a := a + 1
    ELSE go := FALSE;
  go := TRUE;
  WHILE go DO
    IF e < a THEN go := FALSE
    ELSE IF (s[e] = ' ') OR (s[e] = CHR (9)) THEN e := e - 1
    ELSE go := FALSE;
  t := '';
  FOR i := a TO e DO AddCh (t, s[i]);
  s := t;
END;

{ does s start with w (lower case), letters of either case alike? }
FUNCTION StartsW (s, w: Str255): BOOLEAN;
VAR i: INTEGER;
    ok: BOOLEAN;
BEGIN
  ok := LENGTH (s) >= LENGTH (w);
  i := 1;
  WHILE ok AND (i <= LENGTH (w)) DO
    BEGIN
      IF LowCh (s[i]) <> w[i] THEN ok := FALSE;
      i := i + 1;
    END;
  StartsW := ok;
END;

{ the number at the start of s, after spaces }
FUNCTION NumOf (s: Str255): LONGINT;
VAR i: INTEGER;
    v: LONGINT;
    go: BOOLEAN;
BEGIN
  v := 0;
  i := 1;
  go := TRUE;
  WHILE go DO
    IF i > LENGTH (s) THEN go := FALSE
    ELSE IF s[i] = ' ' THEN i := i + 1
    ELSE go := FALSE;
  go := TRUE;
  WHILE go DO
    IF i > LENGTH (s) THEN go := FALSE
    ELSE IF (s[i] < '0') OR (s[i] > '9') OR (v > 9999999) THEN go := FALSE
    ELSE
      BEGIN
        v := v * 10 + ORD (s[i]) - ORD ('0');
        i := i + 1;
      END;
  NumOf := v;
END;

FUNCTION HexVal (c: CHAR): INTEGER;
BEGIN
  IF (c >= '0') AND (c <= '9') THEN HexVal := ORD (c) - ORD ('0')
  ELSE IF (c >= 'A') AND (c <= 'F') THEN HexVal := ORD (c) - ORD ('A') + 10
  ELSE HexVal := 0;
END;

{ Latin-1's 0xA0-0xFF in Mac Roman, which the Lisa's characters are (play/core/icy.c's table) }
PROCEDURE InitL1;
VAR s: Str255;
    i: INTEGER;
BEGIN
  s := 'CAC1A2A3DBB47CA4ACA9BBC7C22DA8F8A1B13233ABB5A6E1FC31BCC83F3F3FC0CBE7E5CC8081AE82E983E6E8EDEAEBEC';
  FOR i := 0 TO 47 DO l1Mac[i] := CHR (HexVal (s[2 * i + 1]) * 16 + HexVal (s[2 * i + 2]));
  s := '3F84F1EEEFCD8578AFF4F2F386593FA78887898B8A8CBE8D8F8E9091939294953F969897999B9AD6BF9D9C9E9F793FD8';
  FOR i := 0 TO 47 DO l1Mac[48 + i] := CHR (HexVal (s[2 * i + 1]) * 16 + HexVal (s[2 * i + 2]));
END;

{ a character of Unicode in the Lisa's characters, or its nearest plain form, or a question mark }
FUNCTION MacOf (u: LONGINT): CHAR;
VAR c: CHAR;
    k: INTEGER;
BEGIN
  c := '?';
  k := 0;
  IF u < 256 THEN k := u;
  IF u < 32 THEN c := ' '
  ELSE IF u < 128 THEN c := CHR (k)
  ELSE IF (u >= 160) AND (u <= 255) THEN c := l1Mac[k - 160]
  ELSE IF u = 8216 THEN c := CHR (212)      { quotation marks, dashes, the ellipsis, the bullet }
  ELSE IF u = 8217 THEN c := CHR (213)
  ELSE IF u = 8220 THEN c := CHR (210)
  ELSE IF u = 8221 THEN c := CHR (211)
  ELSE IF u = 8211 THEN c := CHR (208)
  ELSE IF u = 8212 THEN c := CHR (209)
  ELSE IF u = 8230 THEN c := CHR (201)
  ELSE IF u = 8226 THEN c := CHR (165);
  MacOf := c;
END;

{ text from a station: UTF-8 if it is valid UTF-8 (Icecast's), else Latin-1 (an older Shoutcast's) }
PROCEDURE ToMac (raw: Str255; VAR out: Str255);
VAR i, n, c, extra: INTEGER;
    u: LONGINT;
    utf, go: BOOLEAN;
BEGIN
  n := LENGTH (raw);
  utf := TRUE;
  i := 1;
  WHILE utf AND (i <= n) DO
    BEGIN
      c := ORD (raw[i]);
      IF c < 128 THEN extra := 0
      ELSE IF (c >= 194) AND (c <= 223) THEN extra := 1
      ELSE IF (c >= 224) AND (c <= 239) THEN extra := 2
      ELSE IF (c >= 240) AND (c <= 244) THEN extra := 3
      ELSE extra := -1;
      IF extra < 0 THEN utf := FALSE;
      i := i + 1;
      WHILE utf AND (extra > 0) DO
        BEGIN
          IF i > n THEN utf := FALSE
          ELSE IF (ORD (raw[i]) < 128) OR (ORD (raw[i]) > 191) THEN utf := FALSE;
          i := i + 1;
          extra := extra - 1;
        END;
    END;
  out := '';
  i := 1;
  WHILE i <= n DO
    BEGIN
      u := ORD (raw[i]);
      i := i + 1;
      IF utf AND (u >= 192) THEN
        BEGIN
          IF u >= 240 THEN
            BEGIN
              extra := 3;
              u := u - 240;
            END
          ELSE IF u >= 224 THEN
            BEGIN
              extra := 2;
              u := u - 224;
            END
          ELSE
            BEGIN
              extra := 1;
              u := u - 192;
            END;
          WHILE (extra > 0) AND (i <= n) DO
            BEGIN
              u := u * 64 + ORD (raw[i]) - 128;
              i := i + 1;
              extra := extra - 1;
            END;
        END;
      IF u = 0 THEN i := n + 1
      ELSE AddCh (out, MacOf (u));
    END;
  go := TRUE;
  WHILE go DO
    IF LENGTH (out) = 0 THEN go := FALSE
    ELSE IF out[LENGTH (out)] = ' ' THEN HeadOf (out, out, LENGTH (out) - 1)
    ELSE go := FALSE;
END;

{ ---------------- the station list ---------------- }

FUNCTION StCh (i: INTEGER): CHAR;
BEGIN
  IF (i >= 0) AND (i < stBytes) THEN StCh := stText[i] ELSE StCh := CHR (13);
END;

FUNCTION IsSp (c: CHAR): BOOLEAN;
BEGIN
  IsSp := (c = ' ') OR (c = CHR (9));
END;

PROCEDURE TextOf (off, len: INTEGER; VAR s: Str255);
VAR i: INTEGER;
BEGIN
  s := '';
  FOR i := 0 TO len - 1 DO AddCh (s, StCh (off + i));
END;

{ a group's name as the Stations menu and the window give it: "By country/Greece" as "By country: Greece" }
PROCEDURE GrpStr (g: INTEGER; VAR s: Str255);
VAR i: INTEGER;
    c: CHAR;
BEGIN
  IF grpNLen[g] = 0 THEN s := 'Stations'
  ELSE
    BEGIN
      s := '';
      FOR i := 0 TO grpNLen[g] - 1 DO
        BEGIN
          c := StCh (grpName[g] + i);
          IF c = '/' THEN s := CONCAT (s, ': ') ELSE AddCh (s, c);
        END;
    END;
END;

{ the k-th station of group g, 0 if there is none }
FUNCTION StaOf (g, k: INTEGER): INTEGER;
VAR i, n, found: INTEGER;
BEGIN
  found := 0;
  n := 0;
  FOR i := 1 TO nSta DO
    IF staGrp[i] = g THEN
      BEGIN
        n := n + 1;
        IF n = k THEN found := i;
      END;
  StaOf := found;
END;

{ a station's line, Name = http://..., whose text runs from a to e }
PROCEDURE AddSta (a, e, g: INTEGER);
VAR p, na, ne, ua, ue: INTEGER;
    s: Str255;
BEGIN
  p := a;
  WHILE (p < e) AND (StCh (p) <> '=') DO p := p + 1;
  na := a;
  ne := p;
  WHILE (ne > na) AND IsSp (StCh (ne - 1)) DO ne := ne - 1;
  ua := p + 1;
  ue := e;
  WHILE (ua < ue) AND IsSp (StCh (ua)) DO ua := ua + 1;
  TextOf (ua, 7, s);
  IF (p < e) AND (ne > na) AND (ue - ua > 7) AND (nSta < maxSta) AND StartsW (s, 'http://') THEN
    BEGIN
      nSta := nSta + 1;
      staName[nSta] := na;
      staNLen[nSta] := ne - na;
      IF staNLen[nSta] > 40 THEN staNLen[nSta] := 40;
      staUrl[nSta] := ua;
      staULen[nSta] := ue - ua;
      IF staULen[nSta] > 250 THEN staULen[nSta] := 250;
      staGrp[nSta] := g;
      grpCount[g] := grpCount[g] + 1;
    END;
END;

PROCEDURE NewGrp (off, len: INTEGER);
BEGIN
  IF nGrp < maxGrp THEN
    BEGIN
      nGrp := nGrp + 1;
      grpName[nGrp] := off;
      grpNLen[nGrp] := len;
      grpCount[nGrp] := 0;
    END;
END;

{ the file stations, Aurora68 Play's format: Name = http://..., [Group] or [Group/Sub] above its stations,
  notes after # or ;; stations above the first heading, or below a line [], go in a group of their own }
PROCEDURE LoadList;
VAR i, a, e, g, top, k: INTEGER;
    got: LONGINT;
    map: ARRAY [1..maxGrp] OF INTEGER;
    err, ref, e2: INTEGER;
    name: Pathname;
BEGIN
  nSta := 0;
  nGrp := 0;
  stBytes := 0;
  listNote := '';
  name := '{T79}stations';
  OPEN (err, name, ref, [dread]);
  IF err <= 0 THEN
    BEGIN
      READ_DATA (err, ref, ORD4 (@stText), stMax + 1, got, absolute, 0);
      CLOSE_OBJECT (e2, ref);
      IF got > 0 THEN stBytes := got;
    END;
  top := 0;
  g := 0;
  i := 0;
  WHILE i < stBytes DO
    BEGIN
      a := i;
      WHILE (StCh (i) <> CHR (13)) AND (StCh (i) <> CHR (10)) DO i := i + 1;
      e := i;
      IF i < stBytes THEN
        BEGIN
          IF StCh (i) = CHR (13) THEN i := i + 1;
          IF StCh (i) = CHR (10) THEN i := i + 1;
        END;
      WHILE (a < e) AND IsSp (StCh (a)) DO a := a + 1;
      WHILE (e > a) AND IsSp (StCh (e - 1)) DO e := e - 1;
      IF (a = e) OR (StCh (a) = '#') OR (StCh (a) = ';') THEN
        { a note }
      ELSE IF (StCh (a) = '[') AND (StCh (e - 1) = ']') AND (e - a >= 2) THEN
        BEGIN
          a := a + 1;
          e := e - 1;
          WHILE (a < e) AND IsSp (StCh (a)) DO a := a + 1;
          WHILE (e > a) AND IsSp (StCh (e - 1)) DO e := e - 1;
          IF a = e THEN g := top
          ELSE
            BEGIN
              k := e - a;
              IF k > 30 THEN k := 30;
              NewGrp (a, k);
              g := nGrp;
            END;
        END
      ELSE
        BEGIN
          IF g = 0 THEN
            BEGIN
              IF top = 0 THEN
                BEGIN
                  NewGrp (0, 0);
                  top := nGrp;
                END;
              g := top;
            END;
          IF g > 0 THEN AddSta (a, e, g);
        END;
    END;
  { the groups without stations left out }
  k := 0;
  FOR i := 1 TO nGrp DO
    IF grpCount[i] > 0 THEN
      BEGIN
        k := k + 1;
        map[i] := k;
        grpName[k] := grpName[i];
        grpNLen[k] := grpNLen[i];
        grpCount[k] := grpCount[i];
      END
    ELSE map[i] := 0;
  FOR i := 1 TO nSta DO staGrp[i] := map[staGrp[i]];
  nGrp := k;
  IF stBytes = 0 THEN listNote := 'There is no station list on this disk: build-lisa-os.sh puts one beside this tool.'
  ELSE IF nSta = 0 THEN listNote := 'The station list has no stations in it: one a line, Name = http://host/path.';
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
      cState := blk.w[0];
      cKbits := blk.w[9];
      cBuffer := BlkLong (12);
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

{ the stream's bytes a second: the decoder's bit rate, the station's, or 128 kbit/s }
FUNCTION RateB: LONGINT;
VAR k: LONGINT;
BEGIN
  k := 128;
  IF icyBr > 0 THEN k := icyBr;
  IF cKbits > 0 THEN k := cKbits;
  RateB := k * 125;
END;

PROCEDURE CardStop;
VAR ok: BOOLEAN;
BEGIN
  IF cardOn THEN ok := Card (opStop);
  cardOn := FALSE;
  preBuf := FALSE;
END;

{ an open-ended MP3 stream: no length, no end; started paused, and let go once enough is in hand }
FUNCTION CardGo: BOOLEAN;
VAR t: Str255;
    i, k, hi, lo: INTEGER;
    ok: BOOLEAN;
BEGIN
  ClearBlk;
  blk.w[4] := fmtMpeg;
  blk.w[12] := volume;
  blk.w[13] := volume;
  HeadOf (t, stName, 31);
  k := LENGTH (t);
  FOR i := 0 TO 15 DO
    BEGIN
      IF i = 0 THEN hi := k ELSE IF 2 * i <= k THEN hi := ORD (t[2 * i]) ELSE hi := 0;
      IF 2 * i + 1 <= k THEN lo := ORD (t[2 * i + 1]) ELSE lo := 0;
      PutWord (14 + i, ORD4 (hi) * 256 + lo);
    END;
  ok := Card (opStart);
  IF ok THEN
    BEGIN
      cardOn := TRUE;
      preBuf := TRUE;
      written := 0;
      tCard := NetMillis;
      ok := Card (opPause);
      ok := TRUE;
    END;
  CardGo := ok;
END;

FUNCTION CardWr (from, n: INTEGER): LONGINT;
VAR took: LONGINT;
BEGIN
  ClearBlk;
  PutLong (0, ORD4 (@rxBuf) + from);
  PutLong (2, n);
  took := 0;
  IF Card (opWrite) THEN took := BlkLong (2);
  CardWr := took;
END;

{ ---------------- the station's stream ---------------- }

{$S RdNet}

PROCEDURE ErrWords (VAR s: Str255; err: INTEGER);
BEGIN
  CASE err OF
    neNoProv:  s := CONCAT (s, 'there is no network here (no network card, no LisaTCP.n68)');
    neTimeout: s := CONCAT (s, 'the station did not answer');
    neUnreach: s := CONCAT (s, 'no way to the station');
    neNoName:  s := CONCAT (s, 'no such name');
    neNoDNS:   s := CONCAT (s, 'no name server answered');
    neBusy:    s := CONCAT (s, 'another tool has the network: put it away first');
    neNoMem:   s := CONCAT (s, 'not enough memory for the network');
    neNoNet:   s := CONCAT (s, 'no link, or no address yet (Aurora68 Network)');
    neRefused: s := CONCAT (s, 'the station refused the connection');
    neReset:   s := CONCAT (s, 'the connection was reset');
    OTHERWISE
      BEGIN
        s := CONCAT (s, 'error ');
        IF err < 0 THEN
          BEGIN
            s := CONCAT (s, '-');
            err := -err;
          END;
        AddNum (s, err);
      END;
  END;
END;

PROCEDURE SetRs (n: INTEGER);
BEGIN
  rs := n;
  tState := NetMillis;
  dirty := TRUE;
END;

PROCEDURE CloseSk;
VAR err: INTEGER;
BEGIN
  IF sock <> 0 THEN NetClose (err, sock, TRUE);
  sock := 0;
  rxPos := 0;
  rxLen := 0;
  farEnd := FALSE;
END;

FUNCTION NetUpNow: BOOLEAN;
VAR err: INTEGER;
BEGIN
  IF NOT netOn THEN
    BEGIN
      NetStart (err, 'Aurora68 Radio');
      IF err = 0 THEN netOn := TRUE
      ELSE
        BEGIN
          message := 'No network: ';
          ErrWords (message, err);
          message := CONCAT (message, '.');
        END;
    END;
  NetUpNow := netOn;
END;

PROCEDURE NetDown;
VAR err: INTEGER;
BEGIN
  CloseSk;
  IF netOn THEN NetStop (err);
  netOn := FALSE;
END;

{ the radio stopped, and why }
PROCEDURE RFail (why: Str255);
BEGIN
  CardStop;
  NetDown;
  userPause := FALSE;
  message := why;
  SetRs (rsOff);
END;

{ the connection is gone: asked for again later if the station has played (the card plays what it has), else
  the radio stops }
PROCEDURE RLost (why: Str255);
BEGIN
  IF gotAudio THEN
    BEGIN
      CloseSk;
      lostWhy := why;
      retryAt := NetMillis + backoff * 1000;
      backoff := backoff * 2;
      IF backoff > 30 THEN backoff := 30;
      SetRs (rsRetry);
    END
  ELSE RFail (why);
END;

PROCEDURE RConnFl (err: INTEGER);
VAR s: Str255;
BEGIN
  s := CONCAT ('Could not reach ', hostName, ': ');
  ErrWords (s, err);
  s := CONCAT (s, '.');
  RLost (s);
END;

{ http://host[:port]/path, host maybe [an IPv6 address]: 0 when it is one, 1 https, 2 not an address }
FUNCTION ParseUrl (u: Str255): INTEGER;
VAR i, n, r: INTEGER;
    s, rest: Str255;
    go: BOOLEAN;
BEGIN
  r := 2;
  TrimSp (u);
  IF StartsW (u, 'https://') THEN r := 1
  ELSE IF StartsW (u, 'http://') THEN
    BEGIN
      TailOf (rest, u, 8);
      n := LENGTH (rest);
      hostName := '';
      hostPort := 80;
      i := 1;
      IF n > 0 THEN
        IF rest[1] = '[' THEN
          BEGIN
            i := 2;
            go := TRUE;
            WHILE go DO
              IF i > n THEN go := FALSE
              ELSE IF rest[i] = ']' THEN go := FALSE
              ELSE
                BEGIN
                  AddCh (hostName, rest[i]);
                  i := i + 1;
                END;
            i := i + 1;
          END;
      IF LENGTH (hostName) = 0 THEN
        BEGIN
          go := TRUE;
          WHILE go DO
            IF i > n THEN go := FALSE
            ELSE IF (rest[i] = ':') OR (rest[i] = '/') THEN go := FALSE
            ELSE
              BEGIN
                AddCh (hostName, rest[i]);
                i := i + 1;
              END;
        END;
      HeadOf (hostHdr, rest, i - 1);
      IF i <= n THEN
        IF rest[i] = ':' THEN
          BEGIN
            TailOf (s, rest, i + 1);
            hostPort := NumOf (s);
            i := i + 1;
            go := TRUE;
            WHILE go DO
              IF i > n THEN go := FALSE
              ELSE IF rest[i] = '/' THEN go := FALSE
              ELSE i := i + 1;
            IF hostPort <> 80 THEN HeadOf (hostHdr, rest, i - 1);
          END;
      TailOf (urlPath, rest, i);
      IF LENGTH (urlPath) = 0 THEN urlPath := '/';
      IF (LENGTH (hostName) > 0) AND (hostPort > 0) AND (hostPort < 65536) THEN r := 0;
    END;
  ParseUrl := r;
END;

PROCEDURE RdReset;
BEGIN
  hLine := '';
  hState := 0;
  hBytes := 0;
  hStatus := 0;
  hReason := '';
  hType := '';
  hLoc := '';
  chunked := FALSE;
  metaint := 0;
  aLeft := 0;
  mState := 0;
  plLen := 0;
  txLen := 0;
  txDone := 0;
  rxPos := 0;
  rxLen := 0;
  farEnd := FALSE;
END;

{ curUrl asked for: a name looked up and connected to by the provider, the state followed in Tick }
PROCEDURE RConnect;
VAR err, r: INTEGER;
BEGIN
  CloseSk;
  r := ParseUrl (curUrl);
  IF r = 1 THEN RFail ('This is a secure (https) station: Aurora68 Radio plays http:// only.')
  ELSE IF r = 2 THEN RFail (CONCAT ('Aurora68 Radio cannot play this address: ', curUrl))
  ELSE
    BEGIN
      RdReset;
      connGen := connGen + 1;
      NetSocket (err, nkTCP, nfAny, sock);
      IF err = 0 THEN NetConnName (err, sock, hostName, hostPort, nfAny);
      IF (err <> 0) AND (err <> nwWait) THEN RConnFl (err)
      ELSE SetRs (rsConn);
    END;
END;

PROCEDURE RRedir (dest: Str255);
BEGIN
  redirs := redirs + 1;
  IF redirs > 3 THEN RFail ('The station sent Aurora68 Radio from address to address more than three times.')
  ELSE IF StartsW (dest, 'https://') THEN
    RFail ('The station sent Aurora68 Radio on to a secure (https) address: it plays http:// only.')
  ELSE IF NOT StartsW (dest, 'http://') THEN RFail (CONCAT ('The station sent Aurora68 Radio to ', dest))
  ELSE
    BEGIN
      curUrl := dest;
      RConnect;
    END;
END;

PROCEDURE TxAdd (s: Str255);
VAR i: INTEGER;
BEGIN
  FOR i := 1 TO LENGTH (s) DO
    IF txLen < 512 THEN
      BEGIN
        txBuf[txLen] := s[i];
        txLen := txLen + 1;
      END;
END;

PROCEDURE TxEnd;
BEGIN
  IF txLen < 511 THEN
    BEGIN
      txBuf[txLen] := CHR (13);
      txBuf[txLen + 1] := CHR (10);
      txLen := txLen + 2;
    END;
END;

{ the request: HTTP/1.0, so that no server answers in chunks, and the ICY metadata asked for }
PROCEDURE MakeReq;
BEGIN
  txLen := 0;
  txDone := 0;
  TxAdd ('GET ');
  TxAdd (urlPath);
  TxAdd (' HTTP/1.0');
  TxEnd;
  TxAdd ('Host: ');
  TxAdd (hostHdr);
  TxEnd;
  TxAdd ('User-Agent: Aurora68-Radio/1.0 (Lisa)');
  TxEnd;
  TxAdd ('Accept: */*');
  TxEnd;
  TxAdd ('Icy-MetaData: 1');
  TxEnd;
  TxAdd ('Connection: close');
  TxEnd;
  TxEnd;
END;

{ 1 an MP3 stream (Shoutcast 1 often names no type), 2 a playlist, 0 anything else }
FUNCTION KindOf (t: Str255): INTEGER;
VAR k: INTEGER;
BEGIN
  k := 0;
  IF (t = '') OR (t = 'audio/mpeg') OR (t = 'audio/mp3') OR (t = 'audio/mpeg3') OR (t = 'audio/x-mpeg')
     OR (t = 'audio/x-mp3') OR (t = 'audio/mpg') OR (t = 'application/octet-stream') THEN k := 1
  ELSE IF (t = 'audio/x-scpls') OR (t = 'audio/scpls') OR (t = 'audio/x-mpegurl') OR (t = 'audio/mpegurl')
     OR (t = 'application/pls+xml') OR (t = 'application/x-mpegurl') THEN k := 2;
  KindOf := k;
END;

FUNCTION PlCh (i: INTEGER): CHAR;
BEGIN
  IF (i >= 0) AND (i < plLen) THEN PlCh := plBuf[i] ELSE PlCh := CHR (13);
END;

{ a playlist's first http:// stream: an .m3u's line, or a .pls's FileN= }
PROCEDURE ListDone;
VAR i, a, e, k: INTEGER;
    s: Str255;
    found, secure: BOOLEAN;
BEGIN
  found := FALSE;
  secure := FALSE;
  i := 0;
  WHILE (i < plLen) AND NOT found DO
    BEGIN
      a := i;
      WHILE (PlCh (i) <> CHR (13)) AND (PlCh (i) <> CHR (10)) DO i := i + 1;
      e := i;
      WHILE (i < plLen) AND ((PlCh (i) = CHR (13)) OR (PlCh (i) = CHR (10))) DO i := i + 1;
      WHILE (a < e) AND IsSp (PlCh (a)) DO a := a + 1;
      IF (e - a > 4) AND (LowCh (PlCh (a)) = 'f') AND (LowCh (PlCh (a + 1)) = 'i') AND (LowCh (PlCh (a + 2)) = 'l')
         AND (LowCh (PlCh (a + 3)) = 'e') THEN
        BEGIN
          k := a + 4;
          WHILE (k < e) AND (PlCh (k) >= '0') AND (PlCh (k) <= '9') DO k := k + 1;
          IF PlCh (k) = '=' THEN a := k + 1;
        END;
      s := '';
      FOR k := a TO e - 1 DO AddCh (s, PlCh (k));
      TrimSp (s);
      IF StartsW (s, 'https://') THEN secure := TRUE;
      IF StartsW (s, 'http://') THEN found := TRUE;
    END;
  IF found THEN RRedir (s)
  ELSE IF secure THEN RFail ('The playlist names only secure (https) streams: Aurora68 Radio plays plain http:// ones.')
  ELSE RFail ('The playlist names no stream Aurora68 Radio can play.');
END;

{ the answer's status and headers are in: the stream, a playlist, a redirection, or why not }
PROCEDURE HeadDone;
VAR s: Str255;
    k: INTEGER;
BEGIN
  IF ((hStatus = 301) OR (hStatus = 302) OR (hStatus = 303) OR (hStatus = 307) OR (hStatus = 308))
     AND (LENGTH (hLoc) > 0) THEN RRedir (hLoc)
  ELSE IF (hStatus < 200) OR (hStatus > 299) THEN
    BEGIN
      s := 'The station answered ';
      AddNum (s, hStatus);
      IF LENGTH (hReason) > 0 THEN s := CONCAT (s, ' ', hReason);
      s := CONCAT (s, '.');
      RFail (s);
    END
  ELSE IF chunked THEN RFail ('The station sends its stream in HTTP/1.1 pieces, which Aurora68 Radio does not take.')
  ELSE
    BEGIN
      k := KindOf (hType);
      IF k = 2 THEN SetRs (rsList)
      ELSE IF k = 0 THEN RFail (CONCAT ('The station sends ', hType, ', not an MP3 stream.'))
      ELSE
        BEGIN
          aLeft := metaint;
          mState := 0;
          backoff := 1;
          lostWhy := '';
          IF cardOn THEN SetRs (rsBody)
          ELSE IF CardGo THEN SetRs (rsBody)
          ELSE RFail ('The sound card did not take the stream.');
          gotAudio := rs = rsBody;
        END;
    END;
END;

{ one line of the answer, without its line end }
PROCEDURE HeadLn;
VAR key, val: Str255;
    p, n: INTEGER;
BEGIN
  IF hState = 0 THEN
    BEGIN
      p := 0;
      IF StartsW (hLine, 'http/') THEN p := POS (' ', hLine)
      ELSE IF StartsW (hLine, 'icy ') THEN p := 4;
      IF p = 0 THEN RFail ('The station''s answer is not one Aurora68 Radio knows: it is not HTTP.')
      ELSE
        BEGIN
          TailOf (val, hLine, p + 1);
          TrimSp (val);
          hStatus := NumOf (val);
          n := POS (' ', val);
          IF n > 0 THEN TailOf (hReason, val, n + 1) ELSE hReason := '';
          IF hStatus = 0 THEN RFail ('The station''s answer is not one Aurora68 Radio knows: it has no status.')
          ELSE hState := 1;
        END;
    END
  ELSE IF LENGTH (hLine) = 0 THEN HeadDone
  ELSE
    BEGIN
      p := POS (':', hLine);
      IF p > 1 THEN
        BEGIN
          HeadOf (key, hLine, p - 1);
          TrimSp (key);
          LowStr (key);
          TailOf (val, hLine, p + 1);
          TrimSp (val);
          IF key = 'icy-metaint' THEN metaint := NumOf (val)
          ELSE IF key = 'icy-br' THEN icyBr := NumOf (val)
          ELSE IF key = 'icy-name' THEN ToMac (val, icyName)
          ELSE IF key = 'location' THEN hLoc := val
          ELSE IF key = 'transfer-encoding' THEN chunked := StartsW (val, 'chunked')
          ELSE IF key = 'content-type' THEN
            BEGIN
              n := POS (';', val);
              IF n > 0 THEN HeadOf (val, val, n - 1);
              TrimSp (val);
              LowStr (val);
              hType := val;
            END;
        END;
    END;
END;

FUNCTION MtCh (i: INTEGER): CHAR;
BEGIN
  IF (i >= 0) AND (i < mGot) AND (i <= 255) THEN MtCh := mtBuf[i] ELSE MtCh := CHR (0);
END;

{ a metadata block: StreamTitle='...'; its value ends at a quote before ";" (or the block's end), so that a
  title with an apostrophe in it is kept whole }
PROCEDURE MetaDone;
VAR i, j, a, b: INTEGER;
    w, raw, t: Str255;
    found, same, go: BOOLEAN;
BEGIN
  w := 'streamtitle=''';
  found := FALSE;
  a := 0;
  i := 0;
  WHILE (NOT found) AND (i + 13 <= mGot) AND (i < 243) DO
    BEGIN
      same := TRUE;
      FOR j := 1 TO 13 DO
        IF LowCh (MtCh (i + j - 1)) <> w[j] THEN same := FALSE;
      IF same THEN
        BEGIN
          found := TRUE;
          a := i + 13;
        END;
      i := i + 1;
    END;
  IF found THEN
    BEGIN
      b := a;
      go := TRUE;
      WHILE go DO
        IF MtCh (b) = CHR (0) THEN go := FALSE
        ELSE IF (MtCh (b) = '''') AND ((MtCh (b + 1) = ';') OR (MtCh (b + 1) = CHR (0))) THEN go := FALSE
        ELSE b := b + 1;
      raw := '';
      FOR i := a TO b - 1 DO AddCh (raw, MtCh (i));
      ToMac (raw, t);
      IF t <> nowTitle THEN
        BEGIN
          nowTitle := t;
          dirty := TRUE;
        END;
    END;
END;

{ one step through the stream's bytes in rxBuf: audio to the card, a metadata block taken out }
PROCEDURE Body;
VAR k, took: LONGINT;
BEGIN
  IF mState = 0 THEN
    BEGIN
      k := rxLen - rxPos;
      IF (metaint > 0) AND (k > aLeft) THEN k := aLeft;
      IF k > 0 THEN
        BEGIN
          took := CardWr (rxPos, k);
          rxPos := rxPos + took;
          written := written + took;
          IF metaint > 0 THEN aLeft := aLeft - took;
          IF took < k THEN blocked := TRUE;
        END
      ELSE
        BEGIN
          { metaint bytes of audio have passed: the block's length in sixteens }
          mNeed := 16 * ORD (rxBuf[rxPos]);
          rxPos := rxPos + 1;
          mGot := 0;
          IF mNeed > 0 THEN mState := 1 ELSE aLeft := metaint;
        END;
    END
  ELSE
    BEGIN
      WHILE (mGot < mNeed) AND (rxPos < rxLen) DO
        BEGIN
          IF mGot <= 255 THEN mtBuf[mGot] := rxBuf[rxPos];
          mGot := mGot + 1;
          rxPos := rxPos + 1;
        END;
      IF mGot >= mNeed THEN
        BEGIN
          MetaDone;
          mState := 0;
          aLeft := metaint;
        END;
    END;
END;

FUNCTION Reading: BOOLEAN;
BEGIN
  Reading := (rs = rsHead) OR (rs = rsBody) OR (rs = rsList);
END;

{ what is in rxBuf, as far as the card takes it }
PROCEDURE Digest;
VAR c: CHAR;
    go: BOOLEAN;
BEGIN
  go := TRUE;
  WHILE go DO
    IF (rxPos >= rxLen) OR blocked THEN go := FALSE
    ELSE IF rs = rsHead THEN
      BEGIN
        c := rxBuf[rxPos];
        rxPos := rxPos + 1;
        hBytes := hBytes + 1;
        IF c = CHR (10) THEN
          BEGIN
            HeadLn;
            hLine := '';
          END
        ELSE IF c <> CHR (13) THEN
          BEGIN
            IF LENGTH (hLine) < 250 THEN AddCh (hLine, c);
            IF (hState = 0) AND (LENGTH (hLine) = 4) THEN
              IF NOT (StartsW (hLine, 'http') OR StartsW (hLine, 'icy ')) THEN
                RFail ('The station''s answer is not one Aurora68 Radio knows: it is not HTTP.');
          END;
        IF (rs = rsHead) AND (hBytes > 16384) THEN RFail ('The station''s answer had no end to its headers.');
      END
    ELSE IF rs = rsList THEN
      BEGIN
        IF plLen <= plMax THEN
          BEGIN
            plBuf[plLen] := rxBuf[rxPos];
            plLen := plLen + 1;
          END;
        rxPos := rxPos + 1;
        IF plLen > plMax THEN ListDone;
      END
    ELSE IF rs = rsBody THEN Body
    ELSE go := FALSE;
END;

PROCEDURE RClosed;
BEGIN
  farEnd := FALSE;
  IF rs = rsList THEN ListDone
  ELSE IF rs = rsBody THEN RLost ('the station closed the connection')
  ELSE IF rs = rsHead THEN RLost ('the station closed the connection without an answer');
END;

{ the answer and the stream: what was left, then as much as the network has, a few receives a turn }
PROCEDURE Pump;
VAR err, turn, gen: INTEGER;
    got: LONGINT;
    more: BOOLEAN;
    s: Str255;
BEGIN
  blocked := FALSE;
  Digest;
  IF farEnd AND (rxPos >= rxLen) AND Reading THEN RClosed;
  more := (rxPos >= rxLen) AND (NOT blocked) AND Reading AND NOT farEnd;
  turn := 0;
  WHILE more DO
    BEGIN
      gen := connGen;
      NetRecv (err, sock, ORD4 (@rxBuf), rxMax, got);
      rxPos := 0;
      rxLen := got;
      IF got > 0 THEN tData := NetMillis;
      Digest;
      turn := turn + 1;
      more := FALSE;
      { a redirection or a failure on the way: the answer was the connection's before }
      IF (gen <> connGen) OR NOT Reading THEN
      ELSE IF err = nwClosed THEN
        BEGIN
          farEnd := TRUE;
          IF (rxPos >= rxLen) AND Reading THEN RClosed;
        END
      ELSE IF (err <> 0) AND (err <> nwWait) THEN
        BEGIN
          s := '';
          ErrWords (s, err);
          RLost (s);
        END
      ELSE more := (got > 0) AND (NOT blocked) AND Reading AND (turn < turnMax);
    END;
  { a card that is full (paused, say) is not the station's silence }
  IF blocked THEN tData := NetMillis;
  IF Reading AND (NetMillis - tData > waitData) THEN
    IF rs = rsHead THEN RLost ('the station did not answer the request')
    ELSE RLost ('nothing came from the station for ten seconds');
END;

{ the network's part of a turn }
PROCEDURE NetTurn;
VAR err: INTEGER;
    st: NetSock;
    info: NetStatus;
    d: LONGINT;
BEGIN
  IF rs = rsNet THEN
    BEGIN
      { 28 December 2026: the first station after the Lisa started was "no way to the station" in lisarun, the
        card's address not there yet (docs/28 section 96); the Clock waits the same way }
      NetInfo (err, info);
      IF (err = 0) AND (info.link <> 0) AND ((info.v4.family = nfIPv4) OR (info.nv6 > 0)) THEN RConnect
      ELSE IF NetMillis - tState > waitNet THEN
        RFail ('No network: no link, or no address yet (Aurora68 Network has the settings).');
    END;
  IF rs = rsConn THEN
    BEGIN
      NetState (err, sock, st);
      IF err <> 0 THEN RConnFl (err)
      ELSE IF st.state = nsFailed THEN RConnFl (st.error)
      ELSE IF st.state = nsOpen THEN
        BEGIN
          peerFam := st.peer.family;
          MakeReq;
          SetRs (rsSend);
        END
      ELSE IF NetMillis - tState > waitConn THEN RConnFl (neTimeout);
    END;
  IF rs = rsSend THEN
    BEGIN
      d := 0;
      NetSend (err, sock, ORD4 (@txBuf) + txDone, txLen - txDone, d);
      IF (err <> 0) AND (err <> nwWait) THEN RConnFl (err)
      ELSE
        BEGIN
          txDone := txDone + d;
          IF txDone >= txLen THEN
            BEGIN
              SetRs (rsHead);
              tData := NetMillis;
            END;
        END;
    END;
  IF Reading THEN Pump
  ELSE IF (rs = rsRetry) AND (NetMillis - retryAt >= 0) THEN
    BEGIN
      redirs := 0;
      curUrl := baseUrl;
      RConnect;
    END;
END;

{$S }    { back to the main segment }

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

{ seconds the card holds, to a tenth }
PROCEDURE HeldStr (VAR s: Str255);
VAR ms: LONGINT;
BEGIN
  ms := cBuffer DIV (RateB DIV 100) * 10;
  NumStr (ms DIV 1000, s);
  s := CONCAT (s, '.');
  AddNum (s, ms DIV 100 MOD 10);
  s := CONCAT (s, ' s');
END;

{ the first status line: what the radio is doing }
PROCEDURE StateStr (VAR s: Str255);
VAR t: Str255;
    k: LONGINT;
BEGIN
  IF adOn THEN s := CONCAT ('Address: ', adText, '_')
  ELSE IF rs = rsOff THEN
    BEGIN
      IF message <> '' THEN s := message
      ELSE IF listNote <> '' THEN s := listNote
      ELSE s := 'Stopped. Choose a station and press Return, or click it.';
    END
  ELSE IF rs = rsNet THEN s := 'Waiting for the network''s address...'
  ELSE IF rs = rsConn THEN s := CONCAT ('Connecting to ', hostName, '...')
  ELSE IF (rs = rsSend) OR (rs = rsHead) THEN s := CONCAT ('Asking ', hostName, ' for the stream...')
  ELSE IF rs = rsList THEN s := 'Reading the station''s playlist...'
  ELSE IF rs = rsRetry THEN
    BEGIN
      s := CONCAT ('Lost the station (', lostWhy, '): trying again in ');
      k := (retryAt - NetMillis + 999) DIV 1000;
      AddNum (s, k);
      s := CONCAT (s, ' s.');
    END
  ELSE IF preBuf THEN
    BEGIN
      k := written * 100 DIV (3 * RateB);
      IF k > 99 THEN k := 99;
      s := CONCAT ('Buffering ', stName, ': ');
      AddNum (s, k);
      s := CONCAT (s, '%');
    END
  ELSE
    BEGIN
      IF userPause THEN s := 'Paused: ' ELSE s := 'Playing: ';
      s := CONCAT (s, stName, '   ');
      IF cKbits > 0 THEN AddNum (s, cKbits) ELSE IF icyBr > 0 THEN AddNum (s, icyBr);
      IF (cKbits > 0) OR (icyBr > 0) THEN s := CONCAT (s, ' kbit/s ');
      s := CONCAT (s, 'MP3');
      IF peerFam = nfIPv6 THEN s := CONCAT (s, ', IPv6') ELSE IF peerFam = nfIPv4 THEN s := CONCAT (s, ', IPv4');
      HeldStr (t);
      s := CONCAT (s, '   ', t, ' in hand');
    END;
END;

{ the second: the station's title, its name, or its address }
PROCEDURE TitleStr (VAR s: Str255);
BEGIN
  s := '';
  IF (rs <> rsOff) AND NOT adOn THEN
    BEGIN
      IF nowTitle <> '' THEN s := CONCAT ('Now playing: ', nowTitle)
      ELSE IF icyName <> '' THEN s := icyName
      ELSE s := curUrl;
    END;
END;

FUNCTION StatTop: INTEGER;
BEGIN
  StatTop := listTop + (rows + 1) * lineHigh;
END;

{ the two status lines and the buffer meter }
PROCEDURE DrawStatus;
VAR r, bar: Rect;
    s: Str255;
    w, full: LONGINT;
    y: INTEGER;
BEGIN
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  r := myWindow^.portRect;
  y := StatTop;
  SetRect (bar, r.left, y, r.right, y + 3 * lineHigh + 8);
  Plain;
  EraseRect (bar);
  StateStr (s);
  Say (margin, y + lineBase, s);
  TitleStr (s);
  Say (margin, y + lineHigh + lineBase, s);
  s := 'volume ';
  AddNum (s, (ORD4 (volume) * 100 + 128) DIV fullVol);
  s := CONCAT (s, '%');
  Say (winWidth - 90, y + 2 * lineHigh + lineBase, s);
  SetRect (bar, margin, y + 2 * lineHigh + 2, winWidth - 100, y + 2 * lineHigh + 10);
  FrameRect (bar);
  w := 0;
  IF cardOn AND preBuf THEN w := ORD4 (bar.right - bar.left - 2) * (written DIV 100) DIV (3 * RateB DIV 100 + 1)
  ELSE IF cardOn THEN
    BEGIN
      full := meterSec * RateB;
      w := ORD4 (bar.right - bar.left - 2) * (cBuffer DIV 100) DIV (full DIV 100 + 1);
    END;
  IF w > bar.right - bar.left - 2 THEN w := bar.right - bar.left - 2;
  IF w > 0 THEN
    BEGIN
      SetRect (bar, bar.left + 1, bar.top + 1, bar.left + 1 + w, bar.bottom - 1);
      Pair (cBlue, cWhite);
      PaintRect (bar);
      Plain;
    END;
  shownSec := NetMillis DIV 1000;
  dirty := FALSE;
END;

PROCEDURE DrawRow (i: INTEGER);
VAR r: Rect;
    s: Str255;
    y, k, n: INTEGER;
BEGIN
  r := myWindow^.portRect;
  y := listTop + (i - 1) * lineHigh;
  SetRect (r, r.left, y, r.right, y + lineHigh);
  Plain;
  EraseRect (r);
  k := topRow + i;
  n := StaOf (selGrp, k);
  IF n > 0 THEN
    BEGIN
      IF (rs <> rsOff) AND (playGrp = selGrp) AND (playSta = k) THEN Say (margin, y + lineBase, '>');
      TextOf (staName[n], staNLen[n], s);
      Say (margin + 14, y + lineBase, s);
      IF k = selSta THEN
        BEGIN
          InsetRect (r, margin DIV 2, 0);
          InvertRect (r);
        END;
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
      IF nGrp > 0 THEN
        BEGIN
          GrpStr (selGrp, s);
          s := CONCAT (s, ': ');
          AddNum (s, grpCount[selGrp]);
          IF grpCount[selGrp] = 1 THEN s := CONCAT (s, ' station') ELSE s := CONCAT (s, ' stations');
          IF nGrp > 1 THEN s := CONCAT (s, ' (the Stations menu has the others)');
          Say (margin, margin + lineHigh + lineBase, s);
        END;
      FOR i := 1 TO rows DO DrawRow (i);
      DrawStatus;
    END;
END;

PROCEDURE Measure;
VAR info: FontInfo;
    r: Rect;
    h: LONGINT;
    g: INTEGER;
BEGIN
  SetPort (myWindow);
  GetFontInfo (info);
  lineBase := info.ascent + 1;
  lineHigh := info.ascent + info.descent + info.leading + 3;
  listTop := margin + 3 * lineHigh;
  rows := 4;
  FOR g := 1 TO nGrp DO
    IF grpCount[g] > rows THEN rows := grpCount[g];
  IF rows > rowsMax THEN rows := rowsMax;
  r := deskPort^.portRect;
  winWidth := 700;
  IF winWidth > r.right - r.left - 40 THEN winWidth := r.right - r.left - 40;
  h := listTop + ORD4 (rows + 5) * lineHigh + margin;
  IF h > r.bottom - r.top - 60 THEN
    BEGIN
      h := r.bottom - r.top - 60;
      rows := (h - listTop - margin) DIV lineHigh - 5;
      IF rows < 2 THEN rows := 2;
    END;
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
VAR g: INTEGER;
    s: Str255;
BEGIN
  StartMenu (fileMenu, fileId, 'File/Print');
  PutBytes (fileMenu, 'Set Aside Everything', TRUE);
  PutBytes (fileMenu, 'Set Aside', TRUE);
  PutBytes (fileMenu, '-', TRUE);
  PutBytes (fileMenu, 'Save & Put Away', TRUE);
  EndMenu (fileMenu);
  DisableItem (fileMenu, 3);
  asideName := '';
  StartMenu (radMenu, radId, 'Radio');
  PutKeyed (radMenu, 'Play', 'P');
  PutKeyed (radMenu, 'Pause', 'R');
  PutKeyed (radMenu, 'Stop', '.');
  PutBytes (radMenu, '-', TRUE);
  PutKeyed (radMenu, 'Next Station', 'N');
  PutKeyed (radMenu, 'Previous Station', 'B');
  PutBytes (radMenu, '-', TRUE);
  PutKeyed (radMenu, 'Open Address...', 'O');
  PutBytes (radMenu, '-', TRUE);
  PutKeyed (radMenu, 'Louder', 'U');
  PutKeyed (radMenu, 'Softer', 'D');
  EndMenu (radMenu);
  DisableItem (radMenu, 4);
  DisableItem (radMenu, 7);
  DisableItem (radMenu, 9);
  IF nSta = 0 THEN
    BEGIN
      DisableItem (radMenu, itPlay);
      DisableItem (radMenu, itNext);
      DisableItem (radMenu, itPrev);
    END;
  IF slot = 0 THEN
    BEGIN
      DisableItem (radMenu, itPlay);
      DisableItem (radMenu, itPause);
      DisableItem (radMenu, itOpen);
    END;
  StartMenu (staMenu, staId, 'Stations');
  FOR g := 1 TO nGrp DO
    BEGIN
      GrpStr (g, s);
      PutBytes (staMenu, s, TRUE);
    END;
  IF nGrp = 0 THEN PutBytes (staMenu, 'No stations', TRUE);
  EndMenu (staMenu);
  IF nGrp = 0 THEN DisableItem (staMenu, 1);
END;

PROCEDURE ShowMarks;
VAR g: INTEGER;
BEGIN
  CheckItem (radMenu, itPause, userPause AND (rs <> rsOff));
  FOR g := 1 TO nGrp DO CheckItem (staMenu, g, g = selGrp);
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (radMenu, 0);
  InsertMenu (staMenu, 0);
  ShowMarks;
  DrawMenuBar;
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  InitCursor;
END;

{ ---------------- the radio's commands ---------------- }

PROCEDURE StopRad;
BEGIN
  CardStop;
  NetDown;
  userPause := FALSE;
  gotAudio := FALSE;
  nowTitle := '';
  rs := rsOff;
  dirty := TRUE;
END;

PROCEDURE PlayUrl (url, name: Str255; g, k: INTEGER);
BEGIN
  StopRad;
  message := '';
  lostWhy := '';
  adOn := FALSE;
  IF slot = 0 THEN message := 'This Lisa has no Aurora68 sound card to play the radio on.'
  ELSE IF NetUpNow THEN
    BEGIN
      baseUrl := url;
      curUrl := url;
      stName := name;
      playGrp := g;
      playSta := k;
      redirs := 0;
      backoff := 1;
      icyName := '';
      icyBr := 0;
      cKbits := 0;
      cBuffer := 0;
      peerFam := 0;
      SetRs (rsNet);
    END;
  ShowMarks;
  DrawAll;
END;

PROCEDURE PlaySel;
VAR n: INTEGER;
    u, s: Str255;
BEGIN
  n := StaOf (selGrp, selSta);
  IF n > 0 THEN
    BEGIN
      TextOf (staUrl[n], staULen[n], u);
      TextOf (staName[n], staNLen[n], s);
      PlayUrl (u, s, selGrp, selSta);
    END;
END;

PROCEDURE Pause;
VAR ok: BOOLEAN;
BEGIN
  IF cardOn THEN
    BEGIN
      { the stream keeps coming while paused, until the card's two megabytes are full }
      IF userPause THEN
        BEGIN
          IF NOT preBuf THEN ok := Card (opResume);
          userPause := FALSE;
        END
      ELSE
        BEGIN
          ok := Card (opPause);
          userPause := TRUE;
        END;
      ShowMarks;
      DrawStatus;
    END;
END;

PROCEDURE StopNow;
BEGIN
  IF adOn THEN adOn := FALSE
  ELSE
    BEGIN
      StopRad;
      message := '';
    END;
  ShowMarks;
  DrawAll;
END;

{ the chosen station moved within its group, the list scrolled to keep it in the window }
PROCEDURE Turn (by: INTEGER);
VAR n: INTEGER;
BEGIN
  IF nGrp > 0 THEN
    BEGIN
      n := grpCount[selGrp];
      selSta := selSta + by;
      IF selSta > n THEN selSta := 1;
      IF selSta < 1 THEN selSta := n;
      IF selSta <= topRow THEN topRow := selSta - 1;
      IF selSta > topRow + rows THEN topRow := selSta - rows;
      IF rs <> rsOff THEN PlaySel ELSE DrawAll;
    END;
END;

PROCEDURE ShowGrp (g: INTEGER);
BEGIN
  IF (g >= 1) AND (g <= nGrp) THEN
    BEGIN
      selGrp := g;
      selSta := 1;
      topRow := 0;
      IF (rs <> rsOff) AND (playGrp = g) THEN
        BEGIN
          selSta := playSta;
          IF selSta > rows THEN topRow := selSta - rows;
        END;
      ShowMarks;
      DrawAll;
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

PROCEDURE OpenAd;
BEGIN
  IF slot > 0 THEN
    BEGIN
      adOn := TRUE;
      adText := 'http://';
      DrawStatus;
    END;
END;

{ an address typed: Return plays it, Backspace takes back a character, Apple-period gives it up }
PROCEDURE AdKey (c: CHAR);
VAR u: Str255;
BEGIN
  IF c = CHR (13) THEN
    BEGIN
      u := adText;
      TrimSp (u);
      IF NOT (StartsW (u, 'http://') OR StartsW (u, 'https://')) THEN u := CONCAT ('http://', u);
      adOn := FALSE;
      IF LENGTH (u) > 7 THEN PlayUrl (u, u, 0, 0) ELSE DrawStatus;
    END
  ELSE IF c = CHR (8) THEN
    BEGIN
      IF LENGTH (adText) > 0 THEN HeadOf (adText, adText, LENGTH (adText) - 1);
      DrawStatus;
    END
  ELSE IF (c >= ' ') AND (LENGTH (adText) < 200) THEN
    BEGIN
      AddCh (adText, c);
      DrawStatus;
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
  StopRad;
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
  ELSE IF menu = radId THEN
    CASE item OF
      itPlay: PlaySel;
      itPause: Pause;
      itStop: StopNow;
      itNext: Turn (1);
      itPrev: Turn (-1);
      itOpen: OpenAd;
      itLouder: Loudness (32);
      itSofter: Loudness (-32);
    END
  ELSE IF menu = staId THEN ShowGrp (item);
  HiliteMenu (0);
END;

{ a turn of the radio: the network, the card's state, and the status drawn again when something changed }
PROCEDURE Tick;
VAR ok, was: BOOLEAN;
BEGIN
  was := rs <> rsOff;
  NetTurn;
  IF cardOn THEN
    BEGIN
      AskCard;
      IF preBuf THEN
        IF (written >= 3 * RateB) OR (NetMillis - tCard > waitPre) THEN
          BEGIN
            preBuf := FALSE;
            IF NOT userPause THEN ok := Card (opResume);
            dirty := TRUE;
          END;
    END;
  IF myWindow <> NIL THEN
    BEGIN
      IF was AND (rs = rsOff) THEN
        BEGIN
          ShowMarks;
          DrawAll;
        END
      ELSE IF dirty OR (NetMillis DIV 1000 <> shownSec) THEN DrawStatus;
    END;
END;

{ ---------------- events ---------------- }

PROCEDURE DoKey (c: CHAR);
BEGIN
  IF adOn THEN AdKey (c)
  ELSE IF (c = 'n') OR (c = 'N') THEN Turn (1)
  ELSE IF (c = 'b') OR (c = 'B') THEN Turn (-1)
  ELSE IF c = ' ' THEN Pause
  ELSE IF (c = 'p') OR (c = 'P') OR (c = CHR (13)) THEN PlaySel
  ELSE IF c = '.' THEN StopNow
  ELSE IF (c = '+') OR (c = '=') THEN Loudness (32)
  ELSE IF c = '-' THEN Loudness (-32)
  ELSE IF (c >= '1') AND (c <= '9') THEN ShowGrp (ORD (c) - ORD ('0'));
END;

{ a click on a station's row plays it }
PROCEDURE DoClick (pt: Point);
VAR n: INTEGER;
BEGIN
  IF (nSta > 0) AND (slot > 0) AND (pt.v >= listTop) THEN
    BEGIN
      n := (pt.v - listTop) DIV lineHigh + 1;
      IF (n <= rows) AND (topRow + n <= grpCount[selGrp]) THEN
        BEGIN
          selSta := topRow + n;
          PlaySel;
        END;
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
        AskCard;
        Measure;
        FolderSize (myWindow, winWidth, winHigh, FALSE);
        DrawAll;
        IF myWindow = activeFolder THEN ShowMenus;
      END;
    fcClose, fcSuspend:
      BEGIN
        StopRad;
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
  StopRad;
  ImDying;
END;

PROCEDURE Initialize;
VAR err: INTEGER;
    name: T_Ex_Name;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  myWindow := NIL;
  netOn := FALSE;
  sock := 0;
  rs := rsOff;
  cardOn := FALSE;
  preBuf := FALSE;
  userPause := FALSE;
  gotAudio := FALSE;
  written := 0;
  volume := 192;
  cState := 0;
  cKbits := 0;
  cBuffer := 0;
  outKind := 0;
  icyBr := 0;
  icyName := '';
  nowTitle := '';
  stName := '';
  message := '';
  lostWhy := '';
  baseUrl := '';
  curUrl := '';
  hostName := '';
  adOn := FALSE;
  adText := '';
  selGrp := 1;
  selSta := 1;
  topRow := 0;
  playGrp := 0;
  playSta := 0;
  peerFam := 0;
  connGen := 0;
  hostPort := 80;
  shownSec := -1;
  dirty := TRUE;
  lineHigh := 12;
  lineBase := 9;
  listTop := 44;
  rows := 4;
  winWidth := 620;
  RdReset;
  InitL1;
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
  LoadList;
  BuildMenus;
  started := TRUE;
END;

BEGIN
  Initialize;
  { while the radio is on the stream is fed between events, five times a second while another tool is in
    front, as the Clock ticks (docs/28-lisa.md section 96); with the radio off the tool waits for its events }
  REPEAT
    IF (myWindow = NIL) OR ((rs = rsOff) AND NOT cardOn) THEN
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
  StopRad;
END.
