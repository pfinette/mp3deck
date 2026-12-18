import AVFoundation
import DeckCore

// Playback on AVAudioEngine. AVFoundation decodes MP3 and MP4 audio itself; Opus, Ogg, MKV, WebM and any
// file it refuses go through ffmpeg, which pipes 48 kHz stereo floats into the same player node.

/// ffmpeg and ffprobe, looked up where Homebrew puts them first, because apps opened from
/// Finder get a bare PATH.
func tool(_ name: String) -> URL? {
    let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
    return (["/opt/homebrew/bin", "/usr/local/bin"] + path)
        .map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
        .first { FileManager.default.isExecutableFile(atPath: $0.path) }
}

struct Meta: Sendable {
    var title: String?
    var artist: String?
    var duration: Double?
}

/// Title, artist and length from ffprobe, for files AVFoundation can't read.
func probe(_ url: URL) -> Meta? {
    guard let ffprobe = tool("ffprobe") else { return nil }
    let p = Process()
    p.executableURL = ffprobe
    p.arguments = ["-v", "error", "-select_streams", "a:0", "-show_entries", "stream=codec_name:stream_tags=title,artist:format=duration:format_tags=title,artist",
                   "-of", "default=noprint_wrappers=1", url.path]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice

    // A semaphore, because waitUntilExit spins the main run loop and runs queued main-actor work mid-load.
    let exited = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in exited.signal() }
    guard (try? p.run()) != nil else { return nil }
    let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    exited.wait()
    func field(_ key: String) -> String? {
        text.split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].caseInsensitiveCompare(key) == .orderedSame else { return nil }
            let v = parts[1].trimmingCharacters(in: .whitespaces)
            return v.isEmpty || v == "N/A" ? nil : v
        }.first
    }
    guard field("codec_name") != nil else { return nil }
    return Meta(title: field("TAG:title"), artist: field("TAG:artist"), duration: field("duration").flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil })
}

/// Reads the title, artist and length. Video files keep their file name, since their tags tend to be noise.
func readMeta(_ url: URL) async -> Meta {
    var meta = Meta()
    let asset = AVURLAsset(url: url)
    if let d = try? await asset.load(.duration), d.isNumeric, d.seconds > 0 { meta.duration = d.seconds }
    if let items = try? await asset.load(.commonMetadata) {
        func text(_ id: AVMetadataIdentifier) async -> String? {
            guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id).first,
                  let s = try? await item.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        meta.title = await text(.commonIdentifierTitle)
        meta.artist = await text(.commonIdentifierArtist)
    }
    if meta.duration == nil, let p = probe(url) { meta = p }
    if isVideo(url) { meta.title = nil; meta.artist = nil }
    return meta
}

struct PlayError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The output device, one player node, and a level meter on the signal before the volume.
final class Player: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let lock = NSLock()
    private var meters: (rms: [Float], peak: [Float]) = ([0, 0], [0, 0])

    // Main-thread state.
    private var generation = 0
    private var base: Double = 0
    private var pausedAt: Double?
    private var feed: FfmpegFeed?
    private var connected: AVAudioFormat?
    private(set) var hasOutput = false

    /// Called on the main thread when the current track plays out.
    var onFinish: (() -> Void)?
    /// Called on the main thread after the output device changed and the engine restarted.
    var onRestart: (() -> Void)?

    init() {
        engine.attach(node)
        connect(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!)
        hasOutput = start()
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hasOutput = self.start()
                self.onRestart?()
            }
        }
    }

    private func start() -> Bool {
        engine.prepare()
        return (try? engine.start()) != nil
    }

    /// RMS and peak, left and right, of the last ~23 ms.
    var levels: (rms: [Float], peak: [Float]) {
        lock.lock(); defer { lock.unlock() }
        return meters
    }

    private func setLevels(_ l: (rms: [Float], peak: [Float])) {
        lock.lock(); meters = l; lock.unlock()
    }

    /// Reconnects the node when a track's format differs, and puts the meter back on it.
    private func connect(_ format: AVAudioFormat) {
        if let c = connected, c.sampleRate == format.sampleRate, c.channelCount == format.channelCount { return }
        node.removeTap(onBus: 0)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        connected = format
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self, let data = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            let channels = (0..<Int(buffer.format.channelCount)).map { UnsafeBufferPointer(start: data[$0], count: n) }
            self.setLevels(DeckCore.levels(channels: channels))
        }
    }

    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    /// Loads `url` at `at` seconds, playing or paused there. Returns the length when the decoder knows it.
    func load(_ url: URL, at: Double, play: Bool) throws -> Double? {
        halt()
        if !engine.isRunning { hasOutput = start() }
        guard hasOutput else { throw PlayError(message: "no audio output") }
        let gen = generation
        let done: @Sendable () -> Void = { DispatchQueue.main.async { MainActor.assumeIsolated { self.ended(gen) } } }
        var duration: Double?
        if !needsFfmpeg(url), let file = try? AVAudioFile(forReading: url), file.length > 0 {
            let format = file.processingFormat
            connect(format)
            duration = Double(file.length) / format.sampleRate
            let start = min(AVAudioFramePosition(max(at, 0) * format.sampleRate), file.length - 1)
            node.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(file.length - start), at: nil,
                                 completionCallbackType: .dataPlayedBack) { _ in done() }
        } else {
            guard tool("ffmpeg") != nil else { throw PlayError(message: "it needs ffmpeg, which isn't installed") }
            // ffprobe finds no audio in a file that isn't one, so it fails here instead of playing nothing.
            guard let info = probe(url) else { throw PlayError(message: "no audio track") }
            duration = info.duration
            let format = AVAudioFormat(standardFormatWithSampleRate: FfmpegFeed.rate, channels: 2)!
            connect(format)
            feed = try FfmpegFeed(url: url, from: max(at, 0), node: node, format: format, onEnd: done)
        }
        base = max(at, 0)
        if play {
            pausedAt = nil
            node.play()
        } else {
            pausedAt = base
        }
        return duration
    }

    func pause() {
        guard pausedAt == nil else { return }
        pausedAt = position
        node.pause()
        setLevels(([0, 0], [0, 0]))
    }

    func resume() {
        guard pausedAt != nil else { return }
        pausedAt = nil
        node.play()
    }

    /// Stops and forgets the track.
    func stop() {
        halt()
        pausedAt = nil
        base = 0
    }

    private func halt() {
        generation += 1
        feed?.cancel()
        feed = nil
        node.stop()
        setLevels(([0, 0], [0, 0]))
    }

    /// Seconds into the track.
    var position: Double {
        if let p = pausedAt { return p }
        guard let t = node.lastRenderTime, let pt = node.playerTime(forNodeTime: t) else { return base }
        return base + max(Double(pt.sampleTime), 0) / pt.sampleRate
    }

    private func ended(_ gen: Int) {
        guard gen == generation else { return }
        onFinish?()
    }
}

