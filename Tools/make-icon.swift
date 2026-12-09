// SPDX-License-Identifier: GPL-3.0-or-later
// Draws the app icon (a dark rounded square with a few orange faders, like the mixer strips) and
// writes the PNG sizes into App/Assets.xcassets/AppIcon.appiconset.
//
//   swift Tools/make-icon.swift
//
// Run it from the repository root. The output is committed, so this only needs re-running when
// the design changes.
import AppKit

let outputFolder = "App/Assets.xcassets/AppIcon.appiconset"

func drawIcon(pixels: Int) -> Data {
    let size = CGFloat(pixels)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }

    // macOS icons leave a margin around the shape.
    let inset = size * 0.1
    let body = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)

    NSGradient(starting: NSColor(calibratedWhite: 0.20, alpha: 1), ending: NSColor(calibratedWhite: 0.09, alpha: 1))!
        .draw(in: shape, angle: -90)

    // Seven faders at different levels.
    let levels: [CGFloat] = [0.62, 0.85, 0.45, 0.72, 0.95, 0.38, 0.66]
    let area = body.insetBy(dx: body.width * 0.15, dy: body.height * 0.18)
    let slot = area.width / CGFloat(levels.count)
    let trackWidth = slot * 0.34
    let orange = NSColor(calibratedRed: 0.93, green: 0.45, blue: 0.16, alpha: 1)

    for (i, level) in levels.enumerated() {
        let centreX = area.minX + slot * (CGFloat(i) + 0.5)
        let track = NSRect(x: centreX - trackWidth / 2, y: area.minY, width: trackWidth, height: area.height)
        NSColor(calibratedWhite: 1, alpha: 0.12).setFill()
        NSBezierPath(roundedRect: track, xRadius: trackWidth / 2, yRadius: trackWidth / 2).fill()

        let fill = NSRect(x: track.minX, y: track.minY, width: track.width, height: track.height * level)
        orange.setFill()
        NSBezierPath(roundedRect: fill, xRadius: trackWidth / 2, yRadius: trackWidth / 2).fill()

        let knobWidth = slot * 0.72, knobHeight = slot * 0.34
        let knob = NSRect(x: centreX - knobWidth / 2, y: fill.maxY - knobHeight / 2, width: knobWidth, height: knobHeight)
        NSColor(calibratedWhite: 0.96, alpha: 1).setFill()
        NSBezierPath(roundedRect: knob, xRadius: knobHeight * 0.3, yRadius: knobHeight * 0.3).fill()
    }
    return rep.representation(using: .png, properties: [:])!
}

// (point size, scale) pairs a macOS app icon needs.
let slots: [(Int, Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
try FileManager.default.createDirectory(atPath: outputFolder, withIntermediateDirectories: true)

var images: [[String: String]] = []
for (points, scale) in slots {
    let name = "icon_\(points)x\(points)@\(scale)x.png"
    try drawIcon(pixels: points * scale).write(to: URL(fileURLWithPath: "\(outputFolder)/\(name)"))
    images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["version": 1, "author": "xcode"]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: URL(fileURLWithPath: "\(outputFolder)/Contents.json"))
print("Wrote \(slots.count) icon sizes to \(outputFolder)")
