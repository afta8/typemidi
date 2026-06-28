# Notes

## Product principle

TypeMIDI is deliberately simple: toggle on and the computer keyboard is a MIDI
controller; toggle off and it is a normal keyboard.

When MIDI mode is active, mapped bare keypresses are captured globally,
suppressed before they reach the focused app, and emitted as MIDI through
TypeMIDI's virtual MIDI source. The focused DAW, plugin host, or standalone
instrument stays focused, just as it would when receiving input from external
hardware.

The only sanctioned exception is an explicit, user-defined pass-through list: a
small, static set of keys deliberately chosen to reach the focused app untouched
(for example Space/Return for transport).

## Scope discipline

Deliberately out of scope, by design:
- No shortcut injection — TypeMIDI never synthesizes or remaps shortcuts on
  behalf of the focused app.
- No transport sync (MIDI Start/Stop/Continue/Song-Position).
- No scales, chords, or layout cleverness — DAWs and instruments already do
  this.

The goal is to provide a fast, wide-range computer-keyboard MIDI controller for
situations where a hardware controller is not connected, not convenient, or
would interrupt the flow.

## Design decisions

### Licensing

TypeMIDI is free software under **GPL-3.0-or-later**. Copyleft fits the project's
intent: it stays free and open, and changes to redistributed versions stay available
to others rather than disappearing into a closed fork. The **name, logo, and icon**
are reserved — not licensed for unofficial or modified releases without permission —
which is a trademark-style reservation, separate from the code's copyright licence: a
fork ships under its own branding while the code itself stays free to use and modify.
(Development through 1.0 was MIT-licensed privately; the switch to GPL was made
before the first public release.)

### Input architecture and distribution

TypeMIDI captures bare keypresses (no modifier held) globally and **swallows**
them so they never reach the focused app, while that app (e.g. Bitwig, Ableton)
stays focused. That "intercept *and suppress* global input while another app is
focused" requirement is the constraint everything else follows from.

- **Chosen: CGEventTap** (session-level event tap). It's the lightest API that
  can both observe and suppress global key events. Requires Accessibility
  permission.
- **Alternatives considered and rejected:**
  - *NSEvent global monitor* — observe-only, cannot consume/suppress events.
    Fails the core requirement.
  - *NSEvent local monitor* — only fires when TypeMIDI's own window is focused,
    which would make TypeMIDI the exact kind of focus-stealing tool the project
    exists to replace.
  - *DriverKit virtual HID system extension* (the modern Karabiner approach) —
    can suppress, but requires a special Apple-granted entitlement, ships only
    via Developer ID, demands user approval of a system extension, and is far
    heavier. Buys nothing for our goals.
- **Root constraint:** the Mac App Store sandbox categorically forbids *any* app
  from intercepting and suppressing global input bound for other apps. This is a
  capability boundary, not an API choice — no approach that preserves the core
  principle can ship on the App Store.
- **Consequence:** current distribution is direct download of a self-signed /
  locally signed `.app`, not the Mac App Store. App Store distribution is not a
  fit because the sandbox forbids the core capability. Developer ID notarisation
  is deferred unless the project later needs broader public distribution.

### Config format and location

- **Format: JSON, via Foundation `Codable`.** Zero third-party dependencies, so
  the project keeps building with plain `swiftc` (no `Package.swift` / build
  system change), and decoding is a few lines.
  - *Rejected:* plist (no real advantage, clunkier to hand-edit); TOML/YAML
    (needs a third-party SPM package, which forces a build-system change Phase 1
    doesn't call for); hand-rolled `key = value` (would mean maintaining a
    parser, and the note layout is a keycode→offset map that doesn't fit flat
    lines cleanly).
  - *Trade-off accepted:* JSON has no inline comments; field meanings are
    documented in the README and here instead.
- **Location:** `~/Library/Application Support/TypeMIDI/config.json`, resolved
  via the `FileManager` `.applicationSupportDirectory` API rather than a
  hardcoded path. This is Apple's documented location for app-owned data; it is
  also the only path that survives sandboxing (the sandbox transparently
  redirects it into the app container), and using the API rather than a string
  path means it stays correct across macOS changes.
- **Config schema changes — no migration, by design.** New fields are added as
  if they'd always been there; an existing `config.json` that no longer matches
  is simply **regenerated** (the startup error dialog has a Regenerate button).
  No optional-field/migration machinery — it's a personal-scale tool and config
  is expected to move to a GUI eventually, so the churn isn't worth engineering
  around. (Swift's `Codable` throws on a missing key and ignores property
  defaults while decoding, so "graceful defaults" wouldn't be free anyway.)

### Layouts as files (v1.1)

Note layouts moved out of `config.json` into individual files under `layouts/`.

- **Why split them out:** baking every layout into the regenerable `config.json`
  coupled layout *data* to core *code* — adding one meant editing the default
  literal, and regenerating a corrupt config could wipe layouts a user had added. As
  separate files, layout data is independent: regenerating core config never touches
  layouts, and adding one is just dropping a file in.
- **Built-ins are seeds, not the source of truth.** `tracker` and `isomorphic` are
  Swift literals written to disk on first run and regenerated whenever their file is
  *missing* — so "delete to restore" works uniformly for any bundled layout. They are
  deliberately not shipped as bundle assets: the same literal is also the in-memory
  floor, so seed and fallback can't drift, and it keeps working for the plain-`swiftc`
  CLI build that has no bundle. An existing file (a user edit, valid or not) is never
  overwritten — only *missing* files are recreated.
- **Nothing layout-related blocks launch.** The floor (`builtInTracker`) lives in
  memory, so `currentLayout` always resolves (active name → a valid Tracker → the
  built-in). A malformed layout file is surfaced in the menu with a ⚠ and skipped,
  not fatal — only a broken *core* `config.json` raises the Regenerate alert, and
  that alert regenerates `config.json` alone.
- **The app now writes `config.json` at runtime** for the first time: choosing a
  layout from the menu persists `activeLayout`. It's best-effort (a failed write
  warns, never crashes playback). Layout files themselves are only written by the
  first-run/missing seed, never by a menu action.

