# PluginFinder

macOS menu-bar app that finds the best audio plugin for a problem or goal ("compress vocal with
vintage color"), preferring plugins already installed. The roadmap is in PLAN.md (M1–M7).

## Key decisions
- The app is the engine: it scans plugins, holds the knowledge base and runs the AI. Users reach it
  through a hotkey panel (⌥Space), which inserts plugins directly in REAPER (M5, the only DAW
  bridge), and later through a thin JUCE wrapper plugin (M6) that asks the app and never scans or runs a model itself.
- AI is hybrid: Apple Foundation Models on device by default, optional cloud model (Claude) with
  the key stored in Keychain.
- Formats: AU, VST3, CLAP, AAX. Bundle metadata is read from Info.plist and VST3 moduleinfo.json;
  plugin binaries are never loaded during scanning.
- Distribution is a direct download, not the App Store, so no sandbox. Signing is ad hoc: there is no
  Apple Developer membership, so no notarization. Release builds have the hardened runtime; Debug builds can't (their
  debug library has no team to match).

## Build
- The Xcode project is generated: edit `project.yml`, then run `xcodegen generate`. Never edit or
  commit `PluginFinder.xcodeproj`.
- `make test` runs the tests; `make run` builds, quits any running copy and launches the app.
  Both regenerate the project first. Underlying test command: `xcodebuild -project PluginFinder.xcodeproj -scheme PluginFinder -destination 'platform=macOS' -derivedDataPath build test`
- `make release-build` builds the Release app and checks that it has the hardened runtime and no debug entitlement. It
  builds the wrapper plugin first and puts it inside the app; Debug builds include it once `make wrapper` has run.
- `make dmg` packages that build as `build/PluginFinder-<version>.dmg`. `make release` does the same, but stops unless the tree is
  clean and the version's tag (`v0.1.0`) is on GitHub at this commit: the wrapper is AGPLv3, so its exact source must be public.
  `make reset-install` moves the installed app, wrapper, data and settings to a backup, to test a download as a new user; it keeps the Claude key.
  `NOTARIZE=yes` signs with a Developer ID certificate and notarizes the DMG; it is off until there is a membership (`Release/Notarizing.md`).
  `Release/` has the scripts and the DMG's instructions; keep those the same as the README's.
- `make coverage` scans this machine and writes `build/coverage.md`: every plugin, where its category
  came from, and which have no knowledge-base entry (Debug builds only).
- `make claude-report` asks Claude a few fixed questions with the key saved in the Keychain and writes
  `build/claude-report.md` with its picks and starting settings. Every run is billed: ask first.
- `make ask-report` asks the on-device model a fixed set of questions about this machine's plugins and
  writes `build/ask-report.md`. Compare it before and after changing the knowledge base or prompts.
- `AskEval` holds questions with known good answers about a made-up set of plugins. `make test` grades the code's picks;
  `make ask-eval` grades the on-device model and writes `build/ask-eval.md`. `make claude-eval` grades Claude (`ClaudeEval`; `MODEL=claude-haiku-5-5` picks
  another model) and writes `build/claude-eval.md`: billed, about $0.35 on Opus, so ask first. It asks failures twice more and stops at $1.50. When one fails, fix the answer, not the
  expectation, unless the expectation was wrong. Add a case for every bad answer you fix.
- `make wrapper` builds the wrapper plugin (CMake, not in `project.yml`), `make wrapper-install` copies it to
  `~/Library/Audio/Plug-Ins`, and `make wrapper-check Q="vocal chain"` asks the running app with the plugin's code and
  draws its windows to `build/wrapper/window*.png` (without the native question field); with a chain it also clicks through the Chain view. UAD plugins can stop it with an alert of their own: `Q="fabfilter master chain"` avoids most. A question that needs a model is billed when Claude is in use; open the
  app with `--args -askRoute onDevice` to avoid that.
- Swift 6 with MainActor default isolation. Mark pure model/scanning/search types `nonisolated`
  and keep them free of UI so they can be tested and run off the main actor.
- Tests never read the saved Claude key or reach Claude: pass `AskModel(lookUpKey:)` a stub.
- Tests use Swift Testing. Scanners take their root folders as parameters so tests use fixture bundles.

## Layout
- `Scanning/`: AU registry scan, bundle scan (VST3/CLAP/AAX), cross-format merge, FSEvents watcher,
  preset names (bundle resources, Library/Audio/Presets, matching vendor folders in Application
  Support; never Documents/Desktop/Downloads, which trigger a privacy prompt)
- `Store/`: `PluginStore` (observable inventory, rescans, classification) and its SwiftData cache;
  the user's Library edits and starred plugins are separate JSON files (`Edits.json`, `Favorites.json`), never rebuilt by a scan.
  Favorites only break ties: a starred plugin never beats a better fit
- `Knowledge/`: `KnowledgeBase.json` (emulated hardware matched by name words, known plugins by
  vendor + name, problems such as "muddy" that Ask maps to a category and a preferred character) and `PluginClassifier` (knowledge base > hardware + name keywords > AU/VST3 tags >
  weak hints > preset-name agreement; user edits replace the result).
  `goodFor` lists the jobs a plugin or hardware is known for ("chorus", "low end") and ranks it first when Ask is asked for them. Add facts to the JSON before adding code rules.
