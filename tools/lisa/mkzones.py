#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# mkzones.py - the time zones Aurora68 Clock offers, as Linux names them (Region/City, from the tz database), and
# the file the Clock reads them from on the Lisa's disk.
#
# Backstory (16 December 2026). The owner asked: "add a settings screen for the Aurora clock with the ability to
# set the timezone using same breakdown as Linux uses". Linux takes its zones from the tz database (IANA's tzdata,
# public domain): a zone is a region and a place, Europe/London or Australia/Sydney, and the regions are the ones
# Debian's and Ubuntu's own chooser shows (Africa, America, Antarctica, Arctic, Asia, Atlantic, Australia,
# Europe, Indian, Pacific, and Etc for fixed offsets). The places are zone.tab's, one for each country's own
# zones (the list tzselect offers), with Etc/UTC and the twenty-six Etc/GMT offsets.
#
# A Lisa has no room for tzdata's history. What it needs of a zone is the rule in force now, which every compiled
# zone carries at its end as a POSIX TZ string ("AEST-10AEDT,M10.1.0,M4.1.0/3"); the kernel's lisa.tz= takes the
# same strings (emu68/src/psmac/psmac_ntp.c). zones.txt (beside the Clock's source) is that list, made from a
# tzdata by `mkzones.py table ZONEINFO > zones.txt` and committed, so that every build makes the same disk; the
# tzdata version is its first line. In tzdata 2026e every rule is of the M form (month, week, weekday, time);
# Asia/Gaza and Asia/Hebron follow Ramadan, which no rule can, and their rule is tzdata's own approximation.
#
#   mkzones.py table ZONEINFO           zones.txt from a compiled tzdata (/usr/share/zoneinfo), on stdout
#   mkzones.py build ZONES.TXT OUT      the Lisa's file ({T70}zones), below
#   mkzones.py check ZONES.TXT          the Clock's own sums (zone_at, as a68clock.pas has them) against Python's
#                                       zoneinfo, every half hour of 2027 to 2036, for every zone
#
# The Lisa's file, big-endian: a header of 16 bytes ('A68Z', version 1, regions, zones, a zone's size, 4 bytes
# of 0); the regions from byte 16, 20 bytes each (the name as a Pascal string in 16 bytes, the first zone's
# number from 0, the count); the zones from byte 256, 100 bytes each, by region and then by name: the name as a
# Pascal string in 32 bytes, the rule in 48, and ten words: standard and summer offsets in minutes east of UTC;
# summer time's start as month (0: none), week (1 to 5, 5 the last), weekday (0 Sunday) and minutes after local
# midnight in standard time; its end the same, in summer time.
import os
import struct
import sys

REGIONS = ['Africa', 'America', 'Antarctica', 'Arctic', 'Asia', 'Atlantic', 'Australia', 'Europe', 'Indian',
           'Pacific', 'Etc']
NAME_MAX = 31
RULE_MAX = 47
ZONE_SIZE = 100
HEAD = 256


def footer(path):
    """the POSIX TZ string at the end of a compiled zone (TZif version 2 or later)"""
    with open(path, 'rb') as f:
        b = f.read()
    if b[:4] != b'TZif' or b[4:5] not in (b'2', b'3', b'4'):
        raise ValueError('%s: not a TZif file of version 2 or later' % path)
    return b.rstrip(b'\n').rsplit(b'\n', 1)[1].decode('ascii')


def table(zoneinfo):
    names = []
    with open(os.path.join(zoneinfo, 'zone.tab')) as f:
        for line in f:
            if line.startswith('#') or not line.strip():
                continue
            names.append(line.rstrip('\n').split('\t')[2])
    names.append('Etc/UTC')
    names += ['Etc/GMT%+d' % i for i in range(-14, 13) if i != 0]
    version = '?'
    zi = os.path.join(zoneinfo, 'tzdata.zi')
    if os.path.exists(zi):
        with open(zi) as f:
            first = f.readline().split()
            if len(first) == 3 and first[1] == 'version':
                version = first[2]
    out = ['# tzdata %s: Region/City and the POSIX TZ rule in force (tools/lisa/mkzones.py)' % version]
    for n in sorted(set(names), key=sortkey):
        rule = footer(os.path.join(zoneinfo, n))
        parse(rule)                                 # refuses what the Clock could not keep
        out.append('%s\t%s' % (n, rule))
    return '\n'.join(out) + '\n'


