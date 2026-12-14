/* SPDX-License-Identifier: MPL-2.0
 *
 * lisascript.h — lisarun's script mode: a Lisa driven from a text file, a line at a time, for tests and for
 * the one-command build of Lisa OS (docs/29-lisa-source.md, section 3).
 *
 * Backstory (14 December 2026): until now lisarun took clicks and keys at fixed times, which had to be found
 * again whenever the speed or a disk changed. A script waits for what it needs instead: the disks to go
 * quiet, the screen to stop changing or to match a picture, a disk to come out. The commands are in
 * lisascript.c's header comment.
 */
#ifndef LISASCRIPT_H
#define LISASCRIPT_H

#include "lisa_board.h"

struct LisaScript;

/* reads a script; 0 (with the reason on stderr) if it cannot be read or a line is not understood */
struct LisaScript *lisaScriptLoad(const char *path);
/* one step, every 10 ms of the Lisa's time: 0 running, 1 the script has ended, -1 a command failed */
int lisaScriptStep(struct LisaScript *s, struct LisaMachine *m);
/* at the end of the run: disks inserted with "save" written out if Lisa OS changed them */
void lisaScriptFinish(struct LisaScript *s, struct LisaMachine *m);

/* blink's rule by itself, for the test (tools/lisa/scripttest.c): where to take hold of what differs between
 * two screens of 720 by 364; 0 if they are the same */
int lisaScriptBlinkSpot(const uint8_t *a, const uint8_t *b, int *x, int *y);

#endif
