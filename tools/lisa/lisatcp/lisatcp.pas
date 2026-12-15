{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ lisatcp.pas - LisaTCP, the standard way for Lisa programs to use TCP/IP (the Lisa name:              }
{ A68/LTCP.TEXT). The interface is Riptide's docs/LISATCP.md, section 5, word for word; this is the    }
{ library under it.                                                                                    }
{                                                                                                      }
{ Backstory (15 December 2026). The owner asked for a standard TCP/IP interface for Lisa programs,     }
{ "our chance to set the standard", one an FPGA Lisa with another network card could use too, and     }
{ then for its steps 2 and 3: the kernel carrying LisaTCP's exchanges, and this unit. A program calls  }
{ NetStart, makes sockets, and talks to a provider through exchanges of a 64-byte header and up to     }
{ 4096 bytes of data (section 8). Here the transport is T1 (section 9.1): Aurora68's own instruction   }
{ hands the exchange to the kernel, which runs the network card's program (Riptide, on the Pi's ARM)   }
{ until it has answered. The 68000 stands still for that, so no exchange ever waits for the network:   }
{ NetWait asks POLL and sleeps with Delay_Time between asks (section 6.3), and other processes run.     }
{ On a Lisa that is not Aurora68's (LtcpHere says so first, ltcpcall.asm), or on one whose kernel has   }
{ no card program to carry T1, the unit loads the native provider instead (15 December 2026, below):    }
{ Riptide built for the 68000, the file LisaTCP.n68, in a data segment of the program's own.           }
{                                                                                                      }
{ A program USES SysCall before LisaTCP, and is linked with A68/LTCP and A68/LTCA. Lisa Pascal reads   }
{ the first eight characters of a name: every name here differs within them.                           }

UNIT LisaTCP;

INTERFACE

USES {$U SysCall.Obj} SysCall;

CONST
  { kinds, families }
  nkTCP = 1;  nkUDP = 2;
  nfNone = 0; nfIPv4 = 4; nfIPv6 = 6;
  nfAny = 0;                                     { for a preference: either }

  { socket states (NetState) }
  nsClosed = 0;  nsLookup = 1;  nsConnect = 2;  nsOpen = 3;  nsListen = 4;
  nsClosing = 5; nsFailed = 6;  nsTLS = 7;

  { options (NetSetOpt, NetGetOpt) }
  noNoDelay = 1; noKeepAl = 2; noRcvBuf = 3; noSndBuf = 4; noLinger = 5;
  noReuse = 6;   noBcast = 7;  noTTL = 8;

  { capabilities (NetStatus.caps) }
  ncIPv4 = 1;  ncIPv6 = 2;  ncTCP = 4;  ncUDP = 8;  ncDNS = 16;  ncByName = 32;
  ncEcho = 64; ncListen = 128; ncTLS = 256; ncWait = 512; ncLocal = 1024;

  { warnings (negative) and errors (positive): section 7 }
  nwWait = -8650;  nwClosed = -8651;
  neNoProv = 8601; neVers = 8602;   neNoSock = 8603;  neBadSock = 8604; neBadAddr = 8605;
  neRefused = 8606; neReset = 8607; neTimeout = 8608; neUnreach = 8609; neNoName = 8610;
  neNoDNS = 8611;  neInUse = 8612;  neNotConn = 8613; neShut = 8614;   neNoCap = 8615;
  neCert = 8616;   neNoMem = 8617;  neBusy = 8618;    neProto = 8619;  neBadArg = 8620;
  neNoNet = 8621;  neGone = 8622;   neTooBig = 8623;

TYPE
  NetText  = STRING[255];
  NetShort = STRING[63];
  NetAddr  = RECORD
               family : INTEGER;
               port   : LONGINT;
               bytes  : PACKED ARRAY [0..15] OF 0..255;
             END;
  NetAList = ARRAY [1..8] OF NetAddr;
  NetStatus = RECORD
                link     : INTEGER;              { 0 no link, 1 up }
                medium   : INTEGER;              { 0 unknown, 1 Ethernet, 2 WiFi }
                hw       : PACKED ARRAY [0..5] OF 0..255;
                v4, mask, router, dns : NetAddr;
                nv6      : INTEGER;              { 0..4 IPv6 addresses in v6 }
                v6       : ARRAY [1..4] OF NetAddr;
                host     : NetShort;             { the name the provider answers to (mDNS) }
                provider : NetShort;             { its own name and version, for people }
                caps     : LONGINT;              { nc... bits }
                version  : LONGINT;              { the provider's LisaTCP version: 1 }
                maxSock  : INTEGER;              { sockets a client may have }
              END;
  NetSock  = RECORD                              { NetState }
               state    : INTEGER;               { ns... }
               readable : LONGINT;               { bytes waiting (TCP) or the next datagram's size (UDP) }
               room     : LONGINT;               { bytes NetSend would take now }
               error    : INTEGER;               { why nsFailed, else 0 }
               peer     : NetAddr;
             END;

{ the library and its provider }
PROCEDURE NetStart  (VAR err: INTEGER; progName: NetShort);
PROCEDURE NetStop   (VAR err: INTEGER);
PROCEDURE NetInfo   (VAR err: INTEGER; VAR st: NetStatus);

{ sockets }
PROCEDURE NetSocket (VAR err: INTEGER; kind, family: INTEGER; VAR s: INTEGER);
PROCEDURE NetBind   (VAR err: INTEGER; s: INTEGER; local: NetAddr);
PROCEDURE NetListen (VAR err: INTEGER; s: INTEGER; backlog: INTEGER);
PROCEDURE NetAccept (VAR err: INTEGER; s: INTEGER; VAR newS: INTEGER; VAR peer: NetAddr);
PROCEDURE NetConnect(VAR err: INTEGER; s: INTEGER; remote: NetAddr);
PROCEDURE NetConnName(VAR err: INTEGER; s: INTEGER; name: NetText; port: LONGINT; family: INTEGER);
PROCEDURE NetSend   (VAR err: INTEGER; s: INTEGER; data, count: LONGINT; VAR done: LONGINT);
PROCEDURE NetRecv   (VAR err: INTEGER; s: INTEGER; data, count: LONGINT; VAR done: LONGINT);
PROCEDURE NetSendTo (VAR err: INTEGER; s: INTEGER; data, count: LONGINT; remote: NetAddr;
                     VAR done: LONGINT);
PROCEDURE NetRecvFr (VAR err: INTEGER; s: INTEGER; data, count: LONGINT; VAR remote: NetAddr;
                     VAR done: LONGINT);
PROCEDURE NetShut   (VAR err: INTEGER; s: INTEGER);
PROCEDURE NetClose  (VAR err: INTEGER; s: INTEGER; abort: BOOLEAN);
PROCEDURE NetState  (VAR err: INTEGER; s: INTEGER; VAR st: NetSock);
PROCEDURE NetMyAddr (VAR err: INTEGER; s: INTEGER; VAR local: NetAddr);
PROCEDURE NetSetOpt (VAR err: INTEGER; s: INTEGER; opt: INTEGER; value: LONGINT);
PROCEDURE NetGetOpt (VAR err: INTEGER; s: INTEGER; opt: INTEGER; VAR value: LONGINT);

{ waiting: until something happens to any of this program's sockets, or ms pass }
PROCEDURE NetWait   (VAR err: INTEGER; ms: LONGINT; VAR changed: BOOLEAN);

{ names }
PROCEDURE NetLookup (VAR err: INTEGER; name: NetText; family: INTEGER; VAR q: INTEGER);
PROCEDURE NetFound  (VAR err: INTEGER; q: INTEGER; VAR list: NetAList; VAR n: INTEGER);

{ the echo (ping), IPv4 and IPv6 }
PROCEDURE NetPing   (VAR err: INTEGER; remote: NetAddr; size: INTEGER; VAR q: INTEGER);
PROCEDURE NetPingRes(VAR err: INTEGER; q: INTEGER; VAR ms: LONGINT; VAR ttl: INTEGER);

{ optional: a secure connection on a connected TCP socket (section 12) }
PROCEDURE NetSecure (VAR err: INTEGER; s: INTEGER; serverName: NetText; flags: LONGINT);

{ text, in the library alone }
PROCEDURE NetParse  (VAR err: INTEGER; text: NetText; VAR a: NetAddr);
PROCEDURE NetForm   (a: NetAddr; VAR text: NetShort);

IMPLEMENTATION

CONST
  ltMagic  = $4C544350;   { 'LTCP' }
  ltKey    = $4C54434B;   { NetStart has made this program a client }
  ltNKey   = $4C36384C;   { the native provider is loaded (globals start as whatever was there) }
  ltReg    = 22;          { the information register of the exchange call (lisa_board.h, LISA_CALL_LTCP) }
  ltData   = 4096;
  ltLen    = 4160;        { the header and the largest data area: what the kernel is given each time }
  opHello  = 1;  opBye    = 2;  opInfo   = 3;  opSocket = 4;  opBind   = 5;  opListen = 6;
  opAccept = 7;  opConn   = 8;  opConnNm = 9;  opSend   = 10; opRecv   = 11; opSendTo = 12;
  opRecvFr = 13; opShut   = 14; opClose  = 15; opState  = 16; opPoll   = 17; opSetOpt = 18;
  opGetOpt = 19; opLookup = 20; opFound  = 21; opPing   = 22; opPingRs = 23; opSecure = 24;
  opMyAddr = 26;
  { the native provider (15 December 2026): Riptide built for the 68000 (Riptide's src/lisa/lisa68.c) }
  ltN68    = 'LisaTCP.n68';
  ltN68Mag = $4C36384E;   { 'L68N' }
  ltLdsnFree = 303;       { INFO_LDSN: nothing is bound to that number }
  ltFrames = 23;          { the information register of the frame call (lisa_board.h, LISA_CALL_FRAME) }
  nStart   = 8;           { the image's table: relocate at 0, then these }
  nXchg    = 16;
  nIdle    = 24;
  nStop    = 32;
  mdNone   = 0;           { which provider NetStart found }
  mdT1     = 1;
  mdNative = 2;

TYPE
  { the exchange, section 8 }
  LtExch = RECORD
             magic   : LONGINT;
             version : INTEGER;
             op      : INTEGER;
             client  : LONGINT;
             seq     : INTEGER;
             result  : INTEGER;
             sock    : INTEGER;
             count   : INTEGER;
             a       : ARRAY [0..5] OF LONGINT;
             adr     : PACKED ARRAY [0..19] OF 0..255;
             data    : PACKED ARRAY [0..4095] OF 0..255;
           END;

VAR
  ex       : LtExch;
  ltOn     : LONGINT;     { ltKey while this program is a client }
  ltClient : LONGINT;
  ltSeq    : INTEGER;
  ltSize   : INTEGER;     { the data area's size, as HELLO gave it }
  ltEvents : LONGINT;     { the event count NetWait last saw }
  ltSeen   : BOOLEAN;     { ltEvents holds one }
  ltMode   : INTEGER;     { the provider NetStart found: mdT1 or mdNative }
  ltLoaded : LONGINT;     { ltNKey while the native provider is loaded }
  ltBase   : LONGINT;     { its image }
  ltSegRef : INTEGER;
  ltSeg    : Pathname;    { its data segment's name }
  ltAur    : BOOLEAN;     { Aurora68's instruction may be used }
  ltLast   : LONGINT;     { LtNow's last reading of the clock, and what it adds so that time never goes back }
  ltAdd    : LONGINT;
  ltNFr    : BOOLEAN;     { the native provider has a frame source (Aurora68's register 23) }

FUNCTION LtcpHere: INTEGER; EXTERNAL;
FUNCTION LtcpReg (reg: INTEGER): INTEGER; EXTERNAL;
FUNCTION LtcpXchg (exch: LONGINT; len: INTEGER): INTEGER; EXTERNAL;
PROCEDURE LtcpMove (src, dst, n: LONGINT); EXTERNAL;
FUNCTION LtNCall (entry, a, b, c, d: LONGINT): LONGINT; EXTERNAL;

{ ---------------- the native provider ---------------- }

{ milliseconds, never going back: Aurora68's own count where there is one, else Lisa OS's clock }
FUNCTION LtNow: LONGINT;
VAR lo, hi, t: LONGINT;
    err: INTEGER;
    tr: Time_Rec;
BEGIN
  IF ltAur THEN
    BEGIN
      lo := LtcpReg (17);
      IF lo < 0 THEN lo := lo + 65536;
      hi := LtcpReg (18);
      IF hi < 0 THEN hi := hi + 32768;
      t := hi * 65536 + lo;
    END
  ELSE
    BEGIN
      Get_Time (err, tr);
      t := ((ORD4 (tr.day MOD 20) * 24 + tr.hour) * 60 + tr.minute) * 60000 + ORD4 (tr.second) * 1000 + tr.msec;
    END;
  IF t < ltLast THEN ltAdd := ltAdd + (ltLast - t);     { the clock was set back, or went round }
  ltLast := t;
  LtNow := t + ltAdd;
END;

{ a number in hexadecimal, for the data segment's name }
PROCEDURE LtHex (n: LONGINT; VAR s: Pathname);
VAR d: INTEGER;
    hx: STRING [16];
BEGIN
  hx := '0123456789ABCDEF';           { CONCAT takes strings only, so one-letter COPYs }
  IF n < 0 THEN n := -n;
  REPEAT
    d := n MOD 16;
    s := CONCAT (s, COPY (hx, d + 1, 1));
    n := n DIV 16;
  UNTIL n = 0;
END;

PROCEDURE LtUnload;
VAR err: INTEGER;
BEGIN
  IF ltLoaded = ltNKey THEN
    BEGIN
      CLOSE_DATASEG (err, ltSegRef);
      KILL_DATASEG (err, ltSeg);
      ltLoaded := 0;
    END;
END;

{ LisaTCP.n68 read into a data segment of this program's own, relocated where it landed, and started:
  0, or a LisaTCP result. The file: 'L68N', a version word, then the image's bytes, the zeroed bytes after
  it, the relocation table's bytes and the memory it needs, as longs from offset 8; the image from 32,
  then the table, which goes where the zeroed bytes will be. }
{ the lowest of n free logical data segment numbers in a row, from the top down (a segment over 128 KB
  takes the numbers above its own); 0 if there are none. 15 December 2026: a fixed 13 was taken under the
  Office System, whose desktop libraries bind more numbers than a Workshop program's do. }
FUNCTION LtLdsn (n: INTEGER): INTEGER;
VAR l, i, err, ref: INTEGER;
    ok: BOOLEAN;
BEGIN
  LtLdsn := 0;
  l := 17 - n;
  WHILE l >= 1 DO
    BEGIN
      ok := TRUE;
      FOR i := l TO l + n - 1 DO
        IF ok THEN
          BEGIN
            INFO_LDSN (err, i, ref);
            IF err <> ltLdsnFree THEN ok := FALSE;
          END;
      IF ok THEN
        BEGIN
          LtLdsn := l;
          l := 0;
        END
      ELSE l := l - 1;
    END;
END;

FUNCTION LtLoad: INTEGER;
VAR path: Pathname;
    ref, err, e2, ldsn: INTEGER;
    head: ARRAY [0..7] OF LONGINT;
    got, image, need, ptr, r, flags: LONGINT;
BEGIN
  LtLoad := neNoProv;
  ltLast := 0;
  ltAdd := 0;
  path := ltN68;
  OPEN (err, path, ref, [dread]);
  IF err <= 0 THEN
    BEGIN
      READ_DATA (err, ref, ORD4 (@head), 32, got, absolute, 0);
      image := head[2];
      need := head[5];
      IF (err > 0) OR (got <> 32) OR (head[0] <> ltN68Mag) OR (head[1] DIV 65536 <> 1)
         OR (need > 393216) OR (image + head[4] > need) THEN
        CLOSE_OBJECT (e2, ref)
      ELSE
        BEGIN
          ltSeg := 'LisaTCP';
          LtHex (My_ID, ltSeg);
          KILL_DATASEG (err, ltSeg);                       { one a program left when it ended }
          ldsn := LtLdsn ((need + 131071) DIV 131072);
          IF ldsn = 0 THEN err := 1
          ELSE MAKE_DATASEG (err, ltSeg, need, need, ltSegRef, ptr, ldsn, ds_private);
          IF err > 0 THEN
            BEGIN
              CLOSE_OBJECT (e2, ref);
              LtLoad := neNoMem;
            END
          ELSE
            BEGIN
              ltBase := ptr;
              ltLoaded := ltNKey;
              READ_DATA (err, ref, ptr, image + head[4], got, absolute, 32);
              CLOSE_OBJECT (e2, ref);
              IF (err > 0) OR (got <> image + head[4]) THEN LtUnload
              ELSE
                BEGIN
                  r := LtNCall (ptr, ptr, ptr + image, image, head[3]);     { relocate, clear }
                  flags := 0;
                  IF ltAur THEN IF LtcpReg (ltFrames) = 1 THEN flags := 1;
                  ltNFr := flags = 1;
                  r := LtNCall (ptr + nStart, flags, LtNow, My_ID, 0);
                  IF r = 0 THEN LtLoad := 0
                  ELSE
                    BEGIN
                      LtUnload;
                      IF r = 1 THEN LtLoad := neBusy ELSE LtLoad := neNoMem;
                    END;
                END;
            END;
        END;
    END;
END;

{ ---------------- the exchange ---------------- }

PROCEDURE LtBegin (op, sock: INTEGER);
VAR i: INTEGER;
BEGIN
  ex.magic := ltMagic;
  ex.version := 1;
  ex.op := op;
  ex.client := ltClient;
  IF ltSeq >= 32000 THEN ltSeq := 0;
  ltSeq := ltSeq + 1;
  ex.seq := ltSeq;
  ex.result := 0;
  ex.sock := sock;
  ex.count := 0;
  FOR i := 0 TO 5 DO ex.a[i] := 0;
  FOR i := 0 TO 19 DO ex.adr[i] := 0;
END;

{ the exchange to the provider and back: its result }
FUNCTION LtDo: INTEGER;
VAR board: INTEGER;
BEGIN
  IF (ltMode = mdNative) AND (ltLoaded = ltNKey) THEN
    BEGIN
      board := 0;
      IF LtNCall (ltBase + nXchg, ORD4 (@ex), ltLen, LtNow, 0) <> 0 THEN board := -1;
    END
  ELSE board := LtcpXchg (ORD4 (@ex), ltLen);
  IF board = -3 THEN LtDo := neBusy                       { a tool has the card to itself }
  ELSE IF board = -4 THEN
    BEGIN
      ltOn := 0;                                          { the card stopped: this client is gone }
      LtDo := neGone;
    END
  ELSE IF board <> 0 THEN LtDo := neNoProv
  ELSE IF ex.magic <> ltMagic THEN LtDo := neProto
  ELSE
    BEGIN
      IF ex.result = neGone THEN ltOn := 0;
      LtDo := ex.result;
    END;
END;

{ a request on a started client: its result }
FUNCTION LtAsk: INTEGER;
BEGIN
  IF ltOn <> ltKey THEN LtAsk := neNoProv ELSE LtAsk := LtDo;
END;

{ ---------------- bytes, words and addresses ---------------- }

FUNCTION LtWord (at: INTEGER): LONGINT;
BEGIN
  LtWord := ORD4 (ex.data[at]) * 256 + ex.data[at + 1];
END;

FUNCTION LtLong (at: INTEGER): LONGINT;
VAR hi: LONGINT;
BEGIN
  hi := ex.data[at];
  IF hi >= 128 THEN hi := hi - 256;
  LtLong := ((hi * 256 + ex.data[at + 1]) * 256 + ex.data[at + 2]) * 256 + ex.data[at + 3];
END;

PROCEDURE LtPutA (a: NetAddr);
VAR i: INTEGER;
BEGIN
  IF (a.family = nfIPv4) OR (a.family = nfIPv6) THEN ex.adr[0] := a.family;
  ex.adr[1] := 0;
  IF (a.port > 0) AND (a.port < 65536) THEN
    BEGIN
      ex.adr[2] := a.port DIV 256;
      ex.adr[3] := a.port MOD 256;
    END;
  FOR i := 0 TO 15 DO ex.adr[4 + i] := a.bytes[i];
END;

{ an address of 20 bytes, from the header's address (at < 0) or the data at at }
PROCEDURE LtGetA (at: INTEGER; VAR a: NetAddr);
VAR i: INTEGER;
    b: PACKED ARRAY [0..19] OF 0..255;
BEGIN
  FOR i := 0 TO 19 DO
    IF at < 0 THEN b[i] := ex.adr[i] ELSE b[i] := ex.data[at + i];
  a.family := b[0];
  IF (a.family <> nfIPv4) AND (a.family <> nfIPv6) THEN a.family := nfNone;
  a.port := ORD4 (b[2]) * 256 + b[3];
  FOR i := 0 TO 15 DO a.bytes[i] := b[4 + i];
END;

{ text into the data area }
PROCEDURE LtText (s: NetText);
VAR i: INTEGER;
BEGIN
  FOR i := 1 TO LENGTH (s) DO ex.data[i - 1] := ORD (s[i]);
  ex.count := LENGTH (s);
END;

{ a Pascal string in the data at at (a length byte first) }
PROCEDURE LtPStr (at: INTEGER; VAR s: NetShort);
VAR i, n: INTEGER;
BEGIN
  n := ex.data[at];
  IF n > 63 THEN n := 63;
  s := '';
  FOR i := 1 TO n DO
    BEGIN
      s := CONCAT (s, ' ');
      s[i] := CHR (ex.data[at + i]);
    END;
END;

{ ---------------- the library and its provider ---------------- }

PROCEDURE NetStart (VAR err: INTEGER; progName: NetShort);
VAR i, e2: INTEGER;
    r: LONGINT;
    st: NetStatus;
    span: Timestmp_Interval;
    never: Time_Rec;
BEGIN
  IF ltOn = ltKey THEN err := 0
  ELSE
    BEGIN
      { T1 if the kernel offers it; otherwise the native provider (section 9.4; T2 and T3 are for later) }
      ltAur := LtcpHere <> 0;
      ltMode := mdNone;
      err := 0;
      IF ltLoaded = ltNKey THEN ltMode := mdNative        { still loaded: the provider had said neGone }
      ELSE IF ltAur THEN IF LtcpReg (ltReg) = 1 THEN ltMode := mdT1;
      IF ltMode = mdNone THEN
        BEGIN
          err := LtLoad;
          IF err = 0 THEN ltMode := mdNative;
        END;
    END;
  IF (ltOn <> ltKey) AND (err = 0) THEN
    BEGIN
      ltClient := 0;
      ltSeq := 0;
      ltSize := ltData;
      LtBegin (opHello, 0);
      ex.a[0] := 1;
      ex.a[1] := My_ID;
      ex.a[2] := ltData;
      FOR i := 1 TO LENGTH (progName) DO ex.data[i - 1] := ORD (progName[i]);
      ex.count := LENGTH (progName);
      err := LtDo;
      IF err = 0 THEN
        IF ex.a[0] <> 1 THEN err := neVers
        ELSE
          BEGIN
            ltClient := ex.client;
            ltSize := ltData;
            IF (ex.a[2] >= 1024) AND (ex.a[2] <= ltData) THEN ltSize := ex.a[2];
            ltSeen := FALSE;
            ltOn := ltKey;
            { 15 December 2026: the stack in this program runs only while the program calls it, so its
              DHCP has only just begun. With a link, up to five seconds for an address, so that the
              program's first connection or echo does not find no way out. }
            IF (ltMode = mdNative) AND ltNFr THEN
              BEGIN
                span.sec := 0;
                span.msec := 100;
                i := 0;
                WHILE i < 50 DO
                  BEGIN
                    NetInfo (e2, st);
                    IF (e2 <> 0) OR (st.link = 0) OR (st.v4.family <> nfNone) THEN i := 50
                    ELSE
                      BEGIN
                        Get_Time (e2, never);
                        Delay_Time (e2, span, never);
                        i := i + 1;
                      END;
                  END;
              END;
          END;
      IF (ltOn <> ltKey) AND (ltLoaded = ltNKey) THEN
        BEGIN
          r := LtNCall (ltBase + nStop, 0, 0, 0, 0);
          LtUnload;
        END;
    END;
END;

PROCEDURE NetStop (VAR err: INTEGER);
VAR r: LONGINT;
BEGIN
  IF ltOn <> ltKey THEN err := 0
  ELSE
    BEGIN
      LtBegin (opBye, 0);
      err := LtDo;
      ltOn := 0;
    END;
  IF ltLoaded = ltNKey THEN
    BEGIN
      r := LtNCall (ltBase + nStop, 0, 0, 0, 0);         { the stack's connections end, the frames are let go }
      LtUnload;
    END;
  ltMode := mdNone;
END;

PROCEDURE NetInfo (VAR err: INTEGER; VAR st: NetStatus);
VAR i: INTEGER;
BEGIN
  LtBegin (opInfo, 0);
  err := LtAsk;
  IF err = 0 THEN
    WITH st DO
      BEGIN
        link := LtWord (0);
        medium := LtWord (2);
        FOR i := 0 TO 5 DO hw[i] := ex.data[4 + i];
        nv6 := LtWord (10);
        IF nv6 > 4 THEN nv6 := 4;
        LtGetA (12, v4);
        LtGetA (32, mask);
        LtGetA (52, router);
        LtGetA (72, dns);
        FOR i := 1 TO 4 DO LtGetA (92 + 20 * (i - 1), v6[i]);
        LtPStr (172, host);
        LtPStr (236, provider);
        caps := LtLong (300);
        version := LtLong (304);
        maxSock := LtWord (308);
      END;
END;

{ ---------------- sockets ---------------- }

PROCEDURE NetSocket (VAR err: INTEGER; kind, family: INTEGER; VAR s: INTEGER);
BEGIN
  LtBegin (opSocket, 0);
  ex.a[0] := kind;
  ex.a[1] := family;
  err := LtAsk;
  IF err = 0 THEN s := ex.sock ELSE s := 0;
END;

PROCEDURE NetBind (VAR err: INTEGER; s: INTEGER; local: NetAddr);
BEGIN
  LtBegin (opBind, s);
  LtPutA (local);
  err := LtAsk;
END;

PROCEDURE NetListen (VAR err: INTEGER; s: INTEGER; backlog: INTEGER);
BEGIN
  LtBegin (opListen, s);
  ex.a[0] := backlog;
  err := LtAsk;
END;

PROCEDURE NetAccept (VAR err: INTEGER; s: INTEGER; VAR newS: INTEGER; VAR peer: NetAddr);
BEGIN
  LtBegin (opAccept, s);
  err := LtAsk;
  newS := 0;
  IF err = 0 THEN
    BEGIN
      newS := ex.a[0];
      LtGetA (-1, peer);
    END;
END;

PROCEDURE NetConnect (VAR err: INTEGER; s: INTEGER; remote: NetAddr);
BEGIN
  LtBegin (opConn, s);
  LtPutA (remote);
  err := LtAsk;
END;

PROCEDURE NetConnName (VAR err: INTEGER; s: INTEGER; name: NetText; port: LONGINT; family: INTEGER);
BEGIN
  LtBegin (opConnNm, s);
  ex.a[0] := port;
  ex.a[1] := family;
  LtText (name);
  err := LtAsk;
END;

{ as much as the provider takes, a data area at a time; nwWait only if it took nothing }
PROCEDURE NetSend (VAR err: INTEGER; s: INTEGER; data, count: LONGINT; VAR done: LONGINT);
VAR part, took: LONGINT;
    more: BOOLEAN;
BEGIN
  done := 0;
  err := 0;
  more := count > 0;
  WHILE more DO
    BEGIN
      part := count - done;
      IF part > ltSize THEN part := ltSize;
      LtBegin (opSend, s);
      LtcpMove (data + done, ORD4 (@ex.data), part);
      ex.count := part;
      err := LtAsk;
      took := 0;
      IF err = 0 THEN
        BEGIN
          took := ex.a[0];
          IF (took < 0) OR (took > part) THEN took := 0;
        END;
      done := done + took;
      more := (err = 0) AND (took = part) AND (done < count);
    END;
  IF (done > 0) AND (err = nwWait) THEN err := 0;
END;

{ what has come, a data area at a time; nwWait or nwClosed only if nothing came }
PROCEDURE NetRecv (VAR err: INTEGER; s: INTEGER; data, count: LONGINT; VAR done: LONGINT);
VAR part, got: LONGINT;
    more: BOOLEAN;
BEGIN
  done := 0;
  err := 0;
  more := count > 0;
  WHILE more DO
    BEGIN
      part := count - done;
      IF part > ltSize THEN part := ltSize;
      LtBegin (opRecv, s);
      ex.a[0] := part;
      err := LtAsk;
      got := 0;
      IF err = 0 THEN
        BEGIN
          got := ex.count;
          IF (got < 0) OR (got > part) THEN got := 0;
          LtcpMove (ORD4 (@ex.data), data + done, got);
        END;
      done := done + got;
      more := (err = 0) AND (got = part) AND (done < count);
    END;
  IF (done > 0) AND ((err = nwWait) OR (err = nwClosed)) THEN err := 0;
END;

PROCEDURE NetSendTo (VAR err: INTEGER; s: INTEGER; data, count: LONGINT; remote: NetAddr;
                     VAR done: LONGINT);
BEGIN
  done := 0;
  IF (count < 0) OR (count > ltSize) THEN err := neTooBig
  ELSE
    BEGIN
      LtBegin (opSendTo, s);
      LtPutA (remote);
      LtcpMove (data, ORD4 (@ex.data), count);
      ex.count := count;
      err := LtAsk;
      IF err = 0 THEN done := ex.a[0];
    END;
END;

PROCEDURE NetRecvFr (VAR err: INTEGER; s: INTEGER; data, count: LONGINT; VAR remote: NetAddr;
                     VAR done: LONGINT);
VAR want: LONGINT;
BEGIN
  done := 0;
  want := count;
  IF want > ltSize THEN want := ltSize;
  IF want < 0 THEN want := 0;
  LtBegin (opRecvFr, s);
  ex.a[0] := want;
  err := LtAsk;
  IF err = 0 THEN
    BEGIN
      done := ex.count;
      IF done > want THEN done := want;
      LtcpMove (ORD4 (@ex.data), data, done);
      LtGetA (-1, remote);
    END;
END;

PROCEDURE NetShut (VAR err: INTEGER; s: INTEGER);
BEGIN
  LtBegin (opShut, s);
  err := LtAsk;
END;

PROCEDURE NetClose (VAR err: INTEGER; s: INTEGER; abort: BOOLEAN);
BEGIN
  LtBegin (opClose, s);
  IF abort THEN ex.a[0] := 1;
  err := LtAsk;
END;

PROCEDURE NetState (VAR err: INTEGER; s: INTEGER; VAR st: NetSock);
BEGIN
  LtBegin (opState, s);
  err := LtAsk;
  IF err = 0 THEN
    BEGIN
      st.state := ex.a[0];
      st.readable := ex.a[1];
      st.room := ex.a[2];
      st.error := ex.a[3];
      LtGetA (-1, st.peer);
    END;
END;

PROCEDURE NetMyAddr (VAR err: INTEGER; s: INTEGER; VAR local: NetAddr);
BEGIN
  LtBegin (opMyAddr, s);
  err := LtAsk;
  IF err = 0 THEN LtGetA (-1, local);
END;

PROCEDURE NetSetOpt (VAR err: INTEGER; s: INTEGER; opt: INTEGER; value: LONGINT);
BEGIN
  LtBegin (opSetOpt, s);
  ex.a[0] := opt;
  ex.a[1] := value;
  err := LtAsk;
END;

PROCEDURE NetGetOpt (VAR err: INTEGER; s: INTEGER; opt: INTEGER; VAR value: LONGINT);
BEGIN
  LtBegin (opGetOpt, s);
  ex.a[0] := opt;
  err := LtAsk;
  IF err = 0 THEN value := ex.a[1];
END;

{ ---------------- waiting ---------------- }

{ 20 ms for the other processes (section 6.3: a T1 exchange must never wait itself) }
PROCEDURE LtNap;
VAR err: INTEGER;
    span: Timestmp_Interval;
    never: Time_Rec;
BEGIN
  span.sec := 0;
  span.msec := 20;
  Get_Time (err, never);
  Delay_Time (err, span, never);
END;

PROCEDURE NetWait (VAR err: INTEGER; ms: LONGINT; VAR changed: BOOLEAN);
VAR waited: LONGINT;
    done: BOOLEAN;
BEGIN
  changed := FALSE;
  waited := 0;
  done := FALSE;
  WHILE NOT done DO
    BEGIN
      LtBegin (opPoll, 0);
      err := LtAsk;
      IF err <> 0 THEN done := TRUE
      ELSE IF (NOT ltSeen) OR (ex.a[1] <> ltEvents) THEN
        BEGIN
          ltEvents := ex.a[1];
          ltSeen := TRUE;
          changed := TRUE;
          done := TRUE;
        END
      ELSE IF waited >= ms THEN done := TRUE
      ELSE
        BEGIN
          LtNap;
          waited := waited + 20;
        END;
    END;
END;

{ ---------------- names and the echo ---------------- }

PROCEDURE NetLookup (VAR err: INTEGER; name: NetText; family: INTEGER; VAR q: INTEGER);
BEGIN
  LtBegin (opLookup, 0);
  ex.a[0] := family;
  LtText (name);
  err := LtAsk;
  q := 0;
  IF err = 0 THEN q := ex.a[0];
END;

PROCEDURE NetFound (VAR err: INTEGER; q: INTEGER; VAR list: NetAList; VAR n: INTEGER);
VAR i: INTEGER;
BEGIN
  LtBegin (opFound, 0);
  ex.a[0] := q;
  err := LtAsk;
  n := 0;
  IF err = 0 THEN
    BEGIN
      n := ex.a[0];
      IF n > 8 THEN n := 8;
      IF n < 0 THEN n := 0;
      FOR i := 1 TO n DO LtGetA (20 * (i - 1), list[i]);
    END;
END;

PROCEDURE NetPing (VAR err: INTEGER; remote: NetAddr; size: INTEGER; VAR q: INTEGER);
BEGIN
  LtBegin (opPing, 0);
  LtPutA (remote);
  ex.a[0] := size;
  err := LtAsk;
  q := 0;
  IF err = 0 THEN q := ex.a[0];
END;

PROCEDURE NetPingRes (VAR err: INTEGER; q: INTEGER; VAR ms: LONGINT; VAR ttl: INTEGER);
BEGIN
  LtBegin (opPingRs, 0);
  ex.a[0] := q;
  err := LtAsk;
  IF err = 0 THEN
    BEGIN
      ms := ex.a[0];
      ttl := ex.a[1];
    END;
END;

PROCEDURE NetSecure (VAR err: INTEGER; s: INTEGER; serverName: NetText; flags: LONGINT);
BEGIN
  LtBegin (opSecure, s);
  ex.a[0] := flags;
  LtText (serverName);
  err := LtAsk;
END;

{ ---------------- text ---------------- }

FUNCTION LtDigit (c: CHAR): INTEGER;                     { a hexadecimal digit's value, or -1 }
BEGIN
  IF (c >= '0') AND (c <= '9') THEN LtDigit := ORD (c) - ORD ('0')
  ELSE IF (c >= 'a') AND (c <= 'f') THEN LtDigit := ORD (c) - ORD ('a') + 10
  ELSE IF (c >= 'A') AND (c <= 'F') THEN LtDigit := ORD (c) - ORD ('A') + 10
  ELSE LtDigit := -1;
END;

{ a decimal number from text[i..j]: -1 if not one, or larger than most }
FUNCTION LtDec (VAR text: NetText; i, j: INTEGER; most: LONGINT): LONGINT;
VAR v: LONGINT;
    k, d: INTEGER;
BEGIN
  v := 0;
  IF (j < i) OR (j - i > 5) THEN v := -1;
  k := i;
  WHILE (v >= 0) AND (k <= j) DO
    BEGIN
      d := LtDigit (text[k]);
      IF (d < 0) OR (d > 9) THEN v := -1 ELSE v := v * 10 + d;
      IF v > most THEN v := -1;
      k := k + 1;
    END;
  LtDec := v;
END;

{ dotted IPv4 in text[i..j] into a's bytes: TRUE if it is one }
FUNCTION LtV4 (VAR text: NetText; i, j: INTEGER; VAR a: NetAddr): BOOLEAN;
VAR part, k, from: INTEGER;
    v: LONGINT;
    good: BOOLEAN;
BEGIN
  good := TRUE;
  part := 0;
  from := i;
  FOR k := i TO j + 1 DO
    IF good THEN
      IF (k > j) OR (text[k MOD 256] = '.') THEN
        BEGIN
          v := LtDec (text, from, k - 1, 255);
          IF (v < 0) OR (part > 3) THEN good := FALSE
          ELSE a.bytes[part] := v;
          part := part + 1;
          from := k + 1;
        END;
  LtV4 := good AND (part = 4);
END;

{ IPv6 in text[i..j] into a's bytes: TRUE if it is one }
FUNCTION LtV6 (VAR text: NetText; i, j: INTEGER; VAR a: NetAddr): BOOLEAN;
VAR g: ARRAY [0..7] OF LONGINT;
    n, gap, k, d, digits, m: INTEGER;
    v: LONGINT;
    good: BOOLEAN;
BEGIN
  good := j >= i;
  n := 0;
  gap := -1;
  k := i;
  IF good AND (text[i] = ':') THEN
    IF (j > i) AND (text[i + 1] = ':') THEN
      BEGIN
        gap := 0;
        k := i + 2;
      END
    ELSE good := FALSE;
  WHILE good AND (k <= j) DO
    BEGIN
      v := 0;
      digits := 0;
      d := LtDigit (text[k]);
      WHILE (k <= j) AND (d >= 0) DO
        BEGIN
          v := v * 16 + d;
          digits := digits + 1;
          k := k + 1;
          IF k <= j THEN d := LtDigit (text[k]);
        END;
      IF (digits = 0) OR (digits > 4) OR (n > 7) THEN good := FALSE
      ELSE
        BEGIN
          g[n] := v;
          n := n + 1;
          IF k <= j THEN
            IF text[k] <> ':' THEN good := FALSE
            ELSE IF (k < j) AND (text[k + 1] = ':') THEN
              BEGIN
                IF gap >= 0 THEN good := FALSE;
                gap := n;
                k := k + 2;
              END
            ELSE IF k = j THEN good := FALSE
            ELSE k := k + 1;
        END;
    END;
  IF good THEN
    IF gap < 0 THEN good := n = 8
    ELSE good := n < 8;
  IF good THEN
    BEGIN
      FOR m := 0 TO 15 DO a.bytes[m] := 0;
      FOR m := 0 TO n - 1 DO
        BEGIN
          IF (gap >= 0) AND (m >= gap) THEN k := m + 8 - n ELSE k := m;
          a.bytes[2 * k] := g[m] DIV 256;
          a.bytes[2 * k + 1] := g[m] MOD 256;
        END;
    END;
  LtV6 := good;
END;

{ "192.168.1.2", "192.168.1.2:23", "2001:db8::1", "[2001:db8::1]:23" }
PROCEDURE NetParse (VAR err: INTEGER; text: NetText; VAR a: NetAddr);
VAR i, colons, last, close: INTEGER;
    port: LONGINT;
    good: BOOLEAN;
BEGIN
  a.family := nfNone;
  a.port := 0;
  FOR i := 0 TO 15 DO a.bytes[i] := 0;
  colons := 0;
  last := 0;
  close := 0;
  FOR i := 1 TO LENGTH (text) DO
    BEGIN
      IF text[i] = ':' THEN
        BEGIN
          colons := colons + 1;
          last := i;
        END;
      IF text[i] = ']' THEN close := i;
    END;
  port := 0;
  good := LENGTH (text) > 0;
  IF good AND (text[1] = '[') THEN
    BEGIN
      good := close > 2;
      IF good AND (close < LENGTH (text)) THEN
        IF text[close + 1] <> ':' THEN good := FALSE
        ELSE port := LtDec (text, close + 2, LENGTH (text), 65535);
      IF port < 0 THEN good := FALSE;
      IF good THEN good := LtV6 (text, 2, close - 1, a);
      IF good THEN a.family := nfIPv6;
    END
  ELSE IF good AND (colons >= 2) THEN
    BEGIN
      good := LtV6 (text, 1, LENGTH (text), a);
      IF good THEN a.family := nfIPv6;
    END
  ELSE IF good THEN
    BEGIN
      i := LENGTH (text);
      IF colons = 1 THEN
        BEGIN
          port := LtDec (text, last + 1, LENGTH (text), 65535);
          i := last - 1;
        END;
      good := (port >= 0) AND LtV4 (text, 1, i, a);
      IF good THEN a.family := nfIPv4;
    END;
  IF good THEN
    BEGIN
      a.port := port;
      err := 0;
    END
  ELSE
    BEGIN
      a.family := nfNone;
      a.port := 0;
      err := neBadAddr;
    END;
END;

PROCEDURE LtAddN (VAR text: NetShort; v: LONGINT; base: INTEGER);
VAR digits: STRING[8];
    d: INTEGER;
BEGIN
  digits := '';
  REPEAT
    d := v MOD base;
    digits := CONCAT (' ', digits);
    IF d < 10 THEN digits[1] := CHR (ORD ('0') + d) ELSE digits[1] := CHR (ORD ('a') + d - 10);
    v := v DIV base;
  UNTIL v = 0;
  text := CONCAT (text, digits);
END;

PROCEDURE NetForm (a: NetAddr; VAR text: NetShort);
VAR i, best, bestLen, run, at: INTEGER;
    g: ARRAY [0..7] OF LONGINT;
BEGIN
  text := '';
  IF a.family = nfIPv4 THEN
    BEGIN
      FOR i := 0 TO 3 DO
        BEGIN
          IF i > 0 THEN text := CONCAT (text, '.');
          LtAddN (text, a.bytes[i], 10);
        END;
      IF a.port <> 0 THEN
        BEGIN
          text := CONCAT (text, ':');
          LtAddN (text, a.port, 10);
        END;
    END
  ELSE IF a.family = nfIPv6 THEN
    BEGIN
      FOR i := 0 TO 7 DO g[i] := ORD4 (a.bytes[2 * i]) * 256 + a.bytes[2 * i + 1];
      best := -1;
      bestLen := 1;
      run := 0;
      FOR i := 0 TO 7 DO
        BEGIN
          IF g[i] = 0 THEN run := run + 1 ELSE run := 0;
          IF run > bestLen THEN
            BEGIN
              bestLen := run;
              best := i + 1 - run;
            END;
        END;
      IF a.port <> 0 THEN text := '[';
      i := 0;
      WHILE i < 8 DO
        IF i = best THEN
          BEGIN
            text := CONCAT (text, '::');
            i := i + bestLen;
          END
        ELSE
          BEGIN
            at := LENGTH (text);
            IF i > 0 THEN
              IF text[at] <> ':' THEN text := CONCAT (text, ':');
            LtAddN (text, g[i], 16);
            i := i + 1;
          END;
      IF a.port <> 0 THEN
        BEGIN
          text := CONCAT (text, ']:');
          LtAddN (text, a.port, 10);
        END;
    END;
END;

END.
