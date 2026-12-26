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
    /** Automation slots the DAW sees, shared among the steps. A plugin's first automatable parameters
        get them first. Changing this number breaks automation in saved projects. */
    static constexpr int numSlots = 512;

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

    /** Loads a plugin into the chain, to become this step. The others keep their settings and slots. */
    void add (Request, int position);
    /** These happen after a short fade. False when something else is still being changed. */
    bool remove (int step);
    bool removeAll();
    bool move (int step, int to);
    /** What load() or add() just put in; empty once asked. */
    struct Loaded { int step = 0; bool isChain = false; };
    std::optional<Loaded> takeLoaded() { return std::exchange (justLoaded, {}); }

    /** Includes plugins that the project wants and that couldn't be loaded. */
    int getNumSteps() const { return static_cast<int> (steps.size()); }
    juce::String getTitle (int step = 0) const;
    /** nullptr when it couldn't be loaded, or there is no such step. */
    juce::AudioPluginInstance* getPlugin (int step = 0) const;
    bool isBypassed (int step) const;
    void setBypassed (int step, bool);

    /** How many of a step's controls the DAW can automate, and how many could be with enough slots. */
    struct Automation { int slots = 0, controls = 0; };
    Automation getAutomation (int step) const;
    /** Off lends the step's slots to the plugins that have too few. On takes them back, except those a plugin without any
        got. False when there are none for it or something is still being changed; getError() then says what to know. */
    bool setAutomated (int step, bool);

    /** What is being loaded; empty when nothing is. */
    juce::String getLoading() const { return loading; }
    /** Why something, or part of a chain, isn't loaded, or what to know about its automation. */
    juce::String getError() const { return error; }
    void clearError() { error.clear(); }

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

    /** How many slots each plugin gets of the available ones, given how many it needs: small ones all, large ones the rest. */
    static std::vector<int> shareSlots (const std::vector<int>& needed, int available);

    /** For WrapperCheck, which adds plugins of its own. */
    juce::AudioPluginFormatManager& getFormats() { return formats; }

private:
    class Slot;
    using Plugin = std::unique_ptr<juce::AudioPluginInstance>;

    /** A slot and which of a plugin's automatable parameters it moves, both from 0. */
    struct Link
    {
        int slot = 0, control = 0;
        bool operator== (const Link& other) const { return slot == other.slot && control == other.control; }
    };
    using Links = std::vector<Link>;

    /** What the project needs to bring a plugin back. */
    struct Saved
    {
        juce::String title;
        PluginChoice choice;
        juce::MemoryBlock state;
        bool bypassed = false;
        /** No two automated steps share a slot, and neither do two that are off. One of each can: then the slot is lent, and
            goes back when the one that is off is turned on. */
        Links links;
        bool automated = true;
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

    /** Where the plugins being loaded go. */
    struct Place
    {
        enum class Kind { everything, replace, insert } kind = Kind::everything;
        int step = 0;
    };

    void start (std::vector<Request>, Place);
    /** Fades out, then keeps only these steps, in this order. */
    bool arrange (std::vector<int> order);
    void arrangeNow();
    /** What is playing; timerCallback() goes on once it is silent. */
    void fadeOut();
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
    static int countAutomatable (const juce::AudioPluginInstance&);
    static juce::String writeLinks (const Links&);
    static Links readLinks (const juce::ValueTree& plugin);
    /** With pluginLock held, before mapSlots(): gives free slots to the plugins that have too few, without moving any that
        are in use. Returns what to tell the user when some went to others than `newest`. */
    juce::String shareFreeSlots (const Step* newest = nullptr);
    /** `restoring` leaves the slots as the project has them. */
    void swapIn (Steps, Place, juce::String problem, bool restoring = false);
    /** Calls `change` to change `steps`, with both locks held, and tells everyone. It can still change `problem`. */
    template <typename Change> void changeSteps (const juce::String& problem, Change&& change);
    /** With pluginLock held. */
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

    /** Held to change what the slots stand for, so that doing so never silences the track. The audio thread only ever
        tries it. Take it last. */
    juce::SpinLock slotLock;

    Steps steps;
    juce::String loading, error;

    // Loading
    int loadId = 0;
    std::vector<Request> requests;
    juce::String firstProblem;
    juce::StringArray leftOut;
    Steps next;
    Place nextPlace;
    std::optional<std::vector<int>> nextOrder;
    std::optional<Loaded> justLoaded;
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