- `Search/`: type-ahead ranking and the category + character filter
- `Ask/`: plain-language Ask and its keyword fallback. Code picks the candidates from the
  question's keywords (category, problem words, named hardware/plugin/vendor, character); the
  on-device model only ranks them, and answers are checked against the candidates.
  The model's own `searchPlugins` tool is a last resort: left to choose, it picked wrong categories. The on-device
  context is 4,096 tokens: keep tool schemas and outputs small, cap tool calls (`ToolBudget`), and
  check changes against the live model, since unit tests can't run it.
  `AskProvider` has two backends: `AppleProvider` (on device) and `ClaudeProvider` (Messages API
  over raw HTTPS, since Swift has no official SDK; key in the Keychain via `APIKeyStore`). `AskRoute`
  (Settings › Cloud) chooses between them. Claude gets the same code-picked candidates, or the
  installed list when there are none.
  `NotInstalled` adds up to two knowledge-base plugins the user doesn't have, picked in code (never by
  the model) and shown below the answer; only clear fits. `popular` in the JSON breaks ties, `notSold`
  lists vendors never suggested, `unnamedVendor` is who sells the entries without a vendor.
  `AskReason` writes the line under each result from the facts that ranked it; no line when it would
  only repeat the card.
  Settings ("Aim for: …") are targets without control names, which Claude got wrong. They come only from Claude, in the same answer after the refs (`ClaudeAPI.answerSchema`); the request
  body is written with sorted keys to keep that order, so plugins show before their settings.
  `AskChain` answers "vocal chain" questions: `recipes` in the JSON give the steps, code picks each step's
  plugin (named gear first), and no model is asked. A source alone ("vocal", "vocal recording") gets its chain too (`isImplied`), unless
  the question names an effect, problem or product (`AskEval.notChains`). `"recording": true` recipes need a word such as "recording"; `optional` steps never suggest a purchase. A recipe's `leads` ("mastering") win over any
  source also named, and a step's `avoid` lists traits that are wrong for it unless asked for. "Without a limiter" drops the step.
  `PluginAlternatives` answers "alternatives to X" the same way, by comparing known facts; X can be a plugin the user doesn't have, or
  hardware. When the list is poor, first look for a missing fact in the JSON. Its cases are `AskEval.alternatives`.
- `Library/`: Library window for browsing by category and editing categories, character and tags
- `Bridge/`: inserts a plugin on REAPER's selected tracks. `ReaperScript` writes a request in front of
  `ReaperInsert.lua`, `ReaperBridge` runs it in the copy of REAPER that was in front (`-nonewinst`) and
  waits for a reply file. Plugins are matched by the ident REAPER lists (`PluginLocation.hostName` or
  the bundle path), not by name; CLAP and Waves are the exceptions. Unit tests can't run the Lua: check
  changes against a separate REAPER started with `-newinst -cfgfile <scratch>/reaper.ini`.
- `Wrapper/` (in the app): `WrapperServer` answers wrapper plugins over a Unix socket in Application Support, one
  `AskModel` per connection, one JSON object per line (`WrapperMessage`). A breaking change to the messages needs a new
  `WrapperProtocol.version` and the same change in the plugin. Scans leave the wrapper out by its name and vendor.
  `WrapperInstaller` (Settings › DAW Plugin) copies the wrapper from the app's `PlugIns` folder to the user's plug-in folders and
  clears its quarantine mark. It only touches bundles with the wrapper's identifier.
  `WrapperTip` is the panel's note about it, shown only when REAPER isn't installed.
- `Wrapper/` (top level): the JUCE plugin. `AppConnection` is its end of the socket, on its own thread and only once a
  window opens, since hosts create plugins just to scan them. Text fields must be native (`QuestionField`): REAPER
  takes the space bar from a JUCE `TextEditor`. It also takes ⌘ shortcuts before any view sees them (⌘X cuts the plugin), so
  the VST3 registers a `<accelerator` with REAPER's API; an AU can't, and needs REAPER's "Send all keyboard input to plug-in".
  Simulated key presses miss this, since REAPER reads the physical modifier keys (`CGEventSourceFlagsState`). JUCE is pinned and used under the AGPLv3: keep JUCE code
  out of the app, which is Apache 2.0.
  `WrapperEditor` has three views (`View`): Ask holds suggestions only, Chain (`ChainList`) what is loaded, and a plugin's own window. Never show one as the other.
  `PluginHost` loads the chosen plugins and runs audio through them in order (`Step`). The audio thread only tries `audioLock`; `pluginLock`
  keeps the plugins alive for the automation slots. The slots' IDs and order and which control each one moves (`Link`) are saved in
  projects: never change them or have fewer slots (more go at the end with a higher version hint, 999 at most), and give a replacement its predecessor's links. `shareFreeSlots` gives free slots to steps that are short, wherever they are, and never moves one in
  use. A step whose automation is off (`setAutomated`) keeps its links: its slots are only lent, and it takes them back when turned on, except
  from a step that had none. Audio Units often insist on a sidechain (four inputs), so size buffers by what the plugin has, not by the track.
  After changing it, run `make wrapper-chain-check` (chains, sidechain, saved projects) and `make wrapper-host-check` with a few plugins (`ID=aufx,Sth3,OekS`; `FORMAT=VST3 ID=<path>`).
- `Panel/`, `HotKey/`: non-activating floating panel and Carbon global hot key (user-selectable
  shortcut; Carbon accepts combinations other apps already hold, so clashes can't be detected).
  The panel opens in Ask (`PanelMode`, a setting). While the user types there, plugins matching by name are listed but none is
  selected until ↓, so ↩ always asks: never make ↩ guess between a name and a question.
  ⌘ letters (⌘D, ⌘L) go through `FloatingPanel.onCommand`: SwiftUI's `.keyboardShortcut` took them there and ran nothing.
- `Settings/`: Settings window (⌘,) with tabs; launch at login via SMAppService
