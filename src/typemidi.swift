// TypeMIDI — turn your Mac's keyboard into a MIDI controller.
// Copyright (C) 2026 Aftab Hussain
//
// This program is free software: you can redistribute it and/or modify it under
// the terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version.
//
// This program is distributed in the hope that it will be useful, but WITHOUT ANY
// WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A
// PARTICULAR PURPOSE. See the GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License along with
// this program. If not, see <https://www.gnu.org/licenses/>.
//
// SPDX-License-Identifier: GPL-3.0-or-later

// typemidi.swift
// Turns your Mac's computer keyboard into a MIDI controller using the
// FL Style / Renoise tracker layout (Z = C, Q = the C an octave above).
//
// It uses a CGEventTap (the permission-gated event path Karabiner/Hammerspoon
// use), so it captures BARE keys with no modifier and swallows them before they
// reach the focused app. Bitwig stays focused; you just play.
//
// Build (quick CLI build for dev — runs as a background agent, logs to stderr):
//   swiftc src/typemidi.swift -o builds/typemidi -framework CoreMIDI -framework CoreGraphics -framework AppKit -framework Carbon
//   ./builds/typemidi
// Build the .app bundle (the real artifact):
//   scripts/build-app.sh   ->   builds/TypeMIDI.app
//
// Requires Accessibility permission (System Settings > Privacy & Security >
// Accessibility), granted to TypeMIDI itself. See NOTES.md.
//
// Config lives at ~/Library/Application Support/TypeMIDI/config.json and is
// created with defaults on first run. See NOTES.md for why that location.

import AppKit
import ApplicationServices
import Foundation
import Dispatch
import CoreMIDI
import CoreGraphics
import ServiceManagement
import Carbon

// ========================= CONFIG FILE =========================

// Recognized modifier names for toggleModifiers. CGEventFlags has no Codable
// conformance, so modifiers are named in config and mapped here.
let MODIFIER_FLAGS: [String: CGEventFlags] = [
    "command": .maskCommand,
    "control": .maskControl,
    "option": .maskAlternate,
    "shift": .maskShift,
]

// How far the octave control can shift, in octaves either side of centre. Bounds
// both the cursor-key control and the menu slider, so they stay in sync and you
// can't wander off into a range where every note clamps out of audibility.
let OCTAVE_LIMIT = 4
let TRANSPOSE_LIMIT = 12   // semitones, ± — fine pitch shift on top of the octave offset

// A keyboard→note layout. Each lives in its own file under layouts/. Keys are
// matched by hardware position (keycode), so a layout is identical on any language
// keyboard. noteMap values are semitone offsets from baseNote. See KEYMAP.md.
struct Layout: Codable {
    var name: String              // identity, used by activeLayout and the menu (filename is cosmetic)
    var baseNote: Int             // MIDI note for offset 0 (60 = middle C)
    var noteMap: [Int: Int]       // hardware keycode -> semitone offset from baseNote
}

struct Config: Codable {
    var toggleKeycode: Int        // hardware keycode that toggles MIDI mode
    var toggleModifiers: [String] // required modifiers, e.g. ["command"]; [] = none. See MODIFIER_FLAGS.
    var midiChannel: UInt8        // 0-15; your DAW shows this as channel 1-16 (0 = channel 1)
    var startVelocity: UInt8      // 1...127
    var startOctave: Int          // initial octave offset, -OCTAVE_LIMIT...OCTAVE_LIMIT (0 = none)
    var startTranspose: Int       // initial semitone transpose, -TRANSPOSE_LIMIT...TRANSPOSE_LIMIT (0 = none)
    var velocityStep: UInt8       // velocityUp/DownKeycode change velocity by this
    var octaveUpKeycode: Int
    var octaveDownKeycode: Int
    var velocityUpKeycode: Int
    var velocityDownKeycode: Int
    var passThrough: [Int]        // keycodes allowed to reach the focused app in MIDI mode
    var activeLayout: String      // name of the layout to load at launch (a Layout.name)

    // 0x35 = Escape — chosen as the default toggle because it exists on every
    // keyboard layout (unlike §/0x0A, which is ISO-only and absent on US/ANSI
    // boards) and Control+Escape isn't a stock macOS shortcut, so swallowing it
    // globally breaks nothing. 0x31/0x24 = Space/Return. 0x7B/0x7C/0x7D/0x7E =
    // Left/Right/Down/Up arrows. TYPEMIDI_DEBUG=1 prints the keycode of any key.
    static let defaultConfig = Config(
        toggleKeycode: 0x35,
        toggleModifiers: ["control"],
        midiChannel: 0,
        startVelocity: 100,
        startOctave: 0,
        startTranspose: 0,
        velocityStep: 10,
        octaveUpKeycode: 0x7C,
        octaveDownKeycode: 0x7B,
        velocityUpKeycode: 0x7E,
        velocityDownKeycode: 0x7D,
        passThrough: [0x31, 0x24],
        activeLayout: "Tracker"
    )
}

