# PluginFinder wrapper plugin

An AU/VST3 effect that asks the running PluginFinder app a question from inside any DAW and shows
the answer. It passes audio through untouched, and never scans plugins or runs a model itself.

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
