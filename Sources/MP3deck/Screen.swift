import AppKit
import DeckCore
import SwiftUI
import UniformTypeIdentifiers

/// Track numbers hang in this gutter, in the header and in the list.
private let gutter: CGFloat = 34

/// Two columns over a full-width waveform: the track, its dials and the transport on the left;
/// the playlist and the controls on the right.
struct DeckView: View {
    let dropping: Bool
    private var deck = Deck.shared

    init(dropping: Bool) { self.dropping = dropping }

    var body: some View {
        VStack(spacing: 28) {
            HStack(alignment: .top, spacing: 44) {
                VStack(alignment: .leading, spacing: 0) {
                    Header(dropping: dropping)
                    HStack(spacing: 0) {
                        VUDial(needle: deck.needles[0], name: "LEFT")
                        VUDial(needle: deck.needles[1], name: "RIGHT")
                    }
                    .padding(.top, 20)
                    .padding(.bottom, 16)
                    TransportKeys()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                VStack(spacing: 20) {
                    PlaylistView()
                    Controls()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            WaveformView()
        }
    }
}

struct TitleStrip: View {
    private var deck = Deck.shared

    var body: some View {
        let n = deck.playlist.tracks.count
        let at = (deck.playlist.current ?? -1) + 1
        let (status, color): (String, Color) =
            if !deck.hasOutput { ("NO AUDIO OUTPUT", Theme.ink) }
            else if deck.error != nil && deck.transport == .stopped { ("CAN'T PLAY", Theme.ink) }
            else if n == 0 { ("READY", Theme.label) }
            else if deck.transport == .playing { ("PLAYING \(at)/\(n)", Theme.liveText) }
            else if deck.transport == .paused { ("PAUSED \(at)/\(n)", Theme.ink) }
            else { ("STOPPED \(at)/\(n)", Theme.label) }
        HStack {
            Spacer()
            Text(status).printed(10, 1.2, color).monospacedDigit()
        }
        .padding(.leading, 80)
        .padding(.trailing, 24)
        .frame(height: 32)
    }
}

/// The track number in the gutter, the title in large bold type, and one line under it.
struct Header: View {
    let dropping: Bool
    private var deck = Deck.shared

    init(dropping: Bool) { self.dropping = dropping }

    var body: some View {
        let track = deck.current
        let title = dropping ? "Release to load" : track?.title ?? "Drop music here"
        let (detail, color): (String, Color) =
            if let e = deck.error, deck.transport == .stopped { ("Can't play: \(e)", Theme.ink) }
            else if let t = track { (t.artist ?? t.url.deletingLastPathComponent().lastPathComponent, Theme.label) }
            else { ("MP3, MP4 or MKV files and folders, or ⌘O to choose.", Theme.label) }
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(dropping ? "" : deck.playlist.current.map { String($0 + 1) } ?? "")
                .font(.bold(22)).foregroundStyle(Theme.live).lineLimit(1).fixedSize()
                // Fills the gutter up to two digits; a longer number pushes the title over instead of into it.
                .frame(minWidth: gutter - 6, alignment: .leading)
                .padding(.trailing, 6)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.bold(22)).foregroundStyle(Theme.ink).lineLimit(2)
                Text(detail).font(.regular(13)).foregroundStyle(color).lineLimit(1)
            }
        }
    }
}

/// The transport bank, and Eject on its own at the right.
struct TransportKeys: View {
    private var deck = Deck.shared