// Built-in layouts: written to layouts/<file> on first run, and regenerated whenever
// their file goes missing (delete one to restore it). builtInTracker doubles as the
// in-memory floor — the layout used when nothing else resolves — so the app always
// has a playable map regardless of the files on disk. See KEYMAP.md.
let builtInTracker = Layout(
    name: "Tracker",
    baseNote: 60,
    noteMap: [
        // --- lower octave: Z row ---
        0x06: 0,   // Z  C
        0x01: 1,   // S  C#
        0x07: 2,   // X  D
        0x02: 3,   // D  D#
        0x08: 4,   // C  E
        0x09: 5,   // V  F
        0x05: 6,   // G  F#
        0x0B: 7,   // B  G
        0x04: 8,   // H  G#
        0x2D: 9,   // N  A
        0x26: 10,  // J  A#
        0x2E: 11,  // M  B
        0x2B: 12,  // ,  C
        0x25: 13,  // L  C#
        0x2F: 14,  // .  D
        0x29: 15,  // ;  D#
        0x2C: 16,  // /  E
        // --- upper octave: Q row (12 semitones above the Z row) ---
        0x0C: 12,  // Q  C
        0x13: 13,  // 2  C#
        0x0D: 14,  // W  D
        0x14: 15,  // 3  D#
        0x0E: 16,  // E  E
        0x0F: 17,  // R  F
        0x17: 18,  // 5  F#
        0x11: 19,  // T  G
        0x16: 20,  // 6  G#
        0x10: 21,  // Y  A
        0x1A: 22,  // 7  A#
        0x20: 23,  // U  B
        0x22: 24,  // I  C
        0x19: 25,  // 9  C#
        0x1F: 26,  // O  D
        0x1D: 27,  // 0  D#
        0x23: 28,  // P  E
        0x21: 29,  // [  F
        0x18: 30,  // =  F#
        0x1E: 31,  // ]  G
    ]
)

// Isomorphic (Linnstrument-style): +1 semitone per key across a row, +5 (a perfect
// fourth) per row going up. Anchored at Z = offset 0; baseNote 48 keeps it in range.
let builtInIsomorphic = Layout(
    name: "Isomorphic",
    baseNote: 48,
    noteMap: [
        // --- Z row (+0) ---
        0x06: 0, 0x07: 1, 0x08: 2, 0x09: 3, 0x0B: 4, 0x2D: 5, 0x2E: 6, 0x2B: 7, 0x2F: 8, 0x2C: 9,
        // --- A row (+5) ---
        0x00: 5, 0x01: 6, 0x02: 7, 0x03: 8, 0x05: 9, 0x04: 10, 0x26: 11, 0x28: 12, 0x25: 13, 0x29: 14, 0x27: 15,
        // --- Q row (+10) ---
        0x0C: 10, 0x0D: 11, 0x0E: 12, 0x0F: 13, 0x11: 14, 0x10: 15, 0x20: 16, 0x22: 17, 0x1F: 18, 0x23: 19, 0x21: 20, 0x1E: 21,
        // --- 1 row (+15) ---
        0x12: 15, 0x13: 16, 0x14: 17, 0x15: 18, 0x17: 19, 0x16: 20, 0x1A: 21, 0x1C: 22, 0x19: 23, 0x1D: 24, 0x1B: 25, 0x18: 26,
    ]
)

// Bundled layouts and their canonical filenames. Any whose file is missing at launch
// is regenerated from its literal (see regenerateMissingBundledLayouts).
let bundledLayouts: [(file: String, layout: Layout)] = [
    ("tracker.json", builtInTracker),
    ("isomorphic.json", builtInIsomorphic),
]

enum ConfigError: Error, CustomStringConvertible {
    case invalid(String)
    var description: String {
        switch self {
        case .invalid(let message): return message
        }
    }
}

func configFileURL() throws -> URL {
    let dir = try FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask,
        appropriateFor: nil, create: true
    ).appendingPathComponent("TypeMIDI", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("config.json")
}

func controlKeycodes(_ config: Config) -> [(name: String, keycode: Int)] {
    [("octaveUpKeycode", config.octaveUpKeycode),
     ("octaveDownKeycode", config.octaveDownKeycode),
     ("velocityUpKeycode", config.velocityUpKeycode),
     ("velocityDownKeycode", config.velocityDownKeycode)]
}

// Core settings (config.json minus the layouts). A failure here blocks launch — the
// app can't run without a toggle key etc. — and raises the Regenerate/Reveal/Quit alert.
func validateCore(_ config: Config) throws {
    guard (1...127).contains(config.startVelocity) else {
        throw ConfigError.invalid("startVelocity must be 1-127, got \(config.startVelocity)")
    }
    guard (1...127).contains(config.velocityStep) else {
        throw ConfigError.invalid("velocityStep must be 1-127, got \(config.velocityStep)")
    }
    guard (-OCTAVE_LIMIT...OCTAVE_LIMIT).contains(config.startOctave) else {
        throw ConfigError.invalid(
            "startOctave must be \(-OCTAVE_LIMIT)...\(OCTAVE_LIMIT), got \(config.startOctave)")
    }
    guard (-TRANSPOSE_LIMIT...TRANSPOSE_LIMIT).contains(config.startTranspose) else {
        throw ConfigError.invalid(
            "startTranspose must be \(-TRANSPOSE_LIMIT)...\(TRANSPOSE_LIMIT), got \(config.startTranspose)")
    }
    guard config.midiChannel <= 15 else {
        throw ConfigError.invalid(
            "midiChannel must be 0-15 (your DAW shows this as channel 1-16), got \(config.midiChannel)")
    }
    for name in config.toggleModifiers {
        guard MODIFIER_FLAGS[name] != nil else {
            throw ConfigError.invalid(
                "toggleModifiers has unrecognized modifier \"\(name)\" — valid: \(MODIFIER_FLAGS.keys.sorted())")
        }
    }
    for (name, keycode) in controlKeycodes(config) where keycode == config.toggleKeycode {
        throw ConfigError.invalid("\(name) (\(keycode)) collides with toggleKeycode")
    }
    // A pass-through key that's also a control key would never pass through.
    let controls = Set(controlKeycodes(config).map { $0.keycode })
    for keycode in config.passThrough where controls.contains(keycode) {
        throw ConfigError.invalid(
            "passThrough keycode \(keycode) is also a control key — it can't pass through")
    }
}

