# PluginFinder

A macOS menu-bar app that helps you find the right audio plugin for a problem or goal, such as
"compress a vocal with vintage color", starting with the plugins already installed on your Mac.

## Status

Early development. Milestone 1 is done:

- Scans Audio Units, VST3, CLAP and AAX plugins and merges each plugin's formats into one entry
- Rescans automatically when plugins are installed or removed
- Press **⌥Space** in any app (your DAW included) for a floating search panel:
  **↩** copies the plugin name, **⌘↩** shows it in Finder, **esc** closes

Next: categories and character tags, plain-language questions answered by Apple's on-device
model (with an optional cloud model), then inserting plugins directly into DAW tracks.
See [PLAN.md](PLAN.md) for the roadmap.

## Requirements

- macOS 26 or later, Apple Silicon
- Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Building

```sh
xcodegen generate
open PluginFinder.xcodeproj
```

Run tests from the command line:

```sh
xcodebuild -project PluginFinder.xcodeproj -scheme PluginFinder -destination 'platform=macOS' test
```

## License

Licensed under the [Apache License 2.0](LICENSE).
