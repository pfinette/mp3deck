# MP3deck

> I built MP3deck for my own use. It has no releases, no support and no roadmap. Fork it freely.

![MP3deck with a playlist loaded](assets/screenshot.png)

MP3deck is a small, minimal music player for macOS, styled after the [fm1-sampler](https://github.com/ferluht/fm1-sampler) deck. Drop files or folders on the window and press Space.

It plays these formats.

| Extensions | Decoded by |
|---|---|
| `.mp3`, `.m4a` (AAC), `.mp4`, `.m4v`, `.mov` | macOS itself. MP4 and MOV files play their audio only |
| `.opus`, `.ogg`, `.mkv`, `.webm` | `ffmpeg` (`brew install ffmpeg`) |

MP3deck only reads your files. It never changes or deletes them.

## Install

MP3deck is build-only. There is no download, so you build it on your own Mac as [Build from source](#build-from-source) describes. A copy you build yourself opens without a Gatekeeper warning.

Requirements:

- macOS 15 Sequoia or later. MP3deck is built and tested on Apple Silicon.
- Optional: `ffmpeg` from Homebrew, for Opus, Ogg, MKV and WebM.

## Use

| Input | Action |
|---|---|
| Drop files or folders | Add to the playlist. Plays at once when the deck was stopped |
| ⌘O or the Eject key | Choose files or folders |
| Space | Play or pause. When stopped, plays the selected track |
| ⌘← / ⌘→, or the rewind and fast-forward keys | Previous / next. Previous restarts the track first after 3 s |
| ↑ / ↓, ⏎ | Select a track, play it |
| ⌫ | Remove the selected track from the playlist |
| Double-click a track | Play it |
| Right-click a track | Play, Show in Finder, Remove from Playlist, Clear Playlist |
| Right-click the track list | Load Tracks, Clear Playlist |
| Click or drag the waveform | Jump |
| Play/pause, next and previous keys, AirPods, Control Center | Control the deck from anywhere |

- The waveform shows the whole track. Ink marks what has played, grey what's to come, and the orange line the current position. Long files fill it in as they are read.
- Two VU dials show the left and right level, read before the volume knob.
- VOLUME is a knob; drag up or down, or use the arrow keys when it has focus. REPEAT and SHUFFLE are switches. Click a position.
- The transport keys work like a cassette deck's, with rewind, play, fast-forward, stop and pause in a row. Play stays down while the deck runs, with its triangle lit orange while playing. Pause stays down too while paused. Stop releases them. With nothing loaded, Eject is lit.
- REPEAT is OFF, ONE or ALL. SHUFFLE plays the rest of the list at random, starting from the current track.
- The window follows the system's light or dark mode.
- The playlist, volume, repeat and shuffle persist between launches. So does the place in the current track. The deck opens paused there, and Space carries on.
- Playback continues when the window is covered or minimised, and the track shows in Control Center's Now Playing.
- Version 0.2 is a native SwiftUI app. On first launch it picks up the playlist and settings 0.1.x saved.

## Build from source

Needs Xcode or its command-line tools with Swift 6 (`xcode-select --install`).

```sh
git clone https://github.com/pfinette/mp3deck.git
cd mp3deck
./bundle.sh            # builds target/bundle.noindex/MP3deck.app
./bundle.sh --install  # also copies it to /Applications/Werkzeuge
```

`bundle.sh` signs the app ad hoc, which is enough to run a copy you built yourself. `swift test` runs the playlist, meter, waveform and settings tests.

## Layout

| Path | Contents |
|---|---|
| `Sources/DeckCore/` | Tracks, playlist order, shuffle and repeat, meter maths, 0.1.x settings. Tested in `Tests/` |
| `Sources/MP3deck/Audio.swift` | AVAudioEngine playback, the level meter, ffmpeg decoding, metadata |
| `Sources/MP3deck/Wave.swift` | Waveform analysis |
| `Sources/MP3deck/Deck.swift` | Transport, saved state, Now Playing and the media keys |
| `Sources/MP3deck/Controls.swift` | Cassette keys, volume knob, switches, VU dials |
| `Sources/MP3deck/Screen.swift`, `App.swift` | The window, playlist, waveform, keys |
| `assets/icon.svg` | Icon source. `assets/icon.png` is rendered from it |
| `bundle.sh` | Builds and signs the .app |

## License

MP3deck is under the [MIT License](LICENSE). It is provided AS IS, without warranty of any kind. The author accepts no liability for any damage from using it.

MP3deck has no third-party code. It decodes through macOS, and through a copy of ffmpeg you installed yourself, which it does not include.
