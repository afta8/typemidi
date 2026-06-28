# TypeMIDI — Keymaps

This is the complete guide to TypeMIDI's note layouts: how they work, how to edit
them, and how to write your own. It's deliberately self-contained — everything you
need (including the full keycode table) is here, so you can also hand the whole file
to an AI and ask it to build a layout for you (see [Let an AI do it](#let-an-ai-do-it)).

## How a layout works

A layout maps **physical keys** to **notes**. Two ideas are all you need:

1. **Keys are matched by hardware position (keycode), not by the letter printed on
   them.** Keycode `6` is whatever key sits where `Z` is on a US keyboard — so a
   layout plays the same shape on any language keyboard.
2. **A key's value is a semitone offset from the layout's `baseNote`,** not an
   absolute note. Offset `0` plays `baseNote`, `7` plays a perfect fifth above it,
   `12` is an octave up, `-12` an octave down.

So the note a key produces is:

```
note = baseNote + offset        (+ live octave shift, + live transpose)
```

`baseNote` is a MIDI note number; `60` is middle C. The **octave** (bare ←/→ or the
menu slider) and **transpose** (Shift+←/→ or the slider) are added live on top and
are *not* part of the file — the file just describes the layout's shape.

Because it's offsets-from-an-anchor, transposing the whole layout is just changing
`baseNote`, and regular layouts (like the isomorphic one below) can be written as a
simple formula.

## Where layouts live

```
~/Library/Application Support/TypeMIDI/
├── config.json        ← global settings + activeLayout
└── layouts/
    ├── tracker.json
    └── isomorphic.json
```

Open the folder from the menu bar: **TypeMIDI ▸ Reveal Config File**.

- Each `layouts/*.json` file is **one layout**. Drop a new file in and it appears in
  the menu's **Layout** submenu on next launch.
- `config.json`'s `activeLayout` names the layout to start on (it matches a layout's
  `name`, below — *not* the filename). Picking one from the menu updates this for you.
- TypeMIDI reads everything **once at startup** — relaunch to pick up edits.

### A layout file

```json
{
  "name": "Tracker",
  "baseNote": 60,
  "noteMap": {
    "6": 0,
    "1": 1,
    "7": 2
  }
}
```

- `name` — how the layout shows up in the menu, and what `activeLayout` refers to.
  This is the layout's identity; the filename is just cosmetic.
- `baseNote` — MIDI note for offset `0` (0–127; `60` = middle C).
- `noteMap` — `"keycode": offset` pairs. Keycodes are written as strings (it's JSON),
  offsets as numbers. A key not listed does nothing in MIDI mode.

### Good to know

- **Bundled layouts regenerate if their file is missing.** Delete `tracker.json` or
  `isomorphic.json` and it comes back on next launch — handy if you mangle one. The
  flip side: to keep a custom version, save it under a **new filename and `name`**,
  or it'll sit alongside the regenerated original.
- **A broken file won't crash anything.** If a layout fails to load (bad JSON, a note
  out of range, a clash with a control key), it still appears in the **Layout** menu,
  but greyed with a ⚠ — click it and TypeMIDI tells you exactly what's wrong. The app
  keeps running on a working layout meanwhile.
- **Rules the validator enforces** (so you get a clear message, not silent weirdness):
  every `baseNote + offset` must land in 0–127; a note key can't reuse the toggle key,
  an octave/velocity key, or a pass-through key; and two layouts can't share a `name`.

## Keycode table

Values are **decimal** (what goes in the file); hex is in parentheses for cross-
referencing source comments. Grouped by physical position on a US keyboard.

**Number row**

| `` ` `` | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 0 | - | = |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 50 (0x32) | 18 (0x12) | 19 (0x13) | 20 (0x14) | 21 (0x15) | 23 (0x17) | 22 (0x16) | 26 (0x1A) | 28 (0x1C) | 25 (0x19) | 29 (0x1D) | 27 (0x1B) | 24 (0x18) |

**Q row**

| Q | W | E | R | T | Y | U | I | O | P | [ | ] | \ |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 12 (0x0C) | 13 (0x0D) | 14 (0x0E) | 15 (0x0F) | 17 (0x11) | 16 (0x10) | 32 (0x20) | 34 (0x22) | 31 (0x1F) | 35 (0x23) | 33 (0x21) | 30 (0x1E) | 42 (0x2A) |

**A row (home)**

| A | S | D | F | G | H | J | K | L | ; | ' |
|---|---|---|---|---|---|---|---|---|---|---|
| 0 (0x00) | 1 (0x01) | 2 (0x02) | 3 (0x03) | 5 (0x05) | 4 (0x04) | 38 (0x26) | 40 (0x28) | 37 (0x25) | 41 (0x29) | 39 (0x27) |

**Z row**

| Z | X | C | V | B | N | M | , | . | / |
|---|---|---|---|---|---|---|---|---|---|---|
| 6 (0x06) | 7 (0x07) | 8 (0x08) | 9 (0x09) | 11 (0x0B) | 45 (0x2D) | 46 (0x2E) | 43 (0x2B) | 47 (0x2F) | 44 (0x2C) |

**Other keys**

| Space | Return | Tab | Delete | Escape | ← | → | ↓ | ↑ |
|---|---|---|---|---|---|---|---|---|
| 49 (0x31) | 36 (0x24) | 48 (0x30) | 51 (0x33) | 53 (0x35) | 123 (0x7B) | 124 (0x7C) | 125 (0x7D) | 126 (0x7E) |

By default the toggle is Escape (53), pass-through is Space (49) + Return (36), and
the arrows (123–126) are octave/velocity/transpose — so those keys are spoken for
unless you change the relevant settings in `config.json`.

## Example 1 — Tracker (the default)

The FastTracker / Renoise / FL Studio two-row layout. `baseNote` is `60` (middle C),
the **Z row** is the lower octave starting at C, and the **Q row** is the same octave
up (offsets +12). Black keys sit on the row above, tracker-style (e.g. `S` = C♯ above
`Z` = C).

```json
{
  "name": "Tracker",
  "baseNote": 60,
  "noteMap": {
    "6": 0, "1": 1, "7": 2, "2": 3, "8": 4, "9": 5, "5": 6, "11": 7, "4": 8,
    "45": 9, "38": 10, "46": 11, "43": 12, "37": 13, "47": 14, "41": 15, "44": 16,
    "12": 12, "19": 13, "13": 14, "20": 15, "14": 16, "15": 17, "23": 18, "17": 19,
    "22": 20, "16": 21, "26": 22, "32": 23, "34": 24, "25": 25, "31": 26, "29": 27,
    "35": 28, "33": 29, "24": 30, "30": 31
  }
}
```

The first two lines are the Z row (offsets 0–16): keycode `6` (Z) → offset 0 →
middle C; `1` (S) → +1 → C♯; `7` (X) → +2 → D; up to `44` (/) → +16. The last three
lines are the Q row, the same shape twelve semitones higher (`12` = Q → +12 → the C
an octave up).

## Example 2 — Isomorphic (Linnstrument-style)

An isomorphic layout has a constant interval in each direction, so chord and scale
shapes are identical everywhere — the appeal of grid instruments like the Linnstrument.
TypeMIDI ships one tuned in **fourths**:

- **+1 semitone** for each key as you go right along a row.
- **+5 semitones** (a perfect fourth) for each row as you go up.

Anchored at `Z` = offset 0, with `baseNote` `48` (C2) to keep everything in range.
That makes each row's starting offset `0, 5, 10, 15`:

```json
{
  "name": "Isomorphic",
  "baseNote": 48,
  "noteMap": {
    "6": 0,  "7": 1,  "8": 2,  "9": 3,  "11": 4, "45": 5, "46": 6, "43": 7, "47": 8, "44": 9,
    "0": 5,  "1": 6,  "2": 7,  "3": 8,  "5": 9,  "4": 10, "38": 11, "40": 12, "37": 13, "41": 14, "39": 15,
    "12": 10, "13": 11, "14": 12, "15": 13, "17": 14, "16": 15, "32": 16, "34": 17, "31": 18, "35": 19, "33": 20, "30": 21,
    "18": 15, "19": 16, "20": 17, "21": 18, "23": 19, "22": 20, "26": 21, "28": 22, "25": 23, "29": 24, "27": 25, "24": 26
  }
}
```

Each line is one physical row (Z, A, Q, number), left to right. To make a different
isomorphic tuning, change the per-row increment: `+7` per row gives fifths, `+4`
gives major thirds, etc. — just add that increment to each row's starting offset and
keep `+1` across.

## Let an AI do it

Editing keycodes by hand is fiddly, and this is a rare task — so it's a great fit for
an AI. Paste **this whole file** into any capable model and ask, for example:

> Using the TypeMIDI keymap format and keycode table above, write me a `layouts/`
> JSON file for an isomorphic layout in **fifths** (+7 semitones per row, +1 per key),
> baseNote 48, named "Fifths". Output just the file contents.

Then save the result as `~/Library/Application Support/TypeMIDI/layouts/fifths.json`
and relaunch TypeMIDI — it'll show up under **Layout**. If you got something wrong,
the app will flag the file with a ⚠ and tell you what to fix.
