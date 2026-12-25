# PluginFinder wrapper plugin

An AU/VST3 effect that asks the running PluginFinder app a question from inside any DAW and shows
the answer. Double-click a result to load that AU or VST3 effect in the same slot; it is saved with the project.
It never scans plugins or runs a model itself.

A project that uses it needs both this plugin and the loaded one to sound the same.

## Building

Needs CMake 3.22 or later (`brew install cmake`). JUCE is downloaded the first time. From the repo's root:

```sh
make wrapper                       # build
make wrapper-install               # build and copy to ~/Library/Audio/Plug-Ins
make wrapper-check Q="vocal chain" # ask the running app without a DAW
```

## License

The source in this folder is Apache 2.0, like the rest of the repo. It is built with
[JUCE](https://juce.com) 9, used under the [AGPLv3](https://www.gnu.org/licenses/agpl-3.0.html), so a
**built plugin is covered by the AGPLv3**: anyone who gets one must be able to get its full source.
The PluginFinder app contains no JUCE code and stays Apache 2.0.

## Keyboard shortcuts in REAPER

In the VST3, ⌘A, ⌘C, ⌘X, ⌘V, ⌘Z and ⌘ with the arrows edit the question. In the Audio Unit REAPER keeps them for its
own window, where ⌘X cuts the plugin from the chain. Use the VST3, or turn on "Send all keyboard input to plug-in" in the
FX menu.
