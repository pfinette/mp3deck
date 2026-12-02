import AppKit
import SwiftUI

// hardware-ui flat form, after fm1-sampler's phone deck: one flat ground, ink, a dim tone for
// whatever is not there yet, and one orange for what is live.

enum Theme {
    static let ground = dyn(0xEFEEE9, 0x151514)
    static let ink = dyn(0x121212, 0xECEAE4)
    static let dim = dyn(0xD3D1C8, 0x3B3A37)
    static let label = dyn(0x5F5D57, 0x9A988F)
    static let select = dyn(0xE3E1D9, 0x262523)
    static let hover = dyn(0xE9E8E1, 0x1E1D1C)
    /// The orange as text. `live` fails 4.5:1 on the light ground.
    static let liveText = dyn(0xB5400C, 0xEE4F17)
    /// Unlit track of a switch, and the thumb that rides on it.
    static let track = dyn(0xDAD8CF, 0x2E2D2A)
    static let thumb = dyn(0xFFFFFF, 0x55534E)
    /// Key face and edge.
    static let key = dyn(0xFBFAF7, 0x24231F)
    static let edge = dyn(0xBDBAB0, 0x4A4843)
    /// A latched key's face, and the front lip a key shows while it is up.
    static let keyDown = dyn(0xE3E1D9, 0x1B1A18)
    static let lip = dyn(0xD8D5CC, 0x0E0E0D)
    /// A key's glyph while it can't be pressed: quiet, but still legible.
    static let off = dyn(0xA8A59D, 0x5C5A55)

    static let live = fixed(0xEE4F17)
    /// Legend on the orange. Dark ink passes 5:1 in both themes.
    static let onLive = fixed(0x151514)

    private static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in rgb(a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light) })
    }

    private static func fixed(_ hex: UInt32) -> Color { Color(nsColor: rgb(hex)) }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Helvetica Neue in three cuts. Times use tabular figures, so they don't jitter.
extension Font {
    static func regular(_ size: CGFloat) -> Font { .custom("HelveticaNeue", size: size) }
    static func medium(_ size: CGFloat) -> Font { .custom("HelveticaNeue-Medium", size: size) }
    static func bold(_ size: CGFloat) -> Font { .custom("HelveticaNeue-Bold", size: size) }
}

extension Text {
    /// A small printed label: bold, tracked, uppercase.
    func printed(_ size: CGFloat = 9, _ tracking: CGFloat = 1.2, _ color: Color = Theme.label) -> some View {
        font(.bold(size)).tracking(tracking).foregroundStyle(color).lineLimit(1)
    }
}
