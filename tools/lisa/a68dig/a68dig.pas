{ SPDX-License-Identifier: MPL-2.0 }
{                                                                                                      }
{ a68dig.pas - LisaDig for the Lisa Office System (the Lisa name: A68/DIG.TEXT): name one thing of a    }
{ kind in thirty seconds, and the rarer the answer, the deeper the dig goes into Apple's past.          }
{                                                                                                      }
{ Backstory (24 December 2026). The owner asked for "a Krillion style game for the Lisa. Would need to  }
{ work on standard stock 2MB models but have a huge depth of questions and possible answers", gave it   }
{ its theme, "sinking into the bowels of Apple and the deeper we go we get glimpses to legacy Apple      }
{ computers and tech", and its name, LisaDig, and then "optomise the crap out of this so we can get all  }
{ our questions and answers into stock and on a floppy". The prompts, the tiers and the pictures are   }
{ LisaDig's own. An answer scores by its layer: iMac 10, Newton 20 (the clever pick many make),         }
{ Macintosh 40, Lisa 60, Apple II 80, Apple I 100. The shaft on the left shows the layers; a layer's    }
{ machine is uncovered the first time a dig reaches it. Today's Dig is the same seven prompts on every   }
{ Lisa with the same questions (picked from the date); a Practice Dig is seven at random. Scores stay on }
{ the Lisa, in a file beside the questions.                                                            }
{                                                                                                      }
{ The questions are the file bank with the tool's prefix (T76 in braces), made by tools/lisa/mkdig.py,  }
{ which goes with the tool wherever                                                                     }
{ the desktop copies it. Each question is its own run of Huffman codes, read and decoded alone, so the   }
{ bank can be megabytes and the game still runs in a stock Lisa's 2 MB: the tables are read once (a few }
{ KB), and a question is one read of at most 2 KB. The decoder is DEFLATE's puff.c's, which needs no     }
{ table built here: mkdig.py's header describes the file, and its Bank class reads it as this does.     }
{                                                                                                      }
{ Matching, as mkdig.py's: upper case, a leading THE dropped, only letters and digits kept; an exact     }
{ match first, then one letter wrong, missing, added or two swapped in answers of six letters or more,    }
{ if only one answer is that near. Colour as in a68tree.pas (docs/28-lisa.md, section 58), black and     }
{ white without the plane. Lisa Pascal reads the first eight characters of a name: every name here      }
{ differs within them. Built by tools/lisa/lisa-lpcc.sh (dig), or on the Workshop by lisa-a68tools.sh.  }

PROGRAM A68Dig;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm;

CONST
  heapSize  = 3000;
  menuRoom  = 240;
  winWidth  = 520;
  winHigh   = 300;
  shaftW    = 132;        { the shaft on the left }
  bandTop   = 24;         { the surface above the six layers }
  bandHigh  = 46;
  panelL    = 142;        { the panel on the right }
  panelR    = 514;
  nDig      = 7;          { questions in a dig }
  askMs     = 30000;      { the time for one }
  bankName  = '{T76}bank';
  stateNm   = '{T76}state';
  fileId    = 1;
  digId     = 2;
  itToday   = 1;
  itPract   = 2;
  itColour  = 4;
  regLevel  = 0;
  regMilli  = 17;
  regColour = 25;
  regWide   = 26;
  regOn     = 29;
  cWhite    = 0;
  cBlack    = 1;
  maxCtx    = 128;        { mkdig.py keeps the bank within these }
  maxOrder  = 5999;
  maxWordB  = 2047;
  maxRec    = 2047;
  maxText   = 3071;
  maxForm   = 299;
  maxAns    = 249;
  maxCat    = 47;
  symEnd    = 0;          { mkdig.py's markers }
  symAlt    = 1;
  symTEnd   = 2;
  symFlip   = 3;
  firstCh   = 4;
  stTitle   = 0;          { what the panel shows }
  stAsk     = 1;
  stShow    = 2;
  stLog     = 3;
  stMissing = 4;

TYPE
  LineStr  = STRING[100];
  ShortStr = STRING[40];
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;
  KeyRec   = RECORD
               n: INTEGER;
               c: PACKED ARRAY [1..48] OF CHAR;
             END;
  StateRec = RECORD                       { the file state, with the tool's prefix }
               sMagic, sVer: INTEGER;
               sDay: LONGINT;
               sTier: ARRAY [1..7] OF INTEGER;
               sScore, sBest, sPlayed: INTEGER;
               sBestDay, sTotal: LONGINT;
             END;

VAR
  asideName : Str255;
  myHeap    : ARRAY [0..heapSize] OF CHAR;
  myWindow  : WindowPtr;
  theEvent  : EventRecord;
  toldToDie : BOOLEAN;
  started   : BOOLEAN;
  fileMenu  : MenuInfo;
  digMenu   : MenuInfo;
  menuUsed  : INTEGER;
  there, offered, inColour, liveCol, useCol: BOOLEAN;
  level     : INTEGER;
  gmtNow    : Time_Rec;
  drawnAt   : Point;
  lineHigh, lineBase: INTEGER;
  { the bank }
  haveBank  : BOOLEAN;
  qCount, qStride, nSym, nCtx, nWords, nCats, grpSize: INTEGER;
  oGroups   : LONGINT;
  charOf    : PACKED ARRAY [0..255] OF CHAR;
  ctxOf     : PACKED ARRAY [0..255] OF CHAR;
  symStart  : ARRAY [0..255] OF INTEGER;
  symLen    : ARRAY [0..255] OF INTEGER;
  wordBuf   : PACKED ARRAY [0..maxWordB] OF CHAR;
  dCount    : PACKED ARRAY [0..1919] OF CHAR;   { maxCtx * 15 }
  dStart    : ARRAY [0..127] OF INTEGER;
  dOrder    : PACKED ARRAY [0..maxOrder] OF CHAR;
  catS      : ARRAY [0..47] OF STRING[24];
  recBuf    : PACKED ARRAY [0..maxRec] OF CHAR;
  bitVal    : ARRAY [0..7] OF INTEGER;
  { the question in hand }
  textBuf   : PACKED ARRAY [0..maxText] OF CHAR;
  tLen      : INTEGER;
  fStart    : ARRAY [0..maxForm] OF INTEGER;
  fLen      : ARRAY [0..maxForm] OF INTEGER;
  nForms    : INTEGER;
  ansTier   : ARRAY [0..maxAns] OF INTEGER;
  ansForm1  : ARRAY [0..maxAns] OF INTEGER;
  ansNF     : ARRAY [0..maxAns] OF INTEGER;
  nAns      : INTEGER;
  promptS   : LineStr;
  qCat      : INTEGER;
  bodyAt, bodyLen, bitAt: INTEGER;
  badCode   : BOOLEAN;
  { the dig }
  state     : INTEGER;
  practice  : BOOLEAN;
  qIdx      : ARRAY [1..7] OF INTEGER;
  qTier     : ARRAY [1..7] OF INTEGER;
  qAnswer   : ARRAY [1..7] OF ShortStr;
  qPrompt   : ARRAY [1..7] OF ShortStr;
  curQ      : INTEGER;
  score     : INTEGER;
  deepest   : INTEGER;
  reached   : ARRAY [1..6] OF BOOLEAN;
  typed     : ShortStr;
  askStart  : LONGINT;
  lastBar   : INTEGER;
  feedback  : LineStr;
  today     : LONGINT;
  saved     : StateRec;
  seed      : LONGINT;
  tierName  : ARRAY [0..6] OF STRING[10];
  tierPts   : ARRAY [0..6] OF INTEGER;
  tierCol   : ARRAY [0..6] OF INTEGER;

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;
FUNCTION A68Long (reg: INTEGER; value: LONGINT): INTEGER; EXTERNAL;
FUNCTION Timer: LONGINT; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

{ ---------------- small things ---------------- }

FUNCTION Rand (n: INTEGER): INTEGER;
BEGIN
  seed := (seed * 75 + 74) MOD 65537;
  Rand := seed MOD n;
END;

FUNCTION Reg (r: INTEGER): LONGINT;
VAR v: INTEGER;
BEGIN
  v := A68Call (r, 0);
  IF v < 0 THEN Reg := v + 65536 ELSE Reg := v;
END;

{ milliseconds: Aurora68's, or Lisa OS's own counter (its Get_Time keeps whole seconds) }
FUNCTION Millis: LONGINT;
VAR hi, lo, again: LONGINT;
BEGIN
  IF there THEN
    BEGIN
      REPEAT
        hi := Reg (regMilli + 1);
        lo := Reg (regMilli);
        again := Reg (regMilli + 1);
      UNTIL hi = again;
      Millis := (hi MOD 32768) * 65536 + lo;
    END
  ELSE Millis := Timer;
END;

PROCEDURE Nap;
VAR err: INTEGER;
    span: Timestmp_Interval;
BEGIN
  span.sec := 0;
  span.msec := 40;
  Delay_Time (err, span, gmtNow);
END;

PROCEDURE NumStr (n: LONGINT; VAR s: LineStr);
VAR d: STRING[1];
    neg: BOOLEAN;
BEGIN
  s := '';
  d := '0';
  neg := n < 0;
  IF neg THEN n := -n;
  REPEAT
    d[1] := CHR (ORD ('0') + n MOD 10);
    s := CONCAT (d, s);
    n := n DIV 10;
  UNTIL n = 0;
  IF neg THEN s := CONCAT ('-', s);
END;

PROCEDURE AddCh (VAR s: LineStr; c: CHAR);
BEGIN
  IF LENGTH (s) < 100 THEN
    BEGIN
      s := CONCAT (s, ' ');
      s[LENGTH (s)] := c;
    END;
END;

{ days from 1 January 1901, as mkdig.py's day_number: a Lisa without Aurora68 keeps years from 1981 to 1995 }
FUNCTION DayNow: LONGINT;
VAR err: INTEGER;
    now: Time_Rec;
    y: LONGINT;
BEGIN
  Get_Time (err, now);
  y := now.year;
  IF y < 1901 THEN y := 1901;
  DayNow := (y - 1901) * 365 + (y - 1901) DIV 4 + now.day - 1;
END;

PROCEDURE Box (VAR r: Rect; x1, y1, x2, y2: INTEGER);
BEGIN
  SetRect (r, x1, y1, x2, y2);
END;

{ ---------------- colour ---------------- }

PROCEDURE Pair (fg, bg: INTEGER);
VAR r, v: INTEGER;
BEGIN
  IF useCol THEN
    BEGIN
      IF bg >= 128 THEN v := fg + (bg - 128) * 256 - 32767 - 1 ELSE v := fg + bg * 256;
      r := A68Call (regWide - 32767 - 1, v);
    END;
END;

PROCEDURE Plain;
BEGIN
  Pair (cBlack, cWhite);
END;

PROCEDURE Ink (c: INTEGER);
BEGIN
  Pair (c, cWhite);
END;

FUNCTION LiveNow: BOOLEAN;
BEGIN
  LiveNow := TRUE;
  IF level >= 11 THEN
    IF A68Call (regOn, 0) = 2 THEN LiveNow := FALSE;
END;

{ a shape in colour c, or in black and white in pattern pat with a frame: kind 0 a rectangle, 1 an oval,
  2 a rounded rectangle }
PROCEDURE Shape (kind: INTEGER; VAR r: Rect; c: INTEGER; pat: Pattern; framed: BOOLEAN);
BEGIN
  IF useCol THEN
    BEGIN
      Plain;
      IF kind = 0 THEN EraseRect (r)
      ELSE IF kind = 1 THEN EraseOval (r)
      ELSE EraseRoundRect (r, 8, 8);
      Ink (c);
      IF kind = 0 THEN PaintRect (r)
      ELSE IF kind = 1 THEN PaintOval (r)
      ELSE PaintRoundRect (r, 8, 8);
      Plain;
    END
  ELSE
    BEGIN
      IF kind = 0 THEN FillRect (r, pat)
      ELSE IF kind = 1 THEN FillOval (r, pat)
      ELSE FillRoundRect (r, 8, 8, pat);
      IF framed THEN
        IF kind = 0 THEN FrameRect (r)
        ELSE IF kind = 1 THEN FrameOval (r)
        ELSE FrameRoundRect (r, 8, 8);
    END;
END;

PROCEDURE ShapeAt (kind, x1, y1, x2, y2, c: INTEGER; pat: Pattern; framed: BOOLEAN);
VAR r: Rect;
BEGIN
  Box (r, x1, y1, x2, y2);
  Shape (kind, r, c, pat, framed);
END;

{ text on a painted colour: in colour its pixels are cleared and take black from the pair, since drawn in the
  usual way over painted pixels it would change none; in black and white it is drawn as usual }
PROCEDURE OnInk (t: INTEGER);
BEGIN
  IF useCol THEN
    BEGIN
      TextMode (srcBic);
      IF t >= 5 THEN Pair (cWhite, cWhite) ELSE Pair (cBlack, cBlack);  { white on the two dark layers }
    END;
END;

PROCEDURE OffInk;
BEGIN
  TextMode (srcOr);
  Plain;
END;

{ ---------------- files ---------------- }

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

FUNCTION PutFile (name: Pathname; where, n: LONGINT): INTEGER;
VAR err, e2, ref: INTEGER;
    put: LONGINT;
BEGIN
  MAKE_FILE (err, name, 0);
  OPEN (err, name, ref, [dwrite]);
  IF err <= 0 THEN
    BEGIN
      WRITE_DATA (err, ref, where, n, put, absolute, 0);
      IF err <= 0 THEN
        IF put <> n THEN err := 1;
      CLOSE_OBJECT (e2, ref);
    END;
  PutFile := err;
END;

FUNCTION WordAt (p: INTEGER): INTEGER;
VAR v: LONGINT;
BEGIN
  v := ORD4 (ORD (recBuf[p])) * 256 + ORD (recBuf[p + 1]);
  IF v >= 32768 THEN v := v - 65536;
  WordAt := v;
END;

FUNCTION LongAt (p: INTEGER): LONGINT;
VAR v: LONGINT;
BEGIN
  v := ORD (recBuf[p]);
  v := v * 256 + ORD (recBuf[p + 1]);
  v := v * 256 + ORD (recBuf[p + 2]);
  LongAt := v * 256 + ORD (recBuf[p + 3]);
END;

{ the bank's header and tables, once; FALSE if the file is not there or not one this game can read }
FUNCTION LoadBank: BOOLEAN;
VAR name: Pathname;
    ok: BOOLEAN;
    oChars, oWords, oCtx, oDec, oCats, got: LONGINT;
    i, p, w, c, k, nChars, total, n: INTEGER;
    s: STRING[24];
BEGIN
  name := bankName;
  ok := ReadAt (name, ORD4 (@recBuf), 48, 0) = 48;
  IF ok THEN ok := (recBuf[0] = 'L') AND (recBuf[1] = 'D') AND (recBuf[2] = 'G') AND (recBuf[3] = '2');
  IF ok THEN
    BEGIN
      qCount := WordAt (6);
      qStride := WordAt (8);
      nSym := WordAt (14);
      nCtx := WordAt (16);
      nWords := WordAt (18);
      nCats := WordAt (20);
      grpSize := WordAt (22);
      oChars := LongAt (24);
      oWords := LongAt (28);
      oCtx := LongAt (32);
      oDec := LongAt (36);
      oCats := LongAt (40);
      oGroups := LongAt (44);
      nChars := nSym - firstCh - nWords;
      ok := (WordAt (4) = 2) AND (qCount >= nDig) AND (nSym <= 256) AND (nCtx <= maxCtx) AND (nChars >= 1) AND
            (nCats <= maxCat + 1) AND (grpSize >= 1) AND (oWords - oChars = nChars) AND
            (oCtx - oWords <= maxWordB + 1) AND (oCats - oDec <= maxOrder + 1) AND (oGroups - oCats <= maxRec + 1);
    END;
  IF ok THEN
    BEGIN
      ok := ReadAt (name, ORD4 (@recBuf), nChars, oChars) = nChars;
      FOR i := 0 TO nChars - 1 DO
        charOf[firstCh + i] := recBuf[i];
    END;
  IF ok AND (nWords > 0) THEN
    BEGIN
      n := oCtx - oWords;
      ok := ReadAt (name, ORD4 (@wordBuf), n, oWords) = n;
      p := 0;
      FOR i := 0 TO nWords - 1 DO
        BEGIN
          k := firstCh + nChars + i;
          symLen[k] := ORD (wordBuf[p]);
          symStart[k] := p + 1;
          p := p + 1 + symLen[k];
        END;
    END;
  IF ok THEN ok := ReadAt (name, ORD4 (@ctxOf), nSym, oCtx) = nSym;
  IF ok THEN
    BEGIN
      n := oCats - oDec;
      ok := ReadAt (name, ORD4 (@dOrder), n, oDec) = n;
      p := 0;
      w := 0;
      c := 0;
      WHILE ok AND (c < nCtx) DO
        BEGIN
          total := 0;
          FOR k := 0 TO 14 DO
            BEGIN
              dCount[c * 15 + k] := dOrder[p + k];
              total := total + ORD (dOrder[p + k]);
            END;
          dStart[c] := w;
          p := p + 15;
          FOR k := 0 TO total - 1 DO
            dOrder[w + k] := dOrder[p + k];
          p := p + total;
          w := w + total;
          c := c + 1;
          IF p > n THEN ok := FALSE;
        END;
    END;
  IF ok THEN
    BEGIN
      n := oGroups - oCats;
      ok := ReadAt (name, ORD4 (@recBuf), n, oCats) = n;
      p := 0;
      FOR i := 0 TO nCats - 1 DO
        BEGIN
          s := '';
          k := ORD (recBuf[p]);
          FOR c := 1 TO k DO
            IF LENGTH (s) < 24 THEN
              BEGIN
                s := CONCAT (s, ' ');
                s[LENGTH (s)] := recBuf[p + c];
              END;
          catS[i] := s;
          p := p + 1 + k;
        END;
    END;
  LoadBank := ok;
END;

{ ---------------- one question ---------------- }

FUNCTION NextBit: INTEGER;
VAR k: INTEGER;
BEGIN
  k := bitAt DIV 8;
  IF k >= bodyLen THEN
    BEGIN
      badCode := TRUE;
      NextBit := 0;
    END
  ELSE NextBit := (ORD (recBuf[bodyAt + k]) DIV bitVal[bitAt MOD 8]) MOD 2;
  bitAt := bitAt + 1;
END;

{ puff.c's decode: the codes of each length in turn, against how many there are of it }
FUNCTION GetSym (ctx: INTEGER): INTEGER;
VAR code, first, index, cnt: LONGINT;
    n, s: INTEGER;
BEGIN
  code := 0;
  first := 0;
  index := 0;
  s := -1;
  n := 1;
  WHILE (n <= 15) AND (s < 0) AND NOT badCode DO
    BEGIN
      code := code + NextBit;
      cnt := ORD (dCount[ctx * 15 + n - 1]);
      IF code - first < cnt THEN s := ORD (dOrder[dStart[ctx] + index + code - first])
      ELSE
        BEGIN
          index := index + cnt;
          first := (first + cnt) * 2;
          code := code * 2;
          n := n + 1;
        END;
    END;
  IF s < 0 THEN badCode := TRUE;
  GetSym := s;
END;

PROCEDURE PutCh (c: CHAR);
BEGIN
  IF tLen <= maxText THEN
    BEGIN
      textBuf[tLen] := c;
      tLen := tLen + 1;
    END
  ELSE badCode := TRUE;
END;

{ one text, up to its marker: a prompt's first letter or an answer word's first letter is a capital, unless FLIP
  came before it }
FUNCTION GetText (isPrompt: BOOLEAN; VAR prev: INTEGER): INTEGER;
VAR s, from, k, i: INTEGER;
    flip, up, done: BOOLEAN;
    c: CHAR;
BEGIN
  from := tLen;
  flip := FALSE;
  done := FALSE;
  s := symEnd;
  WHILE NOT done AND NOT badCode DO
    BEGIN
      s := GetSym (ORD (ctxOf[prev]));
      IF s >= 0 THEN prev := s;
      IF (s = symEnd) OR (s = symAlt) OR (s = symTEnd) OR (s < 0) OR (s >= nSym) THEN done := TRUE
      ELSE IF s = symFlip THEN flip := TRUE
      ELSE
        BEGIN
          IF s < nSym - nWords THEN
            BEGIN
              k := 1;
              c := charOf[s];
            END
          ELSE
            BEGIN
              k := symLen[s];
              c := wordBuf[symStart[s]];
            END;
          IF (c >= 'a') AND (c <= 'z') THEN
            BEGIN
              up := tLen = from;
              IF NOT isPrompt AND NOT up THEN up := textBuf[tLen - 1] = ' ';
              IF flip THEN up := NOT up;
              IF up THEN c := CHR (ORD (c) - 32);
            END;
          PutCh (c);
          FOR i := 1 TO k - 1 DO
            PutCh (wordBuf[symStart[s] + i]);
          flip := FALSE;
        END;
    END;
  GetText := s;
END;

{ question i read from the bank and decoded into textBuf and the tables of forms and answers }
FUNCTION LoadQ (i: INTEGER): BOOLEAN;
VAR name: Pathname;
    gOff, at, got: LONGINT;
    p, k, n, hdr, prev, s, tier, from: INTEGER;
    ok, inAns: BOOLEAN;
BEGIN
  name := bankName;
  ok := ReadAt (name, ORD4 (@recBuf), 4, oGroups + 4 * ORD4 (i DIV grpSize)) = 4;
  IF ok THEN
    BEGIN
      gOff := LongAt (0);
      at := gOff;
      got := ReadAt (name, ORD4 (@recBuf), maxRec + 1, at);
      ok := got >= 2;
      p := 0;
      k := 0;
      WHILE ok AND (k <= i MOD grpSize) DO
        BEGIN
          IF p + 2 > got THEN
            BEGIN
              at := at + p;
              p := 0;
              got := ReadAt (name, ORD4 (@recBuf), maxRec + 1, at);
              ok := got >= 2;
            END;
          IF ok THEN
            BEGIN
              n := ORD (recBuf[p]);
              hdr := 1;
              IF n >= 128 THEN
                BEGIN
                  n := (n - 128) * 256 + ORD (recBuf[p + 1]);
                  hdr := 2;
                END;
              IF k < i MOD grpSize THEN p := p + hdr + n
              ELSE
                BEGIN
                  IF p + hdr + n > got THEN
                    BEGIN
                      at := at + p;
                      got := ReadAt (name, ORD4 (@recBuf), maxRec + 1, at);
                      p := 0;
                      ok := got >= hdr + n;
                    END;
                  bodyAt := p + hdr + 1;
                  bodyLen := n - 1;
                  qCat := ORD (recBuf[p + hdr]);
                END;
              k := k + 1;
            END;
        END;
    END;
  IF ok THEN
    BEGIN
      badCode := FALSE;
      bitAt := 0;
      tLen := 0;
      nForms := 0;
      nAns := 0;
      prev := symEnd;
      s := GetText (TRUE, prev);
      promptS := '';
      FOR k := 0 TO tLen - 1 DO
        AddCh (promptS, textBuf[k]);
      tLen := 0;
      tier := 1;
      inAns := FALSE;
      WHILE (tier <= 6) AND NOT badCode DO
        BEGIN
          from := tLen;
          s := GetText (FALSE, prev);
          IF (s = symTEnd) AND NOT inAns AND (tLen = from) THEN tier := tier + 1
          ELSE IF (nForms > maxForm) OR (nAns > maxAns) THEN badCode := TRUE
          ELSE
            BEGIN
              IF NOT inAns THEN
                BEGIN
                  ansTier[nAns] := tier;
                  ansForm1[nAns] := nForms;
                  ansNF[nAns] := 0;
                  inAns := TRUE;
                END;
              fStart[nForms] := from;
              fLen[nForms] := tLen - from;
              nForms := nForms + 1;
              ansNF[nAns] := ansNF[nAns] + 1;
              IF s <> symAlt THEN
                BEGIN
                  nAns := nAns + 1;
                  inAns := FALSE;
                END;
            END;
        END;
      ok := NOT badCode AND (nAns > 0);
    END;
  LoadQ := ok;
END;

{ ---------------- matching ---------------- }

PROCEDURE AddKey (VAR k: KeyRec; c: CHAR);
BEGIN
  IF (c >= 'a') AND (c <= 'z') THEN c := CHR (ORD (c) - 32);
  IF ((c >= 'A') AND (c <= 'Z')) OR ((c >= '0') AND (c <= '9')) THEN
    IF k.n < 48 THEN
      BEGIN
        k.n := k.n + 1;
        k.c[k.n] := c;
      END;
END;

FUNCTION IsThe (a, b, c, d: CHAR): BOOLEAN;
BEGIN
  IsThe := ((a = 'T') OR (a = 't')) AND ((b = 'H') OR (b = 'h')) AND ((c = 'E') OR (c = 'e')) AND (d = ' ');
END;

PROCEDURE FormKey (f: INTEGER; VAR k: KeyRec);
VAR i, s, n: INTEGER;
BEGIN
  k.n := 0;
  s := fStart[f];
  n := fLen[f];
  i := 0;
  IF n > 4 THEN
    IF IsThe (textBuf[s], textBuf[s + 1], textBuf[s + 2], textBuf[s + 3]) THEN i := 4;
  WHILE i < n DO
    BEGIN
      AddKey (k, textBuf[s + i]);
      i := i + 1;
    END;
END;

PROCEDURE TypedKey (VAR k: KeyRec);
VAR i: INTEGER;
BEGIN
  k.n := 0;
  i := 1;
  IF LENGTH (typed) > 4 THEN
    IF IsThe (typed[1], typed[2], typed[3], typed[4]) THEN i := 5;
  WHILE i <= LENGTH (typed) DO
    BEGIN
      AddKey (k, typed[i]);
      i := i + 1;
    END;
END;

FUNCTION SameKey (VAR a, b: KeyRec): BOOLEAN;
VAR i: INTEGER;
    ok: BOOLEAN;
BEGIN
  ok := a.n = b.n;
  i := 1;
  WHILE ok AND (i <= a.n) DO
    BEGIN
      IF a.c[i] <> b.c[i] THEN ok := FALSE;
      i := i + 1;
    END;
  SameKey := ok;
END;

{ one letter wrong, missing, added, or two neighbours swapped (b the longer when they differ in length) }
FUNCTION NearKey (VAR a, b: KeyRec): BOOLEAN;
VAR i, j, d, first: INTEGER;
    ok: BOOLEAN;
BEGIN
  ok := FALSE;
  IF a.n = b.n THEN
    BEGIN
      d := 0;
      first := 0;
      FOR i := 1 TO a.n DO
        IF a.c[i] <> b.c[i] THEN
          BEGIN
            d := d + 1;
            IF d = 1 THEN first := i;
          END;
      IF d = 1 THEN ok := TRUE
      ELSE IF (d = 2) AND (first < a.n) THEN
        IF (a.c[first] = b.c[first + 1]) AND (a.c[first + 1] = b.c[first]) THEN ok := TRUE;
    END
  ELSE IF b.n = a.n + 1 THEN
    BEGIN
      i := 1;
      j := 1;
      d := 0;
      WHILE (j <= b.n) AND (d <= 1) DO
        BEGIN
          IF i > a.n THEN
            BEGIN
              d := d + 1;
              j := j + 1;
            END
          ELSE IF a.c[i] = b.c[j] THEN
            BEGIN
              i := i + 1;
              j := j + 1;
            END
          ELSE
            BEGIN
              d := d + 1;
              j := j + 1;
            END;
        END;
      ok := (d <= 1) AND (i > a.n);
    END;
  NearKey := ok;
END;

{ the answer typed matches, or -1 }
FUNCTION Find: INTEGER;
VAR t, f: KeyRec;
    a, k, found, hits: INTEGER;
    near: BOOLEAN;
BEGIN
  TypedKey (t);
  found := -1;
  IF t.n > 0 THEN
    BEGIN
      a := 0;
      WHILE (a < nAns) AND (found < 0) DO
        BEGIN
          FOR k := 0 TO ansNF[a] - 1 DO
            BEGIN
              FormKey (ansForm1[a] + k, f);
              IF SameKey (t, f) THEN found := a;
            END;
          a := a + 1;
        END;
      IF found < 0 THEN
        BEGIN
          hits := 0;
          FOR a := 0 TO nAns - 1 DO
            BEGIN
              near := FALSE;
              FOR k := 0 TO ansNF[a] - 1 DO
                BEGIN
                  FormKey (ansForm1[a] + k, f);
                  IF f.n >= 6 THEN
                    IF NearKey (f, t) OR NearKey (t, f) THEN near := TRUE;
                END;
              IF near THEN
                BEGIN
                  hits := hits + 1;
                  found := a;
                END;
            END;
          IF hits <> 1 THEN found := -1;
        END;
    END;
  Find := found;
END;

{ ---------------- the shaft ---------------- }

PROCEDURE Rocks (y: INTEGER);
BEGIN
  ShapeAt (1, 80, y + 12, 92, y + 20, 245, gray, TRUE);
  ShapeAt (1, 98, y + 22, 114, y + 32, 243, gray, TRUE);
  ShapeAt (1, 112, y + 8, 122, y + 15, 244, gray, TRUE);
END;

{ the machines, each in a box 56 by 34 at x, y: drawn here, after their shapes }
PROCEDURE Machine (t, x, y: INTEGER);
VAR i: INTEGER;
BEGIN
  CASE t OF
    1: BEGIN                                       { an iMac: a rounded blue case, its screen, a foot }
         ShapeAt (2, x + 10, y + 1, x + 46, y + 29, 38, ltGray, TRUE);
         ShapeAt (0, x + 15, y + 5, x + 41, y + 21, 236, dkGray, TRUE);
         ShapeAt (0, x + 21, y + 29, x + 35, y + 33, 80, ltGray, TRUE);
       END;
    2: BEGIN                                       { a Newton: dark, tall, a green screen, a pen }
         ShapeAt (2, x + 18, y, x + 38, y + 34, 237, dkGray, TRUE);
         ShapeAt (0, x + 21, y + 4, x + 35, y + 25, 151, ltGray, TRUE);
         ShapeAt (0, x + 41, y + 4, x + 43, y + 32, 250, black, FALSE);
       END;
    3: BEGIN                                       { a Macintosh: the beige box, its screen, the disk slot }
         ShapeAt (0, x + 16, y, x + 40, y + 31, 230, white, TRUE);
         ShapeAt (0, x + 19, y + 3, x + 37, y + 17, 236, dkGray, TRUE);
         ShapeAt (0, x + 28, y + 22, x + 36, y + 24, cBlack, black, FALSE);
         ShapeAt (0, x + 16, y + 31, x + 40, y + 34, 187, ltGray, TRUE);
       END;
    4: BEGIN                                       { a Lisa: wide, the screen on the left, the drive on the right }
         ShapeAt (0, x + 3, y + 2, x + 53, y + 26, 230, white, TRUE);
         ShapeAt (0, x + 6, y + 5, x + 28, y + 21, 236, dkGray, TRUE);
         ShapeAt (0, x + 33, y + 10, x + 49, y + 12, cBlack, black, FALSE);
         ShapeAt (0, x + 6, y + 28, x + 50, y + 34, 187, ltGray, TRUE);
       END;
    5: BEGIN                                       { an Apple II: the monitor on the case, the keyboard }
         ShapeAt (0, x + 14, y, x + 42, y + 15, 236, dkGray, TRUE);
         ShapeAt (0, x + 17, y + 2, x + 39, y + 12, 46, ltGray, TRUE);
         ShapeAt (0, x + 8, y + 15, x + 48, y + 34, 187, ltGray, TRUE);
         FOR i := 0 TO 2 DO
           ShapeAt (0, x + 12, y + 22 + 4 * i, x + 44, y + 24 + 4 * i, 239, dkGray, FALSE);
       END;
    6: BEGIN                                       { an Apple I: a bare green board and its chips }
         ShapeAt (0, x + 3, y + 6, x + 53, y + 30, 28, gray, TRUE);
         FOR i := 0 TO 5 DO
           BEGIN
             ShapeAt (0, x + 7 + 8 * i, y + 10, x + 12 + 8 * i, y + 16, cBlack, black, FALSE);
             ShapeAt (0, x + 7 + 8 * i, y + 20, x + 12 + 8 * i, y + 26, cBlack, black, FALSE);
           END;
       END;
  END;
END;

PROCEDURE DrawShaft;
VAR t, y: INTEGER;
    s: LineStr;
    r: Rect;
BEGIN
  ShapeAt (0, 0, 0, shaftW, bandTop - 4, 153, white, FALSE);       { the sky, then the grass }
  ShapeAt (0, 0, bandTop - 4, shaftW, bandTop, 70, gray, FALSE);
  FOR t := 1 TO 6 DO
    BEGIN
      y := bandTop + (t - 1) * bandHigh;
      IF t MOD 2 = 1 THEN ShapeAt (0, 0, y, shaftW, y + bandHigh, tierCol[t], white, FALSE)
      ELSE ShapeAt (0, 0, y, shaftW, y + bandHigh, tierCol[t], ltGray, FALSE);
      IF reached[t] THEN Machine (t, 72, y + 6) ELSE Rocks (y);
      s := tierName[t];
      IF NOT useCol THEN
        BEGIN
          TextFace ([bold]);
          Box (r, 17, y + 3, 23 + StringWidth (s), y + 17 + lineHigh);
          TextFace ([]);
          EraseRect (r);
        END;
      MoveTo (20, y + 14);
      OnInk (t);
      TextFace ([bold]);
      DrawString (s);
      TextFace ([]);
      NumStr (tierPts[t], s);
      MoveTo (20, y + 14 + lineHigh);
      DrawString (s);
      OffInk;
    END;
  { the tunnel, as deep as the dig has gone, a lamp at its end }
  IF deepest > 0 THEN
    BEGIN
      y := bandTop + deepest * bandHigh - 10;
      ShapeAt (0, 6, bandTop - 4, 14, y, 52, black, FALSE);
      ShapeAt (1, 3, y - 4, 17, y + 8, 226, white, TRUE);
    END;
  Plain;
  MoveTo (shaftW, 0);
  LineTo (shaftW, winHigh);
END;

{ ---------------- the panel ---------------- }

PROCEDURE ClearPanel;
VAR r: Rect;
BEGIN
  Plain;
  Box (r, shaftW + 1, 0, winWidth, winHigh);
  EraseRect (r);
END;

{ a line of the panel, cut to fit with an ellipsis }
PROCEDURE PanelText (s: Str255; x, y: INTEGER);
VAR w: INTEGER;
BEGIN
  w := panelR - x;
  IF StringWidth (s) > w THEN
    BEGIN
      WHILE (LENGTH (s) > 1) AND (StringWidth (s) > w - StringWidth ('...')) DO
        DELETE (s, LENGTH (s), 1);
      s := CONCAT (s, '...');
    END;
  MoveTo (x, y);
  DrawString (s);
END;

{ the prompt on up to three lines, at y }
PROCEDURE DrawPrompt (y: INTEGER);
VAR rest, line, word: LineStr;
    n, k: INTEGER;
BEGIN
  TextFace ([bold]);
  rest := promptS;
  n := 0;
  WHILE (LENGTH (rest) > 0) AND (n < 3) DO
    BEGIN
      line := '';
      REPEAT
        k := POS (' ', rest);
        IF k = 0 THEN word := rest ELSE word := COPY (rest, 1, k - 1);
        IF (LENGTH (line) = 0) OR (StringWidth (CONCAT (line, ' ', word)) <= panelR - panelL) THEN
          BEGIN
            IF LENGTH (line) = 0 THEN line := word ELSE line := CONCAT (line, ' ', word);
            IF k = 0 THEN rest := '' ELSE DELETE (rest, 1, k);
            k := -1;
          END;
      UNTIL (k >= 0) OR (LENGTH (rest) = 0);
      PanelText (line, panelL, y + n * (lineHigh + 2));
      n := n + 1;
    END;
  TextFace ([]);
END;

PROCEDURE DrawBar;
VAR r: Rect;
    left, w: INTEGER;
    t: LONGINT;
BEGIN
  t := askMs - (Millis - askStart);
  IF t < 0 THEN t := 0;
  w := panelR - panelL - 2;
  left := (t * w) DIV askMs;
  lastBar := left;
  Box (r, panelL, 104, panelR, 114);
  Plain;
  FrameRect (r);
  Box (r, panelL + 1, 105, panelL + 1 + left, 113);
  IF t < 8000 THEN Shape (0, r, 196, dkGray, FALSE) ELSE Shape (0, r, 34, gray, FALSE);
  Box (r, panelL + 1 + left, 105, panelR - 1, 113);
  Plain;
  EraseRect (r);
END;

PROCEDURE DrawTyped;
VAR r: Rect;
BEGIN
  Plain;
  Box (r, panelL, 120, panelR, 142);
  EraseRect (r);
  FrameRect (r);
  MoveTo (panelL + 6, 120 + 5 + lineBase);
  DrawString (typed);
  IF state = stAsk THEN DrawString ('_');
END;

PROCEDURE DrawFeed;
VAR r: Rect;
BEGIN
  Plain;
  Box (r, panelL, 146, panelR, 146 + lineHigh + 2);
  EraseRect (r);
  TextFace ([bold]);
  PanelText (feedback, panelL, 146 + lineBase);
  TextFace ([]);
END;

{ the answers of tier t, as many as fit on one line; FALSE if it has none }
FUNCTION TierLine (t, y: INTEGER): BOOLEAN;
VAR s, n: LineStr;
    a, k, i: INTEGER;
BEGIN
  s := tierName[t];
  s := CONCAT (s, ': ');
  k := 0;
  FOR a := 0 TO nAns - 1 DO
    IF (ansTier[a] = t) AND (LENGTH (s) < 90) THEN
      BEGIN
        IF k > 0 THEN s := CONCAT (s, ', ');
        n := '';
        FOR i := 0 TO fLen[ansForm1[a]] - 1 DO
          AddCh (n, textBuf[fStart[ansForm1[a]] + i]);
        IF LENGTH (s) + LENGTH (n) <= 100 THEN s := CONCAT (s, n);
        k := k + 1;
      END;
  IF k > 0 THEN PanelText (s, panelL, y);
  TierLine := k > 0;
END;

PROCEDURE DrawScores;
VAR k, x: INTEGER;
    r: Rect;
    s: LineStr;
BEGIN
  FOR k := 1 TO nDig DO
    BEGIN
      x := panelL + (k - 1) * 30;
      Box (r, x, 276, x + 26, 292);
      Plain;
      EraseRect (r);
      IF (k < curQ) OR ((k = curQ) AND (state = stShow)) THEN
        BEGIN
          IF qTier[k] > 0 THEN Shape (0, r, tierCol[qTier[k]], ltGray, FALSE);
          Plain;
          FrameRect (r);
          NumStr (tierPts[qTier[k]], s);
          IF qTier[k] = 0 THEN s := '-';
          MoveTo (x + 13 - StringWidth (s) DIV 2, 276 + 3 + lineBase);
          IF qTier[k] > 0 THEN OnInk (qTier[k]);
          DrawString (s);
          OffInk;
        END
      ELSE IF k = curQ THEN
        BEGIN
          PenSize (2, 2);
          FrameRect (r);
          PenSize (1, 1);
        END
      ELSE FrameRect (r);
    END;
  NumStr (score, s);
  s := CONCAT ('Score ', s);
  MoveTo (panelL + 7 * 30 + 8, 276 + 3 + lineBase);
  TextFace ([bold]);
  DrawString (s);
  TextFace ([]);
END;

PROCEDURE RankOf (n: INTEGER; VAR s: LineStr);
BEGIN
  IF n < 100 THEN s := 'Topsoil Tourist'
  ELSE IF n < 200 THEN s := 'iMac Shoveller'
  ELSE IF n < 300 THEN s := 'Newton Scribbler'
  ELSE IF n < 400 THEN s := 'Mac Miner'
  ELSE IF n < 500 THEN s := 'Lisa Excavator'
  ELSE IF n < 600 THEN s := 'Apple II Archaeologist'
  ELSE s := 'Garage Legend';
END;

PROCEDURE DrawHead;
VAR s, n: LineStr;
BEGIN
  TextFace ([bold]);
  IF practice THEN s := 'Practice Dig' ELSE s := 'Today''s Dig';
  MoveTo (panelL, 4 + lineBase);
  DrawString (s);
  TextFace ([]);
  IF (state = stAsk) OR (state = stShow) THEN
    BEGIN
      NumStr (curQ, n);
      s := CONCAT ('Question ', n, ' of 7');
      MoveTo (panelR - StringWidth (s), 4 + lineBase);
      DrawString (s);
    END;
END;

PROCEDURE DrawPanel;
VAR s, n: LineStr;
    y, k, t: INTEGER;
BEGIN
  ClearPanel;
  IF state = stMissing THEN
    BEGIN
      TextFace ([bold]);
      PanelText ('LisaDig', panelL, 20);
      TextFace ([]);
      PanelText ('The questions are not on this disk.', panelL, 50);
      PanelText ('Put LisaDig on it again, with the file', panelL, 50 + lineHigh + 2);
      PanelText ('of questions that goes with it.', panelL, 50 + 2 * (lineHigh + 2));
    END
  ELSE IF state = stTitle THEN
    BEGIN
      TextFace ([bold]);
      PanelText ('LisaDig', panelL, 20);
      TextFace ([]);
      PanelText ('Dig down through Apple''s past.', panelL, 44);
      PanelText ('Name one thing of the kind asked for, in', panelL, 68);
      PanelText ('30 seconds. The rarer your answer, the', panelL, 68 + lineHigh + 2);
      PanelText ('deeper you dig: iMac 10 points down to', panelL, 68 + 2 * (lineHigh + 2));
      PanelText ('Apple I, 100. Seven questions a dig.', panelL, 68 + 3 * (lineHigh + 2));
      y := 150;
      IF saved.sDay = today THEN
        BEGIN
          NumStr (saved.sScore, n);
          PanelText (CONCAT ('Today''s Dig is done: ', n, ' points.'), panelL, y);
          PanelText ('P (or Practice Dig): seven more at random.', panelL, y + lineHigh + 2);
        END
      ELSE
        BEGIN
          PanelText ('Return (or Today''s Dig): today''s seven.', panelL, y);
          PanelText ('P (or Practice Dig): seven at random.', panelL, y + lineHigh + 2);
        END;
      IF saved.sPlayed > 0 THEN
        BEGIN
          NumStr (saved.sBest, n);
          s := CONCAT ('Best score ', n, '. Digs played: ');
          NumStr (saved.sPlayed, n);
          PanelText (CONCAT (s, n, '.'), panelL, y + 3 * (lineHigh + 2));
        END;
      NumStr (qCount, n);
      PanelText (CONCAT (n, ' questions on this disk.'), panelL, y + 4 * (lineHigh + 2));
    END
  ELSE IF state = stLog THEN
    BEGIN
      DrawHead;
      TextFace ([bold]);
      NumStr (score, n);
      RankOf (score, s);
      PanelText (CONCAT ('Dig log: ', n, ' points, ', s), panelL, 28);
      TextFace ([]);
      FOR k := 1 TO nDig DO
        BEGIN
          t := qTier[k];
          y := 50 + (k - 1) * (lineHigh + 4);
          NumStr (tierPts[t], n);
          IF t = 0 THEN n := '-';
          MoveTo (panelL + 22 - StringWidth (n), y);
          DrawString (n);
          IF t > 0 THEN s := qAnswer[k] ELSE s := 'nothing';
          TextFace ([bold]);
          MoveTo (panelL + 30, y);
          DrawString (s);
          TextFace ([]);
          PanelText (CONCAT (' - ', qPrompt[k]), panelL + 30 + StringWidth (s) + 2, y);
        END;
      y := 50 + 7 * (lineHigh + 4) + 6;
      IF NOT practice THEN
        BEGIN
          NumStr (saved.sBest, n);
          s := CONCAT ('Best score ', n, '. Digs played: ');
          NumStr (saved.sPlayed, n);
          PanelText (CONCAT (s, n, '.'), panelL, y);
        END;
      PanelText ('P: a practice dig.', panelL, y + lineHigh + 4);
    END
  ELSE
    BEGIN
      DrawHead;
      IF (qCat >= 0) AND (qCat < nCats) THEN s := catS[qCat] ELSE s := '';
      MoveTo (panelL, 28);
      DrawString (s);
      DrawPrompt (48);
      DrawBar;
      DrawTyped;
      DrawFeed;
      IF state = stShow THEN
        BEGIN
          y := 166 + lineBase;
          FOR t := 6 DOWNTO 1 DO
            BEGIN
              IF TierLine (t, y) THEN y := y + lineHigh;
            END;
          PanelText ('Return: on to the next.', panelL, y + 2);
        END;
      DrawScores;
    END;
END;

PROCEDURE DrawAll;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      liveCol := LiveNow;
      useCol := there AND offered AND inColour AND liveCol AND (level >= 9);
      Plain;
      PaintRect (myWindow^.portRect);
      EraseRect (myWindow^.portRect);
      HideCursor;
      DrawShaft;
      DrawPanel;
      Plain;
      ShowCursor;
      drawnAt := myWindow^.portBits.bounds.topLeft;
    END;
END;

{ ---------------- the dig ---------------- }

PROCEDURE SaveState;
VAR err: INTEGER;
    name: Pathname;
BEGIN
  name := stateNm;
  err := PutFile (name, ORD4 (@saved), SIZEOF (StateRec));
END;

PROCEDURE LoadState;
VAR name: Pathname;
BEGIN
  name := stateNm;
  IF ReadAt (name, ORD4 (@saved), SIZEOF (StateRec), 0) <> SIZEOF (StateRec) THEN saved.sMagic := 0;
  IF (saved.sMagic <> 1968) OR (saved.sVer <> 1) THEN
    BEGIN
      saved.sMagic := 1968;
      saved.sVer := 1;
      saved.sDay := -1;
      saved.sScore := 0;
      saved.sBest := 0;
      saved.sPlayed := 0;
      saved.sBestDay := -1;
      saved.sTotal := 0;
    END;
END;

PROCEDURE AskNext;
VAR k: INTEGER;
    s: LineStr;
BEGIN
  curQ := curQ + 1;
  IF curQ > nDig THEN
    BEGIN
      state := stLog;
      IF NOT practice THEN
        BEGIN
          saved.sDay := today;
          FOR k := 1 TO nDig DO
            saved.sTier[k] := qTier[k];
          saved.sScore := score;
          saved.sPlayed := saved.sPlayed + 1;
          saved.sTotal := saved.sTotal + score;
          IF score > saved.sBest THEN
            BEGIN
              saved.sBest := score;
              saved.sBestDay := today;
            END;
          SaveState;
        END;
    END
  ELSE IF LoadQ (qIdx[curQ]) THEN
    BEGIN
      state := stAsk;
      typed := '';
      feedback := '';
      s := promptS;
      IF POS ('Name a ', s) = 1 THEN DELETE (s, 1, 7)
      ELSE IF POS ('Name an ', s) = 1 THEN DELETE (s, 1, 8)
      ELSE IF POS ('Name any ', s) = 1 THEN DELETE (s, 1, 9);
      IF LENGTH (s) > 40 THEN s := COPY (s, 1, 40);
      qPrompt[curQ] := s;
      qAnswer[curQ] := '';
      qTier[curQ] := 0;
      askStart := Millis;
    END
  ELSE
    BEGIN
      state := stMissing;
      haveBank := FALSE;
    END;
  DrawAll;
END;

PROCEDURE StartDig (prac: BOOLEAN);
VAR k: INTEGER;
BEGIN
  IF haveBank THEN
    BEGIN
      practice := prac;
      IF NOT prac AND (saved.sDay = today) THEN practice := TRUE;
      seed := (seed + Millis) MOD 65537;
      FOR k := 1 TO nDig DO
        BEGIN
          IF practice THEN qIdx[k] := Rand (qCount)
          ELSE qIdx[k] := ((ORD4 (today) * nDig + k - 1) MOD qCount) * qStride MOD qCount;
          qTier[k] := 0;
        END;
      FOR k := 1 TO 6 DO
        reached[k] := FALSE;
      deepest := 0;
      score := 0;
      curQ := 0;
      AskNext;
    END;
END;

{ the answer, or a miss (a < 0): the layer it reached, the points, the answers there were }
PROCEDURE Settle (a: INTEGER);
VAR t, i: INTEGER;
    s, n: LineStr;
BEGIN
  state := stShow;
  IF a < 0 THEN
    BEGIN
      qTier[curQ] := 0;
      feedback := 'Time is up: nothing dug.';
    END
  ELSE
    BEGIN
      t := ansTier[a];
      qTier[curQ] := t;
      s := '';
      FOR i := 0 TO fLen[ansForm1[a]] - 1 DO
        AddCh (s, textBuf[fStart[ansForm1[a]] + i]);
      IF LENGTH (s) > 40 THEN s := COPY (s, 1, 40);
      qAnswer[curQ] := s;
      score := score + tierPts[t];
      reached[t] := TRUE;
      IF t > deepest THEN deepest := t;
      NumStr (tierPts[t], n);
      feedback := CONCAT (s, ': ', tierName[t], ', ', n, ' points.');
    END;
  DrawAll;
END;

PROCEDURE Submit;
VAR a: INTEGER;
BEGIN
  a := Find;
  IF a >= 0 THEN Settle (a)
  ELSE
    BEGIN
      feedback := CONCAT ('Not one we know: ', typed, '. Try another.');
      typed := '';
      DrawTyped;
      DrawFeed;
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
  StartMenu (digMenu, digId, 'Dig');
  PutKeyed (digMenu, 'Today''s Dig', 'T');
  PutKeyed (digMenu, 'Practice Dig', 'P');
  PutBytes (digMenu, '-', TRUE);
  PutKeyed (digMenu, 'Draw in Colour', 'K');
  EndMenu (digMenu);
  DisableItem (digMenu, 3);
  IF NOT (offered AND (level >= 9)) THEN DisableItem (digMenu, itColour);
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (digMenu, 0);
  CheckItem (digMenu, itColour, inColour AND offered AND (level >= 9));
  DrawMenuBar;
  SetPort (myWindow);
  ClipRect (myWindow^.portRect);
  InitCursor;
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
  ELSE IF (menu = digId) AND (myWindow <> NIL) THEN
    CASE item OF
      itToday: StartDig (FALSE);
      itPract: StartDig (TRUE);
      itColour:
        IF offered AND (level >= 9) THEN
          BEGIN
            inColour := NOT inColour;
            CheckItem (digMenu, itColour, inColour);
            DrawAll;
          END;
    END;
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

PROCEDURE DoKey (c: CHAR);
VAR n: INTEGER;
BEGIN
  n := ORD (c);
  IF state = stAsk THEN
    BEGIN
      IF (n = 13) OR (n = 3) THEN Submit
      ELSE IF n = 8 THEN
        BEGIN
          IF LENGTH (typed) > 0 THEN DELETE (typed, LENGTH (typed), 1);
          DrawTyped;
        END
      ELSE IF (n >= 32) AND (n < 127) AND (LENGTH (typed) < 30) THEN
        BEGIN
          typed := CONCAT (typed, ' ');
          typed[LENGTH (typed)] := c;
          DrawTyped;
        END;
    END
  ELSE IF state = stShow THEN
    BEGIN
      IF (n = 13) OR (n = 3) OR (n = 32) THEN AskNext;
    END
  ELSE IF (state = stTitle) OR (state = stLog) THEN
    BEGIN
      IF (c = 'p') OR (c = 'P') THEN StartDig (TRUE)
      ELSE IF ((n = 13) OR (n = 3)) AND (state = stTitle) THEN StartDig (FALSE);
    END;
END;

PROCEDURE DoFiler;
VAR ext: FilerExt;
    err: INTEGER;
    fi: FontInfo;
BEGIN
  GetAddParms (err, theEvent, ext);
  CASE ext.theFlrOp OF
    fcNone, fcResume:
      BEGIN
        TakeWindow (theEvent.who);
        myWindow := theEvent.who;
        NameAside;
        SetPort (myWindow);
        { the lines spaced for the font the window draws in: the desktop's port, measured at the start, can
          hold another (24 December 2026: after the Office System's Wait box for the copy from the diskette,
          every line came out half as far apart again, docs/28 section 92) }
        GetFontInfo (fi);
        lineBase := fi.ascent + 1;
        lineHigh := fi.ascent + fi.descent + fi.leading + 1;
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

{ between events: the clock of the question asked, and the window moved }
PROCEDURE Tick;
VAR at: Point;
    t: LONGINT;
    w: INTEGER;
    pt: Point;
    r: Rect;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      at := myWindow^.portBits.bounds.topLeft;
      IF (at.h <> drawnAt.h) OR (at.v <> drawnAt.v) THEN DrawAll
      ELSE IF state = stAsk THEN
        BEGIN
          t := askMs - (Millis - askStart);
          IF t <= 0 THEN Settle (-1)
          ELSE
            BEGIN
              w := (t * (panelR - panelL - 2)) DIV askMs;
              IF w <> lastBar THEN
                BEGIN
                  GetMouse (pt);
                  Box (r, panelL, 100, panelR, 118);
                  IF PtInRect (pt, r) THEN HideCursor;
                  DrawBar;
                  IF PtInRect (pt, r) THEN ShowCursor;
                END;
            END;
        END;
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
  IF NOT started THEN TellFiler (err, initFailed, internalError, NIL);
  ImDying;
END;

PROCEDURE SetTier (t: INTEGER; name: ShortStr; pts, col: INTEGER);
BEGIN
  tierName[t] := name;
  tierPts[t] := pts;
  tierCol[t] := col;
END;

PROCEDURE Initialize;
VAR err, k: INTEGER;
    name: T_Ex_Name;
    info: FontInfo;
BEGIN
  started := FALSE;
  toldToDie := FALSE;
  myWindow := NIL;
  inColour := TRUE;
  useCol := FALSE;
  liveCol := TRUE;
  Sched_Class (err, TRUE);
  InitGraf (@thePort);
  OpenWm;
  name := 'SYS_TERMINATE';
  Declare_Excep_Hdl (err, name, @LastWishes);
  IF err <> 0 THEN HALT;
  SetPort (deskPort);
  InitHeap (@myHeap[0], @myHeap[heapSize], @HeapOver);
  GetFontInfo (info);
  lineBase := info.ascent + 1;
  lineHigh := info.ascent + info.descent + info.leading + 1;
  bitVal[0] := 128;
  FOR k := 1 TO 7 DO
    bitVal[k] := bitVal[k - 1] DIV 2;
  { the layers: their names, points and colours, 16 + 36 red + 6 green + blue }
  SetTier (0, 'Miss', 0, 0);
  SetTier (1, 'iMac', 10, 80);           { 1 4 4, Bondi blue }
  SetTier (2, 'Newton', 20, 108);        { 2 3 2, a slate green }
  SetTier (3, 'Macintosh', 40, 187);     { 4 4 3, beige }
  SetTier (4, 'Lisa', 60, 180);          { 4 3 2, tan }
  SetTier (5, 'Apple II', 80, 137);      { 3 2 1, brown }
  SetTier (6, 'Apple I', 100, 94);       { 2 1 0, the wood of its case }
  there := A68There = 1;
  offered := FALSE;
  level := 0;
  IF there THEN level := A68Call (regLevel, 0);
  IF level >= 8 THEN offered := A68Call (regColour, 0) = 1;
  seed := Millis MOD 65537;
  today := DayNow;
  haveBank := LoadBank;
  LoadState;
  IF haveBank THEN state := stTitle ELSE state := stMissing;
  practice := FALSE;
  curQ := 0;
  deepest := 0;
  score := 0;
  FOR k := 1 TO 6 DO
    reached[k] := FALSE;
  BuildMenus;
  started := TRUE;
END;

BEGIN
  Initialize;
  REPEAT
    IF myWindow = NIL THEN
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
        Nap;
      END;
  UNTIL toldToDie;
END.
