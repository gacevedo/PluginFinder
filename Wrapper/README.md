# PluginFinder wrapper plugin

An AU/VST3 effect that asks the running PluginFinder app a question from inside any DAW and shows
the answer. Double-click a result to load that AU or VST3 effect in the same slot, or press **Load chain** (⇧↩) to load
all the steps of a chain. What you load is saved with the project.
It never scans plugins or runs a model itself.

A project that uses it needs both this plugin and the loaded ones to sound the same.

Once something is loaded, a bar at the top switches between two views:

- **Ask**: the question and its suggestions. Choosing another one shows the chain, where you pick a place for it or a
  plugin to replace.
- **Chain**: what is loaded, in the order audio goes through it. Click a plugin to open it, or bypass, move or remove it. **Automation**
  under its name says how many of its controls the DAW can automate; click it to turn that off or on.

While a plugin's window shows, the menu in the bar switches to another one, and **Bypass** is for that plugin only. The 512
automation slots are shared among the steps, and each slot's name starts with its step's number. An added plugin only gets slots the others don't use, so existing
automation keeps working. When a plugin has too few, turn off **Automation** for one you don't automate, or remove it: its
slots go to the plugins that are short. Turn it on again and it takes them back, except those that went to a plugin with none of its own. Automation you
already made with a slot moves whichever plugin has it. A sidechain sent to
PluginFinder reaches every loaded plugin that has one; turn it on in the plugin itself.

## Building

Needs CMake 3.22 or later (`brew install cmake`). JUCE is downloaded the first time. From the repo's root:

```sh
make wrapper                       # build
make wrapper-install               # build and copy to ~/Library/Audio/Plug-Ins
make wrapper-check Q="vocal chain" # ask the running app without a DAW
make wrapper-chain-check           # test chains and the sidechain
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