def sortkey(name):
    region, place = name.split('/', 1)
    if region == 'Etc':
        if place == 'UTC':
            return (REGIONS.index(region), -100, '')
        return (REGIONS.index(region), -int(place[3:]), '')     # Etc/GMT+12 (UTC-12) first
    return (REGIONS.index(region), 0, place)


def clock(s, i):
    """[+|-]hh[:mm[:ss]] at s[i:] as minutes, and where it ends"""
    sign = 1
    if i < len(s) and s[i] in '+-':
        sign = -1 if s[i] == '-' else 1
        i += 1
    j = i
    while j < len(s) and s[j].isdigit():
        j += 1
    if j == i:
        raise ValueError('no number at %r' % s[i:])
    parts = [int(s[i:j])]
    i = j
    while i < len(s) and s[i] == ':' and len(parts) < 3:
        j = i + 1
        while j < len(s) and s[j].isdigit():
            j += 1
        parts.append(int(s[i + 1:j]))
        i = j
    while len(parts) < 3:
        parts.append(0)
    if parts[2] != 0:
        raise ValueError('seconds in %r: the Clock keeps minutes' % s)
    return sign * (parts[0] * 60 + parts[1]), i


def name(s, i):
    if s[i] == '<':
        j = s.index('>', i)
        return j + 1
    j = i
    while j < len(s) and s[j].isalpha():
        j += 1
    if j == i:
        raise ValueError('no name at %r' % s[i:])
    return j


def rule_m(s, i):
    if s[i] != 'M':
        raise ValueError('a rule not of the M form: %r' % s[i:])
    j = i + 1
    while j < len(s) and (s[j].isdigit() or s[j] == '.'):
        j += 1
    mon, week, day = (int(x) for x in s[i + 1:j].split('.'))
    if not (1 <= mon <= 12 and 1 <= week <= 5 and 0 <= day <= 6):
        raise ValueError('a rule out of range: %r' % s[i:j])
    at = 120
    if j < len(s) and s[j] == '/':
        at, j = clock(s, j + 1)
    return (mon, week, day, at), j


def parse(rule):
    """(std, dst, start, end): offsets in minutes east, start and end as (month, week, weekday, minutes) or None"""
    i = name(rule, 0)
    west, i = clock(rule, i)
    std = -west
    if i == len(rule):
        return std, std, None, None
    i = name(rule, i)
    dst = std + 60
    if i < len(rule) and rule[i] != ',':
        west, i = clock(rule, i)
        dst = -west
    if i == len(rule) or rule[i] != ',':
        raise ValueError('summer time with no rules: %r' % rule)
    start, i = rule_m(rule, i + 1)
    if rule[i] != ',':
        raise ValueError('one rule only: %r' % rule)
    end, i = rule_m(rule, i + 1)
    if i != len(rule):
        raise ValueError('more after the rules: %r' % rule)
    return std, dst, start, end


def read_table(path):
    zones = []
    with open(path) as f:
        for line in f:
            if line.startswith('#') or not line.strip():
                continue
            n, r = line.rstrip('\n').split('\t')
            if len(n) > NAME_MAX or len(r) > RULE_MAX:
                raise ValueError('%s: too long for the Clock' % n)
            zones.append((n, r))
    return zones


def pstring(s, size):
    b = bytes([len(s)]) + s.encode('ascii')
    return b + bytes(size - len(b))