// One layout, checked against the core keycodes it must not clash with. A failure
// here does NOT block launch: the layout shows as broken in the menu and is skipped
// (see loadLayouts), and the app falls back to a working or built-in layout.
func validateLayout(_ layout: Layout, core: Config) throws {
    guard !layout.name.isEmpty else {
        throw ConfigError.invalid("layout name must not be empty")
    }
    guard (0...127).contains(layout.baseNote) else {
        throw ConfigError.invalid("baseNote must be 0-127, got \(layout.baseNote)")
    }
    for (keycode, offset) in layout.noteMap {
        let n = layout.baseNote + offset
        guard (0...127).contains(n) else {
            throw ConfigError.invalid(
                "keycode \(keycode) resolves to out-of-range note \(n) (baseNote + offset)")
        }
    }
    if layout.noteMap[core.toggleKeycode] != nil {
        throw ConfigError.invalid("note keycode \(core.toggleKeycode) collides with toggleKeycode")
    }
    for (name, keycode) in controlKeycodes(core) where layout.noteMap[keycode] != nil {
        throw ConfigError.invalid("note keycode \(keycode) collides with \(name)")
    }
    for keycode in core.passThrough where layout.noteMap[keycode] != nil {
        throw ConfigError.invalid(
            "passThrough keycode \(keycode) is also a note key here — it can't pass through")
    }
}

// Reads and validates the config. First run (no file yet) writes defaults and
// returns them. An existing-but-invalid config throws, so the caller can offer
// to regenerate it rather than the app dying silently.
func loadConfig() throws -> Config {
    let url = try configFileURL()
    guard FileManager.default.fileExists(atPath: url.path) else {
        try writeDefaultConfig(to: url)
        warn("No config found — wrote defaults to \(url.path)")
        return Config.defaultConfig
    }
    let data = try Data(contentsOf: url)
    let config = try JSONDecoder().decode(Config.self, from: data)
    try validateCore(config)
    return config
}

func jsonEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
}

// Writes core config to disk. Used on first run, on Regenerate, and when the menu
// persists a layout choice.
func writeConfig(_ config: Config, to url: URL) throws {
    try validateCore(config)
    try jsonEncoder().encode(config).write(to: url)
}

func writeDefaultConfig(to url: URL) throws {
    try writeConfig(Config.defaultConfig, to: url)
}

func regenerateConfig() throws -> Config {
    let url = try configFileURL()
    try writeDefaultConfig(to: url)
    warn("Regenerated config with defaults at \(url.path)")
    return Config.defaultConfig
}

// MARK: Layout files (layouts/ alongside config.json)

func layoutsDirURL() throws -> URL {
    let dir = try configFileURL().deletingLastPathComponent()
        .appendingPathComponent("layouts", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func writeLayout(_ layout: Layout, to url: URL) throws {
    try jsonEncoder().encode(layout).write(to: url)
}

// Rewrites any bundled layout whose file is missing — so deleting one restores it and
// a first run seeds them all. Existing files (user edits, valid or not) are untouched.
func regenerateMissingBundledLayouts() throws {
    let dir = try layoutsDirURL()
    for (file, layout) in bundledLayouts {
        let url = dir.appendingPathComponent(file)
        if !FileManager.default.fileExists(atPath: url.path) {
            try writeLayout(layout, to: url)
            warn("Seeded layout \(file)")
        }
    }
}

struct LoadedLayouts {
    var valid: [Layout]
    var broken: [(file: String, error: String)]
}

// Loads every layouts/*.json. Invalid files (bad JSON, failed validation, or a
// duplicate name) are collected as `broken` rather than thrown — they surface in the
// menu but never block launch. Valid layouts are returned in filename order.
func loadLayouts(core: Config) -> LoadedLayouts {
    var result = LoadedLayouts(valid: [], broken: [])
    let dir: URL
    do { dir = try layoutsDirURL() } catch {
        warn("Couldn't open layouts folder: \(error)")
        return result
    }
    let files = ((try? FileManager.default.contentsOfDirectory(
        at: dir, includingPropertiesForKeys: nil)) ?? [])
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    var seenNames = Set<String>()
    for url in files {
        let file = url.lastPathComponent
        do {
            let layout = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: url))
            try validateLayout(layout, core: core)
            guard !seenNames.contains(layout.name) else {
                throw ConfigError.invalid("duplicate layout name \"\(layout.name)\"")
            }
            seenNames.insert(layout.name)
            result.valid.append(layout)
        } catch {
            let reason = (error as? ConfigError)?.description ?? "\(error)"
            result.broken.append((file: file, error: reason))
            warn("Skipping layout \(file): \(reason)")
        }
    }
    return result
}

