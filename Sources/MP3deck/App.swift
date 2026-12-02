import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MP3deck: a small music player that looks like a tape deck.

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)

        // Dev aid: MP3DECK_THEME=dark|light pins the appearance, for screenshots.
        switch ProcessInfo.processInfo.environment["MP3DECK_THEME"] {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }

        // `swift run` has no bundle, so the Dock would show the generic icon.
        if Bundle.main.bundleIdentifier == nil {
            let png = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../assets/icon.png")
            NSApp.applicationIconImage = NSImage(contentsOf: png.standardized)
        }

        MainActor.assumeIsolated {
            _ = Deck.shared
            Keys.install()
            // Dev aid: MP3DECK_OPEN=/a:/b loads those at launch. Paths on argv would make AppKit
            // open them as documents and skip the window.
            if let open = ProcessInfo.processInfo.environment["MP3DECK_OPEN"] {
                Deck.shared.add(open.split(separator: ":").map { URL(fileURLWithPath: String($0)) })
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Deck.shared.save() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct MP3deckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("MP3deck", id: "main") { MainWindow() }
            .windowStyle(.hiddenTitleBar)
            .windowBackgroundDragBehavior(.enabled)
            .defaultSize(width: 880, height: 540)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("Load Tracks…") { chooseTracks() }.keyboardShortcut("o")
                }
                CommandMenu("Controls") {
                    Button("Play or Pause") { Deck.shared.playPause() }
                    Button("Stop") { Deck.shared.stop() }
                    Divider()
                    Button("Previous") { Deck.shared.prev() }.keyboardShortcut(.leftArrow)
                    Button("Next") { Deck.shared.next() }.keyboardShortcut(.rightArrow)
                }
            }
    }
}

struct MainWindow: View {
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 0) {
            TitleStrip()
            DeckView(dropping: dropping)
                .padding(EdgeInsets(top: 14, leading: 24, bottom: 12, trailing: 24))
        }
        .frame(minWidth: 800, maxWidth: 1400, minHeight: 500, maxHeight: 1000)
        .background(Theme.ground)
        .ignoresSafeArea()
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            Task { @MainActor in
                var urls: [URL] = []
                for p in providers {
                    // Providers hand a file URL over as either a URL or its bytes.
                    let item = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier)
                    if let url = (item as? URL) ?? (item as? Data).flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }) { urls.append(url) }
                }
                Deck.shared.add(urls)
            }
            return true
        }
    }
}

/// Keys that drive the deck: Space plays or pauses, ↑ ↓ move through the list, ↩ plays the
/// selection and ⌫ removes it. They ignore ⌘ ⌃ ⌥, and Space never also presses a focused key.
enum Keys {
    @MainActor static func install() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard e.window?.title == "MP3deck", NSApp.modalWindow == nil,
                  e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return e }
            return handle(e) ? nil : e
        }
    }

    @MainActor private static func handle(_ e: NSEvent) -> Bool {
        let deck = Deck.shared
        let n = deck.playlist.tracks.count
        switch e.keyCode {
        case 49: deck.playPause()
        case 125 where n > 0 && !deck.controlFocused: deck.selected = min((deck.selected ?? -1) + 1, n - 1)
        case 126 where n > 0 && !deck.controlFocused: deck.selected = max((deck.selected ?? 1) - 1, 0)
        case 36, 76:
            guard let s = deck.selected, s < n else { return false }
            deck.play(s)
        case 51, 117:
            guard let s = deck.selected, s < n else { return false }
            deck.remove(s)
        default: return false
        }
        return true
    }
}
