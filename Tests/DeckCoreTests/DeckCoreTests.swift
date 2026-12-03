import DeckCore
import Foundation
import Testing

private func list(_ n: Int) -> Playlist {
    var p = Playlist()
    p.add((0..<n).map { URL(fileURLWithPath: "/\($0).mp3") })
    return p
}

@Test func naturalOrder() {
    let sorted = ["10 b.mp3", "2 a.mp3", "1 c.mp3", "Track 02.mp3", "track 1.mp3"].sorted { naturalCompare($0, $1) == .orderedAscending }
    #expect(sorted == ["1 c.mp3", "2 a.mp3", "10 b.mp3", "track 1.mp3", "Track 02.mp3"])
}

@Test func times() {
    #expect(formatTime(187) == "3:07")
    #expect(formatTime(3723) == "1:02:03")
}

@Test func nextAndPrevFollowRepeat() {
    var p = list(3)
    #expect(p.nextIndex(auto: false) == 0)
    p.current = 2
    #expect(p.nextIndex(auto: true) == nil)
    p.repeatMode = .all
    #expect(p.nextIndex(auto: true) == 0)
    p.repeatMode = .one
    #expect(p.nextIndex(auto: true) == 2)
    #expect(p.nextIndex(auto: false) == nil)
    p.current = 0
    #expect(p.prevIndex() == nil)
    p.repeatMode = .all
    #expect(p.prevIndex() == 2)
}

@Test func shuffleKeepsCurrentFirstAndVisitsAll() {
    var p = list(20)
    p.current = 7
    p.setShuffle(true)
    var seen = [7]
    while let n = p.nextIndex(auto: false) {
        seen.append(n)
        p.current = n
    }
    #expect(seen.sorted() == Array(0..<20))
}

@Test func removeShiftsCurrentAndOrder() {
    var p = list(4)
    p.setShuffle(true)
    p.current = 3
    p.remove(1)
    #expect(p.current == 2)
    var visited = Set<Int>()
    p.current = nil
    while let n = p.nextIndex(auto: false), !visited.contains(n) {
        visited.insert(n)
        p.current = n
    }
    #expect(visited == [0, 1, 2])
    p.current = 2
    p.remove(2)
    #expect(p.current == nil)
}

@Test func savedCurrentFollowsItsTrackPastMissingFiles() {
    let paths = ["a", "b", "c"]
    let (kept, current) = surviving(paths, current: 2) { $0 != "a" }
    #expect(kept.count == 2 && current == 1)
    #expect(surviving(paths, current: 0) { $0 != "a" }.current == nil)
    #expect(surviving(paths, current: 9) { _ in true }.current == nil)
}

@Test func readsEguiPrefs() {
    let file = #"""
    {
        "egui": "(options:(theme_preference:Light))",
        "app": "(volume:69.0,repeat:All,shuffle:true,playlist:[\"/Music/A \\\"B\\\".mp3\",\"/Movies/C, D (2026).mkv\"],current:Some(1),position:12.5,layout:4)",
    }
    """#
    let p = parseLegacyPrefs(file)
    #expect(p == LegacyPrefs(volume: 69, repeatMode: .all, shuffle: true, playlist: ["/Music/A \"B\".mp3", "/Movies/C, D (2026).mkv"], current: 1, position: 12.5))
    #expect(parseLegacyPrefs(#"{"app": "(volume:50.0,repeat:Off,shuffle:false,playlist:[],current:None,position:0.0,layout:4)"}"#)?.current == nil)
}

@Test func meterReadsASine() {
    let samples = (0..<4800).map { Float(0.5 * sin(Double($0) * 2 * .pi * 440 / 48000)) }
    let (rms, peak) = samples.withUnsafeBufferPointer { levels(channels: [$0]) }
    #expect(abs(peak[0] - 0.5) < 0.01)
    #expect(abs(rms[0] - 0.5 / Float(2).squareRoot()) < 0.01)
    #expect(rms[0] == rms[1], "mono feeds both meters")
}

@Test func windowsAre50ms() {
    var w = Windows(sampleRate: 8000)
    for _ in 0..<1000 { w.push(0.5) }
    #expect(w.drain() == [0.5, 0.5])
    #expect(w.finish().count == 1)
    #expect(needleTarget(rms: 0) == 0)
    #expect(abs(vuPosition(-20)) < 1e-6 && abs(vuPosition(3) - 1) < 1e-6)
}

@Test func collectsEachFileOnceInNaturalOrder() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("deck-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    for name in ["10 b.mp3", "2 a.mp3", ".hidden.mp3", "notes.txt", "sub/1 c.mkv", "sub/2 d.opus"] {
        FileManager.default.createFile(atPath: dir.appendingPathComponent(name).path, contents: Data())
    }
    // A file dropped together with its folder comes in once.
    let found = collectTracks([dir.appendingPathComponent("2 a.mp3"), dir]).map(\.lastPathComponent)
    #expect(found == ["2 a.mp3", "10 b.mp3", "1 c.mkv", "2 d.opus"])
}

@Test func opusAndOggGoThroughFfmpeg() {
    for name in ["a.opus", "b.OGG", "c.mkv", "d.webm"] {
        #expect(isPlayable(URL(fileURLWithPath: "/\(name)")) && needsFfmpeg(URL(fileURLWithPath: "/\(name)")))
    }
    #expect(!needsFfmpeg(URL(fileURLWithPath: "/e.mp3")))
    #expect(!isVideo(URL(fileURLWithPath: "/a.opus")))
}