// Picks the layout to play: the configured one if valid, else a valid Tracker, else
// the in-memory built-in floor (which can never be missing or malformed).
func resolveCurrentLayout(config: Config, valid: [Layout]) -> Layout {
    if let l = valid.first(where: { $0.name == config.activeLayout }) { return l }
    if let t = valid.first(where: { $0.name == builtInTracker.name }) { return t }
    return builtInTracker
}

// ========================= ENGINE =========================

let DEBUG = ProcessInfo.processInfo.environment["TYPEMIDI_DEBUG"] != nil

func warn(_ s: String) {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
}

final class TypeMidi {
    var config: Config
    var currentLayout: Layout
    var active = false
    var octaveOffset = 0
    var transpose = 0
    var velocity: UInt8
    var held: [Int64: UInt8] = [:]     // keycode -> the MIDI note currently sounding
    var tapPort: CFMachPort?

    // Called when state the UI mirrors changes. All run on the main thread (the
    // tap callback that drives them is serviced by the main run loop).
    var onActiveChange: ((Bool) -> Void)?
    var onVelocityChange: ((UInt8) -> Void)?
    var onOctaveChange: ((Int) -> Void)?
    var onTransposeChange: ((Int) -> Void)?
    var onLayoutChange: ((String) -> Void)?

    // Current octave offset expressed in whole octaves (octaveOffset is the
    // equivalent in semitones, always a multiple of 12).
    var octave: Int { octaveOffset / 12 }

    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()

    init(config: Config, layout: Layout) {
        self.config = config
        self.currentLayout = layout
        self.velocity = config.startVelocity
        self.octaveOffset = config.startOctave * 12
        self.transpose = config.startTranspose
        MIDIClientCreate("TypeMIDI" as CFString, nil, nil, &client)
        MIDISourceCreate(client, "TypeMIDI" as CFString, &source)
    }

    // Setters used by both the cursor keys and the menu sliders, so both paths
    // clamp identically and notify the UI.
    func setVelocity(_ v: Int) {
        let clamped = UInt8(min(127, max(1, v)))
        guard clamped != velocity else { return }
        velocity = clamped
        onVelocityChange?(clamped)
    }

    func setOctave(_ octaves: Int) {
        let clamped = min(OCTAVE_LIMIT, max(-OCTAVE_LIMIT, octaves))
        guard clamped != octave else { return }
        octaveOffset = clamped * 12
        onOctaveChange?(clamped)
    }

    func setTranspose(_ semitones: Int) {
        let clamped = min(TRANSPOSE_LIMIT, max(-TRANSPOSE_LIMIT, semitones))
        guard clamped != transpose else { return }
        transpose = clamped
        onTransposeChange?(clamped)
    }

    // Switches the live layout. Releases held notes first (they belong to the old
    // map) and records the choice in `config.activeLayout`; persisting that to disk
    // is the caller's job, keeping file IO out of the engine.
    func setActiveLayout(_ layout: Layout) {
        guard layout.name != currentLayout.name else { return }
        allNotesOff()
        currentLayout = layout
        config.activeLayout = layout.name
        onLayoutChange?(layout.name)
    }

    private func send(_ bytes: [UInt8]) {
        var list = MIDIPacketList()
        let pkt = MIDIPacketListInit(&list)
        _ = MIDIPacketListAdd(&list, MemoryLayout<MIDIPacketList>.size, pkt, 0, bytes.count, bytes)
        MIDIReceived(source, &list)
    }

    private func noteOn(_ n: UInt8, _ v: UInt8)  { send([0x90 | config.midiChannel, n, v]) }
    private func noteOff(_ n: UInt8)             { send([0x80 | config.midiChannel, n, 0]) }

    func allNotesOff() {
        for (_, n) in held { noteOff(n) }
        held.removeAll()
    }

    // Internal (not private) so the menu can toggle via the same path the hotkey uses.
    func toggle() {
        active.toggle()
        if !active { allNotesOff() }
        warn("MIDI mode \(active ? "ON" : "OFF")")
        onActiveChange?(active)
    }

    // Returns true to SWALLOW the key, false to PASS IT THROUGH.
    func handleKey(down: Bool, keycode: Int64, autorepeat: Bool, flags: CGEventFlags) -> Bool {
        // Toggle. Swallowed so it never reaches the focused app.
        let requiredFlags = config.toggleModifiers.compactMap { MODIFIER_FLAGS[$0] }
        let modifiersMatch = requiredFlags.allSatisfy { flags.contains($0) }
        if keycode == Int64(config.toggleKeycode) && modifiersMatch {
            if down && !autorepeat { toggle() }
            return true
        }

        guard active else { return false }   // not in MIDI mode -> type normally

        // Note keys
        if let offset = currentLayout.noteMap[Int(keycode)] {
            if down {
                if autorepeat { return true }
                if held[keycode] != nil { return true }
                let n = currentLayout.baseNote + offset + octaveOffset + transpose
                if n >= 0 && n <= 127 {
                    let note = UInt8(n)
                    held[keycode] = note
                    noteOn(note, velocity)
                }
            } else if let note = held[keycode] {
                noteOff(note)
                held[keycode] = nil
            }
            return true
        }

        // Octave and velocity controls, on key-down. Routed through the setters
        // so the menu sliders mirror the change (and clamping is centralised).
        if down && !autorepeat {
            // Shift + Left/Right transposes by a semitone; the bare arrows shift by a
            // whole octave. Up/Down stay velocity.
            let shift = flags.contains(.maskShift)
            switch Int(keycode) {
            case config.octaveUpKeycode:
                if shift { setTranspose(transpose + 1) } else { setOctave(octave + 1) }
            case config.octaveDownKeycode:
                if shift { setTranspose(transpose - 1) } else { setOctave(octave - 1) }
            case config.velocityUpKeycode:    setVelocity(Int(velocity) + Int(config.velocityStep))
            case config.velocityDownKeycode:  setVelocity(Int(velocity) - Int(config.velocityStep))
            default: break
            }
        }

        // Let pass-through keys (transport, etc.) reach the focused app; swallow everything else.
        if config.passThrough.contains(Int(keycode)) { return false }
        return true
    }
}