    var body: some View {
        let hasTracks = !deck.playlist.tracks.isEmpty
        let t = deck.transport
        HStack {
            KeyBank(keys: [
                KeySpec(glyph: .rewind, name: "Previous (⌘←)", enabled: hasTracks) { deck.prev() },
                KeySpec(glyph: .play, name: "Play (Space)", latched: t != .stopped, lit: t == .playing, enabled: hasTracks) {
                    if t != .playing { deck.playPause() }
                },
                KeySpec(glyph: .forward, name: "Next (⌘→)", enabled: hasTracks) { deck.next() },
                KeySpec(glyph: .stop, name: "Stop", enabled: t != .stopped) { deck.stop() },
                KeySpec(glyph: .pause, name: "Pause (Space)", latched: t == .paused, enabled: t != .stopped) { deck.playPause() },
            ])
            Spacer(minLength: 12)
            // With nothing loaded, loading is the one thing to do, so Eject is lit.
            KeyBank(keys: [KeySpec(glyph: .eject, name: "Load tracks (⌘O)", lit: !hasTracks, enabled: deck.hasOutput) { chooseTracks() }])
        }
    }
}

struct Controls: View {
    private var deck = Deck.shared
    @State private var volume = Deck.shared.volume

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VolumeKnob(value: $volume, reset: 80, changed: { deck.setVolume($0) }, ended: { deck.save() })
                .frame(maxWidth: .infinity)
            PositionSwitch(positions: ["OFF", "ONE", "ALL"], selected: Repeat.allCases.firstIndex(of: deck.playlist.repeatMode) ?? 0,
                           caption: "REPEAT", help: "Off, one track, or the whole list.") { deck.setRepeat(Repeat.allCases[$0]) }
                .frame(maxWidth: .infinity)
            PositionSwitch(positions: ["OFF", "ON"], selected: deck.shuffle ? 1 : 0,
                           caption: "SHUFFLE", help: "Plays the rest of the list in random order.") { deck.setShuffle($0 == 1) }
                .frame(maxWidth: .infinity)
        }
        .frame(height: 90)
    }
}

// ---- playlist ----

struct PlaylistView: View {
    private var deck = Deck.shared

    var body: some View {
        let tracks = deck.playlist.tracks
        let total = tracks.compactMap(\.duration).reduce(0, +)
        VStack(spacing: 8) {
            HStack {
                Text("PLAYLIST").printed(10)
                Spacer()
                Text(tracks.isEmpty ? "No tracks" : "\(tracks.count) track\(tracks.count == 1 ? "" : "s"), \(formatTime(total))")
                    .font(.medium(12)).monospacedDigit().foregroundStyle(Theme.label)
            }
            .frame(height: 18)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { i, t in TrackRow(index: i, track: t).id(i) }
                    }
                }
                .scrollIndicators(.automatic)
                .padding(.horizontal, -8)
                .onChange(of: deck.selected) { _, s in if let s { proxy.scrollTo(s) } }
                // The list follows the deck as it moves on to the next track.
                .onChange(of: deck.playlist.current) { _, c in if let c { proxy.scrollTo(c) } }
            }
            .contextMenu {
                Button("Load Tracks…") { chooseTracks() }
                Button("Clear Playlist") { deck.clear() }.disabled(tracks.isEmpty)
            }
        }
    }
}

struct TrackRow: View {
    let index: Int
    let track: Track
    private var deck = Deck.shared
    @State private var hover = false

    init(index: Int, track: Track) { (self.index, self.track) = (index, track) }

