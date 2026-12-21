# PluginFinder

macOS menu-bar app that finds the best audio plugin for a problem or goal ("compress vocal with
vintage color"), preferring plugins already installed. The roadmap is in PLAN.md (M1–M7).

## Key decisions
- The app is the engine: it scans plugins, holds the knowledge base and runs the AI. Users reach it
  through a hotkey panel (⌥Space), later through DAW bridges (M5) and a thin JUCE wrapper plugin
  (M6) that asks the app and never scans or runs a model itself.
- AI is hybrid: Apple Foundation Models on device by default, optional cloud model (Claude) with
  the key stored in Keychain.
- Formats: AU, VST3, CLAP, AAX. Bundle metadata is read from Info.plist and VST3 moduleinfo.json;
  plugin binaries are never loaded during scanning.
- No sandbox for now (distribution undecided); hardened runtime off; ad-hoc signing.

## Build
- The Xcode project is generated: edit `project.yml`, then run `xcodegen generate`. Never edit or
  commit `PluginFinder.xcodeproj`.
- `make test` runs the tests; `make run` builds, quits any running copy and launches the app.
  Both regenerate the project first. Underlying test command: `xcodebuild -project PluginFinder.xcodeproj -scheme PluginFinder -destination 'platform=macOS' -derivedDataPath build test`
- Swift 6 with MainActor default isolation. Mark pure model/scanning/search types `nonisolated`
  and keep them free of UI so they can be tested and run off the main actor.
- Tests use Swift Testing. Scanners take their root folders as parameters so tests use fixture bundles.

## Layout
- `Scanning/`: AU registry scan, bundle scan (VST3/CLAP/AAX), cross-format merge, FSEvents watcher
- `Store/`: `PluginStore` (observable inventory, rescans) and its SwiftData cache
- `Search/`: type-ahead ranking
- `Panel/`, `HotKey/`: non-activating floating panel and Carbon global hot key (user-selectable
  shortcut; Carbon accepts combinations other apps already hold, so clashes can't be detected)
- `Settings/`: Settings window (⌘,) with tabs; launch at login via SMAppService
