import AppKit
import SwiftUI

/// Visual language: a measurement instrument, not a consumer widget.
/// Solid warm-black panel, one signal colour, monospaced readouts, hairline rules.
enum Theme {
    static let bg      = Color(hex: 0x141413)
    static let surface = Color(hex: 0x1E1E1C)
    static let line    = Color(hex: 0x2B2B28)
    static let faint   = Color(hex: 0x5A5852)
    static let dim     = Color(hex: 0x8E8B81)
    static let text    = Color(hex: 0xECE9E2)
    static let signal  = Color(hex: 0xF2A541)
    static let fault   = Color(hex: 0xE5604D)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static func dB(_ v: Double) -> String {
        String(format: "%+.1f dB", v).replacingOccurrences(of: "-", with: "−")
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}

struct Caps: View {
    let text: String
    var color: Color = Theme.dim
    init(_ text: String, color: Color = Theme.dim) { self.text = text; self.color = color }
    var body: some View {
        Text(text).font(Theme.mono(9, .medium)).tracking(1.4).foregroundColor(color)
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

struct TextAction: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.mono(10.5, .medium))
                .foregroundColor(Theme.signal)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

enum MenuIcon {
    /// A tiny response curve over a baseline. Dashed when idle.
    static func image(active: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 14), flipped: false) { _ in
            NSColor.black.setStroke()
            let base = NSBezierPath()
            base.move(to: NSPoint(x: 1, y: 2.5))
            base.line(to: NSPoint(x: 17, y: 2.5))
            base.lineWidth = 1
            base.stroke()

            let curve = NSBezierPath()
            curve.move(to: NSPoint(x: 1, y: 7.5))
            curve.curve(to: NSPoint(x: 9, y: 7.5),
                        controlPoint1: NSPoint(x: 3.5, y: 13), controlPoint2: NSPoint(x: 6.5, y: 13))
            curve.curve(to: NSPoint(x: 17, y: 7.5),
                        controlPoint1: NSPoint(x: 11.5, y: 2.5), controlPoint2: NSPoint(x: 14.5, y: 2.5))
            curve.lineWidth = 1.6
            curve.lineCapStyle = .round
            if !active {
                let dash: [CGFloat] = [1.6, 2.2]
                curve.setLineDash(dash, count: 2, phase: 0)
            }
            curve.stroke()
            return true
        }
        img.isTemplate = true
        return img
    }
}
