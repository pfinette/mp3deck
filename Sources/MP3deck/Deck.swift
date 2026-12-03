import AppKit
import DeckCore
import MediaPlayer
import Observation

enum Transport { case stopped, playing, paused }

/// The playlist, the player and everything the window shows. Lives on the main thread.
@MainActor @Observable
final class Deck {
    /// Tasks started during init capture `self` instead, since `shared` isn't set until init returns.
    static let shared = Deck()

    private(set) var playlist = Playlist()
    private(set) var transport = Transport.stopped
    /// Length of the current track, from its tags or the decoder.
    private(set) var duration: Double?
    /// Why the last track couldn't play, until the next one starts.
    private(set) var error: String?
    /// 0…100, as set on the knob.
    private(set) var volume = 80.0
    private(set) var shuffle = false
    var selected: Int?
    /// A knob or switch has keyboard focus, so it gets the arrow keys instead of the list.
    var controlFocused = false

    // Updated by the clock while something moves.
    private(set) var position = 0.0
    private(set) var needles: [Float] = [0, 0]
    private(set) var wave: Wave?
    private(set) var waveCount = 0

    @ObservationIgnored let player = Player()
    @ObservationIgnored private var clock: Timer?
    @ObservationIgnored private var lastTick = Date()
    @ObservationIgnored private var waves: [URL: Wave] = [:]
    @ObservationIgnored private var waveTask: Task<Void, Never>?

    var hasOutput: Bool { player.hasOutput }
    var current: Track? { playlist.current.flatMap { playlist.tracks.indices.contains($0) ? playlist.tracks[$0] : nil } }

    init() {
        player.onFinish = { [weak self] in self?.trackEnded() }
        player.onRestart = { [weak self] in self?.resumeAfterDeviceChange() }
        restore()
        remoteCommands()
    }

    // ---- loading ----

    /// Adds files and folders. Starts playing when the deck was idle.
    func add(_ urls: [URL]) {
        let files = collectTracks(urls)
        guard !files.isEmpty else { return }
        let first = playlist.add(files)
        readMeta(files)
        if transport == .stopped {
            play(first)
            selected = first
        }
        save()
    }

    private func readMeta(_ urls: [URL]) {
        Task.detached(priority: .utility) { [weak self] in
            for url in urls {
                let meta = await MP3deck.readMeta(url)
                await self?.apply(meta, to: url)
            }
        }
    }

    private func apply(_ meta: Meta, to url: URL) {
        for i in playlist.tracks.indices where playlist.tracks[i].url == url {
            if let t = meta.title { playlist.tracks[i].title = t }
            playlist.tracks[i].artist = meta.artist
            if let d = meta.duration { playlist.tracks[i].duration = d }
            if playlist.current == i, duration == nil { duration = playlist.tracks[i].duration }
        }
        nowPlaying()
    }

    // ---- transport ----

    /// Plays track `i` from the start. A file that won't decode is marked and skipped.
    func play(_ i: Int) { load(i, at: 0, play: true) }

    private func load(_ i: Int, at: Double, play: Bool) {
        var next: Int? = i
        // Each attempt either plays or marks one more track as failed, so this ends.
        while let k = next, playlist.tracks.indices.contains(k) {
            playlist.current = k
            do {
                let d = try player.load(playlist.tracks[k].url, at: at, play: play)
                if playlist.tracks[k].duration == nil { playlist.tracks[k].duration = d }
                duration = playlist.tracks[k].duration
                player.volume = Float(volume * volume / 10_000)
                error = nil
                transport = play ? .playing : .paused
                startWave()
                tick()
                nowPlaying()
                return
            } catch {
                playlist.tracks[k].failed = true
                self.error = error.localizedDescription
                if !play { break }
                next = playlist.nextIndex(auto: false).flatMap { playlist.tracks[$0].failed ? nil : $0 }
            }
        }
        stop()
    }

    /// Space or the play key: start the selection when stopped, otherwise pause or resume.
    func playPause() {
        if transport == .stopped, let s = selected, playlist.tracks.indices.contains(s) { return play(s) }
        toggle()
    }

