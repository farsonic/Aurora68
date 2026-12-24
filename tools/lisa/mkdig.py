#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
#
# mkdig.py - LisaDig's questions: checks the text they are written in, and makes the file the game reads from the
# Lisa's disk ({T76}bank).
#
# Backstory (23 December 2026). The owner asked: "can we make a Krillion style game for the Lisa. Would need to
# work on standard stock 2MB models but have a huge depth of questions and possible answers", then for its theme:
# "our Krillion game could have us sinking into the bowels of Apple and the deeper we go we get glimpses to
# legacy Apple computers and tech", its name, LisaDig, and "10,000 questions each with as many answers as
# possible each grouped by obscurity or less common". The questions and the tiers are LisaDig's own; a prompt
# asks for one thing of a kind, and a rarer answer is a deeper layer of Apple's history: iMac 10 points, Newton
# 20 (the clever pick many make), Macintosh 40, Lisa 60, Apple II 80, Apple I 100.
#
# A stock Lisa has 2 MB and the bank is meant to grow to megabytes, so the game reads one question at a time from
# the file: a few KB of tables once, then one question's record (the packed bank, below).
#
#   mkdig.py check FILE...           the text's rules (tools/lisa/a68dig/questions/README.md); a summary
#   mkdig.py build OUT FILE...       the Lisa's file, after the same checks
#   mkdig.py day BANK YYYY-MM-DD     the seven questions of that day's Daily Dig, as the game picks them
#   mkdig.py match BANK N TEXT       what the game makes of an answer typed to question N
#
# The text: "C name" sets the category; "Q prompt" starts a question; "1 answers" to "6 answers" are its tiers,
# answers separated by ";" and an answer's other accepted forms by "/", the first form the one shown.
#
# The file is the packed bank described below, from "the packed bank".
#
# An answer matches as a68dig.pas matches it: both made upper case, a leading "THE " dropped, and everything but
# A to Z and 0 to 9 left out; an exact match first, then, for answers of six or more letters, one letter wrong,
# missing, added or two swapped, if only one answer is that near.

import os
import struct
import sys
import zlib

TIERS = {1: ('iMac', 10), 2: ('Newton', 20), 3: ('Macintosh', 40), 4: ('Lisa', 60), 5: ('Apple II', 80),
         6: ('Apple I', 100)}
FLOPPY = 706 * 512      # a 400 KB diskette's room for the bank beside the program and its icon, measured on 24
                        # December 2026 on one Lisa OS initialised: 750 pages free, 38 and 5 for those, 1 for the
                        # bank's hint page (docs/28 section 92)
MAX_PROMPT = 90
MAX_SHOWN = 30
MAX_FORM = 40
DIG = 7                     # questions in a Daily Dig


def key(text):
    s = text.upper()
    if s.startswith('THE ') and len(s) > 4:
        s = s[4:]
    return ''.join(c for c in s if 'A' <= c <= 'Z' or '0' <= c <= '9')


def near(a, b):
    """one letter wrong, missing, added, or two neighbours swapped"""
    if a == b:
        return True
    la, lb = len(a), len(b)
    if abs(la - lb) > 1:
        return False
    if la == lb:
        diff = [i for i in range(la) if a[i] != b[i]]
        if len(diff) == 1:
            return True
        return len(diff) == 2 and diff[1] == diff[0] + 1 and a[diff[0]] == b[diff[1]] and a[diff[1]] == b[diff[0]]
    if la > lb:
        a, b = b, a
    i = 0
    while i < len(a) and a[i] == b[i]:
        i += 1
    return a[i:] == b[i + 1:]


class Question:
    def __init__(self, cat, prompt, where):
        self.cat, self.prompt, self.where = cat, prompt, where
        self.answers = []       # (tier, [forms])
        self.seen = set()


