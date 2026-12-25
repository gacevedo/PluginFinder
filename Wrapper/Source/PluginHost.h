#pragma once

#include <juce_audio_processors/juce_audio_processors.h>
#include <memory>
#include <optional>
#include <vector>
#include "PluginChoice.h"

/** Loads AU and VST3 effects, one or a chain, and runs the track's audio through them in order.

    Everything but prepare(), process() and the like belongs to the message thread. */
class PluginHost : private juce::Timer
{
public:
    /** Automation slots the DAW sees, shared among the steps and mapped to each plugin's first automatable
        parameters. Changing this number breaks automation in saved projects. */
    static constexpr int numSlots = 128;

    struct Listener
    {
        virtual ~Listener() = default;
        /** Close the plugin's window now: it may be about to be deleted. */
        virtual void hostedPluginWillGo() = 0;
        virtual void hostedPluginChanged() = 0;
    };

    /** A plugin to load. */
    struct Request
    {
        juce::String title;
        /** Ways to load it; the first that works is used. */
        std::vector<PluginChoice> choices;
        /** Why there are no choices. */
        juce::String problem;
    };

    /** Adds the slots to the owner's parameters. */
    explicit PluginHost (juce::AudioProcessor& owner);
    ~PluginHost() override;

    /** Loads a chain, leaving out what doesn't load, in place of everything or, for one plugin, of a step. What is loaded
        stays until then, and if nothing new loads. */
    void load (std::vector<Request>, std::optional<int> replacing = {});

    /** Includes plugins that the project wants and that couldn't be loaded. */
    int getNumSteps() const { return static_cast<int> (steps.size()); }
    juce::String getTitle (int step = 0) const;
    /** nullptr when it couldn't be loaded, or there is no such step. */
    juce::AudioPluginInstance* getPlugin (int step = 0) const;
    bool isBypassed (int step) const;
    void setBypassed (int step, bool);

    /** What is being loaded; empty when nothing is. */
    juce::String getLoading() const { return loading; }
    /** Why something, or part of a chain, isn't loaded. */
    juce::String getError() const { return error; }

    void addListener (Listener* l) { listeners.add (l); }
    void removeListener (Listener* l) { listeners.remove (l); }

    /** Any thread. Adds the plugins and their settings to the project's state. */
    void save (juce::ValueTree&) const;
    void restore (const juce::ValueTree&);

    void prepare (double sampleRate, int maxBlockSize, int channels, int sidechainChannels);
    void release();
    void reset();
    void setNonRealtime (bool);
    /** The track's channels, then the sidechain's. Overwrites both. */
    void process (juce::AudioBuffer<float>&, bool bypassed);
    double getTailSeconds() const { return tail.load(); }

    /** How many slots each plugin gets, given how many parameters it has: what it needs if there is room for all,
        and spare ones for a plugin that replaces it. */
    static std::vector<int> shareSlots (const std::vector<int>& needed);

    /** For WrapperCheck, which adds plugins of its own. */
    juce::AudioPluginFormatManager& getFormats() { return formats; }

private:
    class Slot;
    using Plugin = std::unique_ptr<juce::AudioPluginInstance>;

    /** What the project needs to bring a plugin back. */
    struct Saved
    {
        juce::String title;
        PluginChoice choice;
        juce::MemoryBlock state;
        bool bypassed = false;
        /** Projects from before chains don't say, and their one plugin has all of them. */
        int firstSlot = 0, slotCount = numSlots;
    };

    /** One plugin in the chain. */
    struct Step
    {
        /** Its `state` is only kept for a plugin that couldn't be loaded, and `bypassed` is for saving. */
        Saved saved;
        Plugin plugin;
        /** False when the plugin can't take the track's channels: audio passes it by. */
        bool usable = false;
        std::atomic<bool> bypassed { false };

        // Audio
        int latency = 0, delayPosition = 0;
        juce::AudioBuffer<float> delay;
        float wet = 1;

        int currentLatency() const { return usable ? juce::jmax (0, plugin->getLatencySamples()) : 0; }
    };
    using Steps = std::vector<std::unique_ptr<Step>>;

    void nextRequest();
    void tryNext();
    void created (Plugin, const juce::String& problem, const PluginChoice&);
    void leaveOut (const juce::String& name, const juce::String& problem);
    void finishLoading();
    void swapInNext();
    bool describe (const PluginChoice&, juce::AudioPluginFormat*&, juce::PluginDescription&, juce::String& problem);

    void restoreSaved (std::vector<Saved>);
    bool restoreInPlace (const std::vector<Saved>&);
    void restoreNext();
    void restored (Plugin, juce::String problem);

    /** Makes it ready to run in place; false, with the reason, when it can't take this track's channels. */
    bool setUp (juce::AudioPluginInstance&, juce::String& problem) const;
    /** Gives the slots to the steps that are about to replace `replacing`, or everything. */
    void giveSlots (Steps&, std::optional<int> replacing) const;
    void swapIn (Steps, std::optional<int> replacing, const juce::String& problem);
    void mapSlots();
    /** With audioLock held, after anything that changes the steps, their latency or the block size. */
    void setUpBuffers();
    void processStep (Step&, juce::AudioBuffer<float>&, bool bypassed);
    void applySlots();
    void updateTail();
    void changed() { listeners.call (&Listener::hostedPluginChanged); }
    void timerCallback() override;

    juce::AudioProcessor& owner;
    juce::AudioPluginFormatManager formats;
    juce::ListenerList<Listener> listeners;
    std::vector<Slot*> slots; // owned by `owner`

    /** Held to replace or set up the plugins. The audio thread only ever tries it. */
    juce::CriticalSection audioLock;
    /** Keeps the plugins alive for other threads that ask about their parameters or state. The slots
        share it because they outlive this object. Take it before audioLock. */
    std::shared_ptr<juce::CriticalSection> pluginLock = std::make_shared<juce::CriticalSection>();

    Steps steps;
    juce::String loading, error;

    // Loading
    int loadId = 0;
    std::vector<Request> requests;
    juce::String firstProblem;
    juce::StringArray leftOut;
    Steps next;
    std::optional<int> nextReplaces;
    bool fading = false;
    juce::uint32 fadeStarted = 0;

    // Restoring
    std::vector<Saved> toRestore;
    Steps restoredSteps;
    /** The same as `toRestore` until it is done, for save(): under pluginLock, since any thread can set it. */
    std::optional<std::vector<Saved>> unfinished;

    // Audio
    double rate = 44100;
    int blockSize = 512, channels = 2, sidechain = 0;
    bool nonRealtime = false;
    /** The DAW has said how many channels the track has. */
    bool prepared = false;
    juce::AudioBuffer<float> work, dry;
    int totalLatency = 0;
    float gain = 1;
    juce::MidiBuffer noMidi;
    std::atomic<float> targetGain { 1 };
    std::atomic<bool> faded { false }, slotsChanged { false };
    std::atomic<juce::uint32> lastProcess { 0 };
    std::atomic<double> tail { 0 };

    JUCE_DECLARE_WEAK_REFERENCEABLE (PluginHost)
    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR (PluginHost)
};