// ========================= TAP CALLBACK =========================

let eventMask: CGEventMask =
    (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)

let callback: CGEventTapCallBack = { _, type, event, refcon in
    let engine = Unmanaged<TypeMidi>.fromOpaque(refcon!).takeUnretainedValue()

    // If macOS disables the tap, re-enable it and move on. Key events were
    // missed while it was off, so a key-up may be lost — clear held notes to
    // avoid stranding one on until the next toggle/quit.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        engine.allNotesOff()
        if let tap = engine.tapPort { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(event)
    }

    if type == .keyDown || type == .keyUp {
        let keycode = event.getIntegerValueField(.keyboardEventKeycode)
        let autorepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let flags = event.flags
        if DEBUG && type == .keyDown && !autorepeat {
            let held = MODIFIER_FLAGS.filter { flags.contains($0.value) }.keys.sorted()
            let suffix = held.isEmpty ? "" : " +" + held.joined(separator: "+")
            warn(String(format: "keycode 0x%02X (%d)%@", keycode, keycode, suffix))
        }
        if engine.handleKey(down: type == .keyDown, keycode: keycode,
                            autorepeat: autorepeat, flags: flags) {
            return nil   // swallow
        }
    }
    return Unmanaged.passUnretained(event)
}

// A labelled slider for embedding in a menu item: title on the left, live value
// on the right, slider beneath. Reports drags via `onChange`; `update` sets the
// position and label without firing it (used to mirror the engine).
final class SliderRow: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "")
    let slider = NSSlider()
    var onChange: ((Double) -> Void)?

    init(title: String, min: Double, max: Double, tickMarks: Int, snap: Bool) {
        super.init(frame: NSRect(x: 0, y: 0, width: 240, height: 44))
        let inset: CGFloat = 20

        titleLabel.stringValue = title
        titleLabel.font = .menuFont(ofSize: 0)
        titleLabel.frame = NSRect(x: inset, y: 22, width: 120, height: 16)
        addSubview(titleLabel)

        valueLabel.font = .menuFont(ofSize: 0)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        valueLabel.frame = NSRect(x: 240 - inset - 80, y: 22, width: 80, height: 16)
        addSubview(valueLabel)

        slider.minValue = min
        slider.maxValue = max
        slider.isContinuous = true
        if tickMarks > 0 {
            slider.numberOfTickMarks = tickMarks
            slider.allowsTickMarkValuesOnly = snap
        }
        slider.frame = NSRect(x: inset, y: 2, width: 240 - inset * 2, height: 18)
        slider.target = self
        slider.action = #selector(sliderMoved)
        addSubview(slider)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func sliderMoved() { onChange?(slider.doubleValue) }

    func update(value: Double, label: String) {
        slider.doubleValue = value
        valueLabel.stringValue = label
    }
}

