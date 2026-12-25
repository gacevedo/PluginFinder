#pragma once

#include <juce_audio_processors/juce_audio_processors.h>
#include <optional>
#include <vector>
#include "PluginChoice.h"

/** Loads one AU or VST3 effect and runs the track's audio through it.

    Everything but prepare() and process() belongs to the message thread. */
class PluginHost : private juce::Timer
{
public:
    /** Automation slots the DAW sees, mapped to the plugin's first automatable parameters.
        Changing this number breaks automation in saved projects. */
    static constexpr int numSlots = 128;

    struct Listener
    {
        virtual ~Listener() = default;
        /** Close the plugin's window now: it is about to be deleted. */
        virtual void hostedPluginWillGo() = 0;
        virtual void hostedPluginChanged() = 0;
    };

    /** Adds the slots to the owner's parameters. */
    explicit PluginHost (juce::AudioProcessor& owner);
    ~PluginHost() override;

    /** Loads the first choice that works. The current plugin stays until then, and if none does. */
    void load (const juce::String& title, std::vector<PluginChoice> choices);

    juce::AudioPluginInstance* getPlugin() const { return current.get(); }
    /** The plugin that is loaded, or that the project wants and couldn't be loaded. */
    juce::String getTitle() const { return title; }
    /** The plugin being loaded; empty when none is. */
    juce::String getLoading() const { return loading; }
    juce::String getError() const { return error; }

    void addListener (Listener* l) { listeners.add (l); }
    void removeListener (Listener* l) { listeners.remove (l); }

    /** Any thread. Adds the plugin and its settings to the project's state. */
    void save (juce::ValueTree&) const;
    void restore (const juce::ValueTree&);

    void prepare (double sampleRate, int maxBlockSize, int channels);
    void release();
    void reset();
    void setNonRealtime (bool);
    void process (juce::AudioBuffer<float>&, bool bypassed);
    double getTailSeconds() const { return tail.load(); }

private:
    class Slot;
    using Plugin = std::unique_ptr<juce::AudioPluginInstance>;

    /** What the project needs to bring the plugin back. */
    struct Saved
    {
        juce::String title;
        PluginChoice choice;
        juce::MemoryBlock state;
    };

    void tryNext();
    void created (Plugin, const juce::String& problem, const PluginChoice&);
    bool describe (const PluginChoice&, juce::AudioPluginFormat*&, juce::PluginDescription&, juce::String& problem);
    void restoreSaved (Saved);
    /** Makes it ready to run in place; false, with the reason, when it can't take this track's channels. */
    bool setUp (juce::AudioPluginInstance&, juce::String& problem) const;
    void swapIn (Plugin, Saved);
    void mapSlots();
    void setDelay (int samples);
    void processBlock (juce::AudioBuffer<float>&, bool bypassed);
    void applySlots();
    void changed() { listeners.call (&Listener::hostedPluginChanged); }
    void timerCallback() override;

    juce::AudioProcessor& owner;
    juce::AudioPluginFormatManager formats;
    juce::ListenerList<Listener> listeners;
    std::vector<Slot*> slots; // owned by `owner`

    /** Held to replace or set up the plugin. The audio thread only ever tries it. */
    juce::CriticalSection audioLock;
    /** Keeps the plugin alive for other threads that ask about its parameters or state. The slots
        share it because they outlive this object. Take it before audioLock. */
    std::shared_ptr<juce::CriticalSection> pluginLock = std::make_shared<juce::CriticalSection>();

    Plugin current;
    juce::String title, loading, error;
    /** For `current`, without its live state; or the whole of a plugin that couldn't be loaded. */
    std::optional<Saved> saved;

    // Loading
    int loadId = 0;
    std::vector<PluginChoice> remaining;
    juce::String firstProblem;
    Plugin next;
    Saved nextSaved;
    juce::uint32 fadeStarted = 0;

    // Audio
    double rate = 44100;
    int blockSize = 512, channels = 2;
    bool usable = false, nonRealtime = false;
    juce::AudioBuffer<float> work, dry, delay;
    int delayLength = 0, delayPosition = 0;
    float wet = 1, gain = 1;
    juce::MidiBuffer noMidi;
    std::atomic<float> targetGain { 1 };
    std::atomic<bool> faded { false }, slotsChanged { false };
    std::atomic<juce::uint32> lastProcess { 0 };
    std::atomic<double> tail { 0 };

    JUCE_DECLARE_WEAK_REFERENCEABLE (PluginHost)
    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR (PluginHost)
};