### App packaging (Phase 2)

- **Hand-rolled `.app` bundle, not Xcode/SPM.** `scripts/build-app.sh` compiles
  with `swiftc` straight into `builds/TypeMIDI.app/Contents/MacOS/` and copies a
  tracked `packaging/Info.plist`. This keeps the zero-dependency, no-build-system
  stance from Phase 1 — AppKit is a system framework like CoreMIDI/CoreGraphics,
  so no `Package.swift` is needed.
- **Background agent via `LSUIElement`.** The app has no Dock icon or
  app-switcher entry; it lives in the menu bar (icon arrives in a later Phase 2
  step). The code sets `NSApplication.activationPolicy(.accessory)` to match.
- **Why an `NSApplication` lifecycle at all** (vs. the old bare
  `CFRunLoopRun()`): a status item and menus require a running `NSApplication`.
  Moving to it now, while behaviour is otherwise unchanged, keeps that change
  isolated from the UI work that builds on it.
- **Why bundle it now:** Accessibility (TCC) permission attaches to a code
  identity, not a script. As a `.app` the grant is TypeMIDI's own, instead of
  being inherited from whichever terminal launched the binary.
- **Signing & the TCC-churn trap:** macOS keys an Accessibility grant to the
  app's *code requirement*. An ad-hoc signature's requirement is its `cdhash`,
  which changes on every rebuild — so each build looks like a different app, the
  grant no longer matches, and (worse) macOS often silently denies instead of
  re-prompting, giving a launch that does nothing. The same churn would hit
  *users* on every update if releases were ad-hoc. The fix is a **stable signing
  identity**: a self-signed "Code Signing" cert named `TypeMIDI Dev` (requirement
  becomes `identifier + certificate`, constant across builds and releases), used
  for both development and the shipped binary. `build-app.sh` signs with it when
  present; `SIGN_IDENTITY=-` forces ad-hoc.
  - Created once via Keychain Access ▸ Certificate Assistant ▸ Create a
    Certificate (Self Signed Root, Code Signing), with **no email** (override the
    defaults and blank the field — the CN is embedded and visible in the binary,
    so it carries no personal data) and a long (~10-year) validity. Back up the
    private key (`.p12`); losing it means future updates get a new identity and
    users re-grant once.
  - The cert shows as untrusted (`CSSMERR_TP_NOT_TRUSTED`) — fine: trust is
    consulted when *verifying* a signature, not *making* one, so codesign still
    uses it (and it's why the build looks it up with `security find-identity -p
    codesigning`, no `-v`). It does **not** make the app pass Gatekeeper —
    recipients still clear quarantine once. Only Developer ID + notarization
    removes that, and that needs the paid program we've chosen not to buy. The
    self-signed cert buys grant stability across updates, nothing more.
- **Missing-permission handling:** on launch the app calls
  `AXIsProcessTrustedWithOptions` with the prompt option, which surfaces the
  standard system Accessibility dialog and adds TypeMIDI to the list (so the user
  just flips the switch), then quits so they can enable it and relaunch — never a
  silent do-nothing launch. A custom alert with an "Open Accessibility Settings"
  button is kept only for the rare case where the tap fails to create *despite*
  permission being granted.

## AI-assisted development approach

Development uses AI-assisted coding for implementation speed. Product direction,
scope boundaries, design decisions, testing, and release judgement remain
human-directed.

## Current known limitations

- Configuration is read once at startup — no live reload; edits to
  `config.json` need a relaunch.
- The toggle is matched by hardware keycode (position), so a custom toggle set
  to a letter key maps to a different glyph on AZERTY/QWERTZ — still pressable,
  just labelled differently. The default (Control+Escape) sidesteps this since
  Escape is in the same place everywhere.
- Quit via the menu-bar icon, or `SIGTERM`/`SIGINT` (held notes are turned off
  either way).
- Not Developer ID / notarized (by choice — no paid program). On first open,
  recipients clear Gatekeeper once (right-click → Open, or
  `xattr -dr com.apple.quarantine`). Signed with the self-signed `TypeMIDI Dev`
  cert so the Accessibility grant persists across updates; a fresh cert (e.g. if
  the old one is lost or expires) is a new identity, so users would re-grant
  once. If TypeMIDI is enabled in Accessibility but still does nothing after an
  update, removing it from the list and re-adding it clears the stale entry.
