import Foundation

/// MP3s, Opus and Ogg files, plus the audio of MP4 and MKV files.
public let playableExtensions = ["mp3", "m4a", "opus", "ogg", "mp4", "m4v", "mov", "mkv", "webm"]
private let videoExtensions: Set = ["mp4", "m4v", "mov", "mkv", "webm"]
private let ffmpegExtensions: Set = ["opus", "ogg", "mkv", "webm"]

public func isPlayable(_ url: URL) -> Bool { playableExtensions.contains(url.pathExtension.lowercased()) }
public func isVideo(_ url: URL) -> Bool { videoExtensions.contains(url.pathExtension.lowercased()) }

/// Files AVFoundation is never asked to open.
public func needsFfmpeg(_ url: URL) -> Bool { ffmpegExtensions.contains(url.pathExtension.lowercased()) }

/// One file in the playlist.
public struct Track: Equatable, Sendable {
    public let url: URL
    public var title: String
    public var artist: String?
    /// Seconds, once known.
    public var duration: Double?
    /// The decoder refused the file.
    public var failed = false

    /// A track named after its file, until its tags are read.
    public init(url: URL) {
        self.url = url
        title = url.deletingPathExtension().lastPathComponent
    }
}

public enum Repeat: String, CaseIterable, Codable, Sendable {
    case off, one, all
}

/// Playable files among the given URLs, each once. Folders are walked recursively and hidden
/// entries skipped. Each folder's files come out in natural order, so "2 Song" sorts before "10 Song".
public func collectTracks(_ urls: [URL]) -> [URL] {
    var seen = Set<String>()
    return gather(urls).filter { seen.insert($0.standardizedFileURL.path).inserted }
}

private func gather(_ urls: [URL]) -> [URL] {
    var out: [URL] = []
    let fm = FileManager.default
    for url in urls {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
        if isDir.boolValue {
            let found = (fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])?
                .compactMap { $0 as? URL } ?? [])
                .filter { isPlayable($0) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            out += found.sorted { naturalCompare($0.path, $1.path) == .orderedAscending }
        } else if isPlayable(url) {
            out.append(url)
        }
    }
    return out
}

/// Compares strings with runs of digits compared as numbers, ignoring case.
public func naturalCompare(_ a: String, _ b: String) -> ComparisonResult {
    var i = a.unicodeScalars.makeIterator(), j = b.unicodeScalars.makeIterator()
    var x = i.next(), y = j.next()
    func isDigit(_ c: Unicode.Scalar?) -> Bool { c.map { CharacterSet.decimalDigits.contains($0) && $0.isASCII } ?? false }
    while true {
        switch (x, y) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedAscending
        case (_, nil): return .orderedDescending
        default: break
        }
        if isDigit(x), isDigit(y) {
            var na = "", nb = ""
            while isDigit(x) { na.unicodeScalars.append(x!); x = i.next() }
            while isDigit(y) { nb.unicodeScalars.append(y!); y = j.next() }
            let ta = na.drop { $0 == "0" }, tb = nb.drop { $0 == "0" }
            if ta.count != tb.count { return ta.count < tb.count ? .orderedAscending : .orderedDescending }
            if ta != tb { return ta < tb ? .orderedAscending : .orderedDescending }
        } else {
            let lx = String(x!).lowercased(), ly = String(y!).lowercased()
            if lx != ly { return lx < ly ? .orderedAscending : .orderedDescending }
            x = i.next(); y = j.next()
        }
    }
}

/// "3:07", or "1:02:03" past an hour.
public func formatTime(_ seconds: Double) -> String {
    let s = Int(max(seconds, 0))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

/// The tracks, which one is current, and the order they play in.
public struct Playlist: Sendable {
    public var tracks: [Track] = []
    public var current: Int?
    public var repeatMode: Repeat = .off

    /// Play order while shuffling. Always a permutation of the track indices.
    private var shuffle: [Int]?

    public init() {}

    public var shuffled: Bool { shuffle != nil }

    /// Adds tracks at the end and returns the index of the first new one.
    @discardableResult
    public mutating func add(_ urls: [URL]) -> Int {
        let start = tracks.count
        tracks += urls.map(Track.init)
        if shuffle != nil { shuffle! += Array(start..<tracks.count).shuffled() }
        return start
    }

    public mutating func remove(_ i: Int) {
        guard tracks.indices.contains(i) else { return }
        tracks.remove(at: i)
        if let c = current { current = c == i ? nil : c > i ? c - 1 : c }
        shuffle = shuffle?.filter { $0 != i }.map { $0 > i ? $0 - 1 : $0 }
    }

    public mutating func clear() {
        tracks = []
        current = nil
        if shuffle != nil { shuffle = [] }
    }

    /// Shuffling starts from the current track, so it keeps playing and the rest follow at random.
    public mutating func setShuffle(_ on: Bool) {
        guard on else { shuffle = nil; return }
        var order = tracks.indices.filter { $0 != current }.shuffled()
        if let c = current { order.insert(c, at: 0) }
        shuffle = order
    }

    var order: [Int] { shuffle ?? Array(tracks.indices) }

    /// The track after the current one. `auto` is true when a track ran out on its own,
    /// which is when Repeat One replays it.
    public func nextIndex(auto: Bool) -> Int? {
        let order = order
        guard let c = current else { return order.first }
        if auto, repeatMode == .one { return c }
        guard let pos = order.firstIndex(of: c) else { return nil }
        if pos + 1 < order.count { return order[pos + 1] }
        return repeatMode == .all ? order.first : nil
    }

    public func prevIndex() -> Int? {
        let order = order
        guard let c = current, let pos = order.firstIndex(of: c) else { return nil }
        if pos > 0 { return order[pos - 1] }
        return repeatMode == .all ? order.last : nil
    }
}

/// The saved paths that still exist, and where the saved current index lands among them.
/// Missing files shift the slots, so the index follows its track.
public func surviving(_ paths: [String], current: Int?, exists: (String) -> Bool) -> (paths: [String], current: Int?) {
    let before = current.flatMap { paths.indices.contains($0) ? paths[$0] : nil }
    let kept = paths.filter(exists)
    return (kept, before.flatMap { kept.firstIndex(of: $0) })
}
