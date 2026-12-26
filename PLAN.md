# PluginFinder: milestone plan

Menu-bar macOS app (Swift/SwiftUI, Xcode 27, macOS 27, Apple Silicon, no sandbox). The app is the engine: it scans plugins, holds the knowledge base and runs the AI. You reach it through a floating panel (a global hotkey over any DAW) and later through a REAPER bridge and a wrapper plugin.

## M1: Menu-bar inventory and quick search (no AI yet)
- Menu-bar app (no Dock icon) with a global hotkey (⌥Space) that opens a floating panel above the DAW
- Background scan of AU, VST3, CLAP and AAX bundles; merge formats into one entry; cache in SwiftData; rescan via FSEvents
- Panel: type-ahead search across your plugins with vendor and format badges; Esc returns focus to the DAW

## M2: Categories and character
- Category from AU tags and name heuristics (EQ, comp, de-esser, reverb, saturation…)
- Bundled JSON knowledge base: character (vintage, clean, tape, FET, opto…) and emulated hardware
- Library window for browsing and editing tags; the panel can filter by "category + character"

## M3: Ask in plain language (on device)
- Foundation Models session with the tools searchPlugins and getPluginDetails, returning @Generable ranked suggestions
- Each result: an installed plugin with its own facts, ranked best first; streamed and offline
- Fallback to the M2 filters when Apple Intelligence is unavailable

