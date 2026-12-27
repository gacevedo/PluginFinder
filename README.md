# PluginFinder

A macOS menu-bar app that helps you find the right audio plugin for a problem or goal, such as
"compress a vocal with vintage color", starting with the plugins already installed on your Mac.

![Asking PluginFinder for a modern vocal chain and inserting it on a track in REAPER](docs/demo.gif)

## Features

### Search panel

Press **⌥Space** in any app (your DAW included) to open a floating panel. You can pick a different
shortcut in Settings.

- The panel opens in Ask: describe what you need and press **↩**
- If you type a plugin's name instead, your matching plugins show as you type: press **↓** to select one
- Press **⇥** to switch to Search, which lists everything and finds plugins by name, vendor, category
  or character, with category and character filters
- To open the panel in Search, change **Open panel in** in Settings
- Star the plugins you like: favorites come first among equally good matches, and Search can show only them
- With nothing typed in Ask, press **↑** to go back through the questions you asked. They stay on your Mac
- The shortcuts at the bottom of the panel can also be clicked

| Key | Action |
| --- | --- |
| **↩** | Over REAPER: insert the plugin on the selected tracks. Elsewhere: copy its name, ready to paste into your DAW's plugin search. (In Ask, sends a new question first, unless you selected a plugin with **↓**) |
| **⇧↩** | Over REAPER, when Ask answers with a chain: insert all its plugins in order |
| **⌥↩** | Copy the plugin name |
| **⌘↩** | Show the plugin in Finder |
| **⌘D** | Add the plugin to your favorites, or remove it |
| **⌘L** | Show alternatives to the plugin |
| **esc** | Stop a running answer, or close the panel |

Inserting works with REAPER as it is, with nothing to set up. It uses the VST3 version when there is
one, then the Audio Unit, then CLAP, and undoes in one step. You can put another format first in
Settings.

### Ask

Describe what you need in plain language: "tame harsh cymbals", "compress vocal with vintage color".

- Answers come from your own plugins, best fit first, with a short reason where there is
  something useful to add
- Up to two plugins you don't have can appear below them, marked "Not installed" (you can turn this off)
- Ask for a chain, such as "vintage vocal chain", to get one plugin per step in signal order.
  "Vocal recording" gets a chain for tracking, starting with a preamp.
  There are chains for vocals, dialogue, drums, acoustic guitar, guitar, bass and the master.
- Ask for "alternatives to Pro-Q 4" or "something like an LA-2A" to get similar plugins, even when you
  don't have the one you name
- Claude can also suggest what to aim for with each plugin, as a starting point to adjust by ear

Apple's on-device model answers by default. If Apple Intelligence isn't available, Ask falls back to
keyword matching.

### Plugin library

- Scans Audio Units, VST3, CLAP and AAX plugins and merges each plugin's formats into one entry,
  without loading the plugins themselves
- Rescans automatically when plugins are installed or removed
- Sorts plugins into categories (EQ, compressor, reverb) and character (vintage, clean, tape, opto),
  using a built-in knowledge base of over 450 plugins and 100 pieces of emulated hardware
- Browse everything in the Library window and edit a plugin's categories, character and tags.
  Your edits survive rescans.

## Using Claude (optional)

Add an API key from the [Claude Console](https://platform.claude.com) in **Settings › Cloud**. The key is
stored in your Keychain, and usage is billed to your Anthropic account. **Answer with** sets which model is used:

- **Automatic** (default): Claude when a key is saved. Without one, or when Claude is offline, busy or
  declines, the on-device model.
- **On this Mac**: the on-device model only. Nothing leaves your Mac.
- **Claude (cloud)**: Claude only.

With Claude, each question is sent to Anthropic with the plugins picked for it: name, vendor, category,
character, modeled hardware and your tags. If no plugins match the question's keywords, your installed
plugin list is sent instead. Chains and alternatives are worked out on your Mac and send nothing.

## Installing

1. Download the DMG from [Releases](https://github.com/gacevedo/PluginFinder/releases), open it and drag PluginFinder
   into the Applications folder.
2. Open it from Applications. macOS says it can't check the app and won't open it: click **Done**.
3. In **System Settings › Privacy & Security**, scroll down to the message about PluginFinder and click **Open Anyway**.
   Confirm with your password. You only do this once per version.

macOS asks for this because the app isn't notarized, which needs a paid Apple Developer membership. If you prefer Terminal,
this does the same as steps 2 and 3:

```sh
xattr -dr com.apple.quarantine /Applications/PluginFinder.app
```

After an update, macOS may ask again whether PluginFinder can use your saved Claude key.

To ask from inside a DAW, install the optional plugin in **Settings › DAW Plugin**.

If you use Universal Audio LUNA, there is also a
[PluginFinder add-on for LUNA](https://universe.uaudio.com/discover/gh_com.gabrielacevedo.pluginfinder.luna).

## Status

The first public release, 0.1.0, is out, and everything on the original roadmap is built. It has been tested mostly on one
Mac so far, so please [report any problems](https://github.com/gacevedo/PluginFinder/issues). See [PLAN.md](PLAN.md) for
how it was built and what may come next.

## Requirements

- macOS 26 or later, Apple Silicon
- Apple Intelligence turned on, for on-device answers
- To build it yourself: Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Building

```sh
make run    # build, quit any running copy and launch the app
make test   # run the tests
```

To ask from inside a DAW, build the plugin too: `make wrapper-install` (needs `brew install cmake`). An app
built after `make wrapper` can also install, update and remove it in **Settings › DAW Plugin**. In
the plugin, double-click a result to load it in the same slot, or load a whole chain. See [Wrapper/README.md](Wrapper/README.md), also for its license.

`make dmg` packages the app and the plugin as `build/PluginFinder-<version>.dmg`. `make release` does the same for a DMG
that others will download: it stops unless the commit is tagged with its version and the tag is on GitHub.
Both sign the app ad hoc; [Release/Notarizing.md](Release/Notarizing.md) tells how to have Apple notarize it.

The Xcode project is generated from `project.yml`. To work in Xcode, run `make generate`, then open
`PluginFinder.xcodeproj`.

These commands write reports to `build/`, for checking the knowledge base and Ask against the plugins
on your Mac:

| Command | Report |
| --- | --- |
| `make coverage` | Every plugin, where its category came from, and which have no knowledge-base entry |
| `make ask-report` | The on-device model's answers to a fixed set of questions |
| `make claude-report` | Claude's picks and starting settings for a few questions (billed to your saved key) |
| `make claude-eval` | Claude graded on questions with known good answers (billed to your saved key, about $0.35 on Opus 5.5) |

## License

Licensed under the [Apache License 2.0](LICENSE). The built DAW plugin, which the packaged app includes, is covered by the
[AGPLv3](Wrapper/LICENSE-AGPL-3.0.txt) because it uses JUCE: see [Wrapper/README.md](Wrapper/README.md#license).
