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
{ Later the same day the owner asked that the tool "also set the RAM speed and disk speed to allow     }
{ simulation of original Lisa speeds": a second and a third row of boxes set the memory's pace and the }
{ ProFile's (a Lisa's own, 2, 4 or 8 times that, or no limit), a fourth sets all three at once to an   }
{ original Lisa's or to the fastest, and the Memory and ProFile menus and the keys M, D, O and A do    }
{ the same. On a host whose A68Call is older than level 4 only the processor's row is shown.           }
{                                                                                                      }
{ The tool is written for this project. What a tool owes the desktop is in the notes of the Office     }
{ System's FilerComm unit: open the window manager, take the window the desktop made when it says so,  }
{ answer when it asks for the window to be closed, and say goodbye in the handler for the end of the   }
{ process. The menus are made in memory in the form the Menus unit keeps them in (a title, then each   }
{ item's text and three bytes for its key, its mark and its style, then an empty item), so the tool    }
{ needs no file of its own beside its program.                                                         }
{                                                                                                      }
{ That evening the owner asked whether Lisa OS's version number could be made one's own; the kernel   }
{ build took an option for it, and the window a ninth line that shows what the kernel says it is.      }
{                                                                                                      }
{ Later still the owner wrote "Would be good if people could use our build on a real Lisa". A68Call   }
{ is an instruction no real Lisa has, and Lisa OS ends a program that runs it. So the tool asks first, }
{ with A68There (a68call.asm), which is safe on any Lisa; without Aurora68 it shows what Lisa OS       }
{ itself can tell (the free memory, the kernel's version), says that Aurora68 is not there, and has    }
{ no speeds to set. Tried in lisarun --stock, which is a Lisa without the call; not on a real Lisa.    }
{                                                                                                      }
{ Lisa Pascal reads the first eight characters of a name: every name here differs within them.         }
{ Built on the Workshop by tools/lisa/lisa-a68tools.sh.                                                }
{                                                                                                      }
{ 14 December 2026, later the same day: the owner sent Apple's Lisa User Interface Guidelines of 1983. }
{ Since then File/Print is as in Apple's Clock and Calculator (Set Aside Everything, Set Aside with    }
{ the window's title, Save & Put Away), the keys are shown in the menus as Apple-key equivalents, and  }
{ Apple-period, which Lisa OS hands over as an event of its own and never as a key, stops what can be  }
{ stopped. The same in the other three tools; docs/28-lisa.md, section 43.                             }
{                                                                                                      }
{ 15 December 2026: the owner asked that the tool "show app usage/memory consumption as well as        }
{ Profile size/usage", Lisa-centric, with ideas from the Macintosh's About window. The window has two  }
{ pages since then, chosen in a Show menu. "This Lisa" is the first: the memory with a bar (what Lisa  }
{ OS holds for itself, this tool's own data, what programs can have), the programs Lisa OS is running  }
{ with what it says of each (at work, waiting or suspended; in memory or swapped out), and the         }
{ disk the tool was started from with a bar (used, free). "The Speeds" is the window as it was. Lisa   }
{ OS tells a program how much data it has itself and how much there is for programs in all (Mem_Info), }
{ and of another program its name and its state (Info_Process), never its size: so one program's size  }
{ is shown, this one's, and the tool says no more than it is told. Process numbers are given out in    }
{ order from 0, so the programs are found by asking about each number in turn. docs/28-lisa.md,        }
{ section 46.                                                                                          }
{                                                                                                      }
{ 16 December 2026: the owner asked for "the ability to disable colour also". When the machine offers  }
{ it (A68Call level 11, register 29) a Colour menu has In Colour and Black and White, ticked as the    }
{ machine says, and the key C goes from one to the other. Black and white is the Lisa's own picture:   }
{ the machine keeps no colours and refuses programs that ask for one, so they draw as on any Lisa.     }
{ docs/28-lisa.md, section 67.                                                                         }

PROGRAM A68Info;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm, International;

CONST
  heapSize  = 6000;       { the menus' texts live here }
  menuRoom  = 300;
  maxProg   = 6;          { the programs listed }
  nLines    = 18;         { 12 lines and maxProg programs }
  firstPrg  = 13;         { the first program's line }
  barHigh   = 9;
  tabAt     = 290;        { a program's state, beside its name }
  scanPast  = 100;        { process numbers asked about beyond the highest one seen }
  nSpeeds   = 5;
  nRows     = 3;          { the processor, the memory, the ProFile }
  leftEdge  = 12;
  valueAt   = 112;
  winWidth  = 520;
  fileId    = 1;
  speedId   = 2;
  ramId     = 3;
  diskId    = 4;
  viewId    = 5;
  colourId  = 6;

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
  regRamSp  = 20;
  regDiskSp = 21;
  regColOn  = 29;         { level 11: 0 no colour, 1 in colour, 2 black and white; written 1 or 0 }
  regName   = 32;
  regVers   = 64;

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
  speedMenu : MenuInfo;
  ramMenu   : MenuInfo;
  diskMenu  : MenuInfo;
  menuUsed  : INTEGER;
  shown     : ARRAY [1..nLines] OF LineStr;
  speedBox  : ARRAY [1..nRows, 1..nSpeeds] OF Rect;
  speedVal  : ARRAY [1..nSpeeds] OF INTEGER;
  speedNam  : ARRAY [1..nSpeeds] OF STRING[12];
  boxLit    : ARRAY [1..nRows] OF INTEGER;      { the box shown as chosen, 0 for none }
  rowReg    : ARRAY [1..nRows] OF INTEGER;      { the register a row reads and writes }
  rowsOn    : INTEGER;        { 1 on a host that knows only the processor's speed, else nRows; 0 without Aurora68 }
  there     : BOOLEAN;        { Aurora68's Lisa: A68Call may be made }
  presetBx  : ARRAY [1..2] OF Rect;             { all three: an original Lisa, the fastest }
  presetNm  : ARRAY [1..2] OF STRING[20];
  boxesAt   : INTEGER;        { the boxes' left edge }
  lastSecs  : LONGINT;
  lineHigh  : INTEGER;
  lineBase  : INTEGER;
  winHigh   : INTEGER;
  viewMenu  : MenuInfo;
  whichPg   : INTEGER;        { 1 This Lisa, 2 The Speeds }
  rowY      : ARRAY [1..nLines] OF INTEGER;     { a line's top on this page, -1 when it is not on it }
  barY      : ARRAY [1..2] OF INTEGER;          { the memory's bar and the disk's, 0 for none }
  barOne    : ARRAY [1..2] OF INTEGER;          { as drawn: where the black part ends, }
  barTwo    : ARRAY [1..2] OF INTEGER;          { and the grey }
  tickLit   : ARRAY [1..nRows] OF INTEGER;      { the menu item ticked, -1 before the first look }
  memAll    : LONGINT;        { K: the memory Lisa OS has, 0 when not known }
  memProg   : LONGINT;        { K: what programs and their data can have, -1 when not known }
  memMine   : LONGINT;        { K: this tool's own data }
  progStr   : ARRAY [1..maxProg] OF LineStr;
  progTop   : LONGINT;        { the highest process number seen }
  progInfo  : ProcInfoRec;
  diskInfo  : Fs_Info;
  diskOk    : BOOLEAN;
  diskErr   : INTEGER;
  looks     : INTEGER;        { counts the window's refreshes: the programs and the disk are asked every third }
  colourMenu: MenuInfo;
  colourHas : BOOLEAN;        { the machine can switch colour on and off }
  colourNow : INTEGER;        { as the menu ticks it: 1 in colour, 2 black and white, 0 not yet }

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;

{ ---------------- the machine's registers ---------------- }

{ on a Lisa that is not Aurora68's every register reads 0, and the call is never made }
FUNCTION Reg (r: INTEGER): LONGINT;
VAR v: LONGINT;
BEGIN
  v := 0;
  IF there THEN v := A68Call (r, 0);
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

{ a size given in K: in K below 1024, in megabytes to a tenth from there }
PROCEDURE AddSize (VAR s: LineStr; k: LONGINT);
VAR tenths: LONGINT;
BEGIN
  IF k < 0 THEN k := 0;
  IF k < 1024 THEN
    BEGIN
      AddNum (s, k, 1);
      AddText (s, ' K');
    END
  ELSE
    BEGIN
      tenths := (k * 10 + 512) DIV 1024;
      AddNum (s, tenths DIV 10, 1);
      IF tenths MOD 10 <> 0 THEN
        BEGIN
          AddChar (s, '.');
          AddNum (s, tenths MOD 10, 1);
        END;
      AddText (s, ' megabytes');
    END;
END;

{ ---------------- what Lisa OS tells: the memory, the programs, the disk ---------------- }

{ Mem_Info gives the room there is for this program beyond the data it has, and that data: the two together
  are what programs and their data can have, and the rest of the memory is what Lisa OS keeps for itself }
PROCEDURE AskMem;
VAR err: INTEGER;
    swap, data, code, most, a: LONGINT;
BEGIN
  memAll := 0;
  memProg := -1;
  memMine := 0;
  Mem_Info (err, swap, data, code, most);
  IF err = 0 THEN
    BEGIN
      memProg := (swap + data) DIV 1024;
      memMine := data DIV 1024;
    END;
  IF there THEN
    BEGIN
      a := Reg (regRam);                    { in eighths of a megabyte }
      IF (a > 16) AND (Reg (regWide) <> 1) THEN a := 16;
      memAll := a * 128;
    END;
END;

{ the names the tools' numbers go by: Apple's own, and Aurora68's four as tools/lisa/lisa-a68tools.sh numbers them }
PROCEDURE ToolName (n: INTEGER; VAR s: LineStr);
BEGIN
  IF n = 1 THEN s := 'LisaWrite'
  ELSE IF n = 2 THEN s := 'LisaGraph'
  ELSE IF n = 3 THEN s := 'LisaCalc'
  ELSE IF n = 4 THEN s := 'LisaDraw'
  ELSE IF n = 5 THEN s := 'LisaList'
  ELSE IF n = 8 THEN s := 'LisaProject'
  ELSE IF n = 10 THEN s := 'LisaTerminal'
  ELSE IF n = 11 THEN s := 'Preferences'
  ELSE IF n = 12 THEN s := 'Calculator'
  ELSE IF n = 13 THEN s := 'Clock'
  ELSE IF n = 68 THEN s := 'Aurora68'
  ELSE IF n = 69 THEN s := 'Mandelbrot'
  ELSE IF n = 70 THEN s := 'Aurora68 Clock'
  ELSE IF n = 71 THEN s := 'Aurora68 Network'
  ELSE
    BEGIN
      s := 'Tool ';
      AddNum (s, n, 1);
    END;
END;

{ where a path's second hyphen is: the disk's name ends before it and the file's begins after it; 0 for none }
FUNCTION CutAt (VAR path: Pathname): INTEGER;
VAR i, cut: INTEGER;
BEGIN
  cut := 0;
  FOR i := 2 TO LENGTH (path) DO
    IF (cut = 0) AND (path[i] = '-') THEN cut := i;
  CutAt := cut;
END;

{ a program's name for the list, from the path of its file: a tool by its number, the Office System's own
  program by what it is, anything else by its file's name }
PROCEDURE ProgName (VAR path: Pathname; VAR s: LineStr);
VAR i, n, cut, long: INTEGER;
    name: LineStr;
BEGIN
  cut := CutAt (path);
  long := LENGTH (path) - cut;
  IF long > 40 THEN long := 40;
  name := COPY (path, cut + 1, long);
  s := name;
  IF LENGTH (name) >= 6 THEN
    BEGIN
      IF (name[1] = '{') AND ((name[2] = 'T') OR (name[2] = 't')) THEN
        BEGIN
          n := 0;
          i := 3;
          WHILE (i <= LENGTH (name)) AND (name[i] >= '0') AND (name[i] <= '9') AND (n < 1000) DO
            BEGIN
              n := n * 10 + ORD (name[i]) - ORD ('0');
              i := i + 1;
            END;
          IF i > 3 THEN ToolName (n, s);
        END
      ELSE IF ((name[1] = 's') OR (name[1] = 'S')) AND ((name[2] = 'h') OR (name[2] = 'H'))
              AND ((name[3] = 'e') OR (name[3] = 'E')) AND ((name[4] = 'l') OR (name[4] = 'L'))
              AND ((name[5] = 'l') OR (name[5] = 'L')) AND (name[6] = '.') THEN
        s := 'The desktop';
    END;
END;

{ every process number from 0 to well past the highest one seen: Lisa OS answers for those that are programs.
  A line is the name, a bar that DrawAll takes for the second column, and what Lisa OS says of the program }
PROCEDURE ScanProg;
VAR err, n, more, i: INTEGER;
    id, top, me: LONGINT;
    s: LineStr;
BEGIN
  me := My_ID;
  IF me > progTop THEN progTop := me;
  top := progTop + scanPast;
  n := 0;
  more := 0;
  id := 0;
  WHILE id <= top DO
    BEGIN
      Info_Process (err, id, progInfo);
      IF err = 0 THEN
        BEGIN
          IF id > progTop THEN progTop := id;
          IF n < maxProg THEN
            BEGIN
              n := n + 1;
              ProgName (progInfo.progpathname, s);
              AddChar (s, '|');
              IF progInfo.state = pactive THEN AddText (s, 'at work')
              ELSE IF progInfo.state = psuspended THEN AddText (s, 'suspended')
              ELSE AddText (s, 'waiting');
              IF id = me THEN
                BEGIN
                  AddText (s, ', ');
                  AddSize (s, memMine);
                  AddText (s, ' of data');
                END
              ELSE IF progInfo.data_in THEN AddText (s, ', in memory')
              ELSE AddText (s, ', swapped out');
              progStr[n] := s;
            END
          ELSE more := more + 1;
        END;
      id := id + 1;
    END;
  IF more > 0 THEN
    BEGIN
      s := 'and ';
      AddNum (s, more + 1, 1);
      AddText (s, ' more');
      progStr[maxProg] := s;
    END;
  FOR i := n + 1 TO maxProg DO progStr[i] := '';
END;

{ the disk this tool's own file is on, by the first part of the file's path }
PROCEDURE AskDisk;
VAR err, cut: INTEGER;
    path: Pathname;
BEGIN
  diskOk := FALSE;
  Info_Process (err, My_ID, progInfo);
  IF err = 0 THEN
    BEGIN
      path := progInfo.progpathname;
      cut := CutAt (path);
      IF cut > 2 THEN
        BEGIN
          path := COPY (path, 1, cut - 1);
          Lookup (err, path, diskInfo);
          diskOk := err <= 0;               { a warning is below 0 }
        END
      ELSE err := 1;
    END;
  diskErr := err;
END;

PROCEDURE MakeLine (n: INTEGER; VAR s: LineStr);
VAR err: INTEGER;
    a, b: LONGINT;
    swap, data, code, most: LONGINT;
    parts: Vers_Info;
BEGIN
  s := '';
  IF n >= firstPrg THEN s := progStr[n - firstPrg + 1]
  ELSE
  IF (NOT there) AND (n IN [3, 5, 6, 7, 8]) THEN
    BEGIN
      CASE n OF
        3: s := 'a Lisa''s own: Lisa OS does not tell how much';
        5: s := 'a Lisa, or an emulator that is not Aurora68''s';
        6: s := 'not here: no speeds to set';
        7: s := 'not counted here';
        8: s := 'not known here';
      END;
    END
  ELSE
  CASE n OF
    1: BEGIN
         AddText (s, 'Motorola ');
         AddNum (s, 68000 + Reg (regCpu), 1);
         IF there THEN
           BEGIN
             a := Reg (regSpeed);
             IF Reg (regWanted) = 0 THEN AddText (s, ', as fast as it goes')
             ELSE IF a = 16 THEN AddText (s, ', at a Lisa''s own speed')
             ELSE
               BEGIN
                 AddText (s, ', at ');
                 AddTimes (s, a);
                 AddText (s, ' times a Lisa''s speed');
               END;
           END;
       END;
    2: BEGIN
         a := Reg (regSpeed);
         IF NOT there THEN a := 16;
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
         IF there AND (Reg (regWanted) = 0) THEN AddText (s, ': as fast as it goes');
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
           IF Reg (regWide) = 1 THEN AddText (s, ', all of it open to Lisa OS')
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
    9: BEGIN
         { the kernel's own number: 1331 is 13.3.1 }
         List_Versions (parts);
         a := parts.OSVers;
         AddNum (s, a DIV 100, 1);
         AddChar (s, '.');
         AddNum (s, a MOD 100 DIV 10, 1);
         AddChar (s, '.');
         AddNum (s, a MOD 10, 1);
       END;
    10: BEGIN
          IF memProg < 0 THEN AddText (s, 'Lisa OS does not say')
          ELSE IF (memAll > 0) AND (memProg <= memAll) THEN
            BEGIN
              AddSize (s, memAll - memProg);
              AddText (s, ' held by Lisa OS, ');
              AddSize (s, memProg);
              AddText (s, ' for programs');
            END
          ELSE
            BEGIN
              AddSize (s, memProg);
              AddText (s, ' for programs and their data');
            END;
        END;
    11: BEGIN
          IF diskOk THEN
            BEGIN
              AddChar (s, '"');
              AddText (s, diskInfo.volname);
              AddText (s, '", ');
              AddSize (s, diskInfo.fs_size DIV 2);
            END
          ELSE
            BEGIN
              AddText (s, 'Lisa OS does not say (error ');
              AddNum (s, diskErr, 1);
              AddChar (s, ')');
            END;
        END;
    12: IF diskOk THEN
          BEGIN
            AddSize (s, (diskInfo.fs_size - diskInfo.freecount) DIV 2);
            AddText (s, ' used by ');
            AddNum (s, diskInfo.filecount, 1);
            AddText (s, ' files, ');
            AddSize (s, diskInfo.freecount DIV 2);
            AddText (s, ' free');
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
    9: s := 'Lisa OS';
    11: IF there THEN s := 'ProFile' ELSE s := 'Disk';
    13: s := 'Programs';
    OTHERWISE s := '';
  END;
END;

{ ---------------- the window ---------------- }

FUNCTION BoxChosen (row: INTEGER): INTEGER;
VAR i, found: INTEGER;
    wanted: LONGINT;
BEGIN
  wanted := Reg (rowReg[row]);
  found := 0;
  FOR i := 1 TO nSpeeds DO
    IF speedVal[i] = wanted THEN found := i;
  BoxChosen := found;
END;

PROCEDURE RowLabel (row: INTEGER; VAR s: LineStr);
BEGIN
  IF rowsOn = 1 THEN s := 'Set the speed'
  ELSE
    CASE row OF
      1: s := 'Processor speed';
      2: s := 'Memory speed';
      3: s := 'ProFile speed';
      4: s := 'All three';
    END;
END;

PROCEDURE TickMenu (row, item: INTEGER; on: BOOLEAN);
BEGIN
  CASE row OF
    1: CheckItem (speedMenu, item, on);
    2: CheckItem (ramMenu, item, on);
    3: CheckItem (diskMenu, item, on);
  END;
END;

PROCEDURE DrawBoxes (all: BOOLEAN);
VAR i, row, now: INTEGER;
    r: Rect;
    s: LineStr;
BEGIN
  { the menus' ticks follow on either page; the boxes are on the second }
  FOR row := 1 TO rowsOn DO
    BEGIN
      now := BoxChosen (row);
      IF now <> tickLit[row] THEN
        BEGIN
          FOR i := 1 TO nSpeeds DO TickMenu (row, i, i = now);
          tickLit[row] := now;
        END;
    END;
  IF whichPg = 2 THEN
  FOR row := 1 TO rowsOn DO
    BEGIN
      now := BoxChosen (row);
      IF all THEN
        BEGIN
          RowLabel (row, s);
          MoveTo (leftEdge, speedBox[row, 1].bottom - 5);
          DrawString (s);
          FOR i := 1 TO nSpeeds DO
            BEGIN
              r := speedBox[row, i];
              EraseRect (r);
              FrameRect (r);
              MoveTo ((r.left + r.right - StringWidth (speedNam[i])) DIV 2, r.bottom - 5);
              DrawString (speedNam[i]);
            END;
          boxLit[row] := 0;
        END;
      IF now <> boxLit[row] THEN
        BEGIN
          FOR i := 1 TO nSpeeds DO
            IF (i = now) OR (i = boxLit[row]) THEN
              BEGIN
                r := speedBox[row, i];
                InsetRect (r, 1, 1);
                InvertRect (r);
              END;
          boxLit[row] := now;
        END;
    END;
  IF all AND (rowsOn > 1) AND (whichPg = 2) THEN
    BEGIN
      RowLabel (4, s);
      MoveTo (leftEdge, presetBx[1].bottom - 5);
      DrawString (s);
      FOR i := 1 TO 2 DO
        BEGIN
          r := presetBx[i];
          EraseRect (r);
          FrameRect (r);
          MoveTo ((r.left + r.right - StringWidth (presetNm[i])) DIV 2, r.bottom - 5);
          DrawString (presetNm[i]);
        END;
    END;
END;

{ a bar in three parts: black, grey, white. The memory's: what Lisa OS holds, this tool's data, the rest that
  programs can have. The disk's: used, and free }
PROCEDURE DrawBar (which: INTEGER; all: BOOLEAN);
VAR r, part: Rect;
    whole, one, two: LONGINT;
    wide, x1, x2: INTEGER;
BEGIN
  IF barY[which] > 0 THEN
    BEGIN
      whole := 0;
      one := 0;
      two := 0;
      IF which = 1 THEN
        BEGIN
          IF (memAll > 0) AND (memProg >= 0) AND (memProg <= memAll) THEN
            BEGIN
              whole := memAll;
              one := memAll - memProg;
              two := memMine;
            END;
        END
      ELSE IF diskOk THEN
        BEGIN
          whole := diskInfo.fs_size;
          one := whole - diskInfo.freecount;
        END;
      SetRect (r, valueAt, barY[which], winWidth - 14, barY[which] + barHigh);
      wide := r.right - r.left - 2;
      x1 := 0;
      x2 := 0;
      IF whole > 0 THEN
        BEGIN
          { the least that is there shows as a line }
          x1 := (one * wide + whole - 1) DIV whole;
          IF x1 > wide THEN x1 := wide;
          x2 := x1 + (two * wide) DIV whole;
          IF (two > 0) AND (x2 = x1) THEN x2 := x1 + 1;
          IF x2 > wide THEN x2 := wide;
        END
      ELSE x1 := -1;
      IF all OR (x1 <> barOne[which]) OR (x2 <> barTwo[which]) THEN
        BEGIN
          IF whole > 0 THEN
            BEGIN
              FrameRect (r);
              InsetRect (r, 1, 1);
              part := r;
              part.right := r.left + x1;
              FillRect (part, black);
              part.left := part.right;
              part.right := r.left + x2;
              FillRect (part, gray);
              part.left := part.right;
              part.right := r.right;
              FillRect (part, white);
            END
          ELSE EraseRect (r);
          barOne[which] := x1;
          barTwo[which] := x2;
        END;
    END;
END;

PROCEDURE DrawAll (all: BOOLEAN);
VAR i, y, cut, j: INTEGER;
    s, t: LineStr;
    r: Rect;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      IF all THEN EraseRect (myWindow^.portRect);
      IF whichPg = 1 THEN
        BEGIN
          { the memory at every look; the programs and the disk at every third, which is every third second }
          AskMem;
          IF all OR (looks MOD 3 = 0) THEN
            BEGIN
              ScanProg;
              AskDisk;
            END;
          looks := looks + 1;
          IF looks > 30000 THEN looks := 1;
        END;
      FOR i := 1 TO nLines DO
        IF rowY[i] >= 0 THEN
          BEGIN
            y := rowY[i];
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
                { a bar in the text: what follows it starts at the second column }
                cut := 0;
                FOR j := 1 TO LENGTH (s) DO
                  IF (cut = 0) AND (s[j] = '|') THEN cut := j;
                IF cut = 0 THEN
                  BEGIN
                    MoveTo (valueAt, y + lineBase);
                    DrawString (s);
                  END
                ELSE
                  BEGIN
                    t := COPY (s, 1, cut - 1);
                    MoveTo (valueAt, y + lineBase);
                    DrawString (t);
                    t := COPY (s, cut + 1, LENGTH (s) - cut);
                    MoveTo (tabAt, y + lineBase);
                    DrawString (t);
                  END;
                shown[i] := s;
              END;
          END;
      IF whichPg = 1 THEN
        BEGIN
          DrawBar (1, all);
          DrawBar (2, all);
        END;
      DrawBoxes (all);
      lastSecs := Reg2 (regSecs);
    END;
END;

PROCEDURE PutRow (id: INTEGER; VAR y: INTEGER);
BEGIN
  rowY[id] := y;
  y := y + lineHigh;
END;

{ the sizes that follow from the window's font, and the window's own size }
PROCEDURE Measure;
VAR info: FontInfo;
    i, row, x, y, wide: INTEGER;
    s: LineStr;
BEGIN
  SetPort (myWindow);
  GetFontInfo (info);
  lineBase := info.ascent + 1;
  lineHigh := info.ascent + info.descent + info.leading + 3;
  boxesAt := valueAt;
  FOR row := 1 TO 4 DO
    BEGIN
      RowLabel (row, s);
      wide := leftEdge + StringWidth (s) + 10;
      IF wide > boxesAt THEN boxesAt := wide;
    END;
  FOR i := 1 TO nLines DO rowY[i] := -1;
  barY[1] := 0;
  barY[2] := 0;
  y := 6;
  IF whichPg = 1 THEN
    BEGIN
      PutRow (1, y);
      PutRow (9, y);
      PutRow (5, y);
      PutRow (6, y);
      y := y + 6;
      PutRow (3, y);
      IF there THEN
        BEGIN
          barY[1] := y + 1;
          y := y + barHigh + 4;
        END;
      PutRow (10, y);
      y := y + 6;
      FOR i := 1 TO maxProg DO PutRow (firstPrg + i - 1, y);
      y := y + 6;
      PutRow (11, y);
      barY[2] := y + 1;
      y := y + barHigh + 4;
      PutRow (12, y);
      winHigh := y + 6;
    END
  ELSE
    BEGIN
      PutRow (2, y);
      PutRow (7, y);
      PutRow (8, y);
      y := y + 8;
    END;
  IF whichPg = 2 THEN
  FOR row := 1 TO rowsOn DO
    BEGIN
      x := boxesAt;
      FOR i := 1 TO nSpeeds DO
        BEGIN
          wide := StringWidth (speedNam[i]) + 20;
          SetRect (speedBox[row, i], x, y, x + wide, y + lineHigh + 6);
          x := x + wide + 8;
        END;
      y := y + lineHigh + 6 + 6;
    END;
  IF (rowsOn > 1) AND (whichPg = 2) THEN
    BEGIN
      x := boxesAt;
      FOR i := 1 TO 2 DO
        BEGIN
          wide := StringWidth (presetNm[i]) + 20;
          SetRect (presetBx[i], x, y + 4, x + wide, y + 4 + lineHigh + 6);
          x := x + wide + 8;
        END;
      y := y + 4 + lineHigh + 6 + 6;
    END;
  IF whichPg = 2 THEN winHigh := y + 4;
END;

{ the other page: the window takes that page's height }
PROCEDURE SetPage (n: INTEGER);
BEGIN
  IF (n <> whichPg) AND (n >= 1) AND (n <= 2) AND (rowsOn > 0) AND (myWindow <> NIL) THEN
    BEGIN
      whichPg := n;
      CheckItem (viewMenu, 1, n = 1);
      CheckItem (viewMenu, 2, n = 2);
      SetPort (myWindow);
      Measure;
      FolderSize (myWindow, winWidth, winHigh, FALSE);
      DrawAll (TRUE);
    END;
END;

{ ---------------- the speeds ---------------- }

{ one row's choice to the machine, which takes it between two of its own steps: a moment }
PROCEDURE AskPace (row, which: INTEGER);
VAR tries: LONGINT;
    old: INTEGER;
BEGIN
  IF (row >= 1) AND (row <= rowsOn) AND (which >= 1) AND (which <= nSpeeds) THEN
    BEGIN
      { bit 15 with the register's number: write it }
      old := A68Call (rowReg[row] - 32767 - 1, speedVal[which]);
      tries := 0;
      REPEAT
        tries := tries + 1;
      UNTIL (Reg (rowReg[row]) = speedVal[which]) OR (tries > 30000);
    END;
END;

PROCEDURE SetPace (row, which: INTEGER);
BEGIN
  AskPace (row, which);
  DrawAll (FALSE);
END;

{ all three: 1 an original Lisa's, nSpeeds the fastest }
PROCEDURE SetAll (which: INTEGER);
VAR row: INTEGER;
BEGIN
  FOR row := 1 TO rowsOn DO AskPace (row, which);
  DrawAll (FALSE);
END;

{ a row's next choice, round and round }
PROCEDURE NextPace (row: INTEGER);
VAR now: INTEGER;
BEGIN
  IF row <= rowsOn THEN
    BEGIN
      now := BoxChosen (row) + 1;
      IF now > nSpeeds THEN now := 1;
      SetPace (row, now);
    END;
END;

{ ---------------- colour ---------------- }

{ the menu's tick, as the machine says it is }
PROCEDURE TickColour;
VAR now: INTEGER;
BEGIN
  IF colourHas THEN
    BEGIN
      now := Reg (regColOn);
      IF now <> colourNow THEN
        BEGIN
          CheckItem (colourMenu, 1, now = 1);
          CheckItem (colourMenu, 2, now = 2);
          colourNow := now;
        END;
    END;
END;

{ 1 in colour, 0 black and white }
PROCEDURE SetColour (on: INTEGER);
VAR old: INTEGER;
BEGIN
  IF colourHas THEN
    BEGIN
      old := A68Call (regColOn - 32767 - 1, on);
      TickColour;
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
  StartMenu (viewMenu, viewId, 'Show');
  PutKeyed (viewMenu, 'This Lisa', 'L');
  PutKeyed (viewMenu, 'The Speeds', 'S');
  EndMenu (viewMenu);
  CheckItem (viewMenu, 1, TRUE);
  StartMenu (speedMenu, speedId, 'Speed');
  PutKeyed (speedMenu, 'A Lisa''s own speed, 5 MHz', '1');
  PutKeyed (speedMenu, '2 times a Lisa''s', '2');
  PutKeyed (speedMenu, '4 times a Lisa''s', '4');
  PutKeyed (speedMenu, '8 times a Lisa''s', '8');
  PutKeyed (speedMenu, 'As fast as it goes', 'F');
  IF rowsOn > 1 THEN
    BEGIN
      PutKeyed (speedMenu, 'All three as an original Lisa', 'O');
      PutKeyed (speedMenu, 'All three as fast as they go', 'A');
    END;
  EndMenu (speedMenu);
  StartMenu (ramMenu, ramId, 'Memory');
  PutBytes (ramMenu, 'A Lisa''s own memory', TRUE);
  PutBytes (ramMenu, '2 times as fast', TRUE);
  PutBytes (ramMenu, '4 times as fast', TRUE);
  PutBytes (ramMenu, '8 times as fast', TRUE);
  PutBytes (ramMenu, 'As fast as the processor', TRUE);
  EndMenu (ramMenu);
  StartMenu (diskMenu, diskId, 'ProFile');
  PutBytes (diskMenu, 'A ProFile''s own pace', TRUE);
  PutBytes (diskMenu, '2 times as fast', TRUE);
  PutBytes (diskMenu, '4 times as fast', TRUE);
  PutBytes (diskMenu, '8 times as fast', TRUE);
  PutBytes (diskMenu, 'No waiting for the drive', TRUE);
  EndMenu (diskMenu);
  IF colourHas THEN
    BEGIN
      StartMenu (colourMenu, colourId, 'Colour');
      PutKeyed (colourMenu, 'In Colour', 'C');
      PutKeyed (colourMenu, 'Black and White', 'B');
      EndMenu (colourMenu);
    END;
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  IF rowsOn > 0 THEN
    BEGIN
      InsertMenu (viewMenu, 0);
      InsertMenu (speedMenu, 0);
    END;
  IF rowsOn > 1 THEN
    BEGIN
      InsertMenu (ramMenu, 0);
      InsertMenu (diskMenu, 0);
    END;
  IF colourHas THEN
    BEGIN
      InsertMenu (colourMenu, 0);
      TickColour;
    END;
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
  ELSE IF menu = speedId THEN
    BEGIN
      IF item <= nSpeeds THEN SetPace (1, item)
      ELSE IF item = nSpeeds + 1 THEN SetAll (1)
      ELSE SetAll (nSpeeds);
    END
  ELSE IF menu = ramId THEN SetPace (2, item)
  ELSE IF menu = diskId THEN SetPace (3, item)
  ELSE IF menu = viewId THEN SetPage (item)
  ELSE IF menu = colourId THEN SetColour (2 - item);
  HiliteMenu (0);
END;

{ ---------------- events ---------------- }

PROCEDURE DoClick (pt: Point);
VAR i, row, hit, hitRow: INTEGER;
BEGIN
  hit := 0;
  hitRow := 0;
  IF whichPg = 2 THEN
  FOR row := 1 TO rowsOn DO
    FOR i := 1 TO nSpeeds DO
      IF PtInRect (pt, speedBox[row, i]) THEN
        BEGIN
          hit := i;
          hitRow := row;
        END;
  IF hit <> 0 THEN SetPace (hitRow, hit)
  ELSE IF (rowsOn > 1) AND (whichPg = 2) THEN
    BEGIN
      IF PtInRect (pt, presetBx[1]) THEN SetAll (1)
      ELSE IF PtInRect (pt, presetBx[2]) THEN SetAll (nSpeeds);
    END;
END;

{ 1 2 4 8 F: the processor; M and D: the memory's and the ProFile's next choice; O: all three as an }
{ original Lisa; A: all three the fastest; L and S: the page with this Lisa, the page with the speeds; }
{ C: colour on or off }
PROCEDURE DoKey (c: CHAR);
BEGIN
  IF ((c = 'c') OR (c = 'C')) AND colourHas THEN
    BEGIN
      TickColour;
      IF colourNow = 1 THEN SetColour (0) ELSE SetColour (1);
    END
  ELSE IF (c = 'l') OR (c = 'L') THEN SetPage (1)
  ELSE IF (c = 's') OR (c = 'S') THEN SetPage (2)
  ELSE IF c = '1' THEN SetPace (1, 1)
  ELSE IF c = '2' THEN SetPace (1, 2)
  ELSE IF c = '4' THEN SetPace (1, 3)
  ELSE IF c = '8' THEN SetPace (1, 4)
  ELSE IF (c = 'f') OR (c = 'F') THEN SetPace (1, 5)
  ELSE IF rowsOn > 1 THEN
    BEGIN
      IF (c = 'm') OR (c = 'M') THEN NextPace (2)
      ELSE IF (c = 'd') OR (c = 'D') THEN NextPace (3)
      ELSE IF (c = 'o') OR (c = 'O') THEN SetAll (1)
      ELSE IF (c = 'a') OR (c = 'A') THEN SetAll (nSpeeds);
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
      IF myWindow <> NIL THEN
        BEGIN
          { with the Apple key, the menu item that shows this key; a key alone is the tool's own }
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
  FOR i := 1 TO nRows DO boxLit[i] := 0;
  FOR i := 1 TO nRows DO tickLit[i] := -1;
  whichPg := 1;
  looks := 0;
  progTop := 0;
  memAll := 0;
  memProg := -1;
  memMine := 0;
  diskOk := FALSE;
  diskErr := 0;
  FOR i := 1 TO maxProg DO progStr[i] := '';
  FOR i := 1 TO 2 DO
    BEGIN
      barY[i] := 0;
      barOne[i] := 0;
      barTwo[i] := 0;
    END;
  rowReg[1] := regWanted;
  rowReg[2] := regRamSp;
  rowReg[3] := regDiskSp;
  there := A68There = 1;
  IF NOT there THEN rowsOn := 0
  ELSE IF Reg (regLevel) >= 4 THEN rowsOn := nRows ELSE rowsOn := 1;
  colourHas := FALSE;
  IF there THEN
    IF Reg (regLevel) >= 11 THEN colourHas := Reg (regColOn) <> 0;
  colourNow := 0;
  presetNm[1] := 'An original Lisa';
  presetNm[2] := 'Fastest';
  boxesAt := valueAt;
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
