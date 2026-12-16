{ SPDX-License-Identifier: MPL-2.0                                                                     }
{                                                                                                      }
{ a68term.pas - Aurora68 Terminal, for the Lisa Office System (the Lisa name: A68/TERM.TEXT): a window of}
{ 24 lines of 80 characters with a command line of its own: telnet with a BBS's colours, ping and ping6,}
{ lookup and the network's addresses in a line. Until 16 December 2026 this was Aurora68 Network       }
{ (tools/lisa/a68net, whose history is below); the network's settings are that tool's now.             }
{                                                                                                      }
{ Backstory. 14 December 2026: the owner asked for "a basic TCP stack based on Riptide working in this }
{ system, telnet, ping etc." Riptide runs as a network card's own program on the Pi's ARM              }
{ (emu68/src/lisa/lisacard.h), and this window was first that card's terminal: every command and word  }
{ came from the card. 15 December 2026: the owner asked for a standard way for Lisa programs to use    }
{ TCP/IP (Riptide's docs/LISATCP.md), and then that the kernel carry it and that this tool's ping and  }
{ telnet move onto it. So the commands are now this program's own, written in Pascal on the LisaTCP    }
{ unit (tools/lisa/lisatcp): the card is a provider any number of Lisa programs share, and this is one }
{ of them, the way a program for a real or an FPGA Lisa with another card would be written. ping6      }
{ pings over IPv6 only.                                                                                }
{ The same day, for the owner's SLIP to "a linux machine with serial interface": the serial command    }
{ (and Network's Serial Line Settings, which puts it on the command line to be edited) keeps the       }
{ settings of LisaTCP's serial line in the file LisaTCP.slip beside LisaTCP.n68, and starts the        }
{ network again with them; see the LisaTCP unit, LtSlRead.                                             }
{                                                                                                      }
{ The screen is a glass teletype in the Lisa's 15-pitch type: return, line feed, backspace, tab and    }
{ form feed (clear) are obeyed, printable characters are shown, the rest is dropped; a telnet server's }
{ option offers are answered as a plain terminal's. A Lisa has no                                      }
{ Control key: in a telnet session the Apple key with a letter sends that control character. Apple-    }
{ period stops a ping or a lookup and ends a telnet session. The network is looked after while this    }
{ window is the active one; NetWait sleeps between looks, so other processes run.                      }
{                                                                                                      }
{ 16 December 2026: the owner reached a BBS and wrote "Going to need ASCII colours in the terminal for }
{ BBS support" and "Command history also". A telnet session now obeys the ANSI escape sequences BBSes  }
{ send (ECMA-48 as the PC's ANSI.SYS and VT100 took it up): colours, the sixteen and xterm's 256,      }
{ bold and reverse (SGR), the cursor moved and placed, the screen and the line erased, the cursor's    }
{ place saved, restored and reported. It says it is an ANSI terminal of 80 by 24 (telnet's TTYPE and   }
{ NAWS options, RFC 1091 and RFC 1073). The colours are the colour plane's (docs/28, section 58), set  }
{ the way the Clock sets them: a pair, the cells' rectangle painted, the pair again, erased, the text  }
{ drawn, black on white again. A cell given no colour is black on white as before; one given a colour  }
{ takes a BBS's defaults for the rest, light grey on black. On a Lisa without the plane the text is    }
{ shown without colour. The PC's line-drawing characters (code page 437) become + - | and #. On the    }
{ command line the numeric pad's up and down arrows (a PC keyboard's arrows on the Pi) bring back the  }
{ last eight commands; in a session the four arrows are sent as a VT100's.                             }
{                                                                                                      }
{ Later the same day the owner's photograph showed the desktop's "The Aurora68 Network tool is having  }
{ technical difficulties displaying" over the new window, empty. The network was started inside the    }
{ desktop's open request, before the tool went back to its events; on the Pi the card's first start    }
{ can take seconds, and the desktop waits only so long for a window to be drawn. The window is now     }
{ drawn and the request answered first; the network is started on the next turn of the main loop.      }
{                                                                                                      }
{ The owner's next photograph showed the same alert, and again after typing info. Answering the open   }
{ request is not the window drawn: the desktop sends the window's update afterwards, and the next turn }
{ of the loop came before it, so the update waited behind the network's start as before. The network   }
{ is now started (StartLate) only after that update has been answered, or after yieldMax turns given   }
{ to the others; info, a command that finds the network down and Start Again wait their turn the same  }
{ way, a few turns to the others first, and never start the network inside an event.                   }
{                                                                                                      }
{ Lisa Pascal reads the first eight characters of a name: every name here differs within them.         }
{ Built on the Workshop by tools/lisa/lisa-a68tools.sh. What a tool owes the desktop is as in          }
{ a68info.pas.                                                                                         }
{                                                                                                      }
{ 16 December 2026, the split. The owner: "perhaps it needs to be a tool that just shows the IP address}
{ details from DHCP or allow static assignment and device, SLIP or Aurora NIC and another app for the  }
{ terminal interactivity?", then "Build the split". Aurora68 Network (tool 71) became the settings and }
{ the status; this is the terminal, tool 74, with everything above but the serial command and Network's}
{ Serial Line Settings, which are Aurora68 Network's now. It is a LisaTCP program of its own, beside that}
{ one; the address it uses is whatever Network set for every program.                                  }
{                                                                                                      }
{ 16 December 2026, the evening. The owner's photograph of a BBS (its banner of blocks drawn in #) and }
{ "Terminal works, might need some serious work to be fully functional with something like a telnet    }
{ BBS". The PC's characters above 127 (code page 437) are now drawn, not replaced: the blocks, the half}
{ blocks and the three shades as rectangles and patterns, the single and double lines and corners as   }
{ lines from the cell's middle (boxTab says which arms each has), the accented letters and the Greek   }
{ as their plain letters (pcTab). A VT100's line drawing (ESC ( 0) is drawn the same way. Added from   }
{ ECMA-48 and the VT100: the scrolling region (ESC [ r), lines and characters inserted and deleted     }
{ (L M @ P), characters erased (X), the region scrolled (S T), next and previous line (E F), index,    }
{ reverse index and next line (ESC D, M, E), a full reset (ESC c), the device attributes asked (ESC [ c)}
{ and xterm's colours given as red, green and blue (38;2 and 48;2, the nearest of the 256). Telnet's   }
{ binary option (RFC 856) is taken both ways, so a BBS's eight-bit characters come through as sent.    }
{ The owner's next photograph showed the banner drawn and the text the BBS gave no colour of its own   }
{ black on white inside its black boxes. A PC's ANSI screen is light grey on black until told          }
{ otherwise, and BBSes draw for that: from the far end's first ESC [ sequence (bbsDark) the whole      }
{ window is black and a cell with no colour light grey on it, until the session ends.                  }
{                                                                                                      }
{ 16 December 2026, the night. The owner asked whether an open source client had ANSI's codes to be    }
{ duplicated from, then "Yea port it all". iTerm2 and SyncTERM are GPL and were only read; what is     }
{ ported here is the behaviour of libvterm (Copyright (c) 2008 Paul Evans, MIT licence) and st         }
{ (suckless.org, MIT/X Consortium licence, (c) 2014-2022 Hiltjo Posthuma and others), written again in }
{ Lisa Pascal. The parser now passes over strings (ESC ] OSC, ESC P DCS, ESC X, ESC ^, ESC _) to their }
{ BEL or ESC \, tells a private mark (? >) from an intermediate, obeys controls met inside a sequence  }
{ and ends one at CAN or SUB. Modes (ESC [ h and l): insert (4), new line (20), the cursor keys (?1:   }
{ the arrows send ESC O), origin (?6), wrap (?7), the cursor shown (?25) and the alternate screen      }
{ (?47, ?1047, ?1049), which is cleared on the way in and out: the screen under it is not kept, there  }
{ is no room among the globals for another 7.5 KB. Tab stops set, cleared and moved to (ESC H, ESC [   }
{ g, I, Z); the last character repeated (ESC [ b); ESC # 8. Reports: the terminal well (5 n), the      }
{ second device attributes (> c), the window's size (18 t); ESC 7 and 8 keep the colours, attributes   }
{ and characters too. SGR's underline, blink, concealed, struck through and dim; reverse is the cells  }
{ inverted on a Lisa without the colour plane. Blinking text blinks, half a second shown and half      }
{ hidden, unless the Screen menu's Blink Means Bright (iCE) is chosen: many BBS drawings use blink for }
{ the sixteen grounds. Code page 437's characters below 32 are drawn (the faces, the suits, the        }
{ triangles, the arrows, the house). The Screen menu's UTF-8 Characters reads the far end's bytes as   }
{ UTF-8: Latin-1 as plain letters, lines and blocks as code page 437's, wide characters as two         }
{ question marks. The last 40 lines to leave the top are kept (9.6 KB, without their attributes):      }
{ Apple and the up or down arrow, or the Screen menu, look back, and a key typed brings the screen     }
{ back. Backspace Sends DEL is in the Screen menu; in telnet's binary mode Return sends CR alone.      }
{                                                                                                      }
{ Tested on the host only: bbstest.py beside this file is a telnet BBS that sends every sequence above }
{ and checks the answers, and termmodel.py translates this program into Python so that bbstest.py      }
{ --selftest runs a whole session against this very code (docs/28-lisa.md section 80).                 }
{                                                                                                      }
{ 16 December 2026, later. The owner: "opening the terminal on a Pi I get 'Just a moment, please' and  }
{ it never opens". Two limits had been passed. The code, one segment, had grown to 38,710 bytes, and   }
{ Lisa OS's loader keeps a code segment's size in a signed 16-bit field: the program never ran a line. }
{ The drawing and the far end's sequences are now a second segment, TmTwo. And the globals had reached }
{ 27,038 bytes, with LisaTCP's 5,782 past the 32 KB that A5's 16-bit offsets reach: the heap, an       }
{ unpacked array of CHAR at two bytes each, is an array of INTEGER now, half the size. lisa-lpcc.sh    }
{ refuses a program past either limit (docs/28-lisa.md section 81).                                    }
{                                                                                                      }
{ 16 December 2026, later still. The owner: "Start zmodem". ZMODEM (Chuck Forsberg's description,      }
{ 1988) receives files by itself when a BBS or sz offers them and sends one from the Transfer menu,    }
{ with 16- and 32-bit checks worked out in zcrc.asm (Lisa Pascal has no exclusive or). A status line   }
{ under the screen shows the transfer and asks for the Lisa file to send. bbstest.py sends and         }
{ receives files with it, and lrzsz's sz and rz were tried against it too (docs/28-lisa.md section     }
{ 83).                                                                                                 }

PROGRAM A68Term;

USES UnitStd, UnitHz, Storage,
     {$U SysCall.Obj} SysCall,
     {$U OBJECT/PSYSCALL.OBJ} PSysCall,
     QuickDraw, FontMgr, Events, Folders, Menus, WmlStd, WmlCrs, WmlGrow, WmlSb, AlertMgr, PMDecl, PMM,
     PrStdInfo, PrPublic, FilerComm, International,
     {$U A68/LTCP.OBJ} LisaTCP;

CONST
  heapSize  = 1500;       { the menus' texts and the window's regions: in words, 3,000 bytes (2,000 failed) }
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
  txMax     = 640;        { a piece of a file sent by ZMODEM with every byte escaped, and ZEOF }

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
  scrId     = 3;          { the Screen menu }
  bkLines   = 40;         { the lines kept above the screen, to be looked back at }
  bkBytes   = 3200;       { bkLines times nCols }
  blinkMs   = 500;        { blinking text: shown, then hidden, half a second each }
  atUnder   = 1;          { a cell's attributes (cellAt): underlined, blinking, concealed, struck through }
  atBlink   = 2;
  atHide    = 4;
  atStrike  = 8;
  atDim     = 16;         { in ansiAtt only: the pen's colour made darker }
  atRev     = 32;         { reverse, on a Lisa without the colour plane: the cells inverted }
  trId      = 4;          { the Transfer menu }
  { ZMODEM (section ZMODEM, below): the bytes that make its frames, the frames' types, the ends of pieces }
  zBufMax   = 1100;       { a piece of a file received or sent: ZMODEM's are 1024 bytes at most }
  zPiece    = 256;        { the pieces this end sends: escaped, they fit in txBuf }
  zRoom     = 580;        { what one may take in txBuf: the piece escaped, its end and check, ZEOF }
  zWaitMs   = 10000;      { an answer waited for this long is asked for again, five times }
  zRxFlags  = 587202560;  { ZRINIT's ZF0 in byte 3: CANFDX + CANOVIO + CANFC32 (35); no buffer size }
  zkPad     = 42;   zkDle     = 24;   zkBin     = 65;   zkHex     = 66;   zkBin32   = 67;
  zfRqInit  = 0;    zfRInit   = 1;    zfSInit   = 2;    zfAck     = 3;    zfFile    = 4;    zfSkip    = 5;
  zfNak     = 6;    zfAbort   = 7;    zfFin     = 8;    zfRPos    = 9;    zfData    = 10;   zfEof     = 11;
  zfFErr    = 12;
  zeCrcE    = 104;  zeCrcG    = 105;  zeCrcQ    = 106;  zeCrcW    = 107;
  ziHunt    = 0;    ziPad     = 1;    ziPadDle  = 2;    ziBin     = 3;    ziHex     = 4;    ziData    = 5;
  zsInit    = 1;    zsFile    = 2;    zsData    = 3;    zsEof     = 4;    zsFin     = 5;

TYPE
  LineStr  = STRING[100];
  ByteRun  = PACKED ARRAY [0..menuRoom] OF CHAR;
  RunPtr   = ^ByteRun;

VAR
  asideName: Str255;      { the title File/Print's Set Aside names }
  myHeap    : ARRAY [0..heapSize] OF INTEGER;    { not CHAR: an unpacked CHAR takes two bytes too }
  scr       : PACKED ARRAY [0..scrBytes] OF CHAR;
  { each cell's colours: 0 none, 1 to 16 ANSI's colours 0 to 15, 17 to 255 xterm's (ANSI, above) }
  cellFg    : PACKED ARRAY [0..scrBytes] OF CHAR;
  cellBg    : PACKED ARRAY [0..scrBytes] OF CHAR;
  cellAt    : PACKED ARRAY [0..scrBytes] OF CHAR;    { the cell's attributes, at... added }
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
  escMark   : INTEGER;    { ESC [ and a private mark: ? > = or <, or 0 }
  escMid    : INTEGER;    { an intermediate byte, 32 to 47, or 0 }
  scrTop    : INTEGER;    { the scrolling region, rows scrTop to scrBot (ESC [ r) }
  scrBot    : INTEGER;
  decGfx    : BOOLEAN;    { ESC ( 0: the VT100's line drawing characters in place of ` to ~ }
  shade     : ARRAY [1..3] OF Pattern;    { code page 437's light, medium and dark shades }
  boxTab    : STRING[160];  { 179 to 218: four digits each, the arms up, down, left, right: 0, 1 or 2 lines }
  pcTab     : STRING[80];   { 128 to 175 and 224 to 255 as plain characters }
  bbsDark   : BOOLEAN;    { a session has sent ANSI: no colour is light grey on black, as on a PC }
  glyOn     : BOOLEAN;    { the glyph being drawn is in colour: glyFg and glyBg }
  glyFg     : INTEGER;
  glyBg     : INTEGER;
  ansiAtt   : INTEGER;    { underline, blink, concealed, struck through, dim as the far end set them }
  penAt     : INTEGER;    { the attributes the next character is given }
  lastCh    : INTEGER;    { the last character put, for ESC [ b }
  g1Gfx     : BOOLEAN;    { ESC ) 0: G1 is the line drawing set }
  shiftOut  : BOOLEAN;    { SO: G1 in use until SI }
  insMode   : BOOLEAN;    { ESC [ 4 h: characters inserted }
  newLnMode : BOOLEAN;    { ESC [ 20 h: a line feed returns too, and Return sends CR LF }
  curKeys   : BOOLEAN;    { ESC [ ? 1 h: the arrows send ESC O }
  orgMode   : BOOLEAN;    { ESC [ ? 6 h: rows counted from the scrolling region's top }
  autoWrap  : BOOLEAN;    { ESC [ ? 7 h: a full line goes on on the next }
  curShow   : BOOLEAN;    { ESC [ ? 25 h: the cursor shown }
  altOn     : BOOLEAN;    { ESC [ ? 1049 h: the alternate screen, cleared, the other not kept }
  tabStop   : PACKED ARRAY [0..79] OF BOOLEAN;
  saveFg    : INTEGER;    { ESC 7: the colours, attributes and characters with the cursor's place }
  saveBg    : INTEGER;
  saveAtt   : INTEGER;
  saveBold  : BOOLEAN;
  saveRev   : BOOLEAN;
  saveGfx   : BOOLEAN;
  rowBlink  : PACKED ARRAY [0..lastRow] OF BOOLEAN;  { the row, as last drawn, has blinking cells }
  blinkOff  : BOOLEAN;    { the blink's hidden half }
  blinkNext : LONGINT;    { the machine's milliseconds at which it turns }
  iceCol    : BOOLEAN;    { the Screen menu: blinking makes the ground bright instead (iCE colours) }
  utfOn     : BOOLEAN;    { the Screen menu: the far end's bytes are UTF-8, not code page 437 }
  utfNeed   : INTEGER;    { the bytes still to come of a UTF-8 character }
  utfVal    : LONGINT;
  utfBox    : STRING[160];  { U+2500 to U+259F as code page 437 (UtfChar) }
  latTab    : STRING[96];   { U+00A0 to U+00FF as plain characters }
  bsDel     : BOOLEAN;    { the Screen menu: Backspace sends DEL }
  telBin    : BOOLEAN;    { telnet's binary option is on from this end: Return is CR alone }
  bkText    : PACKED ARRAY [0..bkBytes] OF CHAR;    { the lines kept above the screen, a ring }
  bkFg      : PACKED ARRAY [0..bkBytes] OF CHAR;
  bkBg      : PACKED ARRAY [0..bkBytes] OF CHAR;
  bkHead    : INTEGER;    { the ring's place for the next line }
  bkCount   : INTEGER;    { the lines kept }
  bkView    : INTEGER;    { the lines looked back; 0: the screen as it is }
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
  scrMenu   : MenuInfo;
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
  telBinIn  : BOOLEAN;    { the far end sends in telnet's binary: its CR is not followed by a NUL }
  crBefore  : BOOLEAN;    { the far end's last byte was a CR }
  trMenu    : MenuInfo;
  stText    : LineStr;    { the status line under the screen }
  stDirty   : BOOLEAN;
  { ZMODEM }
  zAuto     : BOOLEAN;    { Transfer, Receive Automatically: files the far end offers are taken at once }
  zAsk      : BOOLEAN;    { the status line asks for the name of a Lisa file to send }
  zHeld     : BOOLEAN;    { the status line holds an error the far end's repeated offers must not hide }
  zAskText  : STRING[63];
  zSpotted  : INTEGER;    { how much of a ZMODEM hex header's start has been seen in the plain text }
  zTail     : INTEGER;    { a transfer's last bytes still to be passed over }
  zMode     : INTEGER;    { 0 none, 1 receiving, 2 sending }
  zIn       : INTEGER;    { zi... }
  zEsc      : BOOLEAN;    { a ZDLE: the next byte is escaped }
  zCans     : INTEGER;    { CANs in a row: five end the transfer }
  zKind     : INTEGER;    { the header being read: 16 or 32 binary, 0 hex }
  zHdr      : ARRAY [0..4] OF INTEGER;    { its type and four bytes }
  zHLen     : INTEGER;    { its bytes so far, the check's among them }
  zNib      : INTEGER;    { a hex header: a byte's first digit, or -1 }
  zHexTail  : INTEGER;    { a hex header's CR and LF, still to come before a piece after it }
  zC16      : INTEGER;    { the check being worked out }
  zC32      : LONGINT;
  zUse32    : BOOLEAN;    { the pieces after the last binary header have 32-bit checks }
  zWhat     : INTEGER;    { the header the piece being read follows }
  zDLen     : INTEGER;    { the piece's bytes so far }
  zDEnd     : INTEGER;    { its end (zeCrcE to zeCrcW) once seen, then its check's bytes counted in zDChk }
  zDChk     : INTEGER;
  zBad      : BOOLEAN;    { the piece was too long or had a byte ZMODEM never escapes so }
  zBuf      : PACKED ARRAY [0..zBufMax] OF CHAR;
  zRef      : INTEGER;    { the Lisa file, or -1 }
  zName     : STRING[40]; { its name as shown }
  zPos      : LONGINT;    { receiving: the bytes written; sending: the next to send }
  zSize     : LONGINT;    { the file's length; -1: the far end did not say }
  zFiles    : INTEGER;    { the files received in this transfer }
  zSt       : INTEGER;    { sending: zs... }
  zRx32     : BOOLEAN;    { sending: the far end takes 32-bit checks (ZRINIT's CANFC32) }
  zEscAll   : BOOLEAN;    { sending: the far end wants every control escaped (ESCCTL) }
  zSkipped  : BOOLEAN;    { sending: the far end skipped the file }
  zLastT    : INTEGER;    { the last header sent that waits for an answer: its type and position }
  zLastP    : LONGINT;
  zTime     : LONGINT;    { the machine's milliseconds when the far end was last heard }
  zTries    : INTEGER;
  zStart    : LONGINT;    { when the file began, for its speed }
  zShown    : LONGINT;    { when the status line was last brought up to date }

FUNCTION A68Call (reg, value: INTEGER): INTEGER; EXTERNAL;
FUNCTION A68There: INTEGER; EXTERNAL;
FUNCTION ZCrc16 (crc, b: INTEGER): INTEGER; EXTERNAL;
FUNCTION ZCrc32 (crc: LONGINT; b: INTEGER): LONGINT; EXTERNAL;

PROCEDURE LastWishes (environPtr: P_env_blk; excepDataPtr: P_ex_data); FORWARD;
PROCEDURE AnsiReset; FORWARD;
PROCEDURE ZEnd (why: LineStr; cancel: BOOLEAN); FORWARD;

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
      cellAt[at + i] := CHR (0);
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

{ row src's cells copied to row dst }
PROCEDURE TmCopy (dst, src: INTEGER);
VAR i, a, b: INTEGER;
BEGIN
  a := Place (dst, 0);
  b := Place (src, 0);
  FOR i := 0 TO nCols - 1 DO
    BEGIN
      scr[a + i] := scr[b + i];
      cellFg[a + i] := cellFg[b + i];
      cellBg[a + i] := cellBg[b + i];
      cellAt[a + i] := cellAt[b + i];
    END;
  dirty[dst] := TRUE;
  anyDirty := TRUE;
END;

{ the screen's first row kept above it, the oldest line kept forgotten; while lines are looked back at
  (bkView), the view stays where it is }
PROCEDURE BkKeep;
VAR i, a, b: INTEGER;
BEGIN
  a := bkHead * nCols;
  b := Place (0, 0);
  FOR i := 0 TO nCols - 1 DO
    BEGIN
      bkText[a + i] := scr[b + i];
      bkFg[a + i] := cellFg[b + i];
      bkBg[a + i] := cellBg[b + i];
    END;
  bkHead := (bkHead + 1) MOD bkLines;
  IF bkCount < bkLines THEN bkCount := bkCount + 1;
  IF (bkView > 0) AND (bkView < bkCount) THEN bkView := bkView + 1;
END;

{ rows top to bot moved up one, bot emptied; the whole screen by turning the ring (topRow). With keep (a
  scroll, not a line deleted) a line leaving the screen's top is kept (BkKeep), but not on the alternate screen }
PROCEDURE TmUp (top, bot: INTEGER; keep: BOOLEAN);
VAR i: INTEGER;
BEGIN
  IF keep AND (top = 0) AND NOT altOn THEN BkKeep;
  IF (top = 0) AND (bot = lastRow) THEN
    BEGIN
      { the first row becomes the last, emptied: every row has moved }
      topRow := (topRow + 1) MOD nRows;
      WipeRow (lastRow);
      FOR i := 0 TO lastRow DO dirty[i] := TRUE;
    END
  ELSE
    BEGIN
      FOR i := top TO bot - 1 DO TmCopy (i, i + 1);
      WipeRow (bot);
    END;
END;

{ rows top to bot moved down one, top emptied }
PROCEDURE TmDown (top, bot: INTEGER);
VAR i: INTEGER;
BEGIN
  FOR i := bot DOWNTO top + 1 DO TmCopy (i, i - 1);
  WipeRow (top);
END;

PROCEDURE NewLine;
BEGIN
  IF curRow = scrBot THEN TmUp (scrTop, scrBot, TRUE)
  ELSE IF curRow < lastRow THEN curRow := curRow + 1;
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
      cellAt[at + i] := CHR (0);
    END;
  dirty[row] := TRUE;
  anyDirty := TRUE;
END;

{ characters inserted (k above 0) or deleted (k below 0) at the cursor, the rest of the line moved }
PROCEDURE TmChars (k: INTEGER);
VAR i, at, c0: INTEGER;
BEGIN
  c0 := curCol;
  IF (c0 < nCols) AND (k <> 0) THEN
    BEGIN
      at := Place (curRow, 0);
      IF k > 0 THEN
        BEGIN
          IF k > nCols - c0 THEN k := nCols - c0;
          FOR i := nCols - 1 DOWNTO c0 + k DO
            BEGIN
              scr[at + i] := scr[at + i - k];
              cellFg[at + i] := cellFg[at + i - k];
              cellBg[at + i] := cellBg[at + i - k];
              cellAt[at + i] := cellAt[at + i - k];
            END;
          AnsiWipe (curRow, c0, c0 + k - 1);
        END
      ELSE
        BEGIN
          k := -k;
          IF k > nCols - c0 THEN k := nCols - c0;
          FOR i := c0 TO nCols - 1 - k DO
            BEGIN
              scr[at + i] := scr[at + i + k];
              cellFg[at + i] := cellFg[at + i + k];
              cellBg[at + i] := cellBg[at + i + k];
              cellAt[at + i] := cellAt[at + i + k];
            END;
          AnsiWipe (curRow, nCols - k, nCols - 1);
        END;
    END;
END;

{ a character's code put at the cursor in the pen's colours and attributes: a printable one, or one that is
  drawn (TmCell). A full line goes on on the next (autoWrap), or its last cell is written again; with
  insMode the rest of the line moves right }
PROCEDURE TmPut (n: INTEGER);
VAR at: INTEGER;
BEGIN
  dirty[curRow] := TRUE;
  IF curCol >= nCols THEN
    IF autoWrap THEN
      BEGIN
        curCol := 0;
        NewLine;
      END
    ELSE curCol := nCols - 1;
  IF insMode THEN TmChars (1);
  at := Place (curRow, curCol);
  scr[at] := CHR (n);
  cellFg[at] := CHR (penFg);
  cellBg[at] := CHR (penBg);
  cellAt[at] := CHR (penAt);
  lastCh := n;
  curCol := curCol + 1;
  dirty[curRow] := TRUE;
  anyDirty := TRUE;
END;

{ return, line feed (and VT; with newLnMode a return too), backspace, the tab stops, form feed (clear), SO
  and SI (G1's characters and G0's); printable characters put; the rest dropped }
PROCEDURE TermOut (c: CHAR);
VAR n, i: INTEGER;
BEGIN
  n := ORD (c);
  dirty[curRow] := TRUE;        { the cursor leaves it }
  anyDirty := TRUE;
  IF n = 13 THEN curCol := 0
  ELSE IF (n = 10) OR (n = 11) THEN
    BEGIN
      IF newLnMode THEN curCol := 0;
      NewLine;
    END
  ELSE IF n = 8 THEN
    BEGIN
      IF curCol > nCols - 1 THEN curCol := nCols - 1;
      IF curCol > 0 THEN curCol := curCol - 1;
    END
  ELSE IF n = 12 THEN ClearScr
  ELSE IF n = 9 THEN
    BEGIN
      IF curCol < nCols - 1 THEN
        BEGIN
          i := curCol + 1;
          WHILE (i < nCols - 1) AND NOT tabStop[i] DO i := i + 1;
          curCol := i;
        END
      ELSE curCol := nCols - 1;
    END
  ELSE IF n = 14 THEN shiftOut := TRUE
  ELSE IF n = 15 THEN shiftOut := FALSE
  ELSE IF ((n >= 32) AND (n <= 126)) OR (n >= 128) THEN TmPut (n);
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

{ 16 December 2026: the drawing (PlaneOf to DrawAll) and the far end's sequences (AnsiPen to TelNow) are a
  segment of their own, TmTwo. Lisa OS's loader keeps a code segment's size in 16 bits, signed, and a
  program whose segment had grown to 38,710 bytes never started (docs/28-lisa.md section 81) }
{$S TmTwo}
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

{ the pair, before each drawing of a glyph in colour }
PROCEDURE GlyPen;
BEGIN
  IF glyOn THEN SetPair (glyFg, glyBg);
END;

PROCEDURE GlyBlock (x0, y0, x1, y1: INTEGER);
VAR r: Rect;
BEGIN
  SetRect (r, x0, y0, x1, y1);
  GlyPen;
  PaintRect (r);
END;

{ one arm of a line from the cell's middle (x0, y0) to its edge (x1, y1): kind 1 a line, 2 two }
PROCEDURE GlyArm (x0, y0, x1, y1, kind: INTEGER);
BEGIN
  IF kind = 1 THEN
    BEGIN
      GlyPen;
      MoveTo (x0, y0);
      LineTo (x1, y1);
    END
  ELSE IF kind = 2 THEN
    IF y0 = y1 THEN
      BEGIN
        GlyPen;
        MoveTo (x0, y0 - 1);
        LineTo (x1, y1 - 1);
        GlyPen;
        MoveTo (x0, y0 + 1);
        LineTo (x1, y1 + 1);
      END
    ELSE
      BEGIN
        GlyPen;
        MoveTo (x0 - 1, y0);
        LineTo (x1 - 1, y1);
        GlyPen;
        MoveTo (x0 + 1, y0);
        LineTo (x1 + 1, y1);
      END;
END;

{ a line in the glyph's colour }
PROCEDURE GlyLine (xa, ya, xb, yb: INTEGER);
BEGIN
  GlyPen;
  MoveTo (xa, ya);
  LineTo (xb, yb);
END;

{ code page 437's characters below 32, and 127, as small drawings in the cell x0, y0 to x1, y1: the faces,
  the suits, the bullet and the circle, the triangles, the arrows, the bar, the right angle, the house }
PROCEDURE TmLow (code, x0, y0, x1, y1: INTEGER);
VAR o: Rect;
    mx, my, hw, hh, d, k: INTEGER;
BEGIN
  mx := (x0 + x1) DIV 2;
  my := (y0 + y1) DIV 2;
  hw := (x1 - x0) DIV 2 - 1;          { half the width, less a margin }
  IF hw < 1 THEN hw := 1;
  hh := (y1 - y0) DIV 2 - 1;          { half the height, less a margin }
  IF hh < 2 THEN hh := 2;
  IF (code = 1) OR (code = 2) THEN
    BEGIN
      SetRect (o, x0, my - hw - 1, x1, my + hw + 1);
      GlyPen;
      IF code = 1 THEN FrameOval (o) ELSE PaintOval (o);
    END
  ELSE IF (code = 7) OR (code = 9) THEN
    BEGIN
      SetRect (o, mx - 2, my - 2, mx + 2, my + 2);
      GlyPen;
      IF code = 7 THEN PaintOval (o) ELSE FrameOval (o);
    END
  ELSE IF (code = 3) OR (code = 4) THEN
    BEGIN                             { the heart and the diamond: the lower half, a point down }
      FOR d := 0 TO hw DO GlyLine (mx - hw + d, my + d, mx + hw - d, my + d);
      IF code = 4 THEN
        BEGIN
          FOR d := 1 TO hw DO GlyLine (mx - hw + d, my - d, mx + hw - d, my - d);
        END
      ELSE
        BEGIN                         { the heart's two lobes }
          GlyLine (mx - hw, my - 1, mx + hw, my - 1);
          GlyLine (mx - hw + 1, my - 2, mx - 1, my - 2);
          GlyLine (mx + 1, my - 2, mx + hw - 1, my - 2);
        END;
    END
  ELSE IF code = 5 THEN
    BEGIN                             { the club: three leaves and a stem }
      GlyLine (mx - 1, my - hw - 1, mx + 1, my - hw - 1);
      GlyLine (mx - 1, my - hw, mx + 1, my - hw);
      GlyLine (mx - hw, my - 1, mx + hw, my - 1);
      GlyLine (mx - hw, my, mx + hw, my);
      GlyLine (mx, my, mx, my + hh);
      GlyLine (mx - 1, my + hh, mx + 1, my + hh);
    END
  ELSE IF code = 6 THEN
    BEGIN                             { the spade: a point up and a stem }
      FOR d := 0 TO hw DO GlyLine (mx - d, my - hw + d, mx + d, my - hw + d);
      GlyLine (mx - hw, my + 1, mx + hw, my + 1);
      GlyLine (mx, my + 1, mx, my + hh);
      GlyLine (mx - 1, my + hh, mx + 1, my + hh);
    END
  ELSE IF (code = 16) OR (code = 17) THEN
    BEGIN                             { the triangles pointing right and left }
      FOR d := -hh TO hh DO
        BEGIN
          k := ((x1 - x0 - 2) * (hh - ABS (d))) DIV hh;
          IF code = 16 THEN GlyLine (x0 + 1, my + d, x0 + 1 + k, my + d)
          ELSE GlyLine (x1 - 2 - k, my + d, x1 - 2, my + d);
        END;
    END
  ELSE IF (code = 30) OR (code = 31) THEN
    BEGIN                             { the triangles pointing up and down }
      FOR d := 0 TO hw + hw DO
        BEGIN
          k := d DIV 2;
          IF code = 30 THEN GlyLine (mx - k, my - hw + d, mx + k, my - hw + d)
          ELSE GlyLine (mx - k, my + hw - d, mx + k, my + hw - d);
        END;
    END
  ELSE IF (code = 18) OR (code = 23) OR (code = 24) OR (code = 25) THEN
    BEGIN                             { the arrows up, down and both, and both on a line }
      GlyLine (mx, y0 + 1, mx, y1 - 2);
      IF code <> 25 THEN
        BEGIN
          GlyLine (mx - 2, y0 + 3, mx, y0 + 1);
          GlyLine (mx + 2, y0 + 3, mx, y0 + 1);
        END;
      IF code <> 24 THEN
        BEGIN
          GlyLine (mx - 2, y1 - 4, mx, y1 - 2);
          GlyLine (mx + 2, y1 - 4, mx, y1 - 2);
        END;
      IF code = 23 THEN GlyLine (mx - 2, y1 - 1, mx + 2, y1 - 1);
    END
  ELSE IF (code = 26) OR (code = 27) OR (code = 29) THEN
    BEGIN                             { the arrows right, left and both }
      GlyLine (x0, my, x1 - 1, my);
      IF code <> 27 THEN
        BEGIN
          GlyLine (x1 - 3, my - 2, x1 - 1, my);
          GlyLine (x1 - 3, my + 2, x1 - 1, my);
        END;
      IF code <> 26 THEN
        BEGIN
          GlyLine (x0 + 2, my - 2, x0, my);
          GlyLine (x0 + 2, my + 2, x0, my);
        END;
    END
  ELSE IF code = 22 THEN
    BEGIN                             { the thick bar }
      SetRect (o, x0, my + 1, x1, my + hh DIV 2 + 2);
      GlyPen;
      PaintRect (o);
    END
  ELSE IF code = 28 THEN
    BEGIN                             { the right angle }
      GlyLine (x0 + 1, my - 1, x0 + 1, y1 - 2);
      GlyLine (x0 + 1, y1 - 2, x1 - 1, y1 - 2);
    END
  ELSE IF code = 127 THEN
    BEGIN                             { the house }
      GlyLine (x0, my, mx, y0 + 2);
      GlyLine (mx, y0 + 2, x1 - 1, my);
      GlyLine (x0, my, x0, y1 - 2);
      GlyLine (x1 - 1, my, x1 - 1, y1 - 2);
      GlyLine (x0, y1 - 2, x1 - 1, y1 - 2);
    END;
END;

{ a cell holding one of code page 437's drawn characters (PcChar): blocks, shades, lines; inCol: in the
  cell's colours, its ground first as DrawRow does it }
PROCEDURE TmCell (code, col, row, f, b: INTEGER; inCol: BOOLEAN);
VAR c: Rect;
    x0, y0, x1, y1, mx, my, k: INTEGER;
BEGIN
  x0 := leftEdge + col * cellWide;
  y0 := topEdge + row * lineHigh;
  x1 := x0 + cellWide;
  y1 := y0 + lineHigh;
  mx := x0 + cellWide DIV 2;
  my := y0 + lineHigh DIV 2;
  SetRect (c, x0, y0, x1, y1);
  glyOn := inCol;
  glyFg := PlaneOf (f, TRUE);
  glyBg := PlaneOf (b, FALSE);
  IF inCol THEN
    BEGIN
      GlyPen;
      PaintRect (c);
      GlyPen;
      EraseRect (c);
    END;
  IF code = 219 THEN GlyBlock (x0, y0, x1, y1)
  ELSE IF code = 220 THEN GlyBlock (x0, my, x1, y1)
  ELSE IF code = 221 THEN GlyBlock (x0, y0, mx, y1)
  ELSE IF code = 222 THEN GlyBlock (mx, y0, x1, y1)
  ELSE IF code = 223 THEN GlyBlock (x0, y0, x1, my)
  ELSE IF code = 254 THEN GlyBlock (x0 + 1, my - 2, x1 - 1, my + 2)
  ELSE IF (code >= 176) AND (code <= 178) THEN
    BEGIN
      GlyPen;
      FillRect (c, shade[code - 175]);
    END
  ELSE IF (code >= 179) AND (code <= 218) THEN
    BEGIN
      k := (code - 179) * 4;
      GlyArm (mx, my, mx, y0, ORD (boxTab[k + 1]) - 48);
      GlyArm (mx, my, mx, y1 - 1, ORD (boxTab[k + 2]) - 48);
      GlyArm (mx, my, x0, my, ORD (boxTab[k + 3]) - 48);
      GlyArm (mx, my, x1 - 1, my, ORD (boxTab[k + 4]) - 48);
    END
  ELSE IF (code < 32) OR (code = 127) THEN TmLow (code, x0, y0, x1, y1);
  IF inCol THEN SetPair (1, 0);
END;

{ a cell's colour as drawn: with bbsDark, none is the PC's (light grey on black) }
FUNCTION Shown (v, none: INTEGER): INTEGER;
BEGIN
  IF bbsDark AND (v = 0) THEN Shown := none ELSE Shown := v;
END;

{ a cell's characters not drawn: concealed, or blinking in the blink's hidden half }
FUNCTION Hidden (a: INTEGER): BOOLEAN;
BEGIN
  Hidden := ODD (a DIV atHide) OR (blinkOff AND ODD (a DIV atBlink));
END;

{ cells c0 to c1 - 1 of a row underlined, struck through, or (without the colour plane) inverted, as their
  attributes a say; in their colours f and b when inCol }
PROCEDURE TmMarks (c0, c1, row, f, b, a: INTEGER; inCol: BOOLEAN);
VAR x0, x1, y, y0: INTEGER;
    r: Rect;
BEGIN
  x0 := leftEdge + c0 * cellWide;
  x1 := leftEdge + c1 * cellWide - 1;
  y0 := topEdge + row * lineHigh;
  glyOn := inCol;
  glyFg := PlaneOf (f, TRUE);
  glyBg := PlaneOf (b, FALSE);
  IF NOT Hidden (a) THEN
    BEGIN
      IF ODD (a DIV atUnder) THEN
        BEGIN
          y := y0 + lineBase + 1;
          IF y > y0 + lineHigh - 1 THEN y := y0 + lineHigh - 1;
          GlyLine (x0, y, x1, y);
        END;
      IF ODD (a DIV atStrike) THEN
        BEGIN
          y := y0 + lineBase - lineBase DIV 3;
          GlyLine (x0, y, x1, y);
        END;
    END;
  IF ODD (a DIV atRev) THEN
    BEGIN
      SetRect (r, x0, y0, x1 + 1, y0 + lineHigh);
      InvertRect (r);
    END;
  IF inCol THEN SetPair (1, 0);
END;

{$R-}
{ a row of the window: the screen's row, or while lines kept above it are looked at (bkView) one of those }
PROCEDURE DrawRow (row: INTEGER);
VAR s: LineStr;
    lt, lf, lb, la: PACKED ARRAY [0..79] OF CHAR;
    i, j, k, n, at, f, b, a, code: INTEGER;
    r, c: Rect;
    some, inCol, blinks: BOOLEAN;
BEGIN
  IF row < bkView THEN
    BEGIN
      at := ((bkHead - bkView + row + bkLines) MOD bkLines) * nCols;
      FOR i := 0 TO nCols - 1 DO
        BEGIN
          lt[i] := bkText[at + i];
          lf[i] := bkFg[at + i];
          lb[i] := bkBg[at + i];
          la[i] := CHR (0);
        END;
    END
  ELSE
    BEGIN
      at := Place (row - bkView, 0);
      FOR i := 0 TO nCols - 1 DO
        BEGIN
          lt[i] := scr[at + i];
          lf[i] := cellFg[at + i];
          lb[i] := cellBg[at + i];
          la[i] := cellAt[at + i];
        END;
    END;
  n := nCols;
  IF NOT bbsDark THEN
    WHILE (n > 0) AND (lt[n - 1] = ' ') AND (ORD (lb[n - 1]) = 0) AND (ORD (la[n - 1]) = 0) DO n := n - 1;
  some := bbsDark;
  blinks := FALSE;
  FOR i := 0 TO n - 1 DO
    BEGIN
      IF colOK THEN
        IF (ORD (lf[i]) <> 0) OR (ORD (lb[i]) <> 0) THEN some := TRUE;
      IF ODD (ORD (la[i]) DIV atBlink) THEN blinks := TRUE;
    END;
  rowBlink[row] := blinks;
  SetRect (r, 0, topEdge + row * lineHigh, winWide, topEdge + (row + 1) * lineHigh);
  IF bbsDark THEN
    BEGIN
      { the whole row black first, as the PC's screen }
      SetPair (PlaneOf (8, TRUE), PlaneOf (1, FALSE));
      PaintRect (r);
      SetPair (PlaneOf (8, TRUE), PlaneOf (1, FALSE));
    END
  ELSE IF some OR rowCol[row] THEN
    BEGIN
      { black on white again under the whole row first, painted and then erased }
      SetPair (1, 0);
      PaintRect (r);
      SetPair (1, 0);
    END;
  EraseRect (r);
  IF bbsDark THEN SetPair (1, 0);
  rowCol[row] := some;
  i := 0;
  WHILE i < n DO
    BEGIN
      f := ORD (lf[i]);
      b := ORD (lb[i]);
      a := ORD (la[i]);
      IF bbsDark THEN
        BEGIN
          IF f = 0 THEN f := 8;
          IF b = 0 THEN b := 1;
        END;
      inCol := some AND ((f <> 0) OR (b <> 0));
      code := ORD (lt[i]);
      j := i + 1;
      IF (code >= 127) OR (code < 32) THEN
        BEGIN
          IF Hidden (a) THEN code := 32;
          TmCell (code, i, row, f, b, inCol);
        END
      ELSE
        BEGIN
          WHILE (j < n) AND (Shown (ORD (lf[j]), 8) = f) AND (Shown (ORD (lb[j]), 1) = b) AND (ORD (la[j]) = a)
                AND (ORD (lt[j]) >= 32) AND (ORD (lt[j]) < 127) DO
            j := j + 1;
          FOR k := i TO j - 1 DO
            IF Hidden (a) THEN s[k - i + 1] := ' ' ELSE s[k - i + 1] := lt[k];
          s[0] := CHR (j - i);
          IF inCol THEN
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
        END;
      IF a <> 0 THEN TmMarks (i, j, row, f, b, a, inCol);
      i := j;
    END;
  dirty[row] := FALSE;
END;
{$R+}

{ the rows that changed, and the cursor; while lines kept above the screen are looked at, every row }
{ the status line under the screen: a transfer's progress, or a question; black on white }
PROCEDURE DrawStatus;
VAR r: Rect;
    y: INTEGER;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      TextFont (p15Tile);
      y := topEdge + nRows * lineHigh + 1;
      SetRect (r, 0, y, winWide, winHigh);
      SetPair (1, 0);
      PaintRect (r);
      SetPair (1, 0);
      EraseRect (r);
      SetPair (1, 0);
      MoveTo (0, y);
      LineTo (winWide, y);
      SetPair (1, 0);
      MoveTo (leftEdge, y + 2 + lineBase);
      DrawString (stText);
    END;
  stDirty := FALSE;
END;

PROCEDURE StSet (s: LineStr);
BEGIN
  stText := s;
  stDirty := TRUE;
END;

PROCEDURE Repaint;
VAR i, col: INTEGER;
    r: Rect;
    all: BOOLEAN;
BEGIN
  IF myWindow <> NIL THEN
    BEGIN
      SetPort (myWindow);
      ClipRect (myWindow^.portRect);
      TextFont (p15Tile);
      all := bkView > 0;
      FOR i := 0 TO lastRow DO
        IF all OR dirty[i] THEN
          BEGIN
            DrawRow (i);
            dirty[i] := FALSE;
            IF (i = curRow) AND curShow AND NOT all THEN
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
      IF bbsDark THEN
        BEGIN
          SetPair (PlaneOf (8, TRUE), PlaneOf (1, FALSE));
          PaintRect (myWindow^.portRect);
          SetPair (PlaneOf (8, TRUE), PlaneOf (1, FALSE));
        END
      ELSE IF colOK THEN
        BEGIN
          SetPair (1, 0);
          PaintRect (myWindow^.portRect);
          SetPair (1, 0);
        END;
      EraseRect (myWindow^.portRect);
      IF bbsDark THEN SetPair (1, 0);
      FOR i := 0 TO lastRow DO dirty[i] := TRUE;
      Repaint;
      DrawStatus;
    END;
END;

{$S }    { back to the main segment }
{ the lines kept above the screen looked at, k further back (or forward, k below 0); 0 is the screen }
PROCEDURE BkMove (k: INTEGER);
VAR i: INTEGER;
BEGIN
  k := bkView + k;
  IF k > bkCount THEN k := bkCount;
  IF k < 0 THEN k := 0;
  IF k <> bkView THEN
    BEGIN
      bkView := k;
      FOR i := 0 TO lastRow DO dirty[i] := TRUE;
      anyDirty := TRUE;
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
  winHigh := topEdge * 2 + (nRows + 1) * lineHigh + 4;    { and the status line }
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
BEGIN
  IF NOT netUp THEN
    BEGIN
      NetStart (err, 'Aurora68 Terminal');
      IF err = 0 THEN netUp := TRUE
      ELSE IF err = neNoProv THEN
        BEGIN
          { 15 December 2026: with no card the unit runs Riptide in this program from LisaTCP.n68 }
          IF there THEN Say ('No network: no network card''s program, and no LisaTCP.n68 here.')
          ELSE Say ('No network: this Lisa has no LisaTCP.n68 on its startup disk.');
          Say ('Both come from Riptide: lisa-net.a68 on the Pi''s SD card, LisaTCP.n68 on the Lisa''s disk.');
        END
      ELSE IF (err = neNoNet) AND (NetLinkOS <> 0) THEN
        BEGIN
          s := 'No network: the serial port would not open (Lisa OS error ';
          AddNum (s, NetLinkOS);
          s := CONCAT (s, '); Aurora68 Network has its settings.');
          Say (s);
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
              IF st.how = nhDHCP THEN s := CONCAT (s, ', by DHCP')
              ELSE IF st.how = nhHand THEN s := CONCAT (s, ', set by hand');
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
  Say ('Aurora68 Network shows the addresses and sets them, the card or the serial line (SLIP).');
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
  IF zMode <> 0 THEN ZEnd ('The connection closed: the transfer stopped.', FALSE);
  zAsk := FALSE;
  NetClose (err, telSock, FALSE);
  telSock := 0;
  AnsiReset;
  IF bbsDark THEN
    BEGIN
      bbsDark := FALSE;
      DrawAll;
    END;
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
      IF (opt = 0) OR (opt = 1) OR (opt = 3) THEN TelPut (253) ELSE TelPut (254);
      TelPut (opt);
      IF opt = 1 THEN telEcho := TRUE;
      IF opt = 0 THEN telBinIn := TRUE;
    END
  ELSE IF cmd = 253 THEN                                  { DO }
    BEGIN
      TelPut (255);
      IF (opt = 0) OR (opt = 3) OR (opt = 24) OR (opt = 31) THEN TelPut (251) ELSE TelPut (252);
      { binary, no go-aheads, the terminal's type and size }
      TelPut (opt);
      IF opt = 0 THEN telBin := TRUE;
      IF opt = 31 THEN
        BEGIN                                             { 80 by 24 }
          TelPut (255); TelPut (250); TelPut (31);
          TelPut (0); TelPut (nCols); TelPut (0); TelPut (nRows);
          TelPut (255); TelPut (240);
        END;
    END
  ELSE IF (cmd = 252) AND (opt = 1) THEN telEcho := FALSE    { WONT echo }
  ELSE IF (cmd = 252) AND (opt = 0) THEN telBinIn := FALSE    { WONT binary }
  ELSE IF (cmd = 254) AND (opt = 0) THEN telBin := FALSE;    { DONT binary }
END;

{ ---- ANSI's escape sequences (above) ---- }


{$S TmTwo}    { the far end's sequences, as above }
{ the next characters' colours and attributes, from what the far end set: with none set, black on white as
  the program's own text; with any, a BBS's defaults for the rest (light grey on black), bold bright, dim
  darker, reverse swapped; with iCE colours (the Screen menu) blinking makes the ground bright instead }
PROCEDURE AnsiPen;
VAR f, b: INTEGER;
    ice, dim: BOOLEAN;
BEGIN
  f := ansiFg;
  b := ansiBg;
  ice := iceCol AND ODD (ansiAtt DIV atBlink);
  dim := ODD (ansiAtt DIV atDim);
  penAt := ansiAtt;
  IF dim THEN penAt := penAt - atDim;
  IF ice THEN penAt := penAt - atBlink;
  IF ansiRev AND NOT colOK THEN penAt := penAt + atRev;
  IF (f <> 0) OR (b <> 0) OR ansiBold OR ansiRev OR ice OR dim THEN
    BEGIN
      IF f = 0 THEN f := 8;
      IF b = 0 THEN b := 1;
      IF ansiBold AND (f >= 1) AND (f <= 8) THEN f := f + 8
      ELSE IF dim THEN
        BEGIN
          IF (f >= 10) AND (f <= 16) THEN f := f - 8
          ELSE IF f = 8 THEN f := 9;
        END;
      IF ice AND (b >= 1) AND (b <= 8) THEN b := b + 8;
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

{ an attribute (at...) of ansiAtt set or cleared }
PROCEDURE AttSet (bit: INTEGER; on: BOOLEAN);
BEGIN
  IF ODD (ansiAtt DIV bit) <> on THEN
    IF on THEN ansiAtt := ansiAtt + bit ELSE ansiAtt := ansiAtt - bit;
END;

{ everything as at the start of a session, but the screen (ESC c clears that too) }
PROCEDURE AnsiReset;
VAR i: INTEGER;
BEGIN
  ansiFg := 0;
  ansiBg := 0;
  ansiBold := FALSE;
  ansiRev := FALSE;
  ansiAtt := 0;
  escState := 0;
  scrTop := 0;
  scrBot := lastRow;
  decGfx := FALSE;
  g1Gfx := FALSE;
  shiftOut := FALSE;
  insMode := FALSE;
  newLnMode := FALSE;
  curKeys := FALSE;
  orgMode := FALSE;
  autoWrap := TRUE;
  curShow := TRUE;
  altOn := FALSE;
  utfNeed := 0;
  FOR i := 0 TO nCols - 1 DO tabStop[i] := (i > 0) AND (i MOD 8 = 0);
  AnsiPen;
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

{ the cursor placed: with orgMode the rows are counted from the scrolling region's top and kept inside it }
PROCEDURE AnsiTo (row, col: INTEGER);
BEGIN
  IF orgMode THEN
    BEGIN
      row := row + scrTop;
      IF row > scrBot THEN row := scrBot;
      IF row < scrTop THEN row := scrTop;
    END;
  AnsiGo (row, col);
END;

{ ESC 7 and ESC 8: the cursor's place kept with the colours, the attributes and the characters }
PROCEDURE SaveCur;
BEGIN
  saveRow := curRow;
  saveCol := curCol;
  saveFg := ansiFg;
  saveBg := ansiBg;
  saveAtt := ansiAtt;
  saveBold := ansiBold;
  saveRev := ansiRev;
  saveGfx := decGfx;
END;

PROCEDURE RestCur;
BEGIN
  ansiFg := saveFg;
  ansiBg := saveBg;
  ansiAtt := saveAtt;
  ansiBold := saveBold;
  ansiRev := saveRev;
  decGfx := saveGfx;
  AnsiPen;
  AnsiGo (saveRow, saveCol);
END;

{ a number to the far end, in decimal }
PROCEDURE TelNum (n: INTEGER);
BEGIN
  IF n >= 100 THEN TelPut (48 + n DIV 100);
  IF n >= 10 THEN TelPut (48 + (n DIV 10) MOD 10);
  TelPut (48 + n MOD 10);
END;

PROCEDURE TelSay (s: LineStr);
VAR i: INTEGER;
BEGIN
  FOR i := 1 TO LENGTH (s) DO TelPut (ORD (s[i]));
END;

{ ESC [ h and l, set and reset: insert (4) and new line (20); with ? the DEC modes: the cursor keys (1),
  origin (6), wrap (7), the cursor shown (25), the alternate screen (47, 1047, 1049 with the cursor kept),
  the cursor kept (1048) }
PROCEDURE AnsiMode (on: BOOLEAN);
VAR k, a, i: INTEGER;
BEGIN
  FOR k := 0 TO escN DO
    BEGIN
      a := escArg[k];
      IF escMark = 0 THEN
        BEGIN
          IF a = 4 THEN insMode := on
          ELSE IF a = 20 THEN newLnMode := on;
        END
      ELSE IF escMark = 63 THEN
        BEGIN
          IF a = 1 THEN curKeys := on
          ELSE IF a = 6 THEN
            BEGIN
              orgMode := on;
              AnsiTo (0, 0);
            END
          ELSE IF a = 7 THEN autoWrap := on
          ELSE IF a = 25 THEN
            BEGIN
              curShow := on;
              dirty[curRow] := TRUE;
              anyDirty := TRUE;
            END
          ELSE IF (a = 47) OR (a = 1047) OR (a = 1049) THEN
            BEGIN
              IF (a = 1049) AND on AND NOT altOn THEN SaveCur;
              IF on <> altOn THEN
                BEGIN
                  FOR i := 0 TO lastRow DO WipeRow (i);
                  altOn := on;
                  IF (a = 1049) AND NOT on THEN RestCur;
                END;
            END
          ELSE IF a = 1048 THEN
            BEGIN
              IF on THEN SaveCur ELSE RestCur;
            END;
        END;
    END;
END;

{ a red, green or blue of 0 to 255 as a step of the 256's cube, 0 to 5 }
FUNCTION CubeStep (v: INTEGER): INTEGER;
BEGIN
  IF v < 48 THEN CubeStep := 0
  ELSE IF v < 115 THEN CubeStep := 1
  ELSE IF v >= 235 THEN CubeStep := 5
  ELSE CubeStep := (v - 35) DIV 40;
END;

{ the arguments of SGR, Select Graphic Rendition: 0 all off, 1 bold, 2 dim, 4 underline, 5 blink, 7 reverse,
  8 concealed, 9 struck through (and 2x off), 30 to 37 and 40 to 47 the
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
          ansiAtt := 0;
        END
      ELSE IF a = 1 THEN ansiBold := TRUE
      ELSE IF a = 2 THEN AttSet (atDim, TRUE)
      ELSE IF a = 22 THEN
        BEGIN
          ansiBold := FALSE;
          AttSet (atDim, FALSE);
        END
      ELSE IF (a = 4) OR (a = 21) THEN AttSet (atUnder, TRUE)
      ELSE IF a = 24 THEN AttSet (atUnder, FALSE)
      ELSE IF (a = 5) OR (a = 6) THEN AttSet (atBlink, TRUE)
      ELSE IF a = 25 THEN AttSet (atBlink, FALSE)
      ELSE IF a = 8 THEN AttSet (atHide, TRUE)
      ELSE IF a = 28 THEN AttSet (atHide, FALSE)
      ELSE IF a = 9 THEN AttSet (atStrike, TRUE)
      ELSE IF a = 29 THEN AttSet (atStrike, FALSE)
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
              k := k + 2;
            END
          ELSE IF escArg[k + 1] = 2 THEN
            BEGIN
              IF k + 4 <= escN THEN
                BEGIN                                     { red, green, blue: the nearest of the cube }
                  v := 16 + 36 * CubeStep (escArg[k + 2]) + 6 * CubeStep (escArg[k + 3]) + CubeStep (escArg[k + 4]);
                  IF v = 16 THEN v := 1;
                  IF a = 38 THEN ansiFg := v ELSE ansiBg := v;
                END;
              k := k + 4;
            END
          ELSE k := k + 1;
        END;
      k := k + 1;
    END;
  AnsiPen;
END;

{ ESC [, a private mark (escMark), arguments (escArg), intermediates (escMid) and the final byte c }
PROCEDURE AnsiCsi (c: CHAR);
VAR a, i, j, k: INTEGER;
BEGIN
  IF colOK AND NOT bbsDark THEN
    BEGIN
      bbsDark := TRUE;
      DrawAll;
    END;
  a := escArg[0];
  IF a < 1 THEN a := 1;
  k := curCol;
  IF k > nCols - 1 THEN k := nCols - 1;                   { a full line's column }
  IF escMid <> 0 THEN
    BEGIN                                                 { ESC [ ! p the soft reset; the others not obeyed }
      IF (escMid = 33) AND (c = 'p') THEN AnsiReset;
    END
  ELSE IF escMark = 62 THEN
    BEGIN                                                 { ESC [ > c: the second device attributes }
      IF c = 'c' THEN
        BEGIN
          TelPut (27);
          TelSay ('[>0;95;0c');
        END;
    END
  ELSE IF escMark = 63 THEN
    BEGIN
      IF c = 'h' THEN AnsiMode (TRUE)
      ELSE IF c = 'l' THEN AnsiMode (FALSE);
    END
  ELSE IF escMark <> 0 THEN                               { = and <: not obeyed }
  ELSE IF c = 'm' THEN AnsiSgr
  ELSE IF (c = 'H') OR (c = 'f') THEN AnsiTo (escArg[0] - 1, escArg[1] - 1)
  ELSE IF c = 'A' THEN
    BEGIN                                                 { up, not past the region's top from inside it }
      i := curRow - a;
      IF (curRow >= scrTop) AND (i < scrTop) THEN i := scrTop;
      AnsiGo (i, k);
    END
  ELSE IF (c = 'B') OR (c = 'e') THEN
    BEGIN
      i := curRow + a;
      IF (curRow <= scrBot) AND (i > scrBot) THEN i := scrBot;
      AnsiGo (i, k);
    END
  ELSE IF (c = 'C') OR (c = 'a') THEN AnsiGo (curRow, k + a)
  ELSE IF c = 'D' THEN AnsiGo (curRow, k - a)
  ELSE IF (c = 'G') OR (c = '`') THEN AnsiGo (curRow, a - 1)
  ELSE IF c = 'd' THEN AnsiTo (a - 1, k)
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
          AnsiWipe (curRow, 0, k);
        END
      ELSE IF escArg[0] = 3 THEN
        BEGIN                                             { the lines kept above the screen forgotten }
          bkCount := 0;
          BkMove (-bkView);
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
      ELSE IF escArg[0] = 1 THEN AnsiWipe (curRow, 0, k)
      ELSE IF curCol < nCols THEN AnsiWipe (curRow, curCol, nCols - 1);
    END
  ELSE IF c = 's' THEN
    BEGIN                                                 { the place only, as ANSI.SYS kept it }
      saveRow := curRow;
      saveCol := curCol;
    END
  ELSE IF c = 'u' THEN AnsiGo (saveRow, saveCol)
  ELSE IF c = 'E' THEN AnsiGo (curRow + a, 0)
  ELSE IF c = 'F' THEN AnsiGo (curRow - a, 0)
  ELSE IF c = '@' THEN TmChars (a)
  ELSE IF c = 'P' THEN TmChars (-a)
  ELSE IF c = 'X' THEN
    BEGIN
      IF curCol < nCols THEN
        BEGIN
          i := curCol + a - 1;
          IF i > nCols - 1 THEN i := nCols - 1;
          AnsiWipe (curRow, curCol, i);
        END;
    END
  ELSE IF c = 'I' THEN
    BEGIN                                                 { on a tab stop, a times }
      FOR i := 1 TO a DO TermOut (CHR (9));
    END
  ELSE IF c = 'Z' THEN
    BEGIN                                                 { back a tab stop, a times }
      i := k;
      FOR j := 1 TO a DO
        IF i > 0 THEN
          BEGIN
            i := i - 1;
            WHILE (i > 0) AND NOT tabStop[i] DO i := i - 1;
          END;
      AnsiGo (curRow, i);
    END
  ELSE IF c = 'g' THEN
    BEGIN                                                 { tab stops cleared: here (0) or all (3) }
      IF escArg[0] = 3 THEN
        BEGIN
          FOR i := 0 TO nCols - 1 DO tabStop[i] := FALSE;
        END
      ELSE IF escArg[0] = 0 THEN tabStop[k] := FALSE;
    END
  ELSE IF c = 'h' THEN AnsiMode (TRUE)
  ELSE IF c = 'l' THEN AnsiMode (FALSE)
  ELSE IF c = 'b' THEN
    BEGIN                                                 { the last character again, a times }
      IF lastCh > 0 THEN
        BEGIN
          IF a > nCols * nRows THEN a := nCols * nRows;
          FOR i := 1 TO a DO TmPut (lastCh);
        END;
    END
  ELSE IF (c = 'L') OR (c = 'M') THEN
    BEGIN                                                 { lines inserted or deleted, inside the region }
      IF (curRow >= scrTop) AND (curRow <= scrBot) THEN
        BEGIN
          IF a > scrBot - curRow + 1 THEN a := scrBot - curRow + 1;
          FOR i := 1 TO a DO
            IF c = 'L' THEN TmDown (curRow, scrBot) ELSE TmUp (curRow, scrBot, FALSE);
          curCol := 0;
        END;
    END
  ELSE IF (c = 'S') OR (c = 'T') THEN
    BEGIN                                                 { the region scrolled }
      IF a > nRows THEN a := nRows;
      FOR i := 1 TO a DO
        IF c = 'S' THEN TmUp (scrTop, scrBot, TRUE) ELSE TmDown (scrTop, scrBot);
    END
  ELSE IF c = 'r' THEN
    BEGIN                                                 { the scrolling region; the cursor home }
      a := escArg[0];
      i := escArg[1];
      IF a < 1 THEN a := 1;
      IF (i < 1) OR (i > nRows) THEN i := nRows;
      IF a < i THEN
        BEGIN
          scrTop := a - 1;
          scrBot := i - 1;
        END;
      AnsiTo (0, 0);
    END
  ELSE IF c = 'c' THEN
    BEGIN                                                 { what this terminal is: a VT100 with attributes }
      IF escArg[0] = 0 THEN
        BEGIN
          TelPut (27);
          TelSay ('[?1;2c');
        END;
    END
  ELSE IF c = 'n' THEN
    BEGIN
      IF escArg[0] = 5 THEN
        BEGIN                                             { the terminal is well }
          TelPut (27);
          TelSay ('[0n');
        END
      ELSE IF escArg[0] = 6 THEN
        BEGIN                                             { where the cursor is: ESC [ row ; col R }
          i := curRow;
          IF orgMode THEN i := i - scrTop;
          TelPut (27);
          TelPut (91);
          TelNum (i + 1);
          TelPut (59);
          TelNum (k + 1);
          TelPut (82);
        END;
    END
  ELSE IF c = 't' THEN
    BEGIN                                                 { 18: the text's size, ESC [ 8 ; rows ; cols t }
      IF escArg[0] = 18 THEN
        BEGIN
          TelPut (27);
          TelSay ('[8;');
          TelNum (nRows);
          TelPut (59);
          TelNum (nCols);
          TelPut (116);
        END;
    END;
END;

{ the PC's code page 437 above 127: the shades, lines, corners, blocks and the small square kept, to be
  drawn (TmCell); the letters and signs as the nearest plain character (pcTab) }
FUNCTION PcChar (n: INTEGER): INTEGER;
BEGIN
  IF ((n >= 176) AND (n <= 223)) OR (n = 254) THEN PcChar := n
  ELSE IF (n >= 128) AND (n <= 175) THEN PcChar := ORD (pcTab[n - 127])
  ELSE IF (n >= 224) AND (n <= 255) THEN PcChar := ORD (pcTab[n - 175])
  ELSE PcChar := 63;
END;

{ the VT100's line drawing set (ESC ( 0), ` to ~, as code page 437's characters or plain ones }
FUNCTION DecChar (n: INTEGER): INTEGER;
BEGIN
  CASE n OF
    96: DecChar := 254;     97: DecChar := 177;     102: DecChar := 111;    103: DecChar := 43;
    106: DecChar := 217;    107: DecChar := 191;    108: DecChar := 218;    109: DecChar := 192;
    110: DecChar := 197;    111, 112, 113, 114, 115: DecChar := 196;
    116: DecChar := 195;    117: DecChar := 180;    118: DecChar := 193;    119: DecChar := 194;
    120: DecChar := 179;    121: DecChar := 60;     122: DecChar := 62;     123: DecChar := 112;
    124: DecChar := 35;     125: DecChar := 76;     126: DecChar := 46;
    98, 99, 100, 101, 104, 105: DecChar := n;
  END;
END;

{ code page 437's characters below 32 that are shown, not obeyed: kept to be drawn (TmLow), or as a plain
  character where a drawing would not be read: 19 the double exclamation mark, 20 the pilcrow, 21 the section }
FUNCTION LowChar (n: INTEGER): INTEGER;
BEGIN
  IF n = 19 THEN LowChar := 33
  ELSE IF n = 20 THEN LowChar := 80
  ELSE IF n = 21 THEN LowChar := 83
  ELSE LowChar := n;
END;

{ a character of UTF-8 as a cell's code: plain, code page 437's (utfBox: 40 to 87 are 176 to 223, X 254,
  ! the slash), one of those below 32 that are drawn; -1 nothing (controls, marks that combine, zero widths),
  -2 a wide one, shown as two question marks }
FUNCTION UtfChar (u: LONGINT): INTEGER;
VAR k, t: INTEGER;
BEGIN
  k := 63;
  IF u < 32 THEN k := -1
  ELSE IF u < 127 THEN k := u
  ELSE IF u < 160 THEN k := -1
  ELSE IF u < 256 THEN
    BEGIN
      t := u - 159;
      k := ORD (latTab[t]);
    END
  ELSE IF (u >= 9472) AND (u <= 9631) THEN
    BEGIN
      t := u - 9471;
      t := ORD (utfBox[t]);
      IF (t >= 40) AND (t <= 87) THEN k := t + 136
      ELSE IF t = 88 THEN k := 254
      ELSE IF t = 33 THEN k := 47
      ELSE k := t;
    END
  ELSE IF (u = 8216) OR (u = 8217) OR (u = 8218) OR (u = 8242) THEN k := 39
  ELSE IF ((u >= 8220) AND (u <= 8223)) OR (u = 8243) THEN k := 34
  ELSE IF (u >= 8208) AND (u <= 8213) THEN k := 45
  ELSE IF (u = 8226) OR (u = 9679) THEN k := 7
  ELSE IF u = 8230 THEN k := 46
  ELSE IF u = 8252 THEN k := 33
  ELSE IF u = 8592 THEN k := 27
  ELSE IF u = 8593 THEN k := 24
  ELSE IF u = 8594 THEN k := 26
  ELSE IF u = 8595 THEN k := 25
  ELSE IF u = 8596 THEN k := 29
  ELSE IF u = 8597 THEN k := 18
  ELSE IF u = 8616 THEN k := 23
  ELSE IF u = 8735 THEN k := 28
  ELSE IF u = 8962 THEN k := 127
  ELSE IF (u = 9632) OR (u = 9642) THEN k := 254
  ELSE IF u = 9644 THEN k := 22
  ELSE IF (u = 9650) OR (u = 9652) THEN k := 30
  ELSE IF (u = 9654) OR (u = 9656) OR (u = 9658) THEN k := 16
  ELSE IF (u = 9660) OR (u = 9662) THEN k := 31
  ELSE IF (u = 9664) OR (u = 9666) OR (u = 9668) THEN k := 17
  ELSE IF (u = 9675) OR (u = 9711) THEN k := 9
  ELSE IF u = 9786 THEN k := 1
  ELSE IF u = 9787 THEN k := 2
  ELSE IF u = 9829 THEN k := 3
  ELSE IF u = 9830 THEN k := 4
  ELSE IF u = 9827 THEN k := 5
  ELSE IF u = 9824 THEN k := 6
  ELSE IF u = 8804 THEN k := 60
  ELSE IF u = 8805 THEN k := 62
  ELSE IF u = 8776 THEN k := 126
  ELSE IF u = 8801 THEN k := 61
  ELSE IF u = 8734 THEN k := 56
  ELSE IF u = 8730 THEN k := 118
  ELSE IF u = 8729 THEN k := 46
  ELSE IF u = 8364 THEN k := 69
  ELSE IF u = 8482 THEN k := 84
  ELSE IF (u = 10003) OR (u = 10004) THEN k := 118
  ELSE IF (u = 10007) OR (u = 10008) THEN k := 120
  ELSE IF ((u >= 768) AND (u <= 879)) OR ((u >= 8203) AND (u <= 8205)) OR (u = 65279)
          OR ((u >= 65024) AND (u <= 65039)) THEN k := -1
  ELSE IF ((u >= 4352) AND (u <= 4447)) OR ((u >= 11904) AND (u <= 42191)) OR ((u >= 44032) AND (u <= 55203))
          OR ((u >= 63744) AND (u <= 64255)) OR ((u >= 65040) AND (u <= 65049))
          OR ((u >= 65072) AND (u <= 65135)) OR ((u >= 65280) AND (u <= 65376))
          OR ((u >= 65504) AND (u <= 65510)) OR ((u >= 127744) AND (u <= 129791))
          OR ((u >= 131072) AND (u <= 262141)) THEN k := -2;
  UtfChar := k;
END;

{ a byte of UTF-8: the first of two, three or four, or one of those that follow }
PROCEDURE UtfByte (n: INTEGER);
VAR k: INTEGER;
BEGIN
  IF n < 192 THEN
    BEGIN
      IF utfNeed > 0 THEN
        BEGIN
          utfVal := utfVal * 64 + (n - 128);
          utfNeed := utfNeed - 1;
          IF utfNeed = 0 THEN
            BEGIN
              k := UtfChar (utfVal);
              IF k = -2 THEN
                BEGIN
                  TmPut (63);
                  TmPut (63);
                END
              ELSE IF k >= 0 THEN TmPut (k);
            END;
        END
      ELSE TmPut (63);                                    { one that follows, alone }
    END
  ELSE IF n < 224 THEN
    BEGIN
      utfVal := n - 192;
      utfNeed := 1;
    END
  ELSE IF n < 240 THEN
    BEGIN
      utfVal := n - 224;
      utfNeed := 2;
    END
  ELSE IF n < 248 THEN
    BEGIN
      utfVal := n - 240;
      utfNeed := 3;
    END
  ELSE TmPut (63);
END;

{ ESC, an intermediate (escMid) and the final byte n: ESC ( and ESC ) choose G0's and G1's characters, ASCII
  or the VT100's line drawing (0); ESC # 8 fills the screen with E, the VT100's test of its alignment }
PROCEDURE EscSet (n: INTEGER);
VAR i, k, at: INTEGER;
BEGIN
  IF escMid = 40 THEN decGfx := n = 48
  ELSE IF escMid = 41 THEN g1Gfx := n = 48
  ELSE IF (escMid = 35) AND (n = 56) THEN
    BEGIN
      FOR i := 0 TO lastRow DO
        BEGIN
          at := Place (i, 0);
          FOR k := 0 TO nCols - 1 DO
            BEGIN
              scr[at + k] := 'E';
              cellFg[at + k] := CHR (0);
              cellBg[at + k] := CHR (0);
              cellAt[at + k] := CHR (0);
            END;
          dirty[i] := TRUE;
        END;
      scrTop := 0;
      scrBot := lastRow;
      AnsiGo (0, 0);
    END;
END;

{ a byte outside escape sequences: code page 437 (or UTF-8), the VT100's line drawing in place of ` to ~,
  code page 437's characters below 32 drawn, the controls obeyed (TermOut) }
PROCEDURE TelPlain (n: INTEGER);
VAR gfx: BOOLEAN;
BEGIN
  IF (utfNeed > 0) AND ((n < 128) OR (n >= 192)) THEN
    BEGIN                                                 { a UTF-8 character cut short }
      utfNeed := 0;
      TmPut (63);
    END;
  IF shiftOut THEN gfx := g1Gfx ELSE gfx := decGfx;
  IF n = 27 THEN escState := 1
  ELSE IF utfOn AND (n >= 128) THEN UtfByte (n)
  ELSE IF n >= 128 THEN TmPut (PcChar (n))
  ELSE IF gfx AND (n >= 96) AND (n <= 126) THEN TmPut (DecChar (n))
  ELSE IF (n >= 32) AND (n <= 126) THEN TmPut (n)
  ELSE IF n = 127 THEN
    BEGIN
      IF NOT utfOn THEN TmPut (127);                      { the house, as a PC shows it }
    END
  ELSE IF (NOT utfOn) AND (((n >= 1) AND (n <= 6)) OR ((n >= 16) AND (n <= 23)) OR (n = 25) OR (n >= 28)) THEN
    TmPut (LowChar (n))
  ELSE TermOut (CHR (n));
END;

{ a byte for the screen: escape sequences obeyed (AnsiCsi, EscSet), strings (ESC ] OSC, ESC P DCS, ESC X,
  ESC ^ and ESC _) passed over to their BEL or ESC \, a control inside a sequence obeyed as ECMA-48 has it,
  CAN and SUB ending one }
PROCEDURE TelShow (n: INTEGER);
BEGIN
  IF escState = 0 THEN TelPlain (n)
  ELSE IF escState = 5 THEN
    BEGIN                                                 { inside a string }
      IF n = 27 THEN escState := 6
      ELSE IF (n = 7) OR (n = 24) OR (n = 26) THEN escState := 0;
    END
  ELSE IF escState = 6 THEN
    BEGIN                                                 { a string's ESC: with \ its end, else a sequence }
      IF n = 92 THEN escState := 0
      ELSE
        BEGIN
          escState := 1;
          TelShow (n);
        END;
    END
  ELSE IF (n = 24) OR (n = 26) THEN escState := 0
  ELSE IF n = 27 THEN escState := 1
  ELSE IF n < 32 THEN TermOut (CHR (n))
  ELSE IF escState = 1 THEN
    BEGIN
      escState := 0;
      IF n = 91 THEN
        BEGIN
          escState := 2;
          escN := 0;
          escArg[0] := 0;
          escArg[1] := 0;
          escMark := 0;
          escMid := 0;
        END
      ELSE IF (n = 93) OR (n = 80) OR (n = 88) OR (n = 94) OR (n = 95) THEN escState := 5
      ELSE IF n <= 47 THEN
        BEGIN                                             { ESC ( ) # and the others with an intermediate }
          escState := 4;
          escMid := n;
        END
      ELSE IF n = 55 THEN SaveCur
      ELSE IF n = 56 THEN RestCur
      ELSE IF (n = 68) OR (n = 69) THEN
        BEGIN                                             { ESC D index, ESC E next line }
          dirty[curRow] := TRUE;
          IF n = 69 THEN curCol := 0;
          NewLine;
          dirty[curRow] := TRUE;
          anyDirty := TRUE;
        END
      ELSE IF n = 72 THEN
        BEGIN                                             { ESC H: a tab stop here }
          IF curCol < nCols THEN tabStop[curCol] := TRUE;
        END
      ELSE IF n = 77 THEN
        BEGIN                                             { ESC M reverse index }
          dirty[curRow] := TRUE;
          IF curRow = scrTop THEN TmDown (scrTop, scrBot)
          ELSE IF curRow > 0 THEN curRow := curRow - 1;
          dirty[curRow] := TRUE;
          anyDirty := TRUE;
        END
      ELSE IF n = 99 THEN
        BEGIN                                             { ESC c: everything as at the start }
          AnsiReset;
          ClearScr;
        END;
    END
  ELSE IF escState = 4 THEN
    BEGIN
      IF n >= 48 THEN
        BEGIN
          escState := 0;
          EscSet (n);
        END;
    END
  ELSE IF (n >= 48) AND (n <= 57) THEN
    BEGIN
      IF escArg[escN] < 1000 THEN escArg[escN] := escArg[escN] * 10 + n - 48;
    END
  ELSE IF (n = 58) OR (n = 59) THEN
    BEGIN
      IF escN < 7 THEN
        BEGIN
          escN := escN + 1;
          escArg[escN] := 0;
          IF escN < 7 THEN escArg[escN + 1] := 0;
        END;
    END
  ELSE IF (n >= 60) AND (n <= 63) THEN escMark := n
  ELSE IF n <= 47 THEN escMid := n
  ELSE IF n <= 126 THEN
    BEGIN
      escState := 0;
      AnsiCsi (CHR (n));
    END;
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

{ ---- ZMODEM ---- }

{ 16 December 2026, the owner: "Start zmodem". Files to and from a BBS or a Unix host (lrzsz's sz and rz) as
  ZMODEM's description (Chuck Forsberg, 1988) has them, written here from that description; the two checks are
  in zcrc.asm. Receiving starts by itself when the far end offers a file (its ZRQINIT, ** ZDLE B 0 0, in what
  it sends); Transfer, Send a Lisa File sends one. Any number of files are received, each written as it comes
  in the pieces it is sent in (1 KB at most), under the name the far end gives (cleaned for Lisa OS), in the
  Terminal's working directory, as the Workshop's and Lagoon's files are: seen by the Workshop, not as
  documents on the desktop.
  Nothing a far end sends is run (ZCOMMAND is not answered), and no file of the Lisa's is replaced. }

{$S TmZm}    { 16 December 2026: ZMODEM, a third segment, as TmTwo above (each must stay under 32 KB) }

{ one byte of ZMODEM's to the far end, escaped as ZMODEM has it (ZDLE, then the byte with bit 6 set): ZDLE,
  DLE, XON and XOFF with and without the top bit, and CR, so that telnet's rules for a CR never meet the
  file's bytes; every control besides when the far end asks for that (ESCCTL); 255 is telnet's IAC, sent twice }
PROCEDURE ZOut (n: INTEGER);
VAR esc: BOOLEAN;
BEGIN
  esc := (n = 24) OR (n = 16) OR (n = 17) OR (n = 19) OR (n = 144) OR (n = 145) OR (n = 147) OR (n = 13)
         OR (n = 141);
  IF zEscAll THEN esc := esc OR (n < 32) OR ((n >= 128) AND (n < 160));
  IF esc THEN
    BEGIN
      TelPut (zkDle);
      TelPut (n + 64);
    END
  ELSE IF n = 255 THEN
    BEGIN
      TelPut (255);
      TelPut (255);
    END
  ELSE TelPut (n);
END;

{ a byte as two lower case hex digits, for a hex header }
PROCEDURE ZHex2 (n: INTEGER);
BEGIN
  IF n DIV 16 < 10 THEN TelPut (48 + n DIV 16) ELSE TelPut (87 + n DIV 16);
  IF n MOD 16 < 10 THEN TelPut (48 + n MOD 16) ELSE TelPut (87 + n MOD 16);
END;

{ byte k (0 the lowest) of a long as the 68000 keeps it, the top bit of a negative one in byte 3 }
FUNCTION ZByteOf (v: LONGINT; k: INTEGER): INTEGER;
VAR top: INTEGER;
BEGIN
  top := 0;
  IF v < 0 THEN
    BEGIN
      top := 128;
      v := v + 2147483647 + 1;
    END;
  IF k = 3 THEN ZByteOf := top + v DIV 16777216
  ELSE IF k = 2 THEN ZByteOf := (v DIV 65536) MOD 256
  ELSE IF k = 1 THEN ZByteOf := (v DIV 256) MOD 256
  ELSE ZByteOf := v MOD 256;
END;

{ a binary header's or a piece's check: 16 bits high byte first, or, when the far end takes them (CANFC32),
  32 bits, the complement low byte first }
PROCEDURE ZPutChk (c: INTEGER; w: LONGINT);
VAR i: INTEGER;
    v: LONGINT;
BEGIN
  IF zRx32 THEN
    BEGIN
      w := -1 - w;
      FOR i := 0 TO 3 DO ZOut (ZByteOf (w, i));
    END
  ELSE
    BEGIN
      v := c;
      IF v < 0 THEN v := v + 65536;
      ZOut (ZByteOf (v, 1));
      ZOut (ZByteOf (v, 0));
    END;
END;

{ a hex header (the receiver's, and the sender's ZRQINIT and ZFIN): * * ZDLE B, the type and the four bytes
  (a position low byte first, or the flags ZF3 to ZF0) and the 16-bit check as hex, CR LF with the top bit
  set, and but after ZACK and ZFIN an XON. Outside telnet's binary a CR is followed by a NUL, which telnet
  takes away again. }
PROCEDURE ZPutHex (t: INTEGER; p: LONGINT);
VAR i, b, c: INTEGER;
    w: LONGINT;
BEGIN
  TelPut (zkPad);
  TelPut (zkPad);
  TelPut (zkDle);
  TelPut (zkHex);
  ZHex2 (t);
  c := ZCrc16 (0, t);
  FOR i := 0 TO 3 DO
    BEGIN
      b := ZByteOf (p, i);
      ZHex2 (b);
      c := ZCrc16 (c, b);
    END;
  w := c;
  IF w < 0 THEN w := w + 65536;
  ZHex2 (ZByteOf (w, 1));
  ZHex2 (ZByteOf (w, 0));
  TelPut (13);
  IF NOT telBin THEN TelPut (0);
  TelPut (138);
  IF (t <> zfAck) AND (t <> zfFin) THEN TelPut (17);
END;

{ a binary header (the sender's): * ZDLE A, or C with 32-bit checks, the type and the four bytes escaped,
  the check }
PROCEDURE ZPutBin (t: INTEGER; p: LONGINT);
VAR i, b, c: INTEGER;
    w: LONGINT;
BEGIN
  TelPut (zkPad);
  TelPut (zkDle);
  IF zRx32 THEN TelPut (zkBin32) ELSE TelPut (zkBin);
  ZOut (t);
  c := 0;
  w := -1;
  IF zRx32 THEN w := ZCrc32 (w, t) ELSE c := ZCrc16 (c, t);
  FOR i := 0 TO 3 DO
    BEGIN
      b := ZByteOf (p, i);
      ZOut (b);
      IF zRx32 THEN w := ZCrc32 (w, b) ELSE c := ZCrc16 (c, b);
    END;
  ZPutChk (c, w);
END;

{ a piece (a data subpacket): zBuf's first n bytes escaped, ZDLE and its end e (ZCRCE, ZCRCG, ZCRCQ or ZCRCW),
  the check over the bytes and e; after ZCRCW an XON }
PROCEDURE ZPutData (n, e: INTEGER);
VAR i, b, c: INTEGER;
    w: LONGINT;
BEGIN
  c := 0;
  w := -1;
  FOR i := 0 TO n - 1 DO
    BEGIN
      b := ORD (zBuf[i]);
      ZOut (b);
      IF zRx32 THEN w := ZCrc32 (w, b) ELSE c := ZCrc16 (c, b);
    END;
  TelPut (zkDle);
  TelPut (e);
  IF zRx32 THEN w := ZCrc32 (w, e) ELSE c := ZCrc16 (c, e);
  ZPutChk (c, w);
  IF e = zeCrcW THEN TelPut (17);
END;

{ a hex header that waits for an answer, kept to be sent again if none comes (ZTick) or ZNAK comes }
PROCEDURE ZCtl (t: INTEGER; p: LONGINT);
BEGIN
  zLastT := t;
  zLastP := p;
  ZPutHex (t, p);
END;

{ the status line while a file goes: its name, the KB so far and of how many, the speed; twice a second }
PROCEDURE ZProgress;
VAR s: LineStr;
    t: LONGINT;
BEGIN
  t := Millis;
  IF (t - zShown >= 500) OR (t < zShown) THEN
    BEGIN
      zShown := t;
      IF zMode = 1 THEN s := 'Receiving ' ELSE s := 'Sending ';
      s := CONCAT (s, zName, ': ');
      AddNum (s, zPos DIV 1024);
      IF zSize >= 0 THEN
        BEGIN
          s := CONCAT (s, ' of ');
          AddNum (s, (zSize + 1023) DIV 1024);
        END;
      s := CONCAT (s, ' KB');
      t := (t - zStart) DIV 1000;
      IF t > 0 THEN
        BEGIN
          s := CONCAT (s, ', ');
          AddNum (s, zPos DIV t);
          s := CONCAT (s, ' bytes a second');
        END;
      s := CONCAT (s, '. Apple-period stops it.');
      StSet (s);
    END;
END;

{ the transfer over: the file closed (thrown away if it was coming and is not whole: half a file is no use),
  the far end told with eight CANs and eight backspaces if this end gave up, and why on the status line }
PROCEDURE ZEnd { (why: LineStr; cancel: BOOLEAN) };
VAR err, i: INTEGER;
    path: Pathname;
BEGIN
  IF cancel THEN
    BEGIN
      FOR i := 1 TO 8 DO TelPut (24);
      FOR i := 1 TO 8 DO TelPut (8);
    END;
  IF zRef >= 0 THEN
    BEGIN
      CLOSE_OBJECT (err, zRef);
      zRef := -1;
      path := zName;
      IF zMode = 1 THEN KILL_OBJECT (err, path);
    END;
  zMode := 0;
  zIn := ziHunt;
  zAsk := FALSE;
  StSet (why);
END;

{ a piece to be read, after a header of type t }
PROCEDURE ZPieceGo (t: INTEGER);
BEGIN
  zWhat := t;
  zIn := ziData;
  zDLen := 0;
  zDEnd := 0;
  zDChk := 0;
  zBad := FALSE;
  zC16 := 0;
  zC32 := -1;
END;

{ ZFILE's piece: the file's name, a NUL, its length in decimal (and more this end does not use). The name is
  made one for Lisa OS: what follows the last / \ or :, a - (Lisa OS's separator in a path) and the controls
  made _, at most 32 characters; one already on the Lisa gets .1 to .9, and with all those taken the file is
  skipped. Then ZRPOS 0 to have it from its start, or ZSKIP. }
PROCEDURE ZFileOpen;
VAR i, k, err: INTEGER;
    s, t: LineStr;
    c: CHAR;
    free: BOOLEAN;
    info: Fs_Info;
    path: Pathname;
BEGIN
  s := '';
  i := 0;
  WHILE (i < zDLen) AND (ORD (zBuf[i]) <> 0) DO
    BEGIN
      c := zBuf[i];
      IF (c = '/') OR (c = ':') OR (ORD (c) = 92) THEN s := ''
      ELSE IF LENGTH (s) < 32 THEN
        BEGIN
          IF (ORD (c) < 32) OR (c = '-') OR (ORD (c) >= 127) THEN c := '_';
          s := CONCAT (s, ' ');
          s[LENGTH (s)] := c;
        END;
      i := i + 1;
    END;
  IF LENGTH (s) = 0 THEN s := 'ZMODEM file';
  zSize := -1;
  i := i + 1;
  IF i < zDLen THEN
    BEGIN
      zSize := 0;
      WHILE (i < zDLen) AND (ORD (zBuf[i]) >= 48) AND (ORD (zBuf[i]) <= 57) DO
        BEGIN
          IF zSize < 200000000 THEN zSize := zSize * 10 + ORD (zBuf[i]) - 48;
          i := i + 1;
        END;
    END;
  t := s;
  k := 0;
  free := FALSE;
  err := 0;
  WHILE (NOT free) AND (k < 10) DO
    BEGIN
      path := t;
      LOOKUP (err, path, info);
      IF err > 0 THEN free := TRUE
      ELSE
        BEGIN
          k := k + 1;
          IF LENGTH (s) > 30 THEN t := COPY (s, 1, 30) ELSE t := s;
          t := CONCAT (t, '.', ' ');
          t[LENGTH (t)] := CHR (48 + k);
        END;
    END;
  zName := t;
  IF free THEN
    BEGIN
      MAKE_FILE (err, path, 0);
      IF err <= 0 THEN OPEN (err, path, zRef, [dwrite]);
    END;
  IF (NOT free) OR (err > 0) THEN
    BEGIN
      zRef := -1;
      ZPutHex (zfSkip, 0);
      s := CONCAT ('Not received: ', zName, ' could not be made on the Lisa (Lisa OS error ');
      AddNum (s, err);
      StSet (CONCAT (s, ').'));
    END
  ELSE
    BEGIN
      zPos := 0;
      zStart := Millis;
      zShown := 0;
      ZCtl (zfRPos, 0);
      ZProgress;
    END;
END;

{ a piece's bytes into the file, where it says they go }
PROCEDURE ZWrite;
VAR err: INTEGER;
    done: LONGINT;
    s: LineStr;
BEGIN
  err := 0;
  IF zDLen > 0 THEN WRITE_DATA (err, zRef, ORD4 (@zBuf), zDLen, done, absolute, zPos);
  IF err > 0 THEN
    BEGIN
      s := 'The Lisa could not write the file (Lisa OS error ';
      AddNum (s, err);
      ZEnd (CONCAT (s, '): transfer stopped.'), TRUE);
    END
  ELSE zPos := zPos + zDLen;
END;

{ a piece read to its check: good, into the file (and with ZCRCQ and ZCRCW answered with ZACK); bad (a wrong
  check, too long, a byte escaped as ZMODEM never does), ZRPOS from where the file is whole }
PROCEDURE ZPieceEnd;
VAR ok: BOOLEAN;
    e: INTEGER;
BEGIN
  IF zUse32 THEN ok := zC32 = -558161693 ELSE ok := zC16 = 0;     { the checks' remainders: $DEBB20E3 and 0 }
  ok := ok AND NOT zBad;
  e := zDEnd;
  zIn := ziHunt;
  IF NOT ok THEN
    BEGIN
      IF zWhat = zfData THEN ZCtl (zfRPos, zPos) ELSE ZPutHex (zfNak, 0);
    END
  ELSE IF zWhat = zfSInit THEN ZPutHex (zfAck, 1)
  ELSE IF zWhat = zfFile THEN ZFileOpen
  ELSE IF zWhat = zfData THEN
    BEGIN
      zTime := Millis;
      zTries := 0;
      ZWrite;
      IF zMode = 1 THEN
        BEGIN
          IF (e = zeCrcG) OR (e = zeCrcQ) THEN ZPieceGo (zfData);
          IF (e = zeCrcQ) OR (e = zeCrcW) THEN ZPutHex (zfAck, zPos);
          ZProgress;
        END;
    END;
END;

{ sending: ZFILE and its piece, the name (what follows the path's last -) and the length }
PROCEDURE ZFileHdr;
VAR i, n: INTEGER;
    s: LineStr;
BEGIN
  zSt := zsFile;
  ZPutBin (zfFile, 16777216);                            { ZF0 = ZCBIN: the bytes as they are }
  n := 0;
  FOR i := 1 TO LENGTH (zName) DO
    BEGIN
      zBuf[n] := zName[i];
      n := n + 1;
    END;
  zBuf[n] := CHR (0);
  n := n + 1;
  s := '';
  AddNum (s, zSize);
  FOR i := 1 TO LENGTH (s) DO
    BEGIN
      zBuf[n] := s[i];
      n := n + 1;
    END;
  zBuf[n] := CHR (0);
  ZPutData (n + 1, zeCrcW);
END;

{ sending: what waits for an answer sent again }
PROCEDURE ZResend;
BEGIN
  IF zSt = zsInit THEN ZPutHex (zfRqInit, 0)
  ELSE IF zSt = zsFile THEN ZFileHdr
  ELSE IF zSt = zsEof THEN ZPutBin (zfEof, zSize)
  ELSE IF zSt = zsFin THEN ZPutHex (zfFin, 0);
END;

{ the words for the end of receiving }
PROCEDURE ZGotAll;
VAR s: LineStr;
BEGIN
  IF zFiles = 0 THEN s := 'No file was received.'
  ELSE
    BEGIN
      s := '';
      AddNum (s, zFiles);
      IF zFiles = 1 THEN s := CONCAT (s, ' file received: ') ELSE s := CONCAT (s, ' files received, the last ');
      s := CONCAT (s, zName, ', ');
      AddNum (s, (zPos + 1023) DIV 1024);
      s := CONCAT (s, ' KB.');
    END;
  ZEnd (s, FALSE);
END;

{ receiving: a header from the sender }
PROCEDURE ZRxHdr (t: INTEGER; p: LONGINT);
VAR err: INTEGER;
BEGIN
  IF t = zfRqInit THEN ZCtl (zfRInit, zRxFlags)
  ELSE IF t = zfSInit THEN ZPieceGo (t)
  ELSE IF t = zfFile THEN
    BEGIN
      IF zRef >= 0 THEN ZCtl (zfRPos, zPos) ELSE ZPieceGo (t);   { ZFILE again: ZRPOS was not heard }
    END
  ELSE IF t = zfData THEN
    BEGIN
      IF (zRef >= 0) AND (p = zPos) THEN ZPieceGo (t)
      ELSE IF zRef >= 0 THEN ZCtl (zfRPos, zPos);           { not where this end is: from where it is }
    END
  ELSE IF t = zfEof THEN
    BEGIN
      IF (zRef >= 0) AND (p = zPos) THEN
        BEGIN
          CLOSE_OBJECT (err, zRef);
          zRef := -1;
          zFiles := zFiles + 1;
          ZCtl (zfRInit, zRxFlags);
        END;
    END
  ELSE IF t = zfFin THEN
    BEGIN
      ZPutHex (zfFin, 0);
      zTail := 6;                                         { the sender's CR LF and "OO" passed over }
      ZGotAll;
    END
  ELSE IF t = zfNak THEN ZPutHex (zLastT, zLastP);
END;

{ sending: a header from the receiver }
PROCEDURE ZTxHdr (t: INTEGER; p: LONGINT);
VAR f, err: INTEGER;
    s: LineStr;
BEGIN
  IF t = zfRInit THEN
    BEGIN
      IF (zSt = zsInit) OR (zSt = zsFile) THEN
        BEGIN
          f := zHdr[4];                                   { ZF0: what the receiver can do }
          zRx32 := ODD (f DIV 32);                        { CANFC32 }
          zEscAll := ODD (f DIV 64);                      { ESCCTL }
          ZFileHdr;
        END
      ELSE IF zSt = zsEof THEN
        BEGIN
          CLOSE_OBJECT (err, zRef);
          zRef := -1;
          zSt := zsFin;
          ZPutHex (zfFin, 0);
        END;
    END
  ELSE IF (t = zfRPos) AND ((zSt = zsFile) OR (zSt = zsData) OR (zSt = zsEof)) THEN
    BEGIN
      IF (p < 0) OR (p > zSize) THEN p := 0;
      zPos := p;
      zSt := zsData;
      ZPutBin (zfData, zPos);
    END
  ELSE IF (t = zfSkip) AND (zSt <> zsFin) THEN
    BEGIN
      CLOSE_OBJECT (err, zRef);
      zRef := -1;
      zSt := zsFin;
      zSkipped := TRUE;
      ZPutHex (zfFin, 0);
    END
  ELSE IF (t = zfFin) AND (zSt = zsFin) THEN
    BEGIN
      TelPut (79);                                        { "OO": over and out }
      TelPut (79);
      IF zSkipped THEN s := CONCAT ('Not sent: the far end skipped ', zName, '.')
      ELSE
        BEGIN
          s := CONCAT ('Sent ', zName, ', ');
          AddNum (s, (zSize + 1023) DIV 1024);
          s := CONCAT (s, ' KB.');
        END;
      ZEnd (s, FALSE);
    END
  ELSE IF t = zfNak THEN ZResend
  ELSE IF (t = zfAbort) OR (t = zfFErr) THEN ZEnd ('The far end refused the file: transfer stopped.', TRUE);
END;

{ a header whose check was right: its type and position (or flags) }
PROCEDURE ZHeader;
VAR p: LONGINT;
BEGIN
  p := zHdr[1] + ORD4 (zHdr[2]) * 256 + ORD4 (zHdr[3]) * 65536 + ORD4 (zHdr[4] MOD 128) * 16777216;
  zTime := Millis;
  zTries := 0;
  IF zMode = 1 THEN ZRxHdr (zHdr[0], p) ELSE ZTxHdr (zHdr[0], p);
END;

{ a byte as ZMODEM escapes them: the byte; -1 nothing yet (a ZDLE, or XON or XOFF, which are not the far
  end's data); 256 and a piece's end (ZCRCE to ZCRCW); -2 an escape ZMODEM never makes }
FUNCTION ZUnesc (n: INTEGER): INTEGER;
BEGIN
  ZUnesc := n;
  IF zEsc THEN
    BEGIN
      zEsc := FALSE;
      IF (n >= zeCrcE) AND (n <= zeCrcW) THEN ZUnesc := 256 + n
      ELSE IF n = 108 THEN ZUnesc := 127                  { ZRUB0 }
      ELSE IF n = 109 THEN ZUnesc := 255                  { ZRUB1 }
      ELSE IF ((n >= 64) AND (n <= 95)) OR ((n >= 192) AND (n <= 223)) THEN ZUnesc := n - 64
      ELSE ZUnesc := -2;
    END
  ELSE IF n = zkDle THEN
    BEGIN
      zEsc := TRUE;
      ZUnesc := -1;
    END
  ELSE IF (n = 17) OR (n = 19) OR (n = 145) OR (n = 147) THEN ZUnesc := -1;
END;

{ a hex header's digit: two to a byte, seven bytes with the check }
PROCEDURE ZHexIn (n: INTEGER);
VAR v: INTEGER;
BEGIN
  v := -1;
  IF (n >= 48) AND (n <= 57) THEN v := n - 48
  ELSE IF (n >= 97) AND (n <= 102) THEN v := n - 87
  ELSE IF (n >= 65) AND (n <= 70) THEN v := n - 55;
  IF v < 0 THEN zIn := ziHunt
  ELSE IF zNib < 0 THEN zNib := v
  ELSE
    BEGIN
      v := zNib * 16 + v;
      zNib := -1;
      IF zHLen < 5 THEN zHdr[zHLen] := v;
      zC16 := ZCrc16 (zC16, v);
      zHLen := zHLen + 1;
      IF zHLen = 7 THEN
        BEGIN
          zIn := ziHunt;
          zUse32 := FALSE;                                { a piece after a hex header (lsz -e's ZSINIT) }
          zHexTail := 2;                                  { comes after its CR LF, with a 16-bit check }
          IF zC16 = 0 THEN ZHeader;
        END;
    END;
END;

{ a binary header's byte, unescaped: five and the check's two or four }
PROCEDURE ZBinIn (c: INTEGER);
BEGIN
  IF (c < 0) OR (c > 255) THEN zIn := ziHunt
  ELSE
    BEGIN
      IF zHLen < 5 THEN zHdr[zHLen] := c;
      IF zKind = 32 THEN zC32 := ZCrc32 (zC32, c) ELSE zC16 := ZCrc16 (zC16, c);
      zHLen := zHLen + 1;
      IF ((zKind = 32) AND (zHLen = 9)) OR ((zKind = 16) AND (zHLen = 7)) THEN
        BEGIN
          zIn := ziHunt;
          zUse32 := zKind = 32;
          zHexTail := 0;
          IF ((zKind = 32) AND (zC32 = -558161693)) OR ((zKind = 16) AND (zC16 = 0)) THEN ZHeader;
        END;
    END;
END;

{ a piece's byte, unescaped: into zBuf until its end, then the check }
PROCEDURE ZDataIn (c: INTEGER);
BEGIN
  IF c = -2 THEN
    BEGIN
      zBad := TRUE;
      ZPieceEnd;
    END
  ELSE IF zDEnd = 0 THEN
    BEGIN
      IF c >= 256 THEN
        BEGIN
          zDEnd := c - 256;
          IF zUse32 THEN zC32 := ZCrc32 (zC32, zDEnd) ELSE zC16 := ZCrc16 (zC16, zDEnd);
        END
      ELSE
        BEGIN
          IF zDLen < zBufMax THEN
            BEGIN
              zBuf[zDLen] := CHR (c);
              zDLen := zDLen + 1;
            END
          ELSE zBad := TRUE;
          IF zUse32 THEN zC32 := ZCrc32 (zC32, c) ELSE zC16 := ZCrc16 (zC16, c);
        END;
    END
  ELSE IF c >= 256 THEN
    BEGIN
      zBad := TRUE;
      ZPieceEnd;
    END
  ELSE
    BEGIN
      IF zUse32 THEN zC32 := ZCrc32 (zC32, c) ELSE zC16 := ZCrc16 (zC16, c);
      zDChk := zDChk + 1;
      IF (zUse32 AND (zDChk = 4)) OR ((NOT zUse32) AND (zDChk = 2)) THEN ZPieceEnd;
    END;
END;

{ a byte from the far end during a transfer: headers looked for (* ZDLE and A, B or C) and read, pieces read
  after the headers that have them; five CANs in a row are the far end giving up }
PROCEDURE ZByte (n: INTEGER);
VAR c: INTEGER;
BEGIN
  IF n = zkDle THEN zCans := zCans + 1 ELSE zCans := 0;
  IF zCans >= 5 THEN ZEnd ('The far end stopped the transfer.', FALSE)
  ELSE IF zIn = ziHunt THEN
    BEGIN
      IF n = zkPad THEN zIn := ziPad;
    END
  ELSE IF zIn = ziPad THEN
    BEGIN
      IF n = zkDle THEN zIn := ziPadDle
      ELSE IF n <> zkPad THEN zIn := ziHunt;
    END
  ELSE IF zIn = ziPadDle THEN
    BEGIN
      zHLen := 0;
      zEsc := FALSE;
      zC16 := 0;
      zC32 := -1;
      zNib := -1;
      IF n = zkBin THEN
        BEGIN
          zIn := ziBin;
          zKind := 16;
        END
      ELSE IF n = zkBin32 THEN
        BEGIN
          zIn := ziBin;
          zKind := 32;
        END
      ELSE IF n = zkHex THEN
        BEGIN
          zIn := ziHex;
          zKind := 0;
        END
      ELSE IF n = zkPad THEN zIn := ziPad
      ELSE zIn := ziHunt;
    END
  ELSE IF zIn = ziHex THEN ZHexIn (n)
  ELSE IF (zIn = ziData) AND (zHexTail > 0) AND ((n = 13) OR (n = 141) OR (n = 10) OR (n = 138)) THEN
    zHexTail := zHexTail - 1
  ELSE
    BEGIN
      c := ZUnesc (n);
      IF c <> -1 THEN
        BEGIN
          IF zIn = ziBin THEN ZBinIn (c) ELSE ZDataIn (c);
        END;
    END;
END;

{ receiving begins: ZRINIT, this end's abilities (full duplex, receiving while writing, 32-bit checks) }
PROCEDURE ZRecvGo;
BEGIN
  zHeld := FALSE;
  zMode := 1;
  zIn := ziHunt;
  zEsc := FALSE;
  zCans := 0;
  zRef := -1;
  zFiles := 0;
  zPos := 0;
  zSize := -1;
  zName := '';
  zTime := Millis;
  zTries := 0;
  zShown := 0;
  ZCtl (zfRInit, zRxFlags);
  StSet ('Receiving: waiting for the far end. Apple-period stops it.');
END;

{ the far end's ZMODEM seen in what it sends: * * ZDLE B 0 0 (ZRQINIT: it offers a file) starts receiving,
  when Transfer, Receive Automatically is checked; * * ZDLE B 0 1 (ZRINIT: it waits for one) is told }
PROCEDURE ZSpot (n: INTEGER);
BEGIN
  CASE zSpotted OF
    0: IF n = zkPad THEN zSpotted := 1;
    1: IF n = zkDle THEN zSpotted := 2 ELSE IF n <> zkPad THEN zSpotted := 0;
    2: IF n = zkHex THEN zSpotted := 3 ELSE IF n = zkPad THEN zSpotted := 1 ELSE zSpotted := 0;
    3: IF n = 48 THEN zSpotted := 4 ELSE IF n = zkPad THEN zSpotted := 1 ELSE zSpotted := 0;
    4: BEGIN
         zSpotted := 0;
         IF zAsk THEN BEGIN END
         ELSE IF (n = 48) AND zAuto THEN ZRecvGo
         ELSE IF zHeld THEN BEGIN END
         ELSE IF n = 48 THEN StSet ('The far end offers a file: Transfer, Receive a File takes it.')
         ELSE IF n = 49 THEN StSet ('The far end waits for a file: Transfer, Send a Lisa File sends one.');
       END;
    OTHERWISE
      zSpotted := 0;
  END;
END;

{ sending begins: the Lisa file opened, ZRQINIT sent }
PROCEDURE ZSendGo (name: LineStr);
VAR err, i: INTEGER;
    s: LineStr;
    info: Fs_Info;
    path: Pathname;
BEGIN
  path := name;
  LOOKUP (err, path, info);
  IF err <= 0 THEN OPEN (err, path, zRef, [dread]);
  IF err > 0 THEN
    BEGIN
      zRef := -1;
      s := 'Lisa OS error ';
      AddNum (s, err);
      StSet (CONCAT (s, ' opening ', name, '.'));
      zHeld := TRUE;
    END
  ELSE
    BEGIN
      zSize := info.size;
      zName := '';
      FOR i := 1 TO LENGTH (name) DO
        IF name[i] = '-' THEN zName := ''
        ELSE IF LENGTH (zName) < 32 THEN
          BEGIN
            zName := CONCAT (zName, ' ');
            zName[LENGTH (zName)] := name[i];
          END;
      zMode := 2;
      zSt := zsInit;
      zPos := 0;
      zRx32 := FALSE;
      zEscAll := FALSE;
      zSkipped := FALSE;
      zIn := ziHunt;
      zEsc := FALSE;
      zCans := 0;
      zTime := Millis;
      zTries := 0;
      zStart := zTime;
      zShown := 0;
      ZPutHex (zfRqInit, 0);
      StSet (CONCAT ('Sending ', zName, ': waiting for the far end. Apple-period stops it.'));
    END;
END;

{ sending: the next piece, when the bytes waiting for the far end leave room for it with every byte escaped;
  the last ends the frame (ZCRCE) and ZEOF follows }
PROCEDURE ZPump;
VAR err, e: INTEGER;
    want, got: LONGINT;
BEGIN
  IF (zMode = 2) AND (zSt = zsData) AND (txLen <= txMax - zRoom) THEN
    BEGIN
      want := zSize - zPos;
      IF want > zPiece THEN want := zPiece;
      IF want < 0 THEN want := 0;
      err := 0;
      got := 0;
      IF want > 0 THEN READ_DATA (err, zRef, ORD4 (@zBuf), want, got, absolute, zPos);
      IF (err > 0) OR (got <> want) THEN ZEnd ('The Lisa could not read the file: transfer stopped.', TRUE)
      ELSE
        BEGIN
          zPos := zPos + got;
          IF zPos >= zSize THEN e := zeCrcE ELSE e := zeCrcG;
          ZPutData (want, e);
          zTime := Millis;
          IF e = zeCrcE THEN
            BEGIN
              zSt := zsEof;
              ZPutBin (zfEof, zSize);
            END;
          ZProgress;
        END;
    END;
END;

{ ten seconds with nothing from the far end: what waits for an answer sent again, five times, then the
  transfer given up }
PROCEDURE ZTick;
VAR t: LONGINT;
BEGIN
  IF zMode <> 0 THEN
    BEGIN
      t := Millis;
      IF (t - zTime > zWaitMs) OR (t < zTime) THEN
        BEGIN
          zTime := t;
          zTries := zTries + 1;
          IF zTries > 5 THEN ZEnd ('The far end stopped answering: transfer stopped.', TRUE)
          ELSE IF zMode = 1 THEN ZPutHex (zLastT, zLastP)
          ELSE ZResend;
        END;
    END;
END;

{ a byte of the far end's with telnet's own taken out: to ZMODEM during a transfer, else to the screen and
  looked at for a transfer's start. Outside telnet's binary a CR comes as CR NUL: the NUL is not the far
  end's. After a transfer the sender's last bytes (CR, LF, XON and the "OO") are passed over. }
PROCEDURE TelData (n: INTEGER);
BEGIN
  IF crBefore AND (n = 0) AND NOT telBinIn THEN crBefore := FALSE
  ELSE
    BEGIN
      crBefore := n = 13;
      IF (zTail > 0) AND ((n = 79) OR (n = 13) OR (n = 10) OR (n = 138) OR (n = 17)) THEN zTail := zTail - 1
      ELSE
        BEGIN
          zTail := 0;
          IF zMode <> 0 THEN ZByte (n)
          ELSE
            BEGIN
              ZSpot (n);
              TelShow (n);
            END;
        END;
    END;
END;

{ the status line's question, Send which Lisa file?: the keys edit its answer, Return sends the file }
PROCEDURE ZAskKey (c: CHAR);
VAR n: INTEGER;
BEGIN
  n := ORD (c);
  IF n = 8 THEN
    BEGIN
      IF LENGTH (zAskText) > 0 THEN zAskText := COPY (zAskText, 1, LENGTH (zAskText) - 1);
    END
  ELSE IF n = 13 THEN
    BEGIN
      zAsk := FALSE;
      IF LENGTH (zAskText) > 0 THEN ZSendGo (zAskText) ELSE StSet ('');
    END
  ELSE IF (n >= 32) AND (n < 127) AND (LENGTH (zAskText) < 60) THEN
    BEGIN
      zAskText := CONCAT (zAskText, ' ');
      zAskText[LENGTH (zAskText)] := c;
    END;
  IF zAsk THEN StSet (CONCAT ('Send which Lisa file? ', zAskText, '_'));
END;

PROCEDURE TelByte (n: INTEGER);
BEGIN
  CASE iacState OF
    0: IF n = 255 THEN iacState := 1 ELSE TelData (n);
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
       ELSE IF n = 255 THEN
         BEGIN                                            { IAC IAC: the far end's 255 }
           iacState := 0;
           TelData (255);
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
      telBin := FALSE;
      telBinIn := FALSE;
      crBefore := FALSE;
      zSpotted := 0;
      zTail := 0;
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
  IF breakNow AND zAsk THEN
    BEGIN                                                 { Apple-period: the question taken back }
      zAsk := FALSE;
      StSet ('');
    END
  ELSE IF breakNow AND (zMode <> 0) THEN ZEnd ('Stopped: the transfer was given up.', TRUE)
  ELSE IF breakNow THEN TelEnd ('Connection closed.')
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

{$S }    { back to the main segment }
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
{ blinking text: every half second its cells hidden or shown again, on the rows that have any }
PROCEDURE BlinkNow;
VAR i: INTEGER;
    t: LONGINT;
BEGIN
  t := Millis;
  IF blinkNext - t > blinkMs THEN blinkNext := t;          { the clock went back }
  IF t >= blinkNext THEN
    BEGIN
      blinkNext := t + blinkMs;
      blinkOff := NOT blinkOff;
      FOR i := 0 TO lastRow DO
        IF rowBlink[i] THEN
          BEGIN
            dirty[i] := TRUE;
            anyDirty := TRUE;
          END;
    END;
END;

PROCEDURE NetTurn;
VAR err, k: INTEGER;
    changed: BOOLEAN;
    ms: LONGINT;
BEGIN
  ms := 100;
  IF (zMode = 2) AND (zSt = zsData) THEN ms := 0;        { a file being sent: no waiting }
  NetWait (err, ms, changed);
  IF mode = mdLook THEN LookNow
  ELSE IF mode = mdPing THEN PingNow
  ELSE IF (mode = mdConn) OR (mode = mdTel) THEN TelNow;
  IF mode = mdTel THEN
    BEGIN
      ZTick;
      FOR k := 1 TO 4 DO
        BEGIN
          ZPump;
          TelSend;
        END;
    END;
  breakNow := FALSE;
  BlinkNow;
  IF anyDirty THEN Repaint;
  IF stDirty THEN DrawStatus;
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

{ the Screen menu's choices, checked or not }
PROCEDURE ScrChecks;
BEGIN
  CheckItem (scrMenu, 5, iceCol);
  CheckItem (scrMenu, 6, utfOn);
  CheckItem (scrMenu, 7, bsDel);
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
  StartMenu (netMenu, netId, 'Terminal');
  PutKeyed (netMenu, 'Stop the Command', '.');
  PutBytes (netMenu, 'Clear the Window', TRUE);
  PutBytes (netMenu, 'Start the Network Again', TRUE);
  EndMenu (netMenu);
  { looking back (also Apple and the up and down arrows) and the choices a BBS or a Unix host may want }
  StartMenu (scrMenu, scrId, 'Screen');
  PutBytes (scrMenu, 'Look Back', TRUE);
  PutBytes (scrMenu, 'Look Forward', TRUE);
  PutBytes (scrMenu, 'Show the Latest', TRUE);
  PutBytes (scrMenu, '-', TRUE);
  PutBytes (scrMenu, 'Blink Means Bright (iCE)', TRUE);
  PutBytes (scrMenu, 'UTF-8 Characters', TRUE);
  PutBytes (scrMenu, 'Backspace Sends DEL', TRUE);
  EndMenu (scrMenu);
  DisableItem (scrMenu, 4);
  ScrChecks;
  { ZMODEM: a file sent, a file received when the far end did not start it, its offers taken at once }
  StartMenu (trMenu, trId, 'Transfer');
  PutBytes (trMenu, 'Send a Lisa File...', TRUE);
  PutBytes (trMenu, 'Receive a File', TRUE);
  PutBytes (trMenu, 'Receive Automatically', TRUE);
  PutBytes (trMenu, '-', TRUE);
  PutBytes (trMenu, 'Stop the Transfer', TRUE);
  EndMenu (trMenu);
  DisableItem (trMenu, 4);
  CheckItem (trMenu, 3, zAuto);
END;

PROCEDURE ShowMenus;
BEGIN
  InsertMenu (fileMenu, 0);
  InsertMenu (netMenu, 0);
  InsertMenu (scrMenu, 0);
  InsertMenu (trMenu, 0);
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
      OTHERWISE
        ;
    END
  ELSE IF menu = scrId THEN
    BEGIN
      CASE item OF
        1: BkMove (nRows DIV 2);
        2: BkMove (-(nRows DIV 2));
        3: BkMove (-bkView);
        5: BEGIN
             iceCol := NOT iceCol;
             AnsiPen;
           END;
        6: BEGIN
             utfOn := NOT utfOn;
             utfNeed := 0;
           END;
        7: bsDel := NOT bsDel;
        OTHERWISE
          ;
      END;
      ScrChecks;
    END
  ELSE IF menu = trId THEN
    BEGIN
      CASE item OF
        1: IF (mode = mdTel) AND (zMode = 0) THEN
             BEGIN
               zAsk := TRUE;
               zHeld := FALSE;
               zAskText := '';
               StSet ('Send which Lisa file? _');
             END
           ELSE IF zMode <> 0 THEN StSet ('A transfer is under way: Stop the Transfer ends it.')
           ELSE StSet ('Files go in a telnet session: telnet to the far end first.');
        2: IF (mode = mdTel) AND (zMode = 0) THEN ZRecvGo
           ELSE IF zMode <> 0 THEN StSet ('A transfer is under way: Stop the Transfer ends it.')
           ELSE StSet ('Files come in a telnet session: telnet to the far end first.');
        3: zAuto := NOT zAuto;
        5: IF (zMode <> 0) OR zAsk THEN breakNow := TRUE;
        OTHERWISE
          ;
      END;
      CheckItem (trMenu, 3, zAuto);
    END;
  HiliteMenu (0);
  IF stDirty THEN DrawStatus;
END;

{ ---------------- events ---------------- }

{ ---- the commands typed before ---- }

{ 16 December 2026: Lisa Pascal works out both sides of an OR, so the test of the last line kept is made only
  when there is one; (histN = 0) OR (histText[histN - 1] ...) read entry -1, which the range check stops by
  ending the program, and the desktop said it was "having technical difficulties" after every command }
PROCEDURE HistKeep;
VAR i: INTEGER;
    fresh: BOOLEAN;
BEGIN
  fresh := LENGTH (cmdText) > 0;
  IF fresh AND (histN > 0) THEN fresh := histText[histN - 1] <> cmdText;
  IF fresh THEN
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
  session the four go to the far end as a VT100's (ESC [ A to D, or ESC O A to D) }
PROCEDURE DoArrow (k: INTEGER);
BEGIN
  IF mode = mdTel THEN
    BEGIN
      TelPut (27);
      IF curKeys THEN TelPut (79) ELSE TelPut (91);       { ESC O with the cursor keys mode (ESC [ ? 1 h) }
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
  ELSE IF (mode = mdTel) AND zAsk THEN
    BEGIN
      IF NOT apple THEN ZAskKey (c);
    END
  ELSE IF (mode = mdTel) AND (zMode <> 0) THEN
    BEGIN                                                 { a transfer: the keys wait }
    END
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
          IF newLnMode OR NOT telBin THEN TelPut (10);    { telnet's CR LF; binary: CR alone }
          IF NOT telEcho THEN
            BEGIN
              TermOut (CHR (13));
              TermOut (CHR (10));
            END;
        END
      ELSE IF n = 8 THEN
        BEGIN
          IF bsDel THEN TelPut (127) ELSE TelPut (8);
          IF NOT telEcho THEN TermOut (c);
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
  IF stDirty THEN DrawStatus;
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
            Say ('Aurora68 Terminal. Type help for the commands.');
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
VAR menu, item, k: INTEGER;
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
          { Apple-period is the Terminal menu's Stop the Command; the other Apple keys are the far end's
            control characters in a telnet session and go to DoKey }
          { Apple and the up and down arrows look back at the lines kept above the screen; any other key
            brings the screen back first }
          menu := 0;
          k := ORD (theEvent.keyCap);
          IF theEvent.appleKey AND ((k = kcUp) OR (k = kcDown)) THEN
            BEGIN
              IF k = kcUp THEN BkMove (nRows DIV 2) ELSE BkMove (-(nRows DIV 2));
            END
          ELSE
            BEGIN
              IF theEvent.appleKey THEN MenuKey (theEvent.ascii, menu, item);
              IF menu <> 0 THEN DoMenu (menu, item)
              ELSE
                BEGIN
                  IF bkView > 0 THEN BkMove (-bkView);
                  IF (NOT theEvent.appleKey) AND ((k = kcUp) OR (k = kcDown) OR (k = kcLeft) OR (k = kcRight)) THEN
                    DoArrow (k)
                  ELSE DoKey (theEvent.ascii, theEvent.appleKey);
                END;
            END;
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
  bbsDark := FALSE;
  iceCol := FALSE;
  utfOn := FALSE;
  bsDel := FALSE;
  telBin := FALSE;
  telBinIn := FALSE;
  crBefore := FALSE;
  stText := '';
  stDirty := FALSE;
  zAuto := TRUE;
  zAsk := FALSE;
  zHeld := FALSE;
  zAskText := '';
  zSpotted := 0;
  zTail := 0;
  zMode := 0;
  zIn := ziHunt;
  zRef := -1;
  zSt := 0;
  zUse32 := FALSE;
  zHexTail := 0;
  zKind := 0;
  zCans := 0;
  zEsc := FALSE;
  zName := '';
  blinkOff := FALSE;
  blinkNext := 0;
  bkHead := 0;
  bkCount := 0;
  bkView := 0;
  lastCh := 0;
  saveFg := 0;
  saveBg := 0;
  saveAtt := 0;
  saveBold := FALSE;
  saveRev := FALSE;
  saveGfx := FALSE;
  IF there THEN
    IF A68Call (regLevel, 0) >= 8 THEN
      BEGIN
        colOK := A68Call (regColour, 0) = 1;
        colWide := colOK AND (A68Call (regLevel, 0) >= 9);
      END;
  FOR err := 0 TO lastRow DO
    BEGIN
      rowCol[err] := FALSE;
      rowBlink[err] := FALSE;
    END;
  { code page 437: 179 to 218, the arms of each line character (up, down, left, right); 128 to 175 and 224
    to 255 as plain characters }
  boxTab := CONCAT ('1100111011202210021001202220220002202020201010200110100110110111110100111111',
                    '1102', '2201200202022022022222020022222210222011012202112001100201020201221111221010',
                    '0101');
  pcTab := CONCAT ('CueaaaaceeeiiiAAEaAooouuyOUcLYPfaiounNao?--??!<>', 'aBGpSsutFOOd8oen=+><||/~o..vn2# ');
  { UTF-8: U+2500 to U+259F as code page 437 (UtfChar), U+00A0 to U+00FF as plain characters }
  utfBox := CONCAT ('<<++<<++<<++RRRR77778888QQQQ;;;;;;;;,,,,,,,,::::::::99999999================EE22',
                    'E2MNA0/3LK@654>?D-.1IJCGHBPOFR7Q8!xx<+<+<+<+<+<+WTTTTTSSSSSUUU||V()*W|TTWS)SSW)S');
  latTab := CONCAT (' !cLoY|S"ca<--R-o+23`uP.,1o>424?AAAAAAACEEEEIIII',
                    'DNOOOOOxOUUUUYPsaaaaaaaceeeeiiiidnooooo/ouuuuypy');
  FOR err := 0 TO 7 DO
    IF ODD (err) THEN
      BEGIN
        shade[1][err] := $22;
        shade[2][err] := $55;
        shade[3][err] := $DD;
      END
    ELSE
      BEGIN
        shade[1][err] := $88;
        shade[2][err] := $AA;
        shade[3][err] := $77;
      END;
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