    var body: some View {
        let current = deck.playlist.current == index
        let running = current && deck.transport != .stopped
        let (status, statusColor): (String, Color) =
            if track.failed { ("Can't play", Theme.ink) }
            else if let d = track.duration { running ? ("−" + formatTime(d - deck.position), Theme.ink) : (formatTime(d), Theme.label) }
            else { ("–:––", Theme.label) }
        HStack(spacing: 0) {
            Text(String(format: "%02d", index + 1))
                .font(current ? .bold(12) : .medium(12)).monospacedDigit()
                .foregroundStyle(current ? (deck.transport == .playing ? Theme.liveText : Theme.ink) : Theme.label)
                .frame(width: gutter, alignment: .leading)
            (Text(track.title).foregroundStyle(track.failed ? Theme.label : Theme.ink)
                + Text(track.artist.map { "  " + $0 } ?? "").foregroundStyle(Theme.label))
                .font(.regular(14)).lineLimit(1)
            Spacer(minLength: 14)
            Text(status).font(.medium(12)).monospacedDigit().foregroundStyle(statusColor)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 4).fill(deck.selected == index ? Theme.select : hover ? Theme.hover : .clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .gesture(TapGesture(count: 2).onEnded { if !track.failed { deck.selected = index; deck.play(index) } })
        .simultaneousGesture(TapGesture().onEnded { deck.selected = index })
        .help(track.url.path)
        .contextMenu {
            Button("Play") { deck.selected = index; deck.play(index) }.disabled(track.failed)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([track.url]) }
            Divider()
            Button("Remove from Playlist") { deck.remove(index) }
            Button("Clear Playlist") { deck.clear() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { deck.selected = index; deck.play(index) }
    }
}

// ---- waveform ----

/// The track's waveform: played in ink, the rest dim, the playhead in orange. Click or drag to jump.
struct WaveformView: View {
    private var deck = Deck.shared
    @State private var scrub: Double?

    var body: some View {
        let loaded = deck.playlist.current != nil
        let duration = loaded ? deck.duration.flatMap { $0 > 0 ? $0 : nil } : nil
        let position = scrub.flatMap { s in duration.map { s * $0 } } ?? deck.position
        let played = duration.map { min(max(position / $0, 0), 1) } ?? 0
        VStack(spacing: 10) {
            GeometryReader { geo in
                Canvas { ctx, size in
                    draw(ctx, size, played: played, loaded: loaded, duration: duration)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in if duration != nil { scrub = min(max(g.location.x / geo.size.width, 0), 1) } }
                    .onEnded { g in
                        if let d = duration { deck.seek(to: d * min(max(g.location.x / geo.size.width, 0), 1)) }
                        scrub = nil
                    })
            }
            .frame(height: 72)
            .accessibilityElement()
            .accessibilityLabel("Position")
            .accessibilityValue(loaded ? formatTime(position) : "")
            HStack {
                if loaded { Text(formatTime(position)).font(.medium(12)).monospacedDigit().foregroundStyle(Theme.ink) }
                Spacer()
                if let d = duration {
                    Text("−" + formatTime(d - position)).font(.medium(12)).monospacedDigit().foregroundStyle(Theme.label)
                }
            }
            .frame(height: 14)
        }
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, played: Double, loaded: Bool, duration: Double?) {
        _ = deck.waveCount
        let windows = deck.wave?.values ?? []
        let bar: CGFloat = 2, gap: CGFloat = 1.5
        let expected = max(duration.map { Int(($0 * Double(Windows.rate)).rounded(.up)) } ?? windows.count, 1)
        let loudest = max(windows.max() ?? 0, 1e-4)
        let count = Int((size.width + gap) / (bar + gap))
        let cy = size.height / 2
        for k in 0..<max(count, 0) {
            let x = CGFloat(k) * (bar + gap)
            let color = loaded && (x + bar / 2) / size.width < played ? Theme.ink : Theme.dim
            let from = k * expected / count, to = max((k + 1) * expected / count, from + 1)
            if from < windows.count {
                let level = windows[from..<min(to, windows.count)].max()! / loudest
                let h = max(CGFloat(level) * size.height, 2)
                ctx.fill(Path(CGRect(x: x, y: cy - h / 2, width: bar, height: h)), with: .color(color))
            } else {
                ctx.fill(Path(CGRect(x: x, y: cy - 1, width: 2, height: 2)), with: .color(color))
            }
        }
        if loaded {
            let x = size.width * played
            ctx.fill(Path(CGRect(x: x - 1, y: -5, width: 2, height: size.height + 10)), with: .color(Theme.live))
        }
    }
}

/// ⌘O and Eject: pick files or folders. Loading starts playback when the deck is idle.
@MainActor func chooseTracks() {
    let panel = NSOpenPanel()
    panel.title = "Load Tracks"
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = true
    panel.allowedContentTypes = playableExtensions.compactMap { UTType(filenameExtension: $0) } + [.folder]
    if panel.runModal() == .OK { Deck.shared.add(panel.urls) }
}