def parse(paths):
    qs, errors = [], []
    for path in paths:
        cat, q = None, None
        with open(path, 'rb') as f:
            raw = f.read()
        try:
            text = raw.decode('ascii')
        except UnicodeDecodeError as e:
            errors.append('%s: not ASCII (byte %d)' % (path, e.start))
            continue
        for n, line in enumerate(text.splitlines(), 1):
            where = '%s:%d' % (os.path.basename(path), n)
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            kind, _, rest = line.partition(' ')
            rest = rest.strip()
            if kind == 'C':
                cat = rest
                if not 1 <= len(cat) <= 24:
                    errors.append('%s: a category of 1 to 24 characters' % where)
            elif kind == 'Q':
                if cat is None:
                    errors.append('%s: a question before any category' % where)
                q = Question(cat or '', rest, where)
                qs.append(q)
                if not 10 <= len(rest) <= MAX_PROMPT:
                    errors.append('%s: a prompt of 10 to %d characters' % (where, MAX_PROMPT))
            elif kind in '123456' and len(kind) == 1:
                if q is None:
                    errors.append('%s: answers before any question' % where)
                    continue
                tier = int(kind)
                if tier in q.seen:
                    errors.append('%s: tier %d twice' % (where, tier))
                q.seen.add(tier)
                for ans in rest.split(';'):
                    forms = [x.strip() for x in ans.split('/') if x.strip()]
                    if not forms:
                        if ans.strip():
                            errors.append('%s: an empty answer' % where)
                        continue
                    if len(forms[0]) > MAX_SHOWN:
                        errors.append('%s: "%s" longer than %d' % (where, forms[0], MAX_SHOWN))
                    for x in forms:
                        if len(x) > MAX_FORM or not key(x):
                            errors.append('%s: "%s" cannot be typed as an answer' % (where, x))
                    q.answers.append((tier, forms))
            else:
                errors.append('%s: a line the format does not have' % where)
    return qs, errors


def check(qs, errors, warn):
    prompts = {}
    for q in qs:
        k = key(q.prompt)
        if k in prompts:
            errors.append('%s: the same prompt as %s' % (q.where, prompts[k]))
        prompts[k] = q.where
        if len(q.answers) < 20:
            errors.append('%s: %d answers (at least 20)' % (q.where, len(q.answers)))
        if len(q.answers) > 255:
            errors.append('%s: more than 255 answers' % q.where)
        if sum(1 for t, _ in q.answers if t == 6) > 3:
            errors.append('%s: more than three answers in tier 6' % q.where)
        if 1 not in q.seen:
            errors.append('%s: no tier 1 answer' % q.where)
        owner = {}
        for i, (t, forms) in enumerate(q.answers):
            for x in forms:
                k = key(x)
                if k in owner and owner[k] != i:
                    errors.append('%s: "%s" matches "%s" too' % (q.where, x, q.answers[owner[k]][1][0]))
                owner[k] = i
        if warn is not None:
            keys = [(k, i) for k, i in owner.items()]
            for a in range(len(keys)):
                for b in range(a + 1, len(keys)):
                    (ka, ia), (kb, ib) = keys[a], keys[b]
                    if ia != ib and len(ka) >= 6 and len(kb) >= 6 and near(ka, kb):
                        warn.append('%s: "%s" and "%s" are one letter apart (typed exactly, each is found)' %
                                    (q.where, ka, kb))
        text = sum(len(x) for _, forms in q.answers for x in forms)
        if text > 3072 or sum(len(f) for _, f in q.answers) > 300 or len(q.answers) > 250:
            errors.append('%s: more than the game holds of one question (3,072 characters of answers, 300 forms, '
                          '250 answers)' % q.where)



# ---------------- the packed bank ----------------
#
# 23 December 2026, the same evening: the owner, "optomise the crap out of this so we can get all our questions and
# answers into stock and on a floppy", then "ok, lets design this to max out a floppy". A 400 KB diskette keeps about
# 340 KB for the bank beside the program. So each question is its own stream of Huffman codes, decoded alone when
# the game needs it, with a code table for each symbol that can come before (an order-1 model): what follows a Q is
# nearly always a U. The symbols are the characters (letters in lower case), the commonest whole words, and four
# markers: END (a prompt's or an answer's end), ALT (another form of the same answer), TEND (the end of a tier's
# answers: a tier costs one symbol, not one byte an answer) and FLIP (the next letter's case is not the rule's). The
# rule: a prompt's first letter is a capital, an answer's word starts with one, everything else is lower case.
#
# The file, big-endian: a header of 48 bytes: 'LDG2', version 2, the count of questions, the stride, the bank's
# number, the counts of symbols, contexts, words and categories, the group size, and where the tables start
# (the symbols' characters, the words, each symbol's context, the decode tables, the categories, the groups);
# the records follow the groups' offsets. A record is its length (one byte under 128, else two with the top bit
# set), its category's number in a byte, then the codes, bit by bit from the top of each byte. A context's decode
# table is how many codes of each length 1 to 15 it has, then its symbols in the canonical order (by length, then
# by number): the decoder of DEFLATE's puff.c, which needs nothing built on the Lisa.

