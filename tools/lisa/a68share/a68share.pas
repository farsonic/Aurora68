{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68share.pas - Lagoon for the Lisa Office System (the Lisa name: A68/SHARE.TEXT): the shared folders }
{ of Windows, Macintosh and Unix computers (SMB, AFP, NFS), seen in a window, and files copied between }
{ them and the Lisa's own disk.                                                                        }
{                                                                                                      }
{ Backstory (15 December 2026). Lagoon is the owner's program that mounts network shares on the Amiga  }
{ and the Macintosh. The owner asked for it on the Lisa too, working "with the limited memory while    }
{ still having functionality", and following the Lisa's standards like every tool. Lagoon's protocols  }
{ are too much for a 68000 and Lisa OS's segments, so they run where Riptide already runs for the      }
{ Lisa: on the network card, which is a program on the Pi's ARM (emu68/src/lisa/lisacard.h). The card  }
{ built with Lagoon has a file service (lisacard.h's struct lisacard_files; Lagoon's src/lisa/          }
{ lisa_share.h says what its asks and says carry). This program is the Lisa's side of it: it keeps no   }
{ list longer than its window, asks the card for the rows it shows, sends what is chosen from its menus }
{ and writes and reads the Lisa's files a piece of 4 KB at a time as the card asks. Text files become   }
{ the Workshop's .TEXT files on the way in and plain text on the way out; the card does that too.       }
{                                                                                                      }
{ As the Lisa's guidelines have it: a row is selected first and a command chosen after (Open, Copy to   }
{ the Lisa); a command that needs more asks for it in a dialog at the top of the window; Apple-period   }
{ stops what the card is doing. Files written by Lisa OS's own calls, as these are, are seen by the      }
{ Workshop and by this tool, not as documents on the Office System's desktop.                          }
{                                                                                                      }
{ Lisa Pascal reads the first eight characters of a name: every name here differs within them.         }
{ Built on the Workshop by tools/lisa/lisa-a68tools.sh. What a tool owes the desktop is as in          }
{ a68info.pas.                                                                                         }

PROGRAM A68Share;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm, International;

CONST
  heapSize  = 4000;       { the menus' texts and the scroll bar live here }
  menuRoom  = 400;
  fileId    = 1;
  lagId     = 2;
  visMax    = 16;         { rows the window shows at most }
  nameCols  = 34;         { a row's name, in characters of the list's type }
  infoCols  = 26;
  leftEdge  = 6;
  fieldMax  = 3;

  regNative = 16;
  regCard   = 19;

  natMagic  = $4136384E;
  opLoad    = 1;
  opCall    = 2;
  opFree    = 3;
  opResume  = 4;
  asks      = 1;
  maxTurns  = 4;

  cbMagic   = $4C4E4554;  { 'LNET' }
  cbVerFile = 2;          { lisacard.h's LISACARD_VERSION_FILES }
  cbFiles   = 15484;      { LISACARD_FILES_BYTES: the block and the file service's mailboxes }
  fsMagic   = $4C46494C;  { 'LFIL' }
  selRun    = 1;
  romAddr   = -1500774400;  { $A68C0000 as a signed number: lisacard.h's LISACARD_ROM }
  endNow    = 1;
  pieceMax  = 4096;

  { lisa_share.h }
  akHello   = 1;   akRows   = 2;   akOpen   = 3;   akBack   = 4;   akConnct = 5;   akFind   = 6;
  akGet     = 7;   akWrote  = 8;   akPut    = 9;   akData   = 10;  akClose  = 11;
  syView    = 1;   syRows   = 2;   syWrite  = 3;   syRead   = 4;   syDone   = 5;   syFailed = 6;
  syBusy    = 7;   syLogin  = 8;
  vfBack    = 1;   vfPut    = 2;   vfServer = 4;
  rkServer  = 1;   rkShare  = 2;   rkFolder = 3;   rkFile   = 4;   rkNote   = 5;
  mdAsIs    = 0;   mdText   = 1;

  { the dialogs }
  dgNone    = 0;   dgConnct = 1;   dgLogin  = 2;   dgGet    = 3;   dgPut    = 4;   dgNote   = 5;

TYPE
  LineStr  = STRING[200];
  FieldStr = STRING[63];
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
  { the exchange block, lisacard.h's struct lisacard_block, and after it struct lisacard_files }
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
               fMagic  : LONGINT;
               askSeq  : INTEGER;
               askKind : INTEGER;
               askArg  : LONGINT;
               askLen  : INTEGER;
               saySeq  : INTEGER;
               sayKind : INTEGER;
               sayAns  : INTEGER;
               sayArg  : LONGINT;
               sayLen  : INTEGER;
               fSpare  : INTEGER;
               askData : PACKED ARRAY [0..4095] OF CHAR;
               sayData : PACKED ARRAY [0..4095] OF CHAR;
             END;
  RowRec   = RECORD
               kind : INTEGER;
               name : FieldStr;
               about: STRING[40];
             END;

VAR
  asideName: Str255;
  myHeap    : ARRAY [0..heapSize] OF CHAR;
  myWindow  : WindowPtr;
  theEvent  : EventRecord;
  toldToDie : BOOLEAN;
  started   : BOOLEAN;
  everOpen  : BOOLEAN;
  fileMenu  : MenuInfo;
  lagMenu   : MenuInfo;
  menuUsed  : INTEGER;
  nat       : NatBlock;
  cb        : CardBlk;
  there     : BOOLEAN;
  cardOn    : BOOLEAN;
  cardHand  : LONGINT;
  breakNow  : BOOLEAN;
  gotSay    : BOOLEAN;    { the card has said something: it has the file service }

  { the conversation with the card }
  nextSeq   : INTEGER;    { the number the next ask gets }
  waitSeq   : INTEGER;    { the ask an answer is waited for, 0 none }
  waitKind  : INTEGER;
  lastSay   : INTEGER;
  wantRows  : BOOLEAN;    { the rows from topRow are to be asked for when nothing is waited for }
  wantView  : BOOLEAN;    { the view again (a file was added to the open folder) }

  { what the window shows }
  level     : INTEGER;
  vFlags    : INTEGER;
  title     : LineStr;
  status    : LineStr;
  nRows     : INTEGER;    { rows the card has }
  topRow    : INTEGER;    { the first one shown }
  rowsHave  : INTEGER;    { rows[0..rowsHave-1] are topRow's and the ones after it }
  rows      : ARRAY [0..visMax] OF RowRec;
  chosen    : INTEGER;    { the selected row, -1 none }
  lastClick : LONGINT;
  lastRow   : INTEGER;

  { the dialog at the top }
  dialog    : INTEGER;
  dPrompt   : LineStr;
  dOkWord   : STRING[20];
  dFields   : INTEGER;
  dLabel    : ARRAY [1..fieldMax] OF STRING[20];
  dText     : ARRAY [1..fieldMax] OF FieldStr;
  dSecret   : ARRAY [1..fieldMax] OF BOOLEAN;
  dActive   : INTEGER;
  dMode     : INTEGER;    { mdText or mdAsIs, for the copying dialogs }
  dRow      : INTEGER;    { the row a Copy to the Lisa is for }
  okBox     : Rect;
  noBox     : Rect;
  textBox   : Rect;
  asIsBox   : Rect;
  fieldBox  : ARRAY [1..fieldMax] OF Rect;

  { a copy under way }
  copying   : INTEGER;    { 0 none, akGet or akPut }
  lisaRef   : INTEGER;
  lisaPath  : Pathname;
  lisaSize  : LONGINT;
  copied    : LONGINT;
  stopCopy  : BOOLEAN;
  lastLisa  : FieldStr;   { the Lisa file last copied either way, offered again }
  fsInfo    : Fs_Info;

  { measures }
  cellWide  : INTEGER;
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  winWide   : INTEGER;
  winHigh   : INTEGER;
  visRows   : INTEGER;    { rows that fit with no dialog open }
  bandHigh  : INTEGER;    { the dialog's height, 0 with none }
  listTop   : INTEGER;

  { the scroll bar }
  sbList    : TSbList;
  hsbV      : THSb;
  haveSb    : BOOLEAN;

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;
FUNCTION A68Nativ (block: LONGINT): INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;
PROCEDURE DrawAll; FORWARD;
PROCEDURE ShowNote (s: LineStr); FORWARD;

{ ---------------- small things ---------------- }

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

FUNCTION Lower (c: CHAR): CHAR;
BEGIN
  IF (c >= 'A') AND (c <= 'Z') THEN Lower := CHR (ORD (c) + 32) ELSE Lower := c;
END;

{ TRUE if s ends with tail, letters of either case }
FUNCTION EndsWith (s: FieldStr; tail: FieldStr): BOOLEAN;
VAR i, k: INTEGER;
    same: BOOLEAN;
BEGIN
  same := LENGTH (s) >= LENGTH (tail);
  IF same THEN
    BEGIN
      k := LENGTH (s) - LENGTH (tail);
      FOR i := 1 TO LENGTH (tail) DO
        IF Lower (s[k + i]) <> Lower (tail[i]) THEN same := FALSE;
    END;
  EndsWith := same;
END;

{ the part of a name before its last dot, or all of it (procedures, not functions: Lisa Pascal's functions
  return only scalars and pointers) }
PROCEDURE BaseOf (s: FieldStr; VAR out: FieldStr);
VAR i: INTEGER;
BEGIN
  i := LENGTH (s);
  WHILE (i > 1) AND (s[i] <> '.') DO i := i - 1;
  IF (i > 1) AND (s[i] = '.') THEN out := COPY (s, 1, i - 1) ELSE out := s;
END;

{ text the card turns into a .TEXT file: by the name's end, as the owner would expect }
FUNCTION IsTextNm (s: FieldStr): BOOLEAN;
BEGIN
  IsTextNm := EndsWith (s, '.txt') OR EndsWith (s, '.text') OR EndsWith (s, '.md') OR
              EndsWith (s, '.c') OR EndsWith (s, '.h') OR EndsWith (s, '.pas') OR
              EndsWith (s, '.asm') OR EndsWith (s, '.csv') OR EndsWith (s, '.log') OR
              EndsWith (s, '.ini') OR EndsWith (s, '.html') OR EndsWith (s, '.xml');
END;

{ a server's name for a Lisa file: '-' divides a Lisa path, so the name has '_' for it }
PROCEDURE LisaName (s: FieldStr; isText: BOOLEAN; VAR out: FieldStr);
VAR i: INTEGER;
    t: FieldStr;
BEGIN
  IF isText THEN
    BEGIN
      BaseOf (s, t);
      IF LENGTH (t) > 27 THEN t := COPY (t, 1, 27);
      t := CONCAT (t, '.TEXT');
    END
  ELSE
    BEGIN
      t := s;
      IF LENGTH (t) > 32 THEN t := COPY (t, 1, 32);
    END;
  FOR i := 1 TO LENGTH (t) DO
    IF t[i] = '-' THEN t[i] := '_';
  out := t;
END;

{ the other way: a Lisa file's name for the server, without the Workshop's .TEXT and with no '/' }
PROCEDURE HostName (s: FieldStr; isText: BOOLEAN; VAR out: FieldStr);
VAR i: INTEGER;
    t: FieldStr;
BEGIN
  t := s;
  i := LENGTH (t);
  { both sides of an AND are worked out: t[0] is never read (16 December 2026) }
  WHILE i > 0 DO
    IF t[i] = '-' THEN i := -i ELSE i := i - 1;
  i := -i;
  IF i > 0 THEN t := COPY (t, i + 1, LENGTH (t) - i);
  IF isText AND EndsWith (t, '.TEXT') THEN t := CONCAT (COPY (t, 1, LENGTH (t) - 5), '.txt');
  FOR i := 1 TO LENGTH (t) DO
    IF t[i] = '/' THEN t[i] := '_';
  out := t;
END;

{ ---------------- the card ---------------- }

FUNCTION Reg (r: INTEGER): INTEGER;
BEGIN
  IF there THEN Reg := A68Call (r, 0) ELSE Reg := 0;
END;

{$R-}
{ a string into the ask's data at at }
PROCEDURE PutStr (VAR at: INTEGER; s: FieldStr);
VAR i: INTEGER;
BEGIN
  cb.askData[at] := CHR (LENGTH (s));
  FOR i := 1 TO LENGTH (s) DO cb.askData[at + i] := s[i];
  at := at + 1 + LENGTH (s);
END;

{ a string from the say's data at at }
PROCEDURE TakeStr (VAR at: INTEGER; VAR s: LineStr);
VAR i, n: INTEGER;
BEGIN
  n := ORD (cb.sayData[at]);
  IF n > 100 THEN n := 100;
  FOR i := 1 TO n DO s[i] := cb.sayData[at + i];
  s[0] := CHR (n);
  at := at + 1 + ORD (cb.sayData[at]);
END;
{$R+}

{ an ask for the card: it is taken at the next turn; one at a time }
PROCEDURE Ask (kind: INTEGER; arg: LONGINT; len: INTEGER);
BEGIN
  cb.fMagic := fsMagic;
  cb.askKind := kind;
  cb.askArg := arg;
  cb.askLen := len;
  cb.askSeq := nextSeq;
  waitSeq := nextSeq;
  waitKind := kind;
  IF nextSeq = 32767 THEN nextSeq := 1 ELSE nextSeq := nextSeq + 1;
END;

FUNCTION Idle: BOOLEAN;
BEGIN
  Idle := cardOn AND gotSay AND (waitSeq = 0);
END;

PROCEDURE AskRows;
VAR n: INTEGER;
BEGIN
  wantRows := FALSE;
  n := nRows - topRow;
  IF n > visRows THEN n := visRows;
  IF n <= 0 THEN
    BEGIN
      rowsHave := 0;
      DrawAll;
    END
  ELSE
    BEGIN
      cb.askData[0] := CHR (n);
      Ask (akRows, topRow, 1);
    END;
END;

{ the terminal's half of a turn: the file service's version, a break when asked for }
PROCEDURE FillTurn;
BEGIN
  cb.magic := cbMagic;
  cb.version := cbVerFile;
  cb.tFlags := 0;
  IF breakNow THEN cb.tFlags := 1;
  breakNow := FALSE;
  cb.cols := 80;
  cb.rows := 24;
  cb.inLen := 0;
  cb.outLen := 0;
  cb.cFlags := 0;
  cb.fMagic := fsMagic;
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

{ ---------------- the Lisa's files ---------------- }

PROCEDURE LisaClose;
VAR err: INTEGER;
BEGIN
  IF lisaRef >= 0 THEN CLOSE_OBJECT (err, lisaRef);
  lisaRef := -1;
END;

PROCEDURE LisaSays (what: LineStr; err: INTEGER);
VAR s: LineStr;
BEGIN
  s := CONCAT (what, ' (Lisa OS error ');
  AddNum (s, err);
  s := CONCAT (s, ').');
  ShowNote (s);
END;

{ a copy that ended, one way or the other }
PROCEDURE CopyEnds;
BEGIN
  LisaClose;
  copying := 0;
  stopCopy := FALSE;
END;

{ ---------------- the says ---------------- }

PROCEDURE TakeView;
VAR at: INTEGER;
BEGIN
  level := ORD (cb.sayData[0]);
  vFlags := ORD (cb.sayData[1]);
  at := 2;
  TakeStr (at, title);
  TakeStr (at, status);
  nRows := cb.sayArg;
  topRow := 0;
  rowsHave := 0;
  chosen := -1;
  wantRows := TRUE;
  IF NOT gotSay THEN
    BEGIN
      gotSay := TRUE;
      DrawAll;
    END;
END;

PROCEDURE TakeRows;
VAR at, i, n: INTEGER;
    s: LineStr;
BEGIN
  IF cb.sayArg = topRow THEN
    BEGIN
      n := ORD (cb.sayData[0]);
      IF n > visMax THEN n := visMax;
      at := 1;
      FOR i := 0 TO n - 1 DO
        BEGIN
          rows[i].kind := ORD (cb.sayData[at]);
          at := at + 1;
          TakeStr (at, s);
          IF LENGTH (s) > 63 THEN s := COPY (s, 1, 63);
          rows[i].name := s;
          TakeStr (at, s);
          IF LENGTH (s) > 40 THEN s := COPY (s, 1, 40);
          rows[i].about := s;
        END;
      rowsHave := n;
    END;
  DrawAll;
END;

{ WRITE: a piece of a file coming to the Lisa, written where the card says }
PROCEDURE TakeWrite;
VAR err: INTEGER;
    done: LONGINT;
    s: LineStr;
BEGIN
  err := 0;
  IF stopCopy THEN err := -1
  ELSE
    BEGIN
      WRITE_DATA (err, lisaRef, ORD4 (@cb.sayData), cb.sayLen, done, absolute, cb.sayArg);
      IF err > 0 THEN LisaSays ('The Lisa could not write the file', err)
      ELSE
        BEGIN
          err := 0;
          copied := cb.sayArg + cb.sayLen;
          s := 'Copying to the Lisa: ';
          AddNum (s, copied DIV 1024);
          s := CONCAT (s, ' KB so far. Apple-period stops it.');
          status := s;
        END;
    END;
  IF err <> 0 THEN Ask (akWrote, -1, 0) ELSE Ask (akWrote, 0, 0);
END;

{ READ: the card wants the Lisa file's bytes from an offset }
PROCEDURE TakeRead;
VAR err: INTEGER;
    want, got: LONGINT;
    s: LineStr;
BEGIN
  want := ORD (cb.sayData[0]) * 256 + ORD (cb.sayData[1]);
  IF want > pieceMax THEN want := pieceMax;
  IF want > lisaSize - cb.sayArg THEN want := lisaSize - cb.sayArg;
  IF want < 0 THEN want := 0;
  err := 0;
  got := 0;
  IF stopCopy THEN err := -1
  ELSE IF want > 0 THEN
    BEGIN
      READ_DATA (err, lisaRef, ORD4 (@cb.askData), want, got, absolute, cb.sayArg);
      IF err > 0 THEN LisaSays ('The Lisa could not read the file', err) ELSE err := 0;
    END;
  IF err <> 0 THEN Ask (akData, -1, 0)
  ELSE
    BEGIN
      s := 'Copying from the Lisa: ';
      AddNum (s, (cb.sayArg + got) DIV 1024);
      s := CONCAT (s, ' KB of ');
      AddNum (s, (lisaSize + 1023) DIV 1024);
      s := CONCAT (s, '. Apple-period stops it.');
      status := s;
      Ask (akData, cb.sayArg, got);
    END;
END;

PROCEDURE ShowLogin;
FORWARD;

PROCEDURE TakeSay;
VAR kind, at: INTEGER;
    s: LineStr;
BEGIN
  kind := cb.sayKind;
  IF NOT gotSay THEN
    BEGIN
      gotSay := TRUE;
      DrawAll;
    END;
  IF kind = syBusy THEN
    BEGIN
      at := 0;
      TakeStr (at, status);
      DrawAll;
    END
  ELSE IF (cb.sayAns = waitSeq) AND (waitSeq <> 0) THEN
    BEGIN
      waitSeq := 0;
      at := 0;
      CASE kind OF
        syView:  BEGIN
                   IF copying <> 0 THEN CopyEnds;
                   TakeView;
                 END;
        syRows:  TakeRows;
        syWrite: TakeWrite;
        syRead:  TakeRead;
        syDone:  BEGIN
                   CopyEnds;
                   TakeStr (at, status);
                   wantView := waitKind = akData;    { the folder has the new file }
                   DrawAll;
                 END;
        syFailed:BEGIN
                   IF copying <> 0 THEN
                     BEGIN
                       IF copying = akGet THEN
                         BEGIN
                           LisaClose;
                           KILL_OBJECT (at, lisaPath);   { half a file is no use }
                         END;
                       CopyEnds;
                     END;
                   at := 0;
                   TakeStr (at, s);
                   ShowNote (s);
                 END;
        syLogin: BEGIN
                   TakeStr (at, s);
                   IF LENGTH (s) > 60 THEN s := COPY (s, 1, 60);
                   dPrompt := CONCAT (s, ' wants a name and a password:');
                   ShowLogin;
                 END;
        OTHERWISE
          ;
      END;
    END;
END;

{ the answer to a CALL or a RESUME }
PROCEDURE AfterTurn (err: INTEGER);
VAR s: LineStr;
BEGIN
  IF err = asks THEN
    BEGIN
      IF cb.saySeq <> lastSay THEN
        BEGIN
          lastSay := cb.saySeq;
          TakeSay;
        END
      ELSE IF (NOT gotSay) AND (cb.outLen > 0) THEN
        BEGIN
          { a card's program without the file service answers on its screen instead }
          cardOn := FALSE;
          CardShut;
          ShowNote ('The network card''s program has no file service: lisa-net.a68 must be built with Lagoon.');
        END;
    END
  ELSE
    BEGIN
      cardOn := FALSE;
      IF copying <> 0 THEN CopyEnds;
      s := 'The network card''s program has ended';
      IF err <> 0 THEN
        BEGIN
          s := CONCAT (s, ' (');
          AddNum (s, err);
          s := CONCAT (s, ')');
        END;
      ShowNote (CONCAT (s, '. Lagoon > Start the Card Again starts it afresh.'));
    END;
END;

PROCEDURE CardOpen;
VAR err: INTEGER;
    s: LineStr;
BEGIN
  CardShut;
  gotSay := FALSE;
  waitSeq := 0;
  lastSay := 0;
  nextSeq := 1;
  title := 'Lagoon';
  status := '';
  nRows := 0;
  rowsHave := 0;
  IF NOT there THEN
    ShowNote ('No network card: this Lisa is not Aurora68''s. The card is a program on a Raspberry Pi.')
  ELSE IF Reg (regNative) <> 1 THEN
    ShowNote ('No network card: this computer does not run programs on a Pi''s ARM.')
  ELSE IF NOT ODD (Reg (regCard)) THEN
    ShowNote ('No network card: its program, lisa-net.a68, is not on the Pi''s SD card.')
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
          ShowNote (CONCAT (s, ').'));
        END
      ELSE
        BEGIN
          cardHand := nat.handle;
          status := 'Starting the network card...';
          FillTurn;
          cb.saySeq := 0;
          Ask (akHello, visRows, 0);
          nat.magic := natMagic;
          nat.op := opCall;
          nat.handle := cardHand;
          nat.sel := selRun;
          nat.arg[0] := ORD4 (@cb);
          nat.arg[1] := cbFiles;
          cardOn := TRUE;
          AfterTurn (A68Nativ (ORD4 (@nat)));
        END;
    END;
  DrawAll;
END;

PROCEDURE CardTurn;
VAR rounds: INTEGER;
    more: BOOLEAN;
BEGIN
  IF Idle AND wantView THEN
    BEGIN
      wantView := FALSE;
      Ask (akHello, visRows, 0);
    END;
  IF Idle AND wantRows THEN AskRows;
  rounds := 0;
  REPEAT
    FillTurn;
    nat.magic := natMagic;
    nat.op := opResume;
    nat.handle := cardHand;
    nat.arg[0] := 0;
    AfterTurn (A68Nativ (ORD4 (@nat)));
    IF Idle AND wantRows THEN AskRows;
    rounds := rounds + 1;
    more := cardOn AND ((waitSeq <> 0) OR ODD (cb.cFlags) OR ODD (cb.hFlags DIV 4));
  UNTIL (NOT more) OR (rounds >= maxTurns);
END;

{ ---------------- the window ---------------- }

PROCEDURE Measure;
VAR info: FontInfo;
BEGIN
  SetPort (myWindow);
  TextFont (p12Tile);
  GetFontInfo (info);
  cellWide := CharWidth ('M');
  IF cellWide < 4 THEN cellWide := 7;
  lineBase := info.ascent;
  lineHigh := info.ascent + info.descent + info.leading + 2;
  IF lineHigh < 8 THEN lineHigh := 12;
  visRows := 14;
  winWide := leftEdge * 2 + (nameCols + infoCols + 1) * cellWide + dhSbox;
  winHigh := 2 * lineHigh + 6 + visRows * lineHigh;
END;

{ rows that fit under the dialog, if one is open }
FUNCTION RowsShown: INTEGER;
VAR n: INTEGER;
BEGIN
  n := (winHigh - listTop - 2) DIV lineHigh;
  IF n > visRows THEN n := visRows;
  IF n < 1 THEN n := 1;
  RowsShown := n;
END;

PROCEDURE PlaceSb;
VAR r: Rect;
    icons: TSicon;
    thumb: LONGINT;
    tc: INTEGER;
BEGIN
  IF haveSb THEN
    BEGIN
      SetRect (r, winWide - dhSbox + 1, listTop - 1, winWide + 1, winHigh + 1);
      SetSbRect (hsbV, r);
      IF nRows > RowsShown THEN
        BEGIN
          icons := [iconArwA, iconPagA, iconGryA, iconThumb, iconGryB, iconPagB, iconArwB];
          thumb := (ORD4 (topRow) * 1000) DIV (nRows - RowsShown);
          IF thumb > 1000 THEN thumb := 1000;
          tc := thumb;
          SetSbIcons (hsbV, icons);
          SetThumb (hsbV, tc);
        END
      ELSE SetSbIcons (hsbV, []);
      PaintSb (hsbV);
    END;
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
  MoveTo ((r.left + r.right - StringWidth (s)) DIV 2, r.top + lineBase + 2);
  DrawString (s);
END;

{ s cut, with '...', to fit in w pixels (15 Dec 2026: the Connect
  prompt ran past the window's text into the scroll bar's place) }
PROCEDURE Fit (VAR s: LineStr; w: INTEGER);
BEGIN
  IF StringWidth (s) > w THEN
    BEGIN
      WHILE (LENGTH (s) > 0) AND (StringWidth (CONCAT (s, '...')) > w) DO
        Delete (s, LENGTH (s), 1);
      s := CONCAT (s, '...');
    END;
END;

{ the dialog at the top of the window }
PROCEDURE DrawBand;
VAR y, i, k, x: INTEGER;
    r: Rect;
    s: LineStr;
BEGIN
  SetRect (r, 0, 0, winWide, bandHigh);
  EraseRect (r);
  y := 4;
  TextFace ([bold]);
  MoveTo (leftEdge, y + lineBase);
  s := dPrompt;
  Fit (s, winWide - dhSbox - 2 * leftEdge);
  DrawString (s);
  TextFace ([]);
  y := y + lineHigh + 4;
  x := leftEdge + 14 * cellWide;
  FOR i := 1 TO dFields DO
    BEGIN
      MoveTo (leftEdge, y + lineBase + 1);
      DrawString (dLabel[i]);
      SetRect (fieldBox[i], x, y - 1, winWide - leftEdge - dhSbox, y + lineHigh + 1);
      FrameRect (fieldBox[i]);
      IF dSecret[i] THEN
        BEGIN
          s := '';
          FOR k := 1 TO LENGTH (dText[i]) DO s := CONCAT (s, '*');
        END
      ELSE s := dText[i];
      MoveTo (x + 3, y + lineBase + 1);
      DrawString (s);
      IF i = dActive THEN
        BEGIN
          { the insertion point, after the last character }
          MoveTo (x + 3 + StringWidth (s), y + 1);
          LineTo (x + 3 + StringWidth (s), y + lineHigh - 2);
        END;
      y := y + lineHigh + 4;
    END;
  IF (dialog = dgGet) OR (dialog = dgPut) THEN
    BEGIN
      MoveTo (leftEdge, y + lineBase + 1);
      DrawString ('Copy it:');
      SetRect (textBox, x, y - 1, x + 12 * cellWide, y + lineHigh + 1);
      SetRect (asIsBox, x + 13 * cellWide, y - 1, x + 25 * cellWide, y + lineHigh + 1);
      EraseRect (textBox);
      EraseRect (asIsBox);
      MoveTo (textBox.left + cellWide, y + lineBase + 1);
      DrawString ('As text');
      MoveTo (asIsBox.left + cellWide, y + lineBase + 1);
      DrawString ('As it is');
      IF dMode = mdText THEN InvertRect (textBox) ELSE InvertRect (asIsBox);
      y := y + lineHigh + 4;
    END
  ELSE
    BEGIN
      SetRect (textBox, 0, 0, 0, 0);
      SetRect (asIsBox, 0, 0, 0, 0);
    END;
  SetRect (okBox, winWide - dhSbox - leftEdge - 12 * cellWide, y, winWide - dhSbox - leftEdge, y + lineHigh + 4);
  DrawBox (okBox, dOkWord, TRUE);
  IF dialog <> dgNote THEN
    BEGIN
      SetRect (noBox, okBox.left - 14 * cellWide, y, okBox.left - 2 * cellWide, y + lineHigh + 4);
      DrawBox (noBox, 'Cancel', FALSE);
    END
  ELSE SetRect (noBox, 0, 0, 0, 0);
  MoveTo (0, bandHigh - 2);
  LineTo (winWide, bandHigh - 2);
  MoveTo (0, bandHigh - 1);
  LineTo (winWide, bandHigh - 1);
END;

PROCEDURE DrawRow (i: INTEGER);
VAR r: Rect;
    y: INTEGER;
    s: LineStr;
BEGIN
  y := listTop + i * lineHigh;
  SetRect (r, 0, y, winWide - dhSbox + 1, y + lineHigh);
  EraseRect (r);
  IF i < rowsHave THEN
    BEGIN
      s := rows[i].name;
      { a note has no second column: it may run to the scroll bar }
      IF rows[i].kind = rkNote THEN Fit (s, winWide - dhSbox - 2 * leftEdge)
      ELSE IF LENGTH (s) > nameCols - 1 THEN s := CONCAT (COPY (s, 1, nameCols - 2), '...');
      IF rows[i].kind = rkNote THEN TextFace ([italic]);
      IF (rows[i].kind = rkFolder) OR (rows[i].kind = rkShare) OR (rows[i].kind = rkServer) THEN
        TextFace ([bold]);
      MoveTo (leftEdge, y + lineBase + 1);
      DrawString (s);
      TextFace ([]);
      MoveTo (leftEdge + (nameCols + 1) * cellWide, y + lineBase + 1);
      DrawString (rows[i].about);
      IF topRow + i = chosen THEN InvertRect (r);
    END;
END;

PROCEDURE DrawAll;
VAR i, n: INTEGER;
    r: Rect;
    s: LineStr;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      TextFont (p12Tile);
      IF dialog <> dgNone THEN DrawBand;
      { the whole width: the scroll bar starts at the list, and what a
        wider band left above it must go too }
      SetRect (r, 0, bandHigh, winWide, listTop - 1);
      EraseRect (r);
      TextFace ([bold]);
      s := title;
      Fit (s, winWide - dhSbox - 2 * leftEdge);
      MoveTo (leftEdge, bandHigh + 3 + lineBase);
      DrawString (s);
      TextFace ([]);
      s := status;
      Fit (s, winWide - dhSbox - 2 * leftEdge);
      MoveTo (leftEdge, bandHigh + 3 + lineHigh + lineBase);
      DrawString (s);
      MoveTo (0, listTop - 2);
      LineTo (winWide - dhSbox, listTop - 2);
      n := RowsShown;
      FOR i := 0 TO n - 1 DO DrawRow (i);
      SetRect (r, 0, listTop + n * lineHigh, winWide - dhSbox + 1, winHigh);
      EraseRect (r);
      PlaceSb;
    END;
END;

{ ---------------- the dialogs ---------------- }

PROCEDURE OpenBand (kind: INTEGER; okWord: LineStr; fields: INTEGER);
VAR i: INTEGER;
BEGIN
  dialog := kind;
  dOkWord := okWord;
  dFields := fields;
  dActive := 1;
  IF fields = 0 THEN dActive := 0;
  FOR i := 1 TO fieldMax DO dSecret[i] := FALSE;
  bandHigh := 4 + (lineHigh + 4) * (2 + fields) + lineHigh + 8;
  IF (kind = dgGet) OR (kind = dgPut) THEN bandHigh := bandHigh + lineHigh + 4;
  listTop := bandHigh + 2 * lineHigh + 6;
  DrawAll;
END;

PROCEDURE CloseBand;
BEGIN
  dialog := dgNone;
  bandHigh := 0;
  listTop := 2 * lineHigh + 6;
  IF Idle AND (rowsHave < RowsShown) AND (rowsHave < nRows - topRow) THEN wantRows := TRUE;
  DrawAll;
END;

PROCEDURE ShowNote {(s: LineStr)};
BEGIN
  dPrompt := s;
  OpenBand (dgNote, 'OK', 0);
END;

PROCEDURE ShowLogin;
BEGIN
  OpenBand (dgLogin, 'Connect', 2);
  dLabel[1] := 'Name:';
  dLabel[2] := 'Password:';
  dSecret[2] := TRUE;
  dText[2] := '';
  DrawAll;
END;

PROCEDURE AskConnect;
BEGIN
  dPrompt := 'Connect to a server: smb://, afp:// or nfs:// address and share';
  OpenBand (dgConnct, 'Connect', 3);
  dLabel[1] := 'Address:';
  dLabel[2] := 'Name:';
  dLabel[3] := 'Password:';
  dSecret[3] := TRUE;
  dText[3] := '';
  DrawAll;
END;

PROCEDURE AskGet;
VAR k: INTEGER;
    s: LineStr;
BEGIN
  IF (chosen < topRow) OR (chosen >= topRow + rowsHave) THEN
    ShowNote ('Select a file in the list first, then choose Copy to the Lisa.')
  ELSE
    BEGIN
      k := chosen - topRow;
      IF rows[k].kind <> rkFile THEN ShowNote ('Only a file can be copied to the Lisa: select a file first.')
      ELSE
        BEGIN
          dRow := chosen;
          IF IsTextNm (rows[k].name) THEN dMode := mdText ELSE dMode := mdAsIs;
          { COPY gives '' when the count runs past the end (15 Dec 2026:
            the prompt read Copy "" to the Lisa), so cut only what is long }
          s := rows[k].name;
          IF LENGTH (s) > 40 THEN s := COPY (s, 1, 40);
          dPrompt := CONCAT ('Copy "', s, '" to the Lisa, as the Lisa file:');
          OpenBand (dgGet, 'Copy', 1);
          dLabel[1] := 'Lisa file:';
          LisaName (rows[k].name, dMode = mdText, dText[1]);
          DrawAll;
        END;
    END;
END;

PROCEDURE AskPut;
VAR s: LineStr;
BEGIN
  IF NOT ODD (vFlags DIV vfPut) THEN ShowNote ('Open a folder on a server first: the file is copied into it.')
  ELSE
    BEGIN
      s := title;
      IF LENGTH (s) > 50 THEN s := COPY (s, 1, 50);
      dPrompt := CONCAT ('Copy a Lisa file into ', s, ':');
      OpenBand (dgPut, 'Copy', 2);
      dLabel[1] := 'Lisa file:';
      dLabel[2] := 'Name there:';
      dText[1] := lastLisa;
      IF EndsWith (lastLisa, '.TEXT') THEN dMode := mdText ELSE dMode := mdAsIs;
      HostName (lastLisa, dMode = mdText, dText[2]);
      DrawAll;
    END;
END;

{ the dialog's OK: what it was for }
PROCEDURE BandOk;
VAR at, err: INTEGER;
    path: Pathname;
BEGIN
  CASE dialog OF
    dgNote:
      CloseBand;
    dgConnct, dgLogin:
      IF Idle THEN
        BEGIN
          at := 0;
          IF dialog = dgConnct THEN PutStr (at, dText[1]) ELSE PutStr (at, '');
          IF dialog = dgConnct THEN
            BEGIN
              PutStr (at, dText[2]);
              PutStr (at, dText[3]);
            END
          ELSE
            BEGIN
              PutStr (at, dText[1]);
              PutStr (at, dText[2]);
            END;
          IF dialog = dgConnct THEN dText[3] := '' ELSE dText[2] := '';
          CloseBand;
          Ask (akConnct, 0, at);
        END;
    dgGet:
      IF Idle AND (LENGTH (dText[1]) > 0) THEN
        BEGIN
          path := dText[1];
          LOOKUP (err, path, fsInfo);
          IF err <= 0 THEN ShowNote (CONCAT ('A file named ', dText[1], ' is on the Lisa already: give another name.'))
          ELSE
            BEGIN
              MAKE_FILE (err, path, 0);
              IF err <= 0 THEN OPEN (err, path, lisaRef, [dwrite]);
              IF err > 0 THEN
                BEGIN
                  lisaRef := -1;
                  LisaSays (CONCAT ('The Lisa file ', dText[1], ' could not be made'), err);
                END
              ELSE
                BEGIN
                  lisaPath := path;
                  lastLisa := dText[1];
                  copying := akGet;
                  copied := 0;
                  stopCopy := FALSE;
                  cb.askData[0] := CHR (dMode);
                  CloseBand;
                  Ask (akGet, dRow, 1);
                END;
            END;
        END;
    dgPut:
      IF Idle AND (LENGTH (dText[1]) > 0) AND (LENGTH (dText[2]) > 0) THEN
        BEGIN
          path := dText[1];
          LOOKUP (err, path, fsInfo);
          IF err > 0 THEN LisaSays (CONCAT ('The Lisa has no file ', dText[1]), err)
          ELSE
            BEGIN
              lisaSize := fsInfo.size;
              OPEN (err, path, lisaRef, [dread]);
              IF err > 0 THEN
                BEGIN
                  lisaRef := -1;
                  LisaSays (CONCAT ('The Lisa file ', dText[1], ' could not be opened'), err);
                END
              ELSE
                BEGIN
                  lisaPath := path;
                  lastLisa := dText[1];
                  copying := akPut;
                  copied := 0;
                  stopCopy := FALSE;
                  at := 1;
                  cb.askData[0] := CHR (dMode);
                  PutStr (at, dText[2]);
                  CloseBand;
                  Ask (akPut, lisaSize, at);
                END;
            END;
        END;
    OTHERWISE
      CloseBand;
  END;
END;

PROCEDURE BandKey (c: CHAR);
VAR n: INTEGER;
    t: FieldStr;
BEGIN
  n := ORD (c);
  IF (n = 13) OR (n = 3) THEN BandOk
  ELSE IF dActive > 0 THEN
    BEGIN
      t := dText[dActive];
      IF n = 9 THEN
        BEGIN
          dActive := dActive + 1;
          IF dActive > dFields THEN dActive := 1;
        END
      ELSE IF n = 8 THEN
        BEGIN
          IF LENGTH (t) > 0 THEN DELETE (t, LENGTH (t), 1);
        END
      ELSE IF (n >= 32) AND (n <> 127) AND (LENGTH (t) < 63) THEN
        BEGIN
          t := CONCAT (t, ' ');
          t[LENGTH (t)] := c;
        END;
      IF n <> 9 THEN dText[dActive] := t;
      DrawAll;
    END;
END;

PROCEDURE BandClick (pt: Point);
VAR i: INTEGER;
BEGIN
  IF PtInRect (pt, okBox) THEN
    BEGIN
      InvertRect (okBox);
      BandOk;
    END
  ELSE IF PtInRect (pt, noBox) THEN CloseBand
  ELSE IF PtInRect (pt, textBox) OR PtInRect (pt, asIsBox) THEN
    BEGIN
      IF PtInRect (pt, textBox) THEN dMode := mdText ELSE dMode := mdAsIs;
      IF dialog = dgGet THEN LisaName (rows[dRow - topRow].name, dMode = mdText, dText[1])
      ELSE IF dialog = dgPut THEN HostName (dText[1], dMode = mdText, dText[2]);
      DrawAll;
    END
  ELSE
    FOR i := 1 TO dFields DO
      IF PtInRect (pt, fieldBox[i]) THEN
        BEGIN
          dActive := i;
          DrawAll;
        END;
END;

{ ---------------- the list ---------------- }

PROCEDURE ScrollTo (row: INTEGER);
VAR most: INTEGER;
BEGIN
  most := nRows - RowsShown;
  IF most < 0 THEN most := 0;
  IF row > most THEN row := most;
  IF row < 0 THEN row := 0;
  IF row <> topRow THEN
    BEGIN
      topRow := row;
      rowsHave := 0;
      wantRows := TRUE;
      DrawAll;
    END;
END;

PROCEDURE OpenRow;
BEGIN
  IF NOT Idle THEN ShowNote ('The card is busy: wait for it, or stop it with Apple-period.')
  ELSE IF (chosen < topRow) OR (chosen >= topRow + rowsHave) THEN
    ShowNote ('Select a server, a share or a folder in the list first, then choose Open.')
  ELSE IF rows[chosen - topRow].kind = rkFile THEN AskGet
  ELSE IF rows[chosen - topRow].kind <> rkNote THEN Ask (akOpen, chosen, 0);
END;

PROCEDURE ListClick (pt: Point);
VAR i: INTEGER;
    row: INTEGER;
    icon: TIcon;
    hsb: THSb;
    thumb: INTEGER;
BEGIN
  IF haveSb AND FSbHit (sbList, pt, hsb, icon) THEN
    BEGIN
      CASE icon OF
        iconArwA: ScrollTo (topRow - 1);
        iconArwB: ScrollTo (topRow + 1);
        iconPagA, iconGryA: ScrollTo (topRow - RowsShown + 1);
        iconPagB, iconGryB: ScrollTo (topRow + RowsShown - 1);
        iconThumb:
          BEGIN
            DragThumb (hsb, pt, thumb);
            ScrollTo ((ORD4 (thumb) * (nRows - RowsShown)) DIV 1000);
          END;
        OTHERWISE
          ;
      END;
    END
  ELSE IF pt.v >= listTop THEN
    BEGIN
      i := (pt.v - listTop) DIV lineHigh;
      IF (i < rowsHave) AND (i < RowsShown) THEN
        BEGIN
          row := topRow + i;
          IF (row = lastRow) AND (theEvent.when - lastClick < 50) AND (row = chosen) THEN
            BEGIN
              lastRow := -1;
              OpenRow;
            END
          ELSE
            BEGIN
              chosen := row;
              lastRow := row;
              lastClick := theEvent.when;
              DrawAll;
            END;
        END;
    END;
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
      p^[menuUsed] := ' ';
      p^[menuUsed + 1] := CHR (noMark);
      p^[menuUsed + 2] := ' ';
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

PROCEDURE StartMenu (VAR menu: MenuInfo; id: INTEGER; name: Str255);
VAR i: INTEGER;
BEGIN
  menu.menuId := id;
  menu.drawProc := @DrawTxtMenu;
  menu.chooseProc := @ChooseTxtItem;
  FOR i := 0 TO maxItem DO menu.enableFlags[i] := TRUE;
  menu.menuData := NewHandle (menuRoom);
  menuUsed := 0;
  PutBytes (menu, name, FALSE);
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
  StartMenu (lagMenu, lagId, 'Lagoon');
  PutKeyed (lagMenu, 'Open', 'O');                          { 1 }
  PutKeyed (lagMenu, 'Enclosing Folder', 'E');              { 2 }
  PutBytes (lagMenu, '-', TRUE);                            { 3 }
  PutKeyed (lagMenu, 'Copy to the Lisa...', 'L');           { 4 }
  PutKeyed (lagMenu, 'Copy from the Lisa...', 'F');         { 5 }
  PutBytes (lagMenu, '-', TRUE);                            { 6 }
  PutKeyed (lagMenu, 'Connect to a Server...', 'K');        { 7 }
  PutBytes (lagMenu, 'Find Servers Again', TRUE);           { 8 }
  PutBytes (lagMenu, 'Disconnect', TRUE);                   { 9 }
  PutBytes (lagMenu, '-', TRUE);                            { 10 }
  PutKeyed (lagMenu, 'Stop', '.');                          { 11 }
  PutBytes (lagMenu, 'Start the Card Again', TRUE);         { 12 }
  EndMenu (lagMenu);
  DisableItem (lagMenu, 3);
  DisableItem (lagMenu, 6);
  DisableItem (lagMenu, 10);
END;

{ the items that do something now, as the guidelines want: the others dimmed }
PROCEDURE SetItems;
VAR busy, sel: BOOLEAN;
    i: INTEGER;
BEGIN
  busy := NOT Idle;
  sel := (chosen >= topRow) AND (chosen < topRow + rowsHave);
  FOR i := 1 TO 12 DO
    IF (i <> 3) AND (i <> 6) AND (i <> 10) THEN EnableItem (lagMenu, i);
  IF busy OR NOT sel THEN DisableItem (lagMenu, 1);
  IF busy OR NOT ODD (vFlags) THEN DisableItem (lagMenu, 2);
  IF busy OR NOT sel THEN DisableItem (lagMenu, 4)
  ELSE IF rows[chosen - topRow].kind <> rkFile THEN DisableItem (lagMenu, 4);
  IF busy OR NOT ODD (vFlags DIV vfPut) THEN DisableItem (lagMenu, 5);
  IF busy THEN
    BEGIN
      DisableItem (lagMenu, 7);
      DisableItem (lagMenu, 8);
    END;
  IF busy OR NOT ODD (vFlags DIV vfServer) THEN DisableItem (lagMenu, 9);
  IF cardOn AND gotSay AND (waitSeq = 0) AND (copying = 0) THEN DisableItem (lagMenu, 11);
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (lagMenu, 0);
  DrawMenuBar;
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  InitCursor;
END;

PROCEDURE NameAside;
VAR name, text: Str255;
BEGIN
  GetFldrTitle (myWindow, name);
  IF LENGTH (name) > 40 THEN name := COPY (name, 1, 40);
  IF (LENGTH (name) > 0) AND (name <> asideName) THEN
    BEGIN
      asideName := name;
      text := CONCAT ('Set Aside "', name, '"');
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

{ Apple-period and Stop: the card's work stops, a copy gives up at its next piece }
PROCEDURE StopNow;
BEGIN
  breakNow := TRUE;
  IF copying <> 0 THEN stopCopy := TRUE;
  IF dialog <> dgNone THEN CloseBand;
END;

PROCEDURE DoMenu (menu, item: INTEGER);
BEGIN
  IF menu = fileId THEN
    BEGIN
      IF item = 1 THEN DoFilingCmd (cmdClosAll)
      ELSE IF item = 2 THEN DoFilingCmd (cmdClose)
      ELSE IF item = 4 THEN PutAway;
    END
  ELSE IF menu = lagId THEN
    CASE item OF
      1: OpenRow;
      2: IF Idle THEN Ask (akBack, 0, 0);
      4: AskGet;
      5: AskPut;
      7: AskConnect;
      8: IF Idle THEN Ask (akFind, 0, 0);
      9: IF Idle THEN Ask (akClose, 0, 0);
      11: StopNow;
      12: CardOpen;
    END;
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

PROCEDURE DoClick (pt: Point);
BEGIN
  IF (dialog <> dgNone) AND (pt.v < bandHigh) THEN BandClick (pt)
  ELSE ListClick (pt);
END;

PROCEDURE DoKey (c: CHAR);
BEGIN
  IF dialog <> dgNone THEN BandKey (c)
  ELSE IF (ORD (c) = 13) OR (ORD (c) = 3) THEN OpenRow;
END;

PROCEDURE DoFiler;
VAR ext: FilerExt;
    err: INTEGER;
    corner: Point;
BEGIN
  GetAddParms (err, theEvent, ext);
  CASE ext.theFlrOp OF
    fcNone, fcResume:
      BEGIN
        TakeWindow (theEvent.who);
        myWindow := theEvent.who;
        NameAside;
        Measure;
        IF dialog = dgNone THEN listTop := 2 * lineHigh + 6;
        FolderSize (myWindow, winWide, winHigh, FALSE);
        IF NOT haveSb THEN
          BEGIN
            InitWmlSb;
            InitSbList (sbList, theHeap);
            corner.h := 0;
            corner.v := 0;
            hsbV := SbCreate (sbList, hsbNil, tyvhV, corner, 0);
            haveSb := TRUE;
          END;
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
          SetItems;
          MenuSelect (theEvent.where, menu, item);
          DoMenu (menu, item);
        END
      ELSE IF (theEvent.who = myWindow) AND (myWindow <> NIL) THEN DoClick (theEvent.where);
    keyDown:
      IF myWindow <> NIL THEN
        BEGIN
          IF theEvent.appleKey THEN
            BEGIN
              SetItems;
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
    abortEvent:
      StopNow;
    OTHERWISE
      ;
  END;
END;

{ ---------------- the start and the end ---------------- }

FUNCTION HeapOver (hz: THz; bytesNeeded: INTEGER): INTEGER;
BEGIN
  HeapOver := 0;
END;

PROCEDURE LastWishes { (environPtr: P_env_blk; excepDataPtr: P_ex_data) };
VAR err: INTEGER;
BEGIN
  LisaClose;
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
  breakNow := FALSE;
  gotSay := FALSE;
  waitSeq := 0;
  nextSeq := 1;
  lastSay := 0;
  wantRows := FALSE;
  wantView := FALSE;
  FOR err := 1 TO fieldMax DO
    BEGIN
      dText[err] := '';
      dLabel[err] := '';
      dSecret[err] := FALSE;
    END;
  dPrompt := '';
  dOkWord := '';
  dFields := 0;
  dActive := 0;
  level := 0;
  vFlags := 0;
  title := 'Lagoon';
  status := '';
  nRows := 0;
  topRow := 0;
  rowsHave := 0;
  chosen := -1;
  lastRow := -1;
  lastClick := 0;
  dialog := dgNone;
  bandHigh := 0;
  dMode := mdAsIs;
  copying := 0;
  lisaRef := -1;
  lastLisa := '';
  haveSb := FALSE;
  cellWide := 7;
  lineHigh := 12;
  lineBase := 9;
  visRows := 14;
  winWide := 480;
  winHigh := 200;
  listTop := 2 * lineHigh + 6;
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
