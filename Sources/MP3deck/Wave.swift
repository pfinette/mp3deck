import AVFoundation
import DeckCore

/// A track's waveform overview: the RMS of every 50 ms, filled in by a background reader.
final class Wave: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Float] = []
    private var _done = false

    var values: [Float] {
        lock.lock(); defer { lock.unlock() }
        return _values
    }

    var done: Bool {
        lock.lock(); defer { lock.unlock() }
        return _done
    }

    fileprivate func append(_ v: [Float]) {
        guard !v.isEmpty else { return }
        lock.lock(); _values += v; lock.unlock()
    }

    fileprivate func finish() {
        lock.lock(); _done = true; lock.unlock()
    }
}

/// Reads `url` into `wave`, mixed to mono, until it ends or the task is cancelled.
/// Returns false when cancelled. An unreadable file reads as empty.
func analyze(_ url: URL, into wave: Wave) -> Bool {
    let read = (!["mkv", "webm"].contains(url.pathExtension.lowercased()) ? (try? AVAudioFile(forReading: url)) : nil)
        .map { readNative($0, into: wave) } ?? readFfmpeg(url, into: wave)
    if read { wave.finish() }
    return read
}

private func readNative(_ file: AVAudioFile, into wave: Wave) -> Bool {
    let format = file.processingFormat
    var windows = Windows(sampleRate: format.sampleRate)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536) else { return true }
    let channels = Int(format.channelCount)
    while (try? file.read(into: buffer)) != nil, buffer.frameLength > 0 {
        if Task.isCancelled { return false }
        guard let data = buffer.floatChannelData else { break }
        for f in 0..<Int(buffer.frameLength) {
            var sum: Float = 0
            for c in 0..<channels { sum += data[c][f] }
            windows.push(sum / Float(channels))
        }
        wave.append(windows.drain())
    }
    wave.append(windows.finish())
    return true
}

/// Decodes at 8 kHz mono, which is plenty for an overview and keeps hour-long files quick.
private func readFfmpeg(_ url: URL, into wave: Wave) -> Bool {
    guard let ffmpeg = tool("ffmpeg") else { return true }
    let p = Process()
    p.executableURL = ffmpeg
    p.arguments = ["-nostdin", "-v", "error", "-i", url.path, "-map", "0:a:0", "-vn", "-ac", "1", "-ar", "8000", "-f", "f32le", "-"]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return true }
    let handle = out.fileHandleForReading
    var windows = Windows(sampleRate: 8000)
    var carry = Data()
    while true {
        if Task.isCancelled {
            p.terminate()
            return false
        }
        guard let chunk = try? handle.read(upToCount: 64 * 1024), !chunk.isEmpty else { break }
        carry.append(chunk)
        let n = carry.count / 4
        carry.withUnsafeBytes { raw in
            for v in raw.bindMemory(to: Float.self).prefix(n) { windows.push(v) }
        }
        carry.removeFirst(n * 4)
        wave.append(windows.drain())
    }
    wave.append(windows.finish())
    p.waitUntilExit()
    return true
}