def build(zones):
    regions = []
    for k, (n, r) in enumerate(zones):
        region = n.split('/', 1)[0]
        if not regions or regions[-1][0] != region:
            regions.append([region, k, 0])
        regions[-1][2] += 1
        if len(n.split('/', 1)[1]) > 23:
            raise ValueError('%s: the place is longer than the Clock keeps (23)' % n)
    # what a68clock.pas has room for: twelve regions (ZoneHead), 160 places in one (cities)
    if len(regions) > 12 or max(c for _, _, c in regions) > 160:
        raise ValueError('more regions or places than the Clock has room for')
    head = b'A68Z' + struct.pack('>HHHH', 1, len(regions), len(zones), ZONE_SIZE) + bytes(4)
    for region, first, count in regions:
        head += pstring(region, 16) + struct.pack('>HH', first, count)
    head += bytes(HEAD - len(head))
    body = b''
    for n, r in zones:
        std, dst, start, end = parse(r)
        start = start or (0, 0, 0, 0)
        end = end or (0, 0, 0, 0)
        body += pstring(n, 32) + pstring(r, 48) + struct.pack('>10h', std, dst, *start, *end)
    return head + body


# ---- the Clock's sums, as a68clock.pas does them (days from 1 January 1900, a Monday; minutes) ----

def leap(y):
    return y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)


def month_len(y, m):
    if m == 2:
        return 29 if leap(y) else 28
    return 30 if m in (4, 6, 9, 11) else 31


def year_days(y):
    n = y - 1
    return 365 * (y - 1900) + n // 4 - n // 100 + n // 400 - 460


def days_to(y, m):
    return sum(month_len(y, i) for i in range(1, m))


def day_to_year(days):
    y = 1900 + days // 366
    while year_days(y + 1) <= days:
        y += 1
    return y


def rule_day(r, y):
    mon, week, wday, _ = r
    first = year_days(y) + days_to(y, mon)
    sun1 = (first % 7 + 1) % 7                     # 0 Sunday, as POSIX counts
    day = 1 + (wday + 7 - sun1) % 7 + (week - 1) * 7
    while day > month_len(y, mon):
        day -= 7
    return first + day - 1


def zone_at(z, t):
    """minutes east of UTC at t, minutes from 1 January 1900 UTC"""
    std, dst, start, end = z
    if start is None:
        return std
    y = day_to_year((t + std) // 1440)
    st = rule_day(start, y) * 1440 + start[3] - std
    en = rule_day(end, y) * 1440 + end[3] - dst
    if st < en:
        summer = st <= t < en
    else:
        summer = t >= st or t < en
    return dst if summer else std


def check(zones):
    import datetime
    import zoneinfo
    base = datetime.datetime(1900, 1, 1, tzinfo=datetime.timezone.utc)
    t0 = int((datetime.datetime(2027, 1, 1, tzinfo=datetime.timezone.utc) - base).total_seconds()) // 60
    t1 = int((datetime.datetime(2037, 1, 1, tzinfo=datetime.timezone.utc) - base).total_seconds()) // 60
    bad = []
    for n, r in zones:
        z = parse(r)
        tz = zoneinfo.ZoneInfo(n)
        miss = 0
        for t in range(t0, t1, 30):
            want = int((base + datetime.timedelta(minutes=t)).astimezone(tz).utcoffset().total_seconds()) // 60
            if zone_at(z, t) != want:
                miss += 1
        if miss:
            bad.append((n, miss))
    for n, miss in bad:
        print('mkzones: %s differs from zoneinfo at %d of the half hours' % (n, miss))
    print('mkzones: %d zones, %d agree with zoneinfo every half hour of 2027 to 2036' % (len(zones),
                                                                                    len(zones) - len(bad)))
    return bad


def main(argv):
    if len(argv) == 3 and argv[1] == 'table':
        sys.stdout.write(table(argv[2]))
    elif len(argv) == 4 and argv[1] == 'build':
        data = build(read_table(argv[2]))
        with open(argv[3], 'wb') as f:
            f.write(data)
    elif len(argv) == 3 and argv[1] == 'check':
        bad = check(read_table(argv[2]))
        # the two that follow Ramadan are known (above); anything else is a fault in the sums
        return 1 if [n for n, _ in bad if n not in ('Asia/Gaza', 'Asia/Hebron')] else 0
    else:
        sys.stderr.write('usage: mkzones.py table ZONEINFO | build ZONES.TXT OUT | check ZONES.TXT\n')
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
