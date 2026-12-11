# MP3deck

ARM-native macOS music player, published at github.com/pfinette/mp3deck, in SwiftUI on AVFoundation, styled after fm1-sampler's phone deck (https://github.com/ferluht/fm1-sampler): one flat ground, ink, a dim tone, and one orange for what is live. It also plays Opus and Ogg files and the audio of MP4, MKV and WebM files. Versions up to 0.1.2 were Rust and egui; 0.2.0 is the Swift port.

Build-only. There are no release binaries, so users build from source with `bundle.sh`. MIT, no third-party code.

## Commands

```sh
./bundle.sh              # release build -> target/bundle.noindex/MP3deck.app (icon, Info.plist, ad-hoc codesign)
./bundle.sh --install    # also quits a running copy and copies to /Applications/Werkzeuge
swift test               # playlist logic, natural sort, meter, waveform windows, 0.1.x settings
```

The icon source is `assets/icon.svg`. `assets/icon.png` is rendered from it with the hardware-ui scripts (`render_icon.swift`).

## Layout

| Path | Contents |
|---|---|
| `Sources/DeckCore/Playlist.swift` | `Track`, `Repeat`, `Playlist` (order, shuffle, next/prev), `collectTracks`, `naturalCompare`, `formatTime`, `surviving` |
| `Sources/DeckCore/Levels.swift` | `vuPosition`, `needleTarget`, `levels` (RMS and peak), `Windows` (50 ms RMS for the waveform) |
| `Sources/DeckCore/Legacy.swift` | `parseLegacyPrefs`: the egui version's `app.ron`, read once on first launch |
| `Sources/MP3deck/Audio.swift` | `Player` (AVAudioEngine, one player node, meter tap), `FfmpegFeed`, `probe`, `readMeta`, `tool` |
| `Sources/MP3deck/Wave.swift` | `analyze`: the waveform, natively or through ffmpeg at 8 kHz |
| `Sources/MP3deck/Deck.swift` | The observable deck: transport, the 20 fps clock, waveform cache, saved state, Now Playing and remote commands |
| `Sources/MP3deck/Controls.swift` | Cassette keys, volume knob, position switches, VU dials |
| `Sources/MP3deck/Screen.swift` | Layout, title strip, header, playlist, waveform, the load panel |
| `Sources/MP3deck/App.swift` | App, window, drop, menus, the key monitor |

## How it works

- AVAudioFile opens MP3, M4A and MP4 audio and is scheduled on the player node with `scheduleSegment`. Opus, Ogg, MKV, WebM and anything AVFoundation refuses go to `FfmpegFeed`: an `ffmpeg` process piping 48 kHz stereo floats, scheduled a fifth of a second at a time and kept about two seconds ahead. A one-frame buffer marks the end.
- Before the ffmpeg path, `probe` (ffprobe) must find an audio stream, so a file that isn't audio fails as "no audio track" and is skipped, instead of playing nothing.
- Seeking reloads the track at the new position; for ffmpeg that restarts the process with `-ss`. Every load bumps `generation`, so completions from older schedules are ignored.
- The player node also reports segments finished when the engine resets. `trackEnded` only advances when the playhead is near the track's end.
- The meter is a tap on the player node, so the VU dials read the music before the volume. Volume is the mixer's output volume, squared from the knob.
- After an output device change the engine restarts and the track reloads where it was, playing or paused as before.
- The clock runs at 20 fps while playing, while a needle settles or a waveform fills in, and stops otherwise.
- Waveforms are read one at a time and cached for the last 32 tracks.
- `FfmpegFeed` checks for cancel and schedules a buffer under one lock, so no buffer of the old file reaches the node after a seek or track change.
- Media-key handlers hop to the main actor; the system may call them on another thread.
- `collectTracks` adds each file once, so a file dropped together with its folder isn't doubled. The list scrolls to follow the current track.
- Settings live in UserDefaults under `deck` as JSON. With none there, `restore` reads `~/Library/Application Support/MP3deck/app.ron` from 0.1.x.

## Design

- A key that can't be pressed shows its glyph in `off`, quiet but legible.
- Transport keys are cassette-deck piano keys in one joined bank (`KeyBank`, `CassetteKey`). Up, a key shows a 4 pt lip along its front edge; down, its face sinks onto it. Play stays down while the deck runs, with the glyph lit orange while playing; Pause stays down while paused. Eject (load) sits in its own bank and is lit when nothing is loaded.
- The volume knob is a keycap-colored body with a pointer, ringed by a thin 270° track that fills orange to the setting. Its focus ring shows only on keyboard focus.
- Repeat and shuffle are position switches: a track with the positions printed on it and a thumb that is orange unless the first position (off) is chosen.
- `live` orange is used only for the playhead, the playing track's number, the knob and VU arcs, the lit keys and switch thumbs, and focus. Orange as text on the light ground uses `liveText`.
- Fonts are Helvetica Neue Regular, Medium and Bold, with tabular figures for times.

## Testing

- Never play audibly. Seed the test build's defaults with `"volume":0` before launching; the meters still move, since they read the signal before the volume.
- Dev aids: `MP3DECK_OPEN=/a:/b` loads paths at launch (argv paths would make AppKit open them as documents and skip the window), `MP3DECK_THEME=dark|light`.
- For screenshots and clicks, wrap the debug build in a scratch .app with its own bundle id, so it has its own defaults and can be driven through accessibility.
