# PluginFinder: milestone plan

Menu-bar macOS app (Swift/SwiftUI, Xcode 27, macOS 27, Apple Silicon, no sandbox for now). The app is the engine: it scans plugins, holds the knowledge base and runs the AI. You reach it through a floating panel (a global hotkey over any DAW) and later through DAW bridges and a wrapper plugin.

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

## M5: Insert on the selected track (DAW bridges)
- Local engine API (socket/OSC) that the bridges call
- REAPER (ReaScript, TrackFX_AddByName) first, then Bitwig (Controller API), then Live (Remote Script)
- The panel shows "Insert on selected track" when a supported DAW is in front; elsewhere, "copy name"

## M6: Wrapper plugin (every DAW)
- Thin JUCE plugin (AU/VST3/CLAP/AAX) that asks the app over XPC/socket and never scans or runs the AI itself
- Hosts the chosen AU/VST3 plugin, or a recipe chain, passing through latency, parameters, state and sidechain
- Pro Tools: shows AAX suggestions only (third parties can't host AAX)

## M7: Polish and release
- History, favorites, alternatives; recommendation evals with a fixture inventory
- Notarized build; sandbox / App Store decision; check JUCE licensing

## Open questions
- ~~Should the knowledge base be hand-curated, or generated by the cloud model and then reviewed?~~ Drafted by Claude, then reviewed by hand (M4.5)
- Bridge priority depends on which DAWs you use most
