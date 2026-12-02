import DeckCore
import SwiftUI

// ---- cassette keys ----

enum Glyph { case rewind, play, forward, stop, pause, eject }

struct GlyphShape: Shape {
    let glyph: Glyph

    func path(in r: CGRect) -> Path {
        var p = Path()
        let x = r.midX, y = r.midY, s: CGFloat = 6
        func triangle(_ cx: CGFloat, _ dir: CGFloat) {
            p.move(to: CGPoint(x: cx - s * dir, y: y - s))
            p.addLine(to: CGPoint(x: cx - s * dir, y: y + s))
            p.addLine(to: CGPoint(x: cx + s * dir, y: y))
            p.closeSubpath()
        }
        switch glyph {
        case .play: triangle(x + 1, 1)
        case .rewind: triangle(x - 5, -1); triangle(x + 5, -1)
        case .forward: triangle(x - 5, 1); triangle(x + 5, 1)
        case .stop: p.addRect(CGRect(x: x - 5.5, y: y - 5.5, width: 11, height: 11))
        case .pause:
            p.addRect(CGRect(x: x - 5.5, y: y - 6, width: 4, height: 12))
            p.addRect(CGRect(x: x + 1.5, y: y - 6, width: 4, height: 12))
        case .eject:
            p.move(to: CGPoint(x: x - 7, y: y + 1))
            p.addLine(to: CGPoint(x: x + 7, y: y + 1))
            p.addLine(to: CGPoint(x: x, y: y - 7))
            p.closeSubpath()
            p.addRect(CGRect(x: x - 7, y: y + 4, width: 14, height: 3))
        }
        return p
    }
}

/// A piano key from a cassette deck. Up, it shows a lip along its front edge. Down, latched or
/// while pressed, its face sinks onto the lip.
struct CassetteKey: ButtonStyle {
    let glyph: Glyph
    var latched = false
    /// The glyph in orange: the key that is doing the live thing.
    var lit = false
    var enabled = true

    static let size = CGSize(width: 52, height: 44)
    private let lipHeight: CGFloat = 4

    func makeBody(configuration: Configuration) -> some View {
        let down = enabled && (latched || configuration.isPressed)
        let ink = !enabled ? Theme.dim : lit ? Theme.live : Theme.ink
        let face = Self.size.height - (down ? 1 : lipHeight)
        return ZStack(alignment: .top) {
            Theme.lip
            (down ? Theme.keyDown : Theme.key)
                .frame(height: face)
                .overlay { GlyphShape(glyph: glyph).fill(ink) }
                .offset(y: down ? lipHeight - 1 : 0)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .contentShape(Rectangle())
    }
}

struct KeySpec: Identifiable {
    let glyph: Glyph
    let name: String
    var latched = false
    var lit = false
    var enabled = true
    let action: () -> Void
    var id: String { name }
}

/// Keys joined in one bank, with an edge around the bank and between keys.
struct KeyBank: View {
    let keys: [KeySpec]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(keys.enumerated()), id: \.offset) { i, k in
                if i > 0 { Theme.edge.frame(width: 1, height: CassetteKey.size.height) }
                Button(action: k.action) { Color.clear }
                    .buttonStyle(CassetteKey(glyph: k.glyph, latched: k.latched, lit: k.lit, enabled: k.enabled))
                    .disabled(!k.enabled)
                    .help(k.name)
                    .accessibilityLabel(k.name.components(separatedBy: " (").first ?? k.name)
                    .accessibilityAddTraits(k.latched ? .isSelected : [])
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .padding(1)
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.edge, lineWidth: 1))
        .fixedSize()
    }
}

// ---- volume knob ----

/// A turned knob for volume: a keycap-colored body with a pointer, ringed by a thin track that
/// fills orange up to the setting. Drag up or down, arrow keys when focused, double-click resets.
struct VolumeKnob: View {
    @Binding var value: Double
    let reset: Double
    let changed: (Double) -> Void
    let ended: () -> Void
    @State private var dragged: CGFloat = 0
    @FocusState private var focused: Bool

    private static let start = Angle.degrees(135), sweep = 270.0

