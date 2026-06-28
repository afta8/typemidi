# Changelog

## [1.1.0] - 2026-06-28

**First public release**, as free software under **GPL-3.0-or-later**. TypeMIDI was
developed privately through its 1.0 line — this is the first version shared publicly,
not the first that worked. It's a daily-driver menu-bar app; the headline additions
since 1.0 are switchable note layouts (including an isomorphic one) and a semitone
transpose.

### Layouts
- Note layouts now live as individual files in
  `~/Library/Application Support/TypeMIDI/layouts/`, separate from `config.json`.
  Add a layout by dropping a JSON file in; it appears in the menu next launch.
- New **Layout** submenu to switch the active layout live; the choice is saved to
  `config.json` so it persists. Shown only when more than one layout is installed.
- Ships two built-in layouts: the original **Tracker** map and a new **Isomorphic**
  (Linnstrument-style, fourths) layout. Built-ins regenerate if their file goes
  missing — delete one to restore it.
- A malformed layout file doesn't block launch: it's listed in the menu with a ⚠
  and explains the error when clicked, while the app falls back to a working layout.
- **[KEYMAP.md](KEYMAP.md)** documents the format, the full keycode table, and both
  layouts as worked examples — written to be readable by a person or an AI.

### Transpose
- **Semitone transpose**, layered on top of the octave offset. **Shift + Left/Right**
  transposes by a semitone (bare Left/Right still shift a whole octave); a new
  **Transpose** slider in the menu mirrors it. New `startTranspose` config field.

## [1.0.0] - 2026-06-27

First macOS menu-bar app release. TypeMIDI is now a usable daily-driver app:
install it, grant Accessibility permission, select the TypeMIDI input in your
DAW, and toggle your computer keyboard into MIDI mode on demand.

### Menu-bar app
- Runs as a background menu-bar agent (no Dock icon). The status icon is a green
  keycap-with-note when MIDI mode is on, a plain outline when off, and follows
  the menu bar's light/dark appearance (including the dark bar over a full-screen
  app).
- Menu: toggle MIDI mode (with the current hotkey shown), live **Velocity** and
  **Octave** sliders that mirror the cursor-key controls both ways, **Launch at
  Login**, **Reveal Config File**, and Quit.
- Accessibility permission attaches to the app itself; on first launch it
  prompts for the grant rather than failing silently.

### Configuration
- External JSON config at `~/Library/Application Support/TypeMIDI/config.json` —
  toggle key + modifiers, base note, MIDI channel, start velocity/octave,
  velocity step, octave/velocity keys, pass-through keys, and the full note
  layout. Generated with defaults on first run; edit and relaunch.
- Startup validation with clear errors; an invalid config shows an alert with
  **Regenerate Config** / **Reveal in Finder** / **Quit** instead of failing
  silently.
- Default toggle hotkey is **Control + Escape** — present on every keyboard
  layout (the original § is ISO-only and absent on US/ANSI boards).

### MIDI output
- Creates its own virtual CoreMIDI source, so no MIDI loopback driver or extra
  routing utility is required. Select `TypeMIDI` as an input in your DAW,
  plugin host, or standalone instrument.

### Under the hood
- Captures bare keys via a `CGEventTap` and swallows them so the focused app
  (your DAW) never sees the typing; outputs through a virtual CoreMIDI source.
- Clean quit (held notes off) on quit, `SIGINT`, or `SIGTERM`.
- Builds with plain `swiftc` via `scripts/build-app.sh` — zero third-party
  dependencies; the app icon is generated from code, not a committed asset.

## [0.1.0] - 2026-06-27

Initial CLI MVP.

### Added
- Initial Swift CLI prototype
- Virtual MIDI output via CoreMIDI
- Tracker-style two-row keyboard layout (Z row + Q row, FL Style / Renoise)
- MIDI mode toggle (Command + §)
- Velocity and octave controls via arrow keys
- Debug keycode mode (`TYPEMIDI_DEBUG`)
- User-defined pass-through key support (Space/Return reach the focused app)
