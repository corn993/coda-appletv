# MelismaKit

Source: https://github.com/kmgcc/MelismaKit
License: GNU Affero General Public License v3.0 only (AGPL-3.0-only) — full text in `MelismaKit-AGPL-3.0.txt`, copyright and third-party statements in `Vendor/MelismaKit/NOTICE`.

MelismaKit is a native music UI toolkit for Apple platforms. Coda TV bundles a trimmed, modified copy of its lyrics modules
(`MelismaModel`, `MelismaTTML`, `MelismaFormats`, `MelismaKit`) under `Vendor/MelismaKit` and uses them to render synced
lyrics (word-by-word sweep, long-note emphasis and glow, duet columns, translations / romanization / ruby, interlude dots,
depth-of-field blur on inactive rows) through its Metal pipeline, and to parse/clean TTML, YRC, QRC, LRC and other lyric formats.

Changes made for the tvOS port are listed in `Vendor/MelismaKit/TVOS-PORTING.md`:
- `Package.swift` trimmed to the four lyric modules and `.tvOS(.v26)` added to the platform list;
- UIKit code paths in `Platform.swift`, `LyricsConfiguration.swift`, `TextLayout.swift`, `LyricsPlayer.swift` and `LyricsView.swift`
  extended to compile for tvOS (`os(iOS) || os(tvOS)`);
- tvOS builds use the same UIKit view lifecycle and Metal renderer as iOS, but do not install touch gestures, the scroll
  container, long-press/context menus, hover tracking or haptics (unavailable or unusable with the Siri Remote) and expose
  no focusable hit area; low-power-mode monitoring is disabled on tvOS (the API is unavailable there).
- `MelismaBackground`, `MelismaControls`, `MelismaStage`, examples, benchmarks and tests from the upstream repository are not included.
