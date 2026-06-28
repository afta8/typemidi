// Copyright (C) 2026 Aftab Hussain — SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

// Renders the TypeMIDI app icon — a green keycap with a white music note, the
// "MIDI mode on" look — at every size macOS wants, into the .iconset directory
// passed as the first argument. build-app.sh then runs `iconutil` on it.
//
// The source of truth is this drawing code; no image asset is committed. The
// generated .icns lands in builds/ (gitignored).

func drawAppIcon(px: CGFloat) {
    let canvas = NSRect(x: 0, y: 0, width: px, height: px)
    // Apple-style margin: the rounded tile fills ~80% of the canvas.
    let tile = canvas.insetBy(dx: px * 0.10, dy: px * 0.10)
    let radius = tile.width * 0.22
    let key = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)
    key.lineWidth = px * 0.022
    NSColor.systemGreen.setFill()
    key.fill()
    NSColor.black.setStroke()
    key.stroke()

    // Black music note, centered on the tile (matches the menu-bar icon).
    let pointSize = tile.width * 0.55
    let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
    if let glyph = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
        .withSymbolConfiguration(cfg) {
        let black = NSImage(size: glyph.size, flipped: false) { r in
            glyph.draw(in: r)
            NSColor.black.setFill()
            r.fill(using: .sourceAtop)
            return true
        }
        let gs = black.size
        let origin = NSPoint(x: canvas.midX - gs.width / 2, y: canvas.midY - gs.height / 2)
        black.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
    }
}

func renderPNG(px: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    drawAppIcon(px: CGFloat(px))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count > 1 else {
    FileHandle.standardError.write("usage: make-icns <output.iconset dir>\n".data(using: .utf8)!)
    exit(1)
}
let outDir = URL(fileURLWithPath: CommandLine.arguments[1])

// Standard .iconset contents: each logical size at 1x and 2x.
let specs: [(name: String, px: Int)] = [
    ("icon_16x16", 16),     ("icon_16x16@2x", 32),
    ("icon_32x32", 32),     ("icon_32x32@2x", 64),
    ("icon_128x128", 128),  ("icon_128x128@2x", 256),
    ("icon_256x256", 256),  ("icon_256x256@2x", 512),
    ("icon_512x512", 512),  ("icon_512x512@2x", 1024),
]
for s in specs {
    try! renderPNG(px: s.px).write(to: outDir.appendingPathComponent("\(s.name).png"))
}
