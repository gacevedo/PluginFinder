#pragma once

#include <juce_core/juce_core.h>

/** One format of a plugin, as the app names it (WrapperAnswer.Loadable). */
struct PluginChoice
{
    /** "AU" or "VST3". */
    juce::String format;
    /** An Audio Unit's codes ("aumf,FQ4p,FabF") or a VST3 bundle's path. */
    juce::String id;
    /** Which plugin, in a VST3 bundle that holds several. */
    juce::String name;

    bool operator== (const PluginChoice& other) const { return format == other.format && id == other.id && name == other.name; }
};