// ========================= APP =========================
// TypeMIDI runs as a background agent (LSUIElement), so it uses an
// NSApplication lifecycle rather than a bare CFRunLoopRun(). The delegate owns
// the engine, the keyboard tap, the menu-bar status item, and clean-quit
// handling.

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    // Assigned in applicationDidFinishLaunching, once the config is resolved.
    private var engine: TypeMidi!
    private var sigintSource: DispatchSourceSignal?
    private var sigtermSource: DispatchSourceSignal?
    private var statusItem: NSStatusItem?
    private var launchAtLoginItem: NSMenuItem?
    private var toggleItem: NSMenuItem?
    private var velocityRow: SliderRow?
    private var transposeRow: SliderRow?
    private var layoutItems: [NSMenuItem] = []   // valid-layout menu items, for checkmark updates
    private var octaveRow: SliderRow?
    private var loadedLayouts: LoadedLayouts?
    private var appearanceObservation: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Resolve the config first. A broken file offers a Regenerate/Quit
        // choice rather than failing to start silently — which would be
        // invisible (and confusing) once the app autostarts at login.
        guard let config = resolveConfig() else {
            NSApp.terminate(nil)
            return
        }
        // Layouts load independently of core config: a bad layout file never blocks
        // launch. Seed any missing bundled files, load the rest, then resolve which
        // layout to play (always succeeds via the built-in floor).
        do { try regenerateMissingBundledLayouts() } catch {
            warn("Couldn't seed bundled layouts: \(error)")
        }
        let loaded = loadLayouts(core: config)
        loadedLayouts = loaded
        let layout = resolveCurrentLayout(config: config, valid: loaded.valid)
        warn("Active layout: \(layout.name)"
            + (loaded.broken.isEmpty ? "" : " — \(loaded.broken.count) layout file(s) skipped"))
        engine = TypeMidi(config: config, layout: layout)

        // The keyboard tap needs Accessibility permission. The check below shows
        // the standard system dialog and adds TypeMIDI to the Accessibility list
        // (so the user just flips the switch). If it's not granted yet, quit so
        // they can enable it and relaunch — we deliberately don't stack our own
        // alert on top of the system one.
        guard hasAccessibilityPermission() else {
            warn("Waiting on Accessibility permission. Enable TypeMIDI in System "
               + "Settings ▸ Privacy & Security ▸ Accessibility, then launch it again.")
            NSApp.terminate(nil)
            return
        }
        guard setupTap() else {
            NSApp.terminate(nil)
            return
        }
        setupStatusItem()
        engine.onActiveChange = { [weak self] active in
            self?.updateStatusIcon(active: active)
        }
        engine.onVelocityChange = { [weak self] v in
            self?.velocityRow?.update(value: Double(v), label: "\(v)")
        }
        engine.onOctaveChange = { [weak self] oct in
            self?.octaveRow?.update(value: Double(oct), label: Self.signedLabel(oct))
        }
        engine.onTransposeChange = { [weak self] semis in
            self?.transposeRow?.update(value: Double(semis), label: Self.signedLabel(semis))
        }
        engine.onLayoutChange = { [weak self] _ in self?.refreshMenu() }
        setupSignalHandling()
        warn("""
        TypeMIDI running. A virtual MIDI source called "TypeMIDI" is now live.
          • Press the configured toggle key/modifier combo to switch MIDI mode on/off
          • Octave and velocity keys are set in config.json
          • Pass-through keys (reach the focused app): \(engine.config.passThrough)
        """)
    }

    // Menu-bar presence: a status item showing whether MIDI mode is on, plus a
    // menu to toggle it, find the config, run at login, and quit.
    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item   // assigned first so menuBarIcon can read the bar's appearance
        item.button?.image = menuBarIcon(active: engine.active)

        // The active icon isn't a template (it has the green fill), so it can't
        // rely on macOS to recolour its outline/note for the menu-bar background.
        // Re-render it whenever that appearance changes — entering/leaving a
        // full-screen app's dark menu bar, or switching light/dark mode.
        appearanceObservation = item.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
            guard let self else { return }
            self.updateStatusIcon(active: self.engine.active)
        }

        let menu = NSMenu()
        menu.delegate = self   // menuWillOpen refreshes the dynamic items

        // Version header (disabled) — tells future-you what this is at a glance.
        let header = NSMenuItem(title: "TypeMIDI \(appVersion())", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        // Toggle MIDI mode. A checkmark shows the state (like Launch at Login);
        // the configured hotkey renders natively (grey, right-aligned) via the
        // item's keyEquivalent — cosmetic only, since the global tap swallows
        // that combo before any menu shortcut could fire.
        let toggle = NSMenuItem(title: "MIDI Mode", action: #selector(toggleMidiMode),
                                keyEquivalent: keyEquivalentString(for: engine.config.toggleKeycode))
        toggle.keyEquivalentModifierMask = toggleModifierMask()
        toggle.target = self
        menu.addItem(toggle)
        toggleItem = toggle

        addLayoutMenu(to: menu)

        menu.addItem(.separator())

        // Velocity, octave, and transpose sliders. Each displays and sets the live
        // value, mirroring the cursor-key controls (octave = bare ←/→, transpose =
        // Shift+←/→, velocity = ↑/↓).
        let velocity = SliderRow(title: "Velocity", min: 1, max: 127, tickMarks: 0, snap: false)
        velocity.onChange = { [weak self] v in self?.engine.setVelocity(Int(v.rounded())) }
        let velocityItem = NSMenuItem()
        velocityItem.view = velocity
        menu.addItem(velocityItem)
        velocityRow = velocity

        let octave = SliderRow(title: "Octave", min: Double(-OCTAVE_LIMIT), max: Double(OCTAVE_LIMIT),
                               tickMarks: OCTAVE_LIMIT * 2 + 1, snap: true)
        octave.onChange = { [weak self] v in self?.engine.setOctave(Int(v.rounded())) }
        let octaveItem = NSMenuItem()
        octaveItem.view = octave
        menu.addItem(octaveItem)
        octaveRow = octave

        let transpose = SliderRow(title: "Transpose", min: Double(-TRANSPOSE_LIMIT), max: Double(TRANSPOSE_LIMIT),
                                  tickMarks: TRANSPOSE_LIMIT * 2 + 1, snap: true)
        transpose.onChange = { [weak self] v in self?.engine.setTranspose(Int(v.rounded())) }
        let transposeItem = NSMenuItem()
        transposeItem.view = transpose
        menu.addItem(transposeItem)
        transposeRow = transpose

        menu.addItem(.separator())

        let loginItem = NSMenuItem(title: "Launch at Login",
                                   action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)
        launchAtLoginItem = loginItem

        let revealItem = NSMenuItem(title: "Reveal Config File",
                                    action: #selector(revealConfig), keyEquivalent: "")
        revealItem.target = self
        menu.addItem(revealItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit TypeMIDI",
                                  action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        refreshMenu()
    }

    // MARK: Menu

    func menuWillOpen(_ menu: NSMenu) {
        // State can change outside the menu — MIDI mode via the hotkey, login
        // state via System Settings — so reconcile the dynamic items on open.
        refreshMenu()
    }

    // Layout picker. Shown only when there's a choice — more than one layout file,
    // valid or broken. Valid layouts switch on click (checkmark tracks the live one);
    // broken files stay listed but explain themselves rather than switching, so a
    // typo is visible instead of a layout silently vanishing.
    private func addLayoutMenu(to menu: NSMenu) {
        guard let loaded = loadedLayouts else { return }
        layoutItems = []
        guard loaded.valid.count + loaded.broken.count > 1 else { return }

        let submenu = NSMenu()
        for layout in loaded.valid {
            let item = NSMenuItem(title: layout.name, action: #selector(selectLayout(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = layout.name
            submenu.addItem(item)
            layoutItems.append(item)
        }
        for broken in loaded.broken {
            let item = NSMenuItem(title: "⚠ \(broken.file)", action: #selector(showBrokenLayout(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = broken.error
            submenu.addItem(item)
        }
        let parent = NSMenuItem(title: "Layout", action: nil, keyEquivalent: "")
        parent.submenu = submenu
        menu.addItem(parent)
    }

    private func refreshMenu() {
        toggleItem?.state = engine.active ? .on : .off
        launchAtLoginItem?.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        velocityRow?.update(value: Double(engine.velocity), label: "\(engine.velocity)")
        octaveRow?.update(value: Double(engine.octave), label: Self.signedLabel(engine.octave))
        transposeRow?.update(value: Double(engine.transpose), label: Self.signedLabel(engine.transpose))
        for item in layoutItems {
            item.state = (item.representedObject as? String == engine.currentLayout.name) ? .on : .off
        }
    }

    @objc private func selectLayout(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let layout = loadedLayouts?.valid.first(where: { $0.name == name }) else { return }
        engine.setActiveLayout(layout)   // fires onLayoutChange
        persistConfig()                  // remember the choice for next launch
        refreshMenu()
    }

    @objc private func showBrokenLayout(_ sender: NSMenuItem) {
        let reason = (sender.representedObject as? String) ?? "Unknown error."
        let alert = NSAlert()
        alert.messageText = "This layout can't be loaded"
        alert.informativeText = reason
            + "\n\nFix the file (see KEYMAP.md) or delete it — bundled layouts regenerate automatically."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func persistConfig() {
        do { try writeConfig(engine.config, to: configFileURL()) }
        catch { warn("Couldn't save config: \(error)") }
    }

    // Signed value for the octave/transpose labels: "0", "+3", "-2".
    private static func signedLabel(_ n: Int) -> String {
        n == 0 ? "0" : (n > 0 ? "+\(n)" : "\(n)")
    }

    @objc private func toggleMidiMode() {
        engine.toggle()   // fires onActiveChange, which repaints the icon
        refreshMenu()
    }

    @objc private func revealConfig() {
        revealConfigInFinder()
    }

    private func revealConfigInFinder() {
        if let url = try? configFileURL() {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private func appVersion() -> String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return v.map { "v\($0)" } ?? ""
    }

    // Maps the configured toggle shortcut onto the menu item's native key
    // equivalent, so it renders just like Quit's (grey, right-aligned).
    private func toggleModifierMask() -> NSEvent.ModifierFlags {
        let map: [String: NSEvent.ModifierFlags] = [
            "command": .command, "control": .control, "option": .option, "shift": .shift,
        ]
        var mask: NSEvent.ModifierFlags = []
        for name in engine.config.toggleModifiers { if let f = map[name] { mask.insert(f) } }
        return mask
    }

    private func keyEquivalentString(for keycode: Int) -> String {
        let special: [Int: String] = [
            0x31: " ",                                              // Space
            0x24: "\r",                                             // Return
            0x7B: String(UnicodeScalar(NSLeftArrowFunctionKey)!),
            0x7C: String(UnicodeScalar(NSRightArrowFunctionKey)!),
            0x7D: String(UnicodeScalar(NSDownArrowFunctionKey)!),
            0x7E: String(UnicodeScalar(NSUpArrowFunctionKey)!),
        ]
        if let s = special[keycode] { return s }
        // keyEquivalent letters must be lowercase — an uppercase char implies Shift.
        return characterForKeycode(keycode)?.lowercased() ?? ""
    }

    private func characterForKeycode(_ keycode: Int) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let layoutData = unsafeBitCast(layoutPtr, to: CFData.self) as Data

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = layoutData.withUnsafeBytes { raw -> OSStatus in
            let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!
            return UCKeyTranslate(layout,
                UInt16(keycode), UInt16(kUCKeyActionDisplay), 0,
                UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }

    // MARK: Launch at login (SMAppService, macOS 13+)

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            warn("Couldn't change Launch at Login: \(error)")
        }
        refreshMenu()
    }

    private func updateStatusIcon(active: Bool) {
        statusItem?.button?.image = menuBarIcon(active: active)
    }

    // A computer keycap with a music note on it — drawn rather than shipped as
    // an asset, so it stays resolution-independent and zero-dependency. The
    // keycap outline and note are one ink colour; the only thing that changes
    // between states is the fill — empty when off, green when on.
    //   off: template image, so macOS recolours the ink for light/dark bars.
    //   on:  literal green fill (so not a template), so we choose the ink to
    //        match the bar ourselves — black on a light bar, white on a dark one
    //        (e.g. the dark menu bar over a full-screen app).
    private func menuBarIcon(active: Bool) -> NSImage {
        let ink: NSColor = (active && menuBarIsDark()) ? .white : .black
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let keyRect = rect.insetBy(dx: rect.width * 0.10, dy: rect.height * 0.10)
            let radius = keyRect.width * 0.22
            let key = NSBezierPath(roundedRect: keyRect, xRadius: radius, yRadius: radius)
            key.lineWidth = max(1, rect.width * 0.07)
            if active {
                NSColor.systemGreen.setFill()
                key.fill()
            }
            ink.setStroke()
            key.stroke()

            let pointSize = keyRect.width * 0.62
            let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            if let note = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg) {
                let glyph = NSImage(size: note.size, flipped: false) { r in
                    note.draw(in: r)
                    ink.setFill()
                    r.fill(using: .sourceAtop)
                    return true
                }
                let ns = glyph.size
                let origin = NSPoint(x: rect.midX - ns.width / 2, y: rect.midY - ns.height / 2)
                glyph.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
        image.isTemplate = !active   // template (auto light/dark) when off; literal green when on
        image.accessibilityDescription = active ? "TypeMIDI — MIDI mode on" : "TypeMIDI"
        return image
    }

    // Is the menu bar currently dark? Used for the active (non-template) icon, so
    // its outline/note follow the bar the way the template off-state does.
    private func menuBarIsDark() -> Bool {
        guard let appearance = statusItem?.button?.effectiveAppearance else { return false }
        return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine?.allNotesOff()   // engine is nil if we quit during config resolution
        warn("TypeMIDI shutting down.")
    }

    private func setupTap() -> Bool {
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(engine).toOpaque()
        ) else {
            warn("ERROR: couldn't create the keyboard tap despite Accessibility being granted.")
            showAccessibilityAlert(
                title: "TypeMIDI couldn't start",
                info: """
                macOS blocked the keyboard tap even though Accessibility looks \
                granted. Toggle TypeMIDI off and back on in System Settings ▸ \
                Privacy & Security ▸ Accessibility, then launch it again.
                """)
            return false
        }
        engine.tapPort = tap

        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    // MARK: Config

    private func resolveConfig() -> Config? {
        do {
            return try loadConfig()
        } catch {
            return offerConfigRegeneration(after: error)
        }
    }

    private func offerConfigRegeneration(after error: Error) -> Config? {
        let reason = (error as? ConfigError)?.description
            ?? "The file couldn't be read as valid JSON, or is missing required fields.\n\n\(error)"
        // Loop so "Reveal in Finder" (to back up the file first) returns to the
        // same choice rather than dismissing — only Regenerate or Quit exit.
        while true {
            let alert = NSAlert()
            alert.messageText = "TypeMIDI's configuration is invalid"
            alert.informativeText = reason
                + "\n\nReset it to defaults and continue, reveal it to back up or fix by hand, or quit."
            alert.addButton(withTitle: "Regenerate Config")  // .alertFirstButtonReturn
            alert.addButton(withTitle: "Reveal in Finder")   // .alertSecondButtonReturn
            alert.addButton(withTitle: "Quit")               // .alertThirdButtonReturn
            NSApp.activate(ignoringOtherApps: true)
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                do {
                    return try regenerateConfig()
                } catch {
                    warn("Couldn't regenerate config: \(error)")
                    return nil
                }
            case .alertSecondButtonReturn:
                revealConfigInFinder()
                continue
            default:
                return nil
            }
        }
    }

    // MARK: Accessibility permission

    private func hasAccessibilityPermission() -> Bool {
        // The prompt option asks macOS to add TypeMIDI to the Accessibility list
        // (unchecked) if it isn't there, so the user just flips the switch
        // rather than hunting for the app with the "+" button. The constant's
        // literal value is used to sidestep SDK differences in how
        // kAXTrustedCheckOptionPrompt bridges into Swift.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    // Used only for the rare case where the tap fails to create *despite*
    // Accessibility being granted — there's no competing system dialog then.
    private func showAccessibilityAlert(title: String, info: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Quit")
        NSApp.activate(ignoringOtherApps: true)   // accessory app: bring the alert forward
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // Default SIGINT/SIGTERM disposition kills the process immediately, leaving
    // any currently-held notes stuck on. Route the signals through dispatch
    // sources so we can quit cleanly — calling Swift code directly from a raw
    // signal handler isn't safe. NSApp.terminate runs applicationWillTerminate,
    // which turns the notes off.
    private func setupSignalHandling() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        sigint.setEventHandler { NSApp.terminate(nil) }
        sigint.resume()
        sigintSource = sigint

        let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigterm.setEventHandler { NSApp.terminate(nil) }
        sigterm.resume()
        sigtermSource = sigterm
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // no Dock icon; LSUIElement does the same in the bundle
app.run()
