# TypeMIDI — Roadmap

## What this is

TypeMIDI turns a Mac's computer keyboard into a MIDI controller. Hit a hotkey and
the keyboard becomes a playable MIDI instrument; hit it again and it's an ordinary
keyboard. It exists because nothing off-the-shelf did this cleanly: macOS restricts
the lightweight key-capture API to require a held modifier, and every existing tool
either needed its own window focused or leaked keystrokes into the focused app.
TypeMIDI uses a permission-gated event tap, so it captures bare keys with no modifier
and the focused app (e.g. Bitwig, Ableton Live) never sees the typing.

## Who it's for

Someone with a laptop and no MIDI controller to hand — typically away from a studio
that has the real hardware. The job is sketching ideas, sound design, and playing
presets on the move. The default note layout is the FastTracker / Renoise / FL Studio
two-row tracker layout (Z = C, the QWERTY row an octave above).

## Core principle: one clean modal boundary

**Toggle on → the keyboard *is* a MIDI controller. Toggle off → it's a keyboard.**

When MIDI mode is active, the default is that no keypresses pass through to other
apps. There is no *automatic, hidden, or context-dependent* partial state — that
ambiguity is exactly what made other tools feel broken. The one sanctioned
exception is an explicit, **user-defined pass-through list**: a small set of keys
the user has deliberately chosen to let reach the focused app untouched (e.g.
Space/Return for transport). Because it is static and chosen by the user — not
inferred from context — it stays predictable and does not blur the model. Shortcut
injection and context-dependent behaviour remain rejected.

## Scope decisions (deliberately out)

- **No shortcut injection.** TypeMIDI never synthesizes, remaps, or fires shortcuts
  on behalf of the focused app. If the user wants app shortcuts, they toggle off.
  (A *user-defined pass-through list* — letting chosen keys reach the focused app
  untouched — is a different thing and is **in scope**; see Phase 1 and the
  pass-through GUI in the backlog.)
- **No transport sync.** MIDI Start/Stop/Continue/Song-Position need the DAW slaved
  to external MIDI clock, which drags tempo-sync along with it. Out of scope.
- **No scales / chords / layout cleverness.** DAWs and instruments already do this;
  duplicating it adds surface area without solving the core problem.

The spine is simple: **replicate what a hardware MIDI controller does**, for someone
who doesn't have one — and nothing more.

---

## Phases

Each phase is usable on its own. Complexity rises steadily. The menu-bar app
conversion (Phase 2) deliberately precedes the feature work, because config and UI
are the platform everything else hangs on.

Phases 1 and 2 are settled history — the work is done and shipped. Everything
beyond them lives in an unprioritised **Backlog** (below) rather than scheduled
phases: priorities shift with use, so items are picked when they earn their place,
not committed up front. Continuous-control behaviour especially gets judged by
playing it, so it follows a test-and-adjust approach rather than a fixed spec.

Phases 1–2 were the *must-haves* — the table stakes that make TypeMIDI a complete,
self-explanatory tool you could install, forget the internals of, and still use (or
hand to a friend) years later. The original goal — Renoise-style keyboard note input
— is met. The backlog items are *could-haves*: advanced musical features, valuable
but not on a fixed schedule.

### Phase 1 — Personal daily driver *(still CLI)*
- External config file: layout, base note, channel, velocity step, toggle key,
  pass-through keys — all editable without recompiling. (Pass-through defaults to
  Space/Return for transport; the user can extend or clear the list.)
- Clean quit.
- Keep the `TYPEMIDI_DEBUG` key-finder for discovering keycodes.
- Goal: stop thinking about it, just use it.

### Phase 2 — Menu-bar app → the v1.0 daily-driver milestone *(the pivot)*

The line where TypeMIDI becomes self-sufficient and self-explanatory. Everything
here is **must-have** for v1.0. No new *MIDI* capability — this is the platform
and the finish work, not new musical behaviour.

Done:
- CLI → `.app` bundle, so Accessibility attaches to the app, not the terminal;
  background agent (`LSUIElement`, no Dock icon).
- Menu-bar status icon showing active / inactive (outline vs filled green).
- User-configurable global toggle hotkey (keycode + modifier list, in config).
- Stable code signing + on-launch Accessibility prompt, so the permission grant
  survives rebuilds and a missing grant isn't a silent do-nothing launch.
- **Run at login** (`SMAppService`, toggled from the menu). Launch once; always
  running and ready for the hotkey. (Bumped the minimum to macOS 13.)
- **Config-error alert.** A malformed `config.json` shows an alert with
  **Regenerate Config** / **Reveal in Finder** (back it up first) / **Quit**
  instead of failing to start silently — important now that the app autostarts.
- **Menu maturity.** Version header; toggle MIDI mode from the menu (with the
  current hotkey shown beside it, so it's discoverable months later); and
  *Reveal Config File* (opens its folder in Finder, user picks the editor).
- **Velocity & octave indicators.** Two sliders in the menu that both show and
  set the current velocity (unipolar, 1–127) and octave (bipolar, centred on 0,
  bounded to ±4), mirroring the cursor-key controls in real time. Added a
  `startOctave` config field to match `startVelocity`.

**Phase 2 complete — this was the v1.0 feature set**, released as v1.0.0.

**v1.1.0** then added switchable note layouts — each a file under `layouts/`,
including a new isomorphic (Linnstrument-style) layout — a **Layout** menu to switch
between them, and a semitone **transpose** (Shift+←/→ and a slider). See
[KEYMAP.md](KEYMAP.md). Everything past here is the backlog.

---

## Backlog (unprioritised)

A flat list, not scheduled phases — chosen when an item earns its place, judged by
using it rather than committed up front.

- **Continuous controls from binary keys.** Pitch bend (snap-back), mod wheel
  (ramp-and-hold), sustain (CC64), arbitrary CC assignment. A keyboard key is on/off,
  so each continuous control is *simulated* from binary input and how it feels is a
  tuning problem — implying a generalised **key → message → behaviour** engine that
  exposes the shape of the simulation (slide rate, slide curve, snap-back speed) and
  supports behaviour profiles: momentary, latch/toggle, ramp + snap-back, ramp + hold,
  bipolar, stepped. Pitch bend and mod wheel are just presets of that one engine.
  User-tunable behaviour is *inherent* to driving a continuous control from a binary
  surface, so the engine would be built to allow it from the start.
- **Program change** for preset/patch stepping (directly serves "play presets away
  from the studio").
- **GUI for editing the pass-through list** — pick which keys reach the focused app
  in MIDI mode without hand-editing config.
- **Layout authoring UI** — eventually, a visual editor instead of JSON + KEYMAP.md.

## Cross-cutting — Distribution
**Decision: no paid Apple Developer Program membership**, so no Developer ID
signing and no notarization — a deliberate choice, not worth a yearly fee for a
tool shared in good faith for anyone who finds it useful. Releases are built and
zipped by `scripts/release.sh`, signed with a self-signed `TypeMIDI Dev` cert
(created without an email, ~10-year validity) so users keep their Accessibility
grant across updates. The trade-off is recipients clear Gatekeeper once on first
open (right-click → Open, or `xattr -dr com.apple.quarantine TypeMIDI.app`) —
they see an "unidentified developer" prompt once. Revisit the paid path only if
frictionless install for others (or notarized plugins) ever becomes worth it.