/// An ffmpeg process decoding a file to 48 kHz stereo floats, scheduled on the player a fifth of
/// a second at a time and kept about two seconds ahead.
final class FfmpegFeed: @unchecked Sendable {
    static let rate = 48_000.0
    private static let frames: AVAudioFrameCount = 9_600

    private let process = Process()
    private let slots = DispatchSemaphore(value: 10)
    private let lock = NSLock()
    private var cancelled = false

    init(url: URL, from: Double, node: AVAudioPlayerNode, format: AVAudioFormat, onEnd: @escaping @Sendable () -> Void) throws {
        guard let ffmpeg = tool("ffmpeg") else { throw PlayError(message: "it needs ffmpeg, which isn't installed") }
        process.executableURL = ffmpeg
        process.arguments = ["-nostdin", "-v", "error", "-ss", String(format: "%.3f", from), "-i", url.path,
                             "-map", "0:a:0", "-vn", "-sn", "-dn", "-ac", "2", "-ar", "48000", "-f", "f32le", "-"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let handle = out.fileHandleForReading
        Thread.detachNewThread { [self] in pump(handle, node: node, format: format, onEnd: onEnd) }
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    private func pump(_ handle: FileHandle, node: AVAudioPlayerNode, format: AVAudioFormat, onEnd: @escaping @Sendable () -> Void) {
        let bytes = Int(Self.frames) * 2 * 4
        var carry = Data()
        while !isCancelled {
            let chunk = (try? handle.read(upToCount: bytes - carry.count)) ?? nil
            let eof = chunk?.isEmpty ?? true
            if let chunk { carry.append(chunk) }
            guard carry.count >= bytes || (eof && carry.count >= 8) else {
                if eof { break } else { continue }
            }
            let frames = carry.count / 8
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
                  let out = buffer.floatChannelData else { break }
            buffer.frameLength = AVAudioFrameCount(frames)
            carry.withUnsafeBytes { raw in
                let s = raw.bindMemory(to: Float.self)
                for f in 0..<frames {
                    out[0][f] = s[2 * f]
                    out[1][f] = s[2 * f + 1]
                }
            }
            carry.removeFirst(frames * 8)
            slots.wait()
            guard schedule(buffer, on: node, then: { [slots] in slots.signal() }) else { return }
            if eof { break }
        }
        // A one-frame buffer marks the end, so the deck hears about it once everything has played.
        if let last = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1) {
            last.frameLength = 1
            _ = schedule(last, on: node, then: onEnd)
        }
    }

    /// Schedules unless cancelled. Holding the lock means a cancel can't land between the check
    /// and the schedule, so no buffer of this file reaches the node after the next track starts.
    private func schedule(_ buffer: AVAudioPCMBuffer, on node: AVAudioPlayerNode, then done: @escaping @Sendable () -> Void) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { return false }
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in done() }
        return true
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
        if process.isRunning { process.terminate() }
        slots.signal()
    }
}