END, ALT, TEND, FLIP = 0, 1, 2, 3
FIRST_CHAR = 4
GROUP = 16
MAX_LEN = 15


def words_of(text):
    out, w = [], ''
    for c in text:
        if c.isalpha():
            w += c
        else:
            if w:
                out.append(w)
                w = ''
    if w:
        out.append(w)
    return out


def texts_of(q):
    yield q.prompt, True
    for t, forms in q.answers:
        for x in forms:
            yield x, False


def default_upper(text, i, is_prompt):
    if is_prompt:
        return i == 0
    return i == 0 or text[i - 1] == ' '


class Model:
    def __init__(self, qs, n_words=None):
        chars = set()
        for q in qs:
            for text, _ in texts_of(q):
                chars.update(c.lower() for c in text)
        self.chars = sorted(chars)
        budget = 255 - FIRST_CHAR - len(self.chars)
        if n_words is None:
            n_words = budget
        n_words = max(0, min(n_words, budget))
        count = {}
        for q in qs:
            for text, _ in texts_of(q):
                for w in words_of(text):
                    lw = w.lower()
                    if len(lw) >= 3:
                        count[lw] = count.get(lw, 0) + 1
        gain = sorted(((c * (len(w) * 4 - 7) - len(w) * 8, w) for w, c in count.items()), reverse=True)
        self.words = [w for g, w in gain[:n_words] if g > 0]
        self.word_ix = {w: FIRST_CHAR + len(self.chars) + i for i, w in enumerate(self.words)}
        self.char_ix = {c: FIRST_CHAR + i for i, c in enumerate(self.chars)}
        self.n_sym = FIRST_CHAR + len(self.chars) + len(self.words)
        self.cats = sorted(set(q.cat for q in qs))
        self.cat_ix = {c: i for i, c in enumerate(self.cats)}
        # contexts: the four markers and each character its own, every word one
        self.ctx_of = []
        for s in range(self.n_sym):
            self.ctx_of.append(min(s, FIRST_CHAR + len(self.chars)))
        self.n_ctx = FIRST_CHAR + len(self.chars) + (1 if self.words else 0)
        self.start_ctx = END

    def symbols(self, text, is_prompt):
        out, i = [], 0
        while i < len(text):
            c = text[i]
            if c.isalpha() and (i == 0 or not text[i - 1].isalpha()):
                j = i
                while j < len(text) and text[j].isalpha():
                    j += 1
                w = text[i:j]
                lw = w.lower()
                rest_ok = all(not ch.isupper() for ch in w[1:])
                if lw in self.word_ix and rest_ok:
                    if c.isupper() != default_upper(text, i, is_prompt):
                        out.append(FLIP)
                    out.append(self.word_ix[lw])
                    i = j
                    continue
            if c.isalpha() and c.isupper() != default_upper(text, i, is_prompt):
                out.append(FLIP)
            out.append(self.char_ix[c.lower()])
            i += 1
        return out

    def stream(self, q):
        out = self.symbols(q.prompt, True) + [END]
        for t in range(1, 7):
            for tier, forms in q.answers:
                if tier != t:
                    continue
                for k, x in enumerate(forms):
                    if k:
                        out.append(ALT)
                    out += self.symbols(x, False)
                out.append(END)
            out.append(TEND)
        return out

    def fit(self, qs):
        freq = [[0] * self.n_sym for _ in range(self.n_ctx)]
        for q in qs:
            prev = self.start_ctx
            for s in self.stream(q):
                freq[self.ctx_of[prev]][s] += 1
                prev = s
        self.lengths = [huffman_lengths(f) for f in freq]
        self.codes = [canonical(l) for l in self.lengths]

    def encode(self, q):
        bits = []
        prev = self.start_ctx
        for s in self.stream(q):
            code, n = self.codes[self.ctx_of[prev]][s]
            bits += [(code >> (n - 1 - k)) & 1 for k in range(n)]
            prev = s
        while len(bits) % 8:
            bits.append(0)
        body = bytes(sum(bits[i + k] << (7 - k) for k in range(8)) for i in range(0, len(bits), 8))
        return bytes([self.cat_ix[q.cat]]) + body