    var body: some View {
        VStack(spacing: 0) {
            Canvas { ctx, size in draw(ctx, size) }
                .frame(width: 50, height: 50)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        set(value - Double(g.translation.height - dragged) * 0.5)
                        dragged = g.translation.height
                    }
                    .onEnded { _ in dragged = 0; set(value.rounded()); ended() })
                .simultaneousGesture(TapGesture(count: 2).onEnded { set(reset); ended() })
                .focusable(interactions: .activate)
                .focusEffectDisabled()
                .focused($focused)
                .onChange(of: focused) { _, f in Deck.shared.controlFocused = f }
                .onKeyPress(keys: [.upArrow, .rightArrow]) { _ in set(value.rounded() + 5); ended(); return .handled }
                .onKeyPress(keys: [.downArrow, .leftArrow]) { _ in set(value.rounded() - 5); ended(); return .handled }
                .overlay { if focused { Circle().stroke(Theme.live, lineWidth: 1.5).frame(width: 58, height: 58) } }
            Text("\(Int(value.rounded()))%").font(.bold(15)).monospacedDigit().foregroundStyle(Theme.ink).padding(.top, 4)
            Text("VOLUME").printed().padding(.top, 5)
        }
        .help("Drag up or down; double-click resets.")
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { set($0); ended() }), in: 0...100, step: 5) { Text("Volume") }
        }
    }

    private func set(_ v: Double) {
        value = min(max(v, 0), 100)
        changed(value)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let t = value / 100
        func arc(_ to: Double) -> Path {
            Path { p in
                p.addArc(center: c, radius: 22.5, startAngle: Self.start, endAngle: .degrees(Self.start.degrees + Self.sweep * to), clockwise: false)
            }
        }
        let line = StrokeStyle(lineWidth: 2.5, lineCap: .round)
        ctx.stroke(arc(1), with: .color(Theme.dim), style: line)
        if t > 0.005 { ctx.stroke(arc(t), with: .color(Theme.live), style: line) }

        let body = CGRect(x: c.x - 15, y: c.y - 15, width: 30, height: 30)
        ctx.fill(Path(ellipseIn: body), with: .color(Theme.key))
        ctx.stroke(Path(ellipseIn: body.insetBy(dx: 0.5, dy: 0.5)), with: .color(Theme.edge), lineWidth: 1)

        let a = Self.start.radians + Self.sweep * .pi / 180 * t
        let d = CGPoint(x: cos(a), y: sin(a))
        var pointer = Path()
        pointer.move(to: CGPoint(x: c.x + 5 * d.x, y: c.y + 5 * d.y))
        pointer.addLine(to: CGPoint(x: c.x + 11.5 * d.x, y: c.y + 11.5 * d.y))
        ctx.stroke(pointer, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
    }
}

// ---- position switch ----

/// A track with its positions printed on it and a raised thumb under the chosen one. The thumb is
/// lit unless the first position (off) is chosen.
struct PositionSwitch: View {
    let positions: [String]
    let selected: Int
    let caption: String
    let help: String
    let choose: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(positions.enumerated()), id: \.offset) { i, name in
                    let on = i == selected
                    Button { if !on { choose(i) } } label: {
                        Text(name).printed(9, 1, on ? (i > 0 ? Theme.onLive : Theme.ink) : Theme.label)
                            .frame(width: 32, height: 22)
                            .background {
                                if on {
                                    Capsule().fill(i > 0 ? Theme.live : Theme.thumb)
                                        .overlay(Capsule().strokeBorder(i > 0 ? Theme.live : Theme.edge, lineWidth: 1))
                                }
                            }
                            .frame(width: 36, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(caption.capitalized) \(name.capitalized)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .background(Capsule().fill(Theme.track))
            .padding(.top, 10)
            Spacer(minLength: 0)
            Text(caption).printed()
        }
        .help(help)
    }
}

// ---- VU dial ----

/// A VU meter in the knob's terms: a grey arc, an orange arc up to the level, an ink needle on
/// a pivot, and a sparse scale. The music turns it.
struct VUDial: View {
    let needle: Float
    let name: String

    var body: some View {
        Canvas { ctx, size in draw(ctx, size) }
            .accessibilityHidden(true)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize) {
        let half = 0.87, above = 32.0, below = 30.0
        let radius = max(min((size.width / 2 - 44) / sin(half), size.height - above - below), 20)
        let pivot = CGPoint(x: size.width / 2, y: size.height / 2 + (radius + above - below) / 2)
        func at(_ pos: Double, _ r: Double) -> CGPoint {
            let a = -half + 2 * half * pos
            return CGPoint(x: pivot.x + r * sin(a), y: pivot.y - r * cos(a))
        }
        func arc(_ to: Double) -> Path {
            Path { p in
                let steps = max(Int(to * 48), 2)
                p.move(to: at(0, radius))
                for k in 1...steps { p.addLine(to: at(to * Double(k) / Double(steps), radius)) }
            }
        }
        ctx.stroke(arc(1), with: .color(Theme.dim), lineWidth: 5)
        let n = Double(needle)
        if n > 0.002 { ctx.stroke(arc(n), with: .color(Theme.live), lineWidth: 5) }
        let marks: [(Float, String)] = [(-20, "−20"), (-10, "−10"), (-7, ""), (-5, "−5"), (-3, ""), (-2, ""), (-1, ""), (0, "0"), (1, ""), (2, ""), (3, "+3")]
        for (vu, text) in marks {
            let pos = Double(vuPosition(vu))
            let color = vu >= 0 ? Theme.ink : Theme.label
            var tick = Path()
            tick.move(to: at(pos, radius + 6))
            tick.addLine(to: at(pos, radius + 6 + (text.isEmpty ? 4 : 7)))
            ctx.stroke(tick, with: .color(color), lineWidth: 1.5)
            if !text.isEmpty { ctx.draw(Text(text).font(.bold(9)).foregroundStyle(color), at: at(pos, radius + 22)) }
        }
        var line = Path()
        line.move(to: pivot)
        line.addLine(to: at(n, radius - 8))
        ctx.stroke(line, with: .color(Theme.ink), lineWidth: 3)
        ctx.fill(Path(ellipseIn: CGRect(x: pivot.x - 4.5, y: pivot.y - 4.5, width: 9, height: 9)), with: .color(Theme.ink))
        ctx.draw(Text(name).font(.bold(9)).tracking(1.2).foregroundStyle(Theme.label), at: CGPoint(x: size.width / 2, y: pivot.y + below), anchor: .bottom)
    }
}
