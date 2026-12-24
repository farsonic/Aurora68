<!-- SPDX-License-Identifier: MPL-2.0 -->
# LisaDig's questions

Every `.txt` file here is packed into the game's file of questions, `{T76}bank`, by
`tools/lisa/mkdig.py build` when the tool is built (`lisa-lpcc.sh dig`, `lisa-a68tools.sh --tools dig`,
`build-lisa-os.sh`). `python3 tools/lisa/mkdig.py check *.txt` checks them first, against the rules below,
and says how many would fit on a 400 KB diskette. The record of how they came to be is `docs/28-lisa.md`,
section 92.

Each prompt asks the player to name **one** thing of a kind ("Name a bird of prey"). Any valid answer scores,
and an answer fewer people would think of scores more. The tiers are layers of Apple's past, dug down through:

| Tier | Layer | Points | What goes there |
|---|---|---|---|
| 1 | iMac | 10 | the answers most people give first (about 5 to 12 to a question) |
| 2 | Newton | 20 | the "clever" pick many think is obscure but give anyway (0 to 2; leave it out when there is none) |
| 3 | Macintosh | 40 | well known, but not what most say first |
| 4 | Lisa | 60 | uncommon: an interested amateur would know it |
| 5 | Apple II | 80 | rare: specialist knowledge |
| 6 | Apple I | 100 | 0 to 3 answers that are rare and satisfying to find (a lovely deep cut, not the last line of a list) |

A tier says how few ordinary players would think of an answer, not how hard it is to spell.

## The text

```
# a comment
C Category            the category of the questions that follow (short: Animals, Geography)
Q prompt              a new question: at most 90 characters, starting "Name a", "Name an" or "Name any"
1 answers             the tiers, 1 to 6, each at most once in a question
```

Answers on a tier's line are separated by `;`. An answer's other accepted forms follow it after `/`, the first
being the one the game shows (`Seagull / Gull`, `Myanmar / Burma`). The game ignores case, spaces, punctuation
and a leading "The", and takes one letter wrong, missing, added or two swapped in an answer of six letters or
more, so aliases are for other names, abbreviations and spellings, not for typing slips.

## The rules (mkdig.py check enforces the countable ones)

- ASCII only: no accents or curly quotes (`Sao Paulo`, `Pokemon`); no `;` or `/` inside a name.
- Every answer clearly and verifiably valid; anything disputed or borderline is left out. Accuracy before quantity.
- 30 to 80 answers to a question (never fewer than 20), most of them in tiers 3 to 5; at most 3 in tier 6.
- An answer's shown form at most 30 characters, so it can be typed in the game's box; no two answers in a
  question that the game would take for each other.
- A question holds at most 3,072 characters of answers, 300 forms and 250 answers (the game's buffers).
- Prompts are LisaDig's own (no other game's prompts) and timeless: nothing that changes from year to year,
  nothing about living people's private lives, nothing offensive; with a clear yes or no test of validity
  ("Name a country in Africa"), not an opinion ("Name a great film"). No two prompts alike, across all files.
- A kind with an end to it: not one whose right answers run to thousands that no list holds ("a word beginning
  with tele-", "a city or town in France", "a bank"), where a player naming a real one is told it is not known
  (24 December 2026, when such questions were cut to fit the diskette, docs/28-lisa.md section 92.1). And one
  question to a subject: not knots in one file and knots, bends and hitches in another.