def huffman_lengths(freq):
    used = [(f, s) for s, f in enumerate(freq) if f]
    lengths = [0] * len(freq)
    if not used:
        return lengths
    if len(used) == 1:
        lengths[used[0][1]] = 1
        return lengths
    import heapq
    scale = 1
    while True:
        heap = [(max(f // scale, 1), i, [s]) for i, (f, s) in enumerate(used)]
        heapq.heapify(heap)
        depth = {s: 0 for _, s in used}
        n = len(heap)
        while len(heap) > 1:
            fa, _, a = heapq.heappop(heap)
            fb, _, b = heapq.heappop(heap)
            for s in a + b:
                depth[s] += 1
            heapq.heappush(heap, (fa + fb, n, a + b))
            n += 1
        if max(depth.values()) <= MAX_LEN:
            for s, d in depth.items():
                lengths[s] = d
            return lengths
        scale *= 2


def canonical(lengths):
    """codes by length, then by symbol: the same order the decode table lists them in"""
    codes = [(0, 0)] * len(lengths)
    code = 0
    for n in range(1, MAX_LEN + 1):
        for s, l in enumerate(lengths):
            if l == n:
                codes[s] = (code, n)
                code += 1
        code <<= 1
    return codes


def decode_table(lengths):
    counts = [sum(1 for l in lengths if l == n) for n in range(1, MAX_LEN + 1)]
    order = [s for n in range(1, MAX_LEN + 1) for s, l in enumerate(lengths) if l == n]
    return counts, order


def pstr(s):
    b = s.encode('ascii')
    return bytes([len(b)]) + b


def gcd(a, b):
    while b:
        a, b = b, a % b
    return a


def stride_for(n):
    if n <= 1:
        return 0
    s = 7919                # a prime: the first one up that shares nothing with n
    while gcd(s, n) != 1:
        s += 2
    return s % n


def build(qs, n_words=None):
    m = Model(qs, n_words)
    m.fit(qs)
    recs = []
    for q in qs:
        r = m.encode(q)
        n = len(r)
        recs.append((bytes([n]) if n < 128 else bytes([0x80 | (n >> 8), n & 255])) + r)
    body = b''.join(recs)
    bank = zlib.crc32(body) & 0x7fffffff
    t_chars = bytes(ord(c) for c in m.chars)
    t_words = b''.join(pstr(w) for w in m.words)
    t_ctx = bytes(m.ctx_of)
    t_dec = b''
    for lengths in m.lengths:
        counts, order = decode_table(lengths)
        t_dec += bytes(counts) + bytes(order)
    t_cats = b''.join(pstr(c) for c in m.cats)
    groups = []
    at = 0
    for i, r in enumerate(recs):
        if i % GROUP == 0:
            groups.append(at)
        at += len(r)
    limits = ((len(t_words), 2048, 'the words'), (len(t_dec), 6000, 'the decode tables'), (len(t_cats), 2048,
              'the categories'), (m.n_ctx, 128, 'contexts'), (len(m.cats), 48, 'categories'),
              (max(len(r) for r in recs), 2000, 'a question\'s record'))
    for got, most, what in limits:
        if got > most:
            raise SystemExit('mkdig: %s take %d, more than the game has room for (%d)' % (what, got, most))
    tables = [t_chars, t_words, t_ctx, t_dec, t_cats]
    offs, pos = [], 48
    for t in tables:
        offs.append(pos)
        pos += len(t)
    if pos % 2:
        pos += 1
    offs.append(pos)                    # the groups
    rec_start = pos + 4 * len(groups)
    head = MAGIC2 + struct.pack('>HHHIHHHHH', 2, len(qs), stride_for(len(qs)), bank, m.n_sym, m.n_ctx,
                                len(m.words), len(m.cats), GROUP)
    head += struct.pack('>' + 'I' * 6, *offs)
    head += bytes(48 - len(head))
    out = head + b''.join(tables)
    out += bytes(offs[5] - len(out))
    out += b''.join(struct.pack('>I', rec_start + g) for g in groups)
    return out + body


MAGIC2 = b'LDG2'


class Bank:
    """the file read back as a68dig.pas reads it"""

    def __init__(self, path):
        with open(path, 'rb') as f:
            self.data = d = f.read()
        if d[:4] != MAGIC2:
            raise SystemExit('mkdig: %s is not a LisaDig bank' % path)
        (_, self.count, self.stride, self.bank, self.n_sym, self.n_ctx, self.n_words, self.n_cats,
         self.group) = struct.unpack('>HHHIHHHHH', d[4:24])
        offs = struct.unpack('>6I', d[24:48])
        o_chars, o_words, o_ctx, o_dec, o_cats, o_groups = offs
        n_chars = self.n_sym - FIRST_CHAR - self.n_words
        self.text = [''] * self.n_sym
        for i in range(n_chars):
            self.text[FIRST_CHAR + i] = chr(d[o_chars + i])
        p = o_words
        for i in range(self.n_words):
            self.text[FIRST_CHAR + n_chars + i] = d[p + 1:p + 1 + d[p]].decode()
            p += 1 + d[p]
        self.ctx_of = list(d[o_ctx:o_ctx + self.n_sym])
        p = o_dec
        self.tables = []
        for c in range(self.n_ctx):
            counts = list(d[p:p + MAX_LEN])
            p += MAX_LEN
            order = list(d[p:p + sum(counts)])
            p += sum(counts)
            self.tables.append((counts, order))
        self.cats = []
        p = o_cats
        for i in range(self.n_cats):
            self.cats.append(d[p + 1:p + 1 + d[p]].decode())
            p += 1 + d[p]
        self.o_groups = o_groups

    def record_at(self, i):
        d = self.data
        p = struct.unpack('>I', d[self.o_groups + 4 * (i // self.group):][:4])[0]
        for _ in range(i % self.group):
            p += (d[p] & 127) * 256 + d[p + 1] + 2 if d[p] & 128 else d[p] + 1
        if d[p] & 128:
            n, p = (d[p] & 127) * 256 + d[p + 1], p + 2
        else:
            n, p = d[p], p + 1
        return d[p:p + n]

    def question(self, i):
        r = self.record_at(i)
        cat = self.cats[r[0]]
        bitpos = [8]

        def bit():
            b = (r[bitpos[0] // 8] >> (7 - bitpos[0] % 8)) & 1
            bitpos[0] += 1
            return b

        def sym(ctx):
            counts, order = self.tables[ctx]
            code = first = index = 0
            for n in range(MAX_LEN):
                code |= bit()
                cnt = counts[n]
                if code - first < cnt:
                    return order[index + code - first]
                index += cnt
                first = (first + cnt) << 1
                code <<= 1
            raise SystemExit('mkdig: a bad code in question %d' % i)

        prev = END

        def text(is_prompt):
            nonlocal prev
            out, flip = '', False
            while True:
                s = sym(self.ctx_of[prev])
                prev = s
                if s in (END, ALT, TEND):
                    return out, s
                if s == FLIP:
                    flip = True
                    continue
                t = self.text[s]
                if t[0].isalpha():
                    up = len(out) == 0 if is_prompt else (len(out) == 0 or out[-1] == ' ')
                    if flip:
                        up = not up
                    if up:
                        t = t[0].upper() + t[1:]
                flip = False
                out += t

        prompt, _ = text(True)
        answers = []
        tier = 1
        while tier <= 6:
            forms = []
            while True:
                x, s = text(False)
                if s == TEND and not forms and not x:
                    break
                forms.append(x)
                if s == END:
                    answers.append((tier, forms))
                    forms = []
            tier += 1
        return cat, prompt, answers


def day_number(y, m, d):
    """days from 1 January 1901, as the game counts them from Lisa OS's year and day of the year (from 1901, not
    2000: a Lisa without Aurora68 keeps years from 1981 to 1995, 24 December 2026)"""
    import datetime
    doy = datetime.date(y, m, d).timetuple().tm_yday
    return (y - 1901) * 365 + (y - 1901) // 4 + doy - 1


def dig_of(count, stride, day):
    return [((day * DIG + k) % count) * stride % count for k in range(DIG)]


def match(answers, typed):
    k = key(typed)
    if not k:
        return None
    for i, (t, forms) in enumerate(answers):
        if any(key(x) == k for x in forms):
            return i
    found = set()
    for i, (t, forms) in enumerate(answers):
        for x in forms:
            kx = key(x)
            if len(kx) >= 6 and near(kx, k):
                found.add(i)
    return found.pop() if len(found) == 1 else None


def main(argv):
    if len(argv) < 2:
        sys.stderr.write(open(__file__).read().split('\n\n')[0] + '\n')
        return 2
    cmd = argv[1]
    if cmd in ('check', 'build'):
        files = argv[2:] if cmd == 'check' else argv[3:]
        qs, errors = parse(files)
        warn = [] if cmd == 'check' else None
        check(qs, errors, warn)
        for e in errors:
            print('mkdig: ' + e, file=sys.stderr)
        if warn:
            for w in warn:
                print('mkdig: note: ' + w, file=sys.stderr)
        if errors:
            print('mkdig: %d errors' % len(errors), file=sys.stderr)
            return 1
        total = sum(len(q.answers) for q in qs)
        per = {t: sum(1 for q in qs for a in q.answers if a[0] == t) for t in TIERS}
        cats = sorted(set(q.cat for q in qs))
        print('mkdig: %d questions in %d categories, %d answers (%.1f a question); by tier: %s' % (
            len(qs), len(cats), total, total / max(len(qs), 1),
            ', '.join('%s %d' % (TIERS[t][0], per[t]) for t in TIERS)))
        if cmd == 'build':
            out = build(qs)
            with open(argv[2], 'wb') as f:
                f.write(out)
            b = Bank(argv[2])
            bad = 0
            for i, q in enumerate(qs):
                cat, prompt, answers = b.question(i)
                if (cat, prompt, answers) != (q.cat, q.prompt, sorted(q.answers, key=lambda a: a[0])):
                    bad += 1
                    print('mkdig: question %d (%s) does not decode as written' % (i, q.where), file=sys.stderr)
            if bad:
                return 1
            raw = sum(len(q.prompt) + sum(len(x) + 1 for _, fs in q.answers for x in fs) for q in qs)
            print('mkdig: %s, %d bytes (%d a question; the text alone %d bytes), bank %08x, every question decoded' %
                  (argv[2], len(out), len(out) // max(len(qs), 1), raw, b.bank))
            fixed = b.o_groups + 4 * ((len(qs) + b.group - 1) // b.group)
            each = (len(out) - fixed) / max(len(qs), 1)
            print('mkdig: a diskette holds about %d questions like these (%d bytes of tables, then %.0f a question)' %
                  ((FLOPPY - fixed) // max(each, 1), fixed, each))
        return 0
    b = Bank(argv[2])
    if cmd == 'day':
        y, m, d = (int(x) for x in argv[3].split('-'))
        dn = day_number(y, m, d)
        print('day %d' % dn)
        for i in dig_of(b.count, b.stride, dn):
            cat, prompt, _ = b.question(i)
            print('%5d  %-14s %s' % (i, cat, prompt))
        return 0
    if cmd == 'match':
        cat, prompt, answers = b.question(int(argv[3]))
        i = match(answers, ' '.join(argv[4:]))
        if i is None:
            print('%s: not on the list' % prompt)
        else:
            t, forms = answers[i]
            print('%s: %s, %s layer, %d points' % (prompt, forms[0], TIERS[t][0], TIERS[t][1]))
        return 0
    print('mkdig: no command %s' % cmd, file=sys.stderr)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