    func toggle() {
        switch transport {
        case .playing: pause()
        case .paused:
            player.resume()
            transport = .playing
            tick()
            nowPlaying()
        case .stopped:
            if let i = playlist.current ?? playlist.nextIndex(auto: false) { play(i) }
        }
    }

    func pause() {
        guard transport == .playing else { return }
        player.pause()
        transport = .paused
        tick()
        nowPlaying()
    }

    /// Stops and rewinds. The current track stays selected.
    func stop() {
        player.stop()
        transport = .stopped
        tick()
        nowPlaying()
    }

    func next() {
        if let i = playlist.nextIndex(auto: false) { startOrCue(i) }
    }

    /// Past three seconds, previous restarts the current track first, as on a CD player.
    func prev() {
        if player.position > 3 { seek(to: 0) } else if let i = playlist.prevIndex() { startOrCue(i) } else { seek(to: 0) }
    }

    /// Plays `i` when the deck is running; otherwise just makes it current.
    private func startOrCue(_ i: Int) {
        if transport == .stopped {
            playlist.current = i
            duration = playlist.tracks[i].duration
            startWave()
            nowPlaying()
        } else {
            load(i, at: 0, play: transport == .playing)
        }
    }

    func seek(to seconds: Double) {
        guard transport != .stopped, let c = playlist.current else { return }
        load(c, at: seconds, play: transport == .playing)
    }

    func setVolume(_ v: Double) {
        volume = min(max(v, 0), 100)
        player.volume = Float(volume * volume / 10_000)
    }

    func setRepeat(_ r: Repeat) {
        playlist.repeatMode = r
        save()
    }

    func setShuffle(_ on: Bool) {
        shuffle = on
        playlist.setShuffle(on)
        save()
    }

    func remove(_ i: Int) {
        if playlist.current == i {
            stop()
            duration = nil
            wave = nil
        }
        playlist.remove(i)
        selected = selected.flatMap { s in s == i ? (i < playlist.tracks.count ? i : (i > 0 ? i - 1 : nil)) : (s > i ? s - 1 : s) }
        save()
    }

    func clear() {
        stop()
        playlist.clear()
        duration = nil
        error = nil
        selected = nil
        wave = nil
        save()
    }

    /// A track ran out on its own.
    private func trackEnded() {
        guard transport == .playing else { return }
        // The node also reports a segment finished when the engine resets; only the end of the track counts.
        if let d = duration, player.position < d - max(2, d * 0.02) { return }
        if let i = playlist.nextIndex(auto: true) {
            play(i)
        } else {
            // The end of the list: stop and cue the first track, as a CD player does.
            stop()
            playlist.current = nil
            playlist.current = playlist.nextIndex(auto: false)
            duration = current?.duration
            startWave()
        }
    }

    /// The output device changed and the engine restarted, so pick the track up where it was, as it was.
    private func resumeAfterDeviceChange() {
        guard transport != .stopped, let c = playlist.current else { return }
        load(c, at: position, play: transport == .playing)
    }

    // ---- the clock ----

