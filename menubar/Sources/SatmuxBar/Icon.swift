// Copyright 2026 Nicole Roy
// SPDX-License-Identifier: Apache-2.0

import AppKit

/// The menu bar glyph: an airplane with a small satellite above it. When the
/// link is up, signal arcs run from the satellite down toward the plane.
///
/// The glyph is drawn in a 20×18 pt design space and scaled to the target rect.
enum Icon {
    static let designSize = NSSize(width: 20, height: 18)

    /// Template image for the status bar. macOS tints it for light/dark/highlight.
    static func statusImage(linkUp: Bool) -> NSImage {
        let img = NSImage(size: designSize, flipped: false) { rect in
            drawGlyph(in: rect, color: .black, waves: linkUp)
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = linkUp ? "satmux on" : "satmux off"
        return img
    }

    /// Full-color app icon (for Finder / the .icns), drawn at `pixels` square.
    static func appIconPNG(pixels: Int) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let s = CGFloat(pixels)
        // macOS icon grid: ~10% margin, continuous-corner squircle.
        let tile = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
        let path = NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18)
        NSGradient(starting: NSColor(calibratedRed: 0.10, green: 0.20, blue: 0.45, alpha: 1),
                   ending: NSColor(calibratedRed: 0.02, green: 0.05, blue: 0.16, alpha: 1))?
            .draw(in: path, angle: -90)
        drawGlyph(in: tile.insetBy(dx: s * 0.12, dy: s * 0.14), color: .white, waves: true)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - Drawing

    static func drawGlyph(in rect: NSRect, color: NSColor, waves: Bool) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        // Fit the 20×18 design space into rect, centered, aspect preserved.
        let k = min(rect.width / designSize.width, rect.height / designSize.height)
        ctx.translateBy(x: rect.midX - designSize.width * k / 2, y: rect.midY - designSize.height * k / 2)
        ctx.scaleBy(x: k, y: k)

        drawPlane(color: color, scale: k)
        drawSatellite(color: color)
        if waves { drawWaves(color: color) }

        ctx.restoreGState()
    }

    /// SF Symbol "airplane" (nose to the right), across the bottom of the glyph.
    private static func drawPlane(color: NSColor, scale: CGFloat) {
        let box = NSRect(x: 1.5, y: 0, width: 17, height: 9.0)
        let config = NSImage.SymbolConfiguration(pointSize: 64, weight: .semibold)
        guard let plane = NSImage(systemSymbolName: "airplane", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return }
        let ps = plane.size
        let f = min(box.width / ps.width, box.height / ps.height)
        let dst = NSRect(x: box.midX - ps.width * f / 2, y: box.minY, width: ps.width * f, height: ps.height * f)
        tinted(plane, color).draw(in: dst, from: .zero, operation: .sourceOver, fraction: 1)
    }

    /// Satellite: a body with two solar-panel wings and a short antenna
    /// pointing down at the plane. Tilted slightly so it reads as "in orbit".
    private static func drawSatellite(color: NSColor) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: 10, y: 14.4)
        ctx.rotate(by: -0.3)
        color.setFill()
        color.setStroke()

        // Body
        NSBezierPath(roundedRect: NSRect(x: -1.6, y: -1.6, width: 3.2, height: 3.2), xRadius: 0.5, yRadius: 0.5).fill()
        // Struts
        let strut = NSBezierPath()
        strut.lineWidth = 0.8
        strut.move(to: NSPoint(x: -2.6, y: 0)); strut.line(to: NSPoint(x: 2.6, y: 0))
        strut.stroke()
        // Panels, each with a gap that reads as panel cells at larger sizes
        for sign in [-1.0, 1.0] as [CGFloat] {
            let x0 = sign < 0 ? -6.6 : 2.6
            NSBezierPath(rect: NSRect(x: x0, y: -1.25, width: 4.0, height: 2.5)).fill()
        }
        // Antenna stalk pointing down at the plane. A dish reads as a blob at 18 pt.
        let stalk = NSBezierPath()
        stalk.lineWidth = 0.9
        stalk.move(to: NSPoint(x: 0, y: -1.6)); stalk.line(to: NSPoint(x: 0, y: -2.5))
        stalk.stroke()
        ctx.restoreGState()
    }

    /// Two short arcs below the satellite, opening downward toward the plane.
    private static func drawWaves(color: NSColor) {
        color.setStroke()
        for (r, w) in [(1.3, 0.9), (2.7, 0.9)] as [(CGFloat, CGFloat)] {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: 9.6, y: 12.1), radius: r, startAngle: 230, endAngle: 310)
            arc.lineWidth = w
            arc.lineCapStyle = .round
            arc.stroke()
        }
    }

    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        NSImage(size: image.size, flipped: false) { r in
            image.draw(in: r)
            color.set()
            r.fill(using: .sourceAtop)
            return true
        }
    }
}
