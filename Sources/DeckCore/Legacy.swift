import Foundation

/// Settings and playlist as the egui versions (0.1.x) saved them.
public struct LegacyPrefs: Equatable, Sendable {
    public var volume: Double
    public var repeatMode: Repeat
    public var shuffle: Bool
    public var playlist: [String]
    public var current: Int?
    public var position: Double

    public init(volume: Double, repeatMode: Repeat, shuffle: Bool, playlist: [String], current: Int?, position: Double) {
        (self.volume, self.repeatMode, self.shuffle, self.playlist, self.current, self.position) = (volume, repeatMode, shuffle, playlist, current, position)
    }
}

/// Reads `~/Library/Application Support/MP3deck/app.ron`: a JSON object whose "app" entry is a
/// RON record such as `(volume:69.0,repeat:Off,shuffle:false,playlist:["/a.mp3"],current:Some(0),position:12.5)`.
public func parseLegacyPrefs(_ file: String) -> LegacyPrefs? {
    guard let app = firstMatch(#""app":\s*"((?:[^"\\]|\\.)*)""#, in: file)?.first else { return nil }
    let ron = unescape(app)
    func field(_ name: String) -> String? { firstMatch(name + #":\s*([^,\)\]]+)"#, in: ron)?.first }
    let playlist = firstMatch(#"playlist:\s*\[(.*)\]"#, in: ron)?.first.map { list in
        allMatches(#""((?:[^"\\]|\\.)*)""#, in: list).map(unescape)
    } ?? []
    let current = firstMatch(#"current:\s*Some\((\d+)\)"#, in: ron)?.first.flatMap { Int($0) }
    return LegacyPrefs(
        volume: field("volume").flatMap(Double.init) ?? 80,
        repeatMode: Repeat(rawValue: field("repeat")?.lowercased() ?? "") ?? .off,
        shuffle: field("shuffle") == "true",
        playlist: playlist,
        current: current,
        position: field("position").flatMap(Double.init) ?? 0
    )
}

private func unescape(_ s: String) -> String {
    var out = "", escaped = false
    for c in s {
        if escaped { out.append(c == "n" ? "\n" : c); escaped = false } else if c == "\\" { escaped = true } else { out.append(c) }
    }
    return out
}

private func firstMatch(_ pattern: String, in s: String) -> [String]? {
    guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
          let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
    return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
}

private func allMatches(_ pattern: String, in s: String) -> [String] {
    guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
    return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range(at: 1), in: s).map { String(s[$0]) } }
}