    /// Runs at 20 fps while playing, while a needle settles or a waveform fills in.
    private func tick() {
        let now = Date()
        let dt = min(now.timeIntervalSince(lastTick), 0.1)
        lastTick = now
        position = transport == .stopped ? 0 : player.position
        let live = transport == .playing
        let rms = player.levels.rms
        let follow = Float(1 - exp(-dt / 0.09))
        for ch in 0..<2 {
            needles[ch] += ((live ? needleTarget(rms: rms[ch]) : 0) - needles[ch]) * follow
        }
        if let w = wave { waveCount = w.values.count }
        let busy = live || needles.contains { $0 > 0.002 } || (wave.map { !$0.done } ?? false)
        if busy, clock == nil {
            clock = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in MainActor.assumeIsolated { Deck.shared.tick() } }
            RunLoop.main.add(clock!, forMode: .common)
        } else if !busy {
            clock?.invalidate()
            clock = nil
        }
    }

    // ---- waveform ----

    /// The current track's waveform, starting a reader when there is none yet. One reader runs at a time.
    private func startWave() {
        guard let url = current?.url else { wave = nil; return }
        if let w = waves[url] { wave = w; waveCount = w.values.count; return }
        if waves.count >= 32 { waves.removeAll() }
        waveTask?.cancel()
        let w = Wave()
        waves[url] = w
        wave = w
        waveCount = 0
        waveTask = Task.detached(priority: .utility) { [weak self] in
            if !analyze(url, into: w) {
                await MainActor.run { _ = self?.waves.removeValue(forKey: url) }
            }
        }
        // The clock shows the bars as they come in, even with the deck stopped.
        tick()
    }

    // ---- saved state ----

    private struct Prefs: Codable {
        var volume = 80.0
        var repeatMode = Repeat.off
        var shuffle = false
        var playlist: [String] = []
        var current: Int?
        /// Seconds into the current track at quit, 0 when stopped.
        var position = 0.0
    }

    func save() {
        let p = Prefs(volume: volume, repeatMode: playlist.repeatMode, shuffle: shuffle, playlist: playlist.tracks.map(\.url.path),
                      current: playlist.current, position: transport == .stopped ? 0 : player.position)
        UserDefaults.standard.set(try? JSONEncoder().encode(p), forKey: "deck")
    }

    /// The last session, or the egui version's on first launch.
    private func restore() {
        var p = UserDefaults.standard.data(forKey: "deck").flatMap { try? JSONDecoder().decode(Prefs.self, from: $0) }
        if p == nil {
            let legacy = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/MP3deck/app.ron")
            if let text = try? String(contentsOf: legacy, encoding: .utf8), let l = parseLegacyPrefs(text) {
                p = Prefs(volume: l.volume, repeatMode: l.repeatMode, shuffle: l.shuffle, playlist: l.playlist, current: l.current, position: l.position)
            }
        }
        guard let p else { return }
        setVolume(p.volume)
        playlist.repeatMode = p.repeatMode
        let (paths, current) = surviving(p.playlist, current: p.current) { FileManager.default.fileExists(atPath: $0) }
        let urls = paths.map { URL(fileURLWithPath: $0) }
        playlist.add(urls)
        playlist.current = current
        shuffle = p.shuffle
        playlist.setShuffle(p.shuffle)
        readMeta(urls)
        // With no current track saved, cue the first, as the end of the list does.
        if let c = current ?? (urls.isEmpty ? nil : 0) {
            playlist.current = c
            selected = c
            if p.position > 0 { load(c, at: p.position, play: false) } else { duration = playlist.tracks[c].duration; startWave() }
        }
    }

    // ---- Now Playing and the media keys ----

    private func nowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let t = current, transport != .stopped else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [MPMediaItemPropertyTitle: t.title, MPNowPlayingInfoPropertyElapsedPlaybackTime: player.position,
                                   MPNowPlayingInfoPropertyPlaybackRate: transport == .playing ? 1.0 : 0.0]
        if let a = t.artist { info[MPMediaItemPropertyArtist] = a }
        if let d = duration { info[MPMediaItemPropertyPlaybackDuration] = d }
        center.nowPlayingInfo = info
        center.playbackState = transport == .playing ? .playing : .paused
    }

    private func remoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        // The system may call these off the main thread, so each hops to it.
        func on(_ command: MPRemoteCommand, _ act: @escaping @MainActor @Sendable (Deck) -> Void) {
            command.addTarget { _ in
                Task { @MainActor in act(Deck.shared) }
                return .success
            }
        }
        on(c.playCommand) { if $0.transport != .playing { $0.playPause() } }
        on(c.pauseCommand) { $0.pause() }
        on(c.togglePlayPauseCommand) { $0.playPause() }
        on(c.nextTrackCommand) { $0.next() }
        on(c.previousTrackCommand) { $0.prev() }
        on(c.stopCommand) { $0.stop() }
        c.changePlaybackPositionCommand.addTarget { e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            Task { @MainActor in Deck.shared.seek(to: t) }
            return .success
        }
    }
}