## M4: Cloud model (optional)
- Provider protocol with Apple and Claude backends; API key stored in Keychain; on-device / cloud / automatic routing
- Deeper plugin knowledge, plus suggestions for plugins you don't own, labelled "not installed"
- Recipes: multi-plugin chains (e.g. vintage vocal = EQ → opto → tape)
- Suggested starting settings and why each plugin fits (dropped from M3: the on-device model's were mostly wrong or repeated the card)
- Status: provider seam, Claude backend (raw HTTPS, structured outputs, streamed), Keychain key and Settings › Cloud routing are done. "Not installed" suggestions are done too: picked in code from the knowledge base, so they work with either model. Reasons on cards are done, written by code from known facts. Starting settings (Claude only) are done, as targets without control names: naming controls gave 2-3 wrong lines of about 28 in two live runs, targets none in a third. Recipes are done: 7 chains (vocal, dialogue, drum bus, acoustic guitar, guitar, bass, master) defined in the knowledge base and filled by code from the installed plugins, so no model or key is involved
- Option: Apple's Private Cloud Compute model (macOS 27, 32K context, no key) as a third backend, if Apple grants the managed entitlement to a non-App-Store app

## M4.5: Enrich the knowledge base (done December 2026)
Before this phase `KnowledgeBase.json` knew 84 pieces of hardware and 61 plugins from about a dozen vendors, so most plugins are classified only by name keywords and tags. This phase gives entries to the plugins installed on this machine and to the most popular plugins on the market. That helps classification, Ask's candidate picking and M4's "not installed" suggestions.
- Coverage report: a debug export (Library menu or a test helper) that lists every scanned plugin with where its category came from (knowledge base, hardware, keywords, tags, weak hints, nothing). The plugins with no knowledge-base entry make the to-do list
- Installed first: entries for every plugin on this machine, vendor by vendor, including Apple's built-in AUs and DAW stock plugins that appear in the scan. Add hardware entries when a plugin emulates a unit we don't know yet
- Popular next: about 300 widely used plugins from the major vendors (Waves, Universal Audio, Plugin Alliance/Brainworx, Soundtoys, Valhalla, iZotope, FabFilter, Arturia, Native Instruments, Softube, Slate, Eventide, Kilohearts, Xfer, u-he, Output, Baby Audio, Tokyo Dawn, Sonnox, McDSP, Avid), picked from vendor catalogs and store best-seller charts
- Process: Claude drafts each vendor batch in the existing schema (vendor, names, categories, character, emulates), you review it, then it is merged. Facts only, no marketing adjectives. New character values only when Ask or the filters use them
- Vendor matching: map the names the scanners report to one vendor name ("Brainworx" and "Plugin Alliance", "UADx" and "Universal Audio") so entries match every format
- Guard rails: a validation test (known categories and character values, no duplicate vendor + name, no `match` word broad enough to hit unrelated plugins, such as "SSL" without `unit: false`); fixture tests that popular names classify as expected; watch load time and memory as the file grows (the on-device model sees only the candidates' facts, never the whole file)
- Done when every installed plugin has an entry or a noted reason not to, the popular list is in, and Ask is live-checked on a few questions before and after
- Status: done. 101 pieces of hardware and 454 entries. All 393 installed plugins are covered (243 by an entry, 150 named after known hardware). Ask was live-checked on device only (20 questions, 3 tries each, no unusable answers), not with Claude. Loading takes about 4 ms and 1 MB; classifying 418 plugins takes about 18 ms in an optimized build
- Not checked: names of popular plugins that aren't installed here may differ from what a scan reports, and many of their tags come from general knowledge

## M5: Insert on the selected track in REAPER
REAPER is the only DAW bridge. Other DAWs keep "copy name" until the wrapper plugin (M6).
- How it works: when the panel opens over REAPER, ↩ writes a small Lua script and hands it to that running copy with `REAPER -nonewinst -noactivate`. Nothing to install or turn on in REAPER, and no socket, OSC or background script. (Checked with REAPER 7.86: the script runs in under 0.3 s and REAPER keeps its focus)
- Exact plugin, not a name search: the scan keeps what a DAW calls each format (the VST3 bundle's path, the Audio Unit's "Vendor: Name"), and the script looks that up in REAPER's own plugin list
- Format: VST3, then AU, then CLAP, or the format chosen in Settings first; the next one is tried when REAPER doesn't have the plugin in that format or can't load it. AAX-only plugins can only be copied
- Panel: ↩ "Insert on track" when REAPER is in front, ⌥↩ copies the name; elsewhere ↩ still copies. Problems (no track selected, plugin not in REAPER's list, no reply) show in the panel, which stays open
- Goes on every selected track, the master included, as one undo step. The plugin's window opens when there is one track
- Guard rails: only ever talk to the running copy that was in front, with its own `-cfgfile`, because `-nonewinst` starts a new REAPER when it finds none; a script that REAPER picks up late does nothing
- Status: single plugins are done and checked live: 391 of the 393 plugins installed here are in REAPER's list (the other two are Apple units REAPER doesn't offer). Waves is looked up as VST3 by name, since REAPER leaves out its Audio Units
- Chains: ⇧↩ (or the button above the list) inserts a whole Ask chain in signal order as one undo step, and opens the track's FX list. Steps that are not installed or don't load are left out and named in the panel
- CLAP is checked live with Surge XT 1.4.0, alone and in a chain. It is looked up by name, because REAPER identifies it by an id that only the binary holds
- Dropped: Bitwig and Live bridges, and the local engine API they needed. M6 brings its own connection to the app

## M6: Wrapper plugin (every DAW) (done December 2026)
- Thin JUCE plugin (AU/VST3) that asks the app over a Unix socket and never scans or runs the AI itself
- Hosts the chosen AU/VST3 plugin, or a recipe chain, passing through latency, parameters, state and sidechain
- Steps: 1. ask from inside the DAW; 2. host one plugin; 3. host chains and sidechain; 4. edit a chain by hand. CLAP and AAX builds wait for user demand (see After release)
- License: JUCE 9 under the AGPLv3, so a built wrapper is AGPLv3 and its source must be offered. The app has no JUCE code and stays Apache 2.0.
- Step 1 is done: an AU/VST3 effect that asks the app and shows the answer, over a Unix socket. Checked by hand in REAPER and Logic (REAPER took the space bar until the question field became a native one). The Open PluginFinder button is checked by hand in REAPER
- Step 2 is done: double-click a result to load it (AU or VST3 effects) in the same slot, saved with the project. 128 automation slots map to the plugin's first automatable parameters; replacing a plugin asks first. `make wrapper-host-check` passes for Pro-Q 4, soothe3, Scheps Omni Channel 2, UAD and UADx LA-2, Ozone 12 Vintage Compressor and an Apple unit. Loading, automation, saving and reopening, and replacing while audio plays are checked by hand. So is saving and reopening a Waves plugin's settings, in REAPER and Logic
- Step 3 is done: "Load chain" (or ⇧↩) loads an Ask chain in signal order, leaving out and naming what doesn't load. A menu picks which step's window shows, each step can be skipped or replaced, and the 128 slots are shared among the steps. The track's sidechain reaches every plugin that takes one, delayed to stay in time. `make wrapper-chain-check` tests this with its own plugins, and `auval` passes. Chains, ⇧↩, automation, reopening a project and a sidechain are checked by hand
- Step 4 is done: a Chain view, apart from Ask's suggestions, lists what is loaded; each row opens, bypasses, moves or removes its plugin. Choosing a result shows the chain, with "Add here" between the plugins and "Replace" on each. The other plugins keep their settings and automation slots. The "Automation" checkbox on each row turns its automation off, which lends its slots to the plugins that are short, until it is turned on again. Removing a plugin gives its slots away too. Projects save which control each slot moves. There are now 512 automation slots instead of 128; projects saved with 128 keep theirs. `make wrapper-chain-check` tests it, and it is checked by hand
- Known limits: a hosted plugin that crashes or hangs takes its host with it; there are 512 automation slots for the whole chain, so a very large plugin (Pro-Q 4 has 514 controls) can leave none for one you add until you turn its automation off; which controls get slots follows the plugin's own order

## M7: Polish and release (done December 2026)
- The panel opens in Ask (a setting can change it back to Search), lists plugins by name while you type, and its shortcut labels can be clicked: built
- Recommendation evals: built. 49 questions and 40 chains with known good answers, asked about a made-up studio and a nearly empty Mac (`AskEval`). `make test` grades the code's picks, `make ask-eval` the on-device model (146 of 147 answers pass; "transparent compressor" sometimes leads with a multiband). `make claude-eval` grades Claude: Opus 5.5 and Haiku 5.5 each passed all 49, asked once each, for $0.33 and $0.008 (December 26, 2026). Opus stays the default: in `make claude-report`, 5 of 27 of Haiku's settings did not fit the plugin, none of Opus's
- History, favorites, alternatives: built. Ask lists the last questions and ↑ goes back through them (not those asked in the wrapper). ⌘D stars a plugin: favorites break ties in Search and Ask, and have a filter and a Library section. ⌘L, or "alternatives to Pro-Q 4" in Ask and in the wrapper, lists similar plugins, compared in code by kind, modeled hardware, jobs and character
- Maybe: choose which controls get automation slots, by moving them in the plugin's window or from a searchable list (some plugins don't report moves reliably). Only if chains still run out of slots or the DAW's list feels too long
- Distribution (decided December 2026): direct download, not the App Store, so no sandbox. Signed ad hoc for now, without an Apple Developer membership; Developer ID signing and notarization can come later
  1. Hardened runtime in Release builds: built. It needs no entitlements. Checked with the Release build: scanning, the wrapper's socket and the on-device model; and, in a tool signed the same way, the Keychain and inserting in a separate REAPER
  2. Install the wrapper from Settings › DAW Plugin (optional): built. It ships inside the app, so their versions match; the tab also updates and removes it. The copy loses the download's quarantine mark. Checked with a build marked as downloaded, installed to a scratch folder and loaded with `WrapperCheck`; and by hand in a DAW
  3. A small note at the bottom of the panel suggests the wrapper when REAPER isn't installed: built. Its button opens Settings › DAW Plugin. It can be dismissed for good, and doesn't show once the wrapper is installed
  4. `make release` packages the app as a DMG, with install instructions in the README and the DMG (Open Anyway, or `xattr -dr com.apple.quarantine`): built. The wrapper is AGPLv3, so the DMG has its license text and links to the version's tag in the public GitHub repo; `make release` stops if that tag isn't there. Checked with a copy marked as downloaded: macOS rejects it, and it runs after the `xattr` command. Open Anyway checked by hand
  5. App icon: built. `AppIcon.icon` (Icon Composer) is a puzzle piece like the menu bar's, with level bars
  6. 0.1.0 published as a GitHub release (December 2026), and checked by hand as a new user: downloaded in a browser and installed after `make reset-install`. For the next one: raise the version in `project.yml`, merge, push the tag, `make release`, then `gh release create`
  7. Notarization: prepared, off until there is a membership, and never run against Apple yet. `make dmg NOTARIZE=yes` signs with a Developer ID certificate, notarizes and staples; `Release/Notarizing.md` has the steps to turn it on for releases
  - Known cost of ad hoc signing: every update is a different app to macOS, so it may ask again for the saved Claude key

## After release: only if users ask
- Wrapper as CLAP. JUCE 9.0.7 can't build CLAP by itself, so it needs an add-on
- Wrapper as AAX for Pro Tools. It would show suggestions only (third parties can't host AAX)

## Open questions
- ~~Should the knowledge base be hand-curated, or generated by the cloud model and then reviewed?~~ Drafted by Claude, then reviewed by hand (M4.5)
- ~~Bridge priority depends on which DAWs you use most~~ REAPER only (M5)
