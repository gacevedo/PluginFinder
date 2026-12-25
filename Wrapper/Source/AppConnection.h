#pragma once

#include <juce_events/juce_events.h>
#include <optional>
#include <vector>
#include "PluginChoice.h"

/** Talks to the PluginFinder app over its Unix socket, on its own thread.

    One JSON object per line; the app's side is PluginFinder/Wrapper/WrapperMessage.swift.
    Listeners are told on the message thread. */
class AppConnection : public juce::ChangeBroadcaster, private juce::Thread
{
public:
    enum class Link { connecting, notRunning, ready, updateApp, updatePlugin };

    struct Item
    {
        juce::String name, vendor, reason, settings;
        juce::StringArray formats;
        bool installed = true;
        /** Ways to load it, best first. */
        std::vector<PluginChoice> load;
        /** Why it can't be loaded. */
        juce::String blocked;
    };

    struct State
    {
        Link link = Link::connecting;
        bool running = false;
        juce::String question, status, chain, note, error;
        std::vector<Item> items;
        /** The last question was answered in full, perhaps with nothing. */
        bool answered = false;
    };

    explicit AppConnection (juce::String socketPath = standardPath());
    ~AppConnection() override;

    /** Connects, and keeps reconnecting. Not done until a window opens: hosts create plugins just to scan them. */
    void start();
    void ask (const juce::String& question);
    void cancel();
    /** Forgets the question and its answer, and stops one that is still running. */
    void clear();
    /** Tries now instead of at the next retry. */
    void retry() { wake.signal(); }

    State getState() const;

    static juce::String standardPath();
    static constexpr int protocolVersion = 1;

private:
    void run() override;
    int connectToApp() const;
    void serve (int descriptor);
    void receive (const juce::String& line);
    bool sendLine (int descriptor, const juce::String& line);
    template <typename Change> void update (Change&&);

    const juce::String path;
    mutable juce::CriticalSection lock;
    State state;
    juce::StringArray outgoing;
    int lastId = 0;
    juce::WaitableEvent wake;
};
