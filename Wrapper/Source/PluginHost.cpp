#include "PluginHost.h"

namespace
{
constexpr double fadeSeconds = 0.01;

void ramp (juce::AudioBuffer<float>& buffer, float& value, float target, float step)
{
    if (juce::exactlyEqual (value, target) && juce::exactlyEqual (target, 1.0f))
        return; // untouched, so nothing loaded means identical audio

    for (int i = 0; i < buffer.getNumSamples(); ++i)
    {
        value = value < target ? juce::jmin (target, value + step) : juce::jmax (target, value - step);
        for (int c = 0; c < buffer.getNumChannels(); ++c)
            buffer.getWritePointer (c)[i] *= value;
    }
}
}

//==============================================================================
/** A parameter the DAW can automate, standing in for one of the loaded plugin's. */
class PluginHost::Slot : public juce::AudioProcessorParameterWithID, private juce::AudioProcessorParameter::Listener
{
public:
    // Saved automation depends on these IDs. Padded to one length, because Audio Units are listed in the order of
    // the IDs' hashes.
    Slot (PluginHost& h, int number)
        : AudioProcessorParameterWithID (juce::ParameterID ("slot" + juce::String (number).paddedLeft ('0', 3), 1), "Slot " + juce::String (number)),
          host (h), lock (h.pluginLock) {}

    /** With both locks held. */
    void setTarget (juce::AudioProcessorParameter* parameter, bool isAudioUnit = false)
    {
        target = parameter;
        snaps = isAudioUnit;
        dirty = false;
        value = target != nullptr ? target->getValue() : 0.0f;
    }

    /** Not under a lock: a plugin may hold its own while it calls back. */
    void listen (bool on)
    {
        if (target == nullptr)
            return;
        if (on)
            target->addListener (this);
        else
            target->removeListener (this);
        if (! on && touching.exchange (false))
            endChangeGesture();
    }

    /** Passes on what the DAW set. */
    void apply()
    {
        if (dirty.exchange (false) && target != nullptr)
            target->setValue (snapped (value));
    }

    float getValue() const override { return value; }
    float getDefaultValue() const override { return 0; }

    void setValue (float newValue) override
    {
        value = newValue;
        dirty = true;
        host.slotsChanged = true;
    }

    juce::String getName (int length) const override
    {
        const juce::ScopedLock guard (*lock);
        return target != nullptr ? target->getName (length) : AudioProcessorParameterWithID::getName (length);
    }

    juce::String getLabel() const override
    {
        const juce::ScopedLock guard (*lock);
        return target != nullptr ? target->getLabel() : juce::String();
    }

    juce::String getText (float v, int length) const override
    {
        const juce::ScopedLock guard (*lock);
        return target != nullptr ? target->getText (v, length) : juce::String();
    }

    float getValueForText (const juce::String& text) const override
    {
        const juce::ScopedLock guard (*lock);
        return target != nullptr ? target->getValueForText (text) : 0.0f;
    }

private:
    /** The DAW sees a smooth control, but an Audio Unit's switch set to 0.9 can round down to off while showing
        "on". VST3 plugins round for themselves. */
    float snapped (float v) const
    {
        const auto steps = target->getNumSteps();
        if (! snaps || ! target->isDiscrete() || steps < 2 || steps > 10000)
            return v;
        const auto last = static_cast<float> (steps - 1);
        return std::round (v * last) / last;
    }

    /** The user moved a control in the plugin's own window. */
    void parameterValueChanged (int, float newValue) override
    {
        // Some plugins echo what the DAW just set: sending that back would record it as new automation.
        if (std::abs (newValue - value) < 1.0e-5f)
            return;
        value = newValue;
        sendValueChangedMessageToListeners (newValue);
    }

    void parameterGestureChanged (int, bool starting) override
    {
        if (starting == touching.exchange (starting))
            return;
        if (starting)
            beginChangeGesture();
        else
            endChangeGesture();
    }

    PluginHost& host;
    const std::shared_ptr<juce::CriticalSection> lock;
    juce::AudioProcessorParameter* target = nullptr;
    bool snaps = false;
    std::atomic<float> value { 0 };
    std::atomic<bool> dirty { false }, touching { false };
};

//==============================================================================
PluginHost::PluginHost (juce::AudioProcessor& p) : owner (p)
{
    juce::addDefaultFormatsToManager (formats);
    for (int i = 1; i <= numSlots; ++i)
    {
        auto* slot = new Slot (*this, i);
        owner.addParameter (slot);
        slots.push_back (slot);
    }
}

PluginHost::~PluginHost()
{
    stopTimer();
    listeners.call (&Listener::hostedPluginWillGo);
    for (auto* slot : slots)
        slot->listen (false);
    const juce::ScopedLock plugin (*pluginLock);
    const juce::ScopedLock audio (audioLock);
    for (auto* slot : slots)
        slot->setTarget (nullptr);
}

//==============================================================================
void PluginHost::load (const juce::String& newTitle, std::vector<PluginChoice> choices)
{
    ++loadId;
    next.reset();
    targetGain = 1;
    loading = newTitle;
    error.clear();
    firstProblem.clear();
    remaining = std::move (choices);
    changed();

    // Creating a plugin can hold up the message thread for a second: let "Loading" show first.
    juce::Timer::callAfterDelay (30, [weak = juce::WeakReference<PluginHost> (this), id = loadId]
    {
        if (weak != nullptr && weak->loadId == id)
            weak->tryNext();
    });
}

void PluginHost::tryNext()
{
    if (remaining.empty())
    {
        error = "Couldn't load " + loading + (firstProblem.isEmpty() ? "." : ": " + firstProblem);
        loading.clear();
        changed();
        return;
    }

    const auto choice = remaining.front();
    remaining.erase (remaining.begin());

    juce::AudioPluginFormat* format = nullptr;
    juce::PluginDescription description;
    juce::String problem;
    if (! describe (choice, format, description, problem))
        return created (nullptr, problem, choice);

    format->createPluginInstanceAsync (description, rate, blockSize,
        [weak = juce::WeakReference<PluginHost> (this), id = loadId, choice] (Plugin plugin, const juce::String& message)
        {
            if (weak != nullptr && weak->loadId == id)
                weak->created (std::move (plugin), message, choice);
        });
}

void PluginHost::created (Plugin plugin, const juce::String& message, const PluginChoice& choice)
{
    auto problem = message;
    if (plugin == nullptr || ! setUp (*plugin, problem))
    {
        if (firstProblem.isEmpty())
            firstProblem = problem;
        return tryNext();
    }

    // Fade out what is playing; timerCallback() swaps once it is silent.
    next = std::move (plugin);
    nextSaved = { loading, choice, {} };
    faded = false;
    targetGain = 0;
    fadeStarted = juce::Time::getMillisecondCounter();
    startTimer (5);
}

bool PluginHost::describe (const PluginChoice& choice, juce::AudioPluginFormat*& format, juce::PluginDescription& description,
                           juce::String& problem)
{
    const juce::String wanted (choice.format == "AU" ? "AudioUnit" : choice.format);
    for (auto* candidate : formats.getFormats())
        if (candidate->getName() == wanted)
            format = candidate;

    if (format == nullptr)
    {
        problem = choice.format + " plugins can't be loaded.";
        return false;
    }

    if (choice.format == "AU")
    {
        // All JUCE needs, and it saves creating the plugin twice, as a lookup would.
        description.pluginFormatName = wanted;
        description.fileOrIdentifier = "AudioUnit:Effects/" + choice.id;
        if (format->doesPluginStillExist (description))
            return true;
    }
    else
    {
        juce::OwnedArray<juce::PluginDescription> found;
        if (juce::File::isAbsolutePath (choice.id) && juce::File (choice.id).exists())
            format->findAllTypesForFile (found, choice.id);

        const juce::PluginDescription* match = found.size() == 1 ? found[0] : nullptr;
        for (auto* type : found)
            if (type->name == choice.name)
                match = type;
        if (match != nullptr)
        {
            description = *match;
            return true;
        }
    }

    problem = "it isn't installed on this Mac.";
    return false;
}

bool PluginHost::setUp (juce::AudioPluginInstance& plugin, juce::String& problem) const
{
    const auto arrange = [&plugin] (const juce::AudioChannelSet& set, bool withSidechain)
    {
        auto layout = plugin.getBusesLayout();
        if (layout.inputBuses.isEmpty() || layout.outputBuses.isEmpty())
            return false;
        for (auto* buses : { &layout.inputBuses, &layout.outputBuses })
        {
            buses->set (0, set);
            for (int i = 1; i < buses->size() && ! withSidechain; ++i)
                buses->set (i, juce::AudioChannelSet::disabled());
        }
        return plugin.setBusesLayout (layout);
    };

    plugin.releaseResources();
    const auto track = juce::AudioChannelSet::canonicalChannelSet (channels);
    const auto stereo = juce::AudioChannelSet::stereo();
    // Some plugins won't let go of their sidechain. process() gives it silence.
    juce::ignoreUnused (arrange (track, false) || arrange (track, true)
                        || (channels == 1 && (arrange (stereo, false) || arrange (stereo, true))));

    if (plugin.getMainBusNumInputChannels() < channels || plugin.getMainBusNumOutputChannels() < channels)
    {
        problem = plugin.getMainBusNumInputChannels() == 0 ? "it isn't an effect."
                : "it can't run on a " + juce::String (channels == 1 ? "mono" : "stereo") + " track.";
        return false;
    }

    plugin.setNonRealtime (nonRealtime);
    plugin.setPlayHead (owner.getPlayHead());
    plugin.prepareToPlay (rate, blockSize);
    return true;
}

void PluginHost::swapIn (Plugin plugin, Saved newSaved)
{
    listeners.call (&Listener::hostedPluginWillGo);
    for (auto* slot : slots)
        slot->listen (false);
    {
        const juce::ScopedLock guard (*pluginLock);
        const juce::ScopedLock audio (audioLock);
        std::swap (current, plugin);
        usable = current != nullptr;
        title = newSaved.title;
        saved = std::move (newSaved);
        const auto width = current == nullptr ? 0 : juce::jmax (current->getTotalNumInputChannels(), current->getTotalNumOutputChannels());
        work.setSize (juce::jmax (1, width), blockSize);
        mapSlots();
        setDelay (current != nullptr ? current->getLatencySamples() : 0);
    }
    for (auto* slot : slots)
        slot->listen (true);

    loading.clear();
    error.clear();
    tail = current != nullptr ? current->getTailLengthSeconds() : 0;
    targetGain = 1;
    owner.setLatencySamples (delayLength);
    owner.updateHostDisplay (juce::AudioProcessorListener::ChangeDetails().withParameterInfoChanged (true)
                                                                         .withNonParameterStateChanged (true));
    startTimer (100);
    changed();
    // The old plugin is deleted here, on the message thread and outside the locks.
}

void PluginHost::mapSlots()
{
    size_t index = 0;
    const auto isAudioUnit = current != nullptr && current->getPluginDescription().pluginFormatName == "AudioUnit";
    if (current != nullptr)
        for (auto* parameter : current->getParameters())
            if (index < slots.size() && parameter->isAutomatable())
                slots[index++]->setTarget (parameter, isAudioUnit);
    while (index < slots.size())
        slots[index++]->setTarget (nullptr);
}

/** Bypassed audio is delayed as much as the plugin delays it, so the track stays in time. */
void PluginHost::setDelay (int samples)
{
    delayLength = juce::jmax (0, samples);
    delayPosition = 0;
    delay.setSize (channels, juce::jmax (1, delayLength));
    delay.clear();
    dry.setSize (channels, blockSize);
}

void PluginHost::timerCallback()
{
    if (next != nullptr)
    {
        // Don't wait for a fade that isn't happening because the DAW isn't running audio.
        if (faded || juce::Time::getMillisecondCounter() - fadeStarted > 150)
        {
            // The DAW may have changed the rate or channels since it was set up.
            juce::String problem;
            if (setUp (*next, problem))
                swapIn (std::move (next), std::move (nextSaved));
            else
            {
                next.reset();
                targetGain = 1;
                error = "Couldn't load " + loading + ": " + problem;
                loading.clear();
                changed();
            }
        }
        return;
    }
    if (current == nullptr)
        return stopTimer();

    tail = current->getTailLengthSeconds();
    if (current->getLatencySamples() != delayLength)
    {
        {
            const juce::ScopedLock audio (audioLock);
            setDelay (current->getLatencySamples());
        }
        owner.setLatencySamples (delayLength);
    }
    // While audio runs, process() does this.
    if (juce::Time::getMillisecondCounter() - lastProcess > 200)
    {
        const juce::ScopedLock audio (audioLock);
        applySlots();
    }
}

//==============================================================================
void PluginHost::save (juce::ValueTree& tree) const
{
    const juce::ScopedLock guard (*pluginLock);
    if (! saved.has_value())
        return;

    auto state = saved->state;
    if (current != nullptr)
    {
        state.reset();
        current->getStateInformation (state);
    }
    juce::ValueTree plugin ("Plugin");
    plugin.setProperty ("title", saved->title, nullptr);
    plugin.setProperty ("format", saved->choice.format, nullptr);
    plugin.setProperty ("id", saved->choice.id, nullptr);
    plugin.setProperty ("name", saved->choice.name, nullptr);
    plugin.setProperty ("state", state, nullptr);
    tree.appendChild (plugin, nullptr);
}

void PluginHost::restore (const juce::ValueTree& tree)
{
    Saved wanted;
    if (const auto plugin = tree.getChildWithName ("Plugin"); plugin.isValid())
    {
        wanted = { plugin["title"].toString(), { plugin["format"].toString(), plugin["id"].toString(), plugin["name"].toString() }, {} };
        if (auto* state = plugin["state"].getBinaryData())
            wanted.state = *state;
    }

    if (juce::MessageManager::getInstance()->isThisTheMessageThread())
        return restoreSaved (std::move (wanted));

    {
        // Until it is loaded, saving again must not lose it.
        const juce::ScopedLock guard (*pluginLock);
        if (current == nullptr && wanted.choice.id.isNotEmpty())
            saved = wanted;
    }
    juce::MessageManager::callAsync ([weak = juce::WeakReference<PluginHost> (this), wanted]
    {
        if (weak != nullptr)
            weak->restoreSaved (wanted);
    });
}

/** At once where possible, so a project that renders straight after opening has its plugin. */
void PluginHost::restoreSaved (Saved wanted)
{
    ++loadId;
    next.reset();
    remaining.clear();
    loading.clear();
    targetGain = 1;

    if (wanted.choice.id.isEmpty())
    {
        swapIn (nullptr, {});
        const juce::ScopedLock guard (*pluginLock);
        saved.reset();
        return;
    }

    if (current != nullptr && saved.has_value() && saved->choice == wanted.choice)
    {
        // Undo, or a preset for the same plugin.
        current->setStateInformation (wanted.state.getData(), static_cast<int> (wanted.state.getSize()));
        const juce::ScopedLock guard (*pluginLock);
        const juce::ScopedLock audio (audioLock);
        mapSlots();
        return;
    }

    // Only the saved format: another one's settings and parameter order can differ.
    juce::AudioPluginFormat* format = nullptr;
    juce::PluginDescription description;
    juce::String problem;
    const auto finish = [this, wanted] (Plugin plugin, juce::String message)
    {
        if (plugin != nullptr)
        {
            // Before and after preparing: plugins differ in which one they respect.
            plugin->setStateInformation (wanted.state.getData(), static_cast<int> (wanted.state.getSize()));
            if (setUp (*plugin, message))
                return swapIn (std::move (plugin), { wanted.title, wanted.choice, {} });
        }
        swapIn (nullptr, wanted);
        error = wanted.title + " couldn't be loaded: " + message + " Its settings are kept.";
        changed();
    };

    if (! describe (wanted.choice, format, description, problem))
        return finish (nullptr, problem);

    if (auto plugin = format->createInstanceFromDescription (description, rate, blockSize, problem))
        return finish (std::move (plugin), {});

    // Version 3 Audio Units can't be created at once.
    {
        const juce::ScopedLock guard (*pluginLock);
        saved = wanted;
    }
    loading = wanted.title;
    changed();
    format->createPluginInstanceAsync (description, rate, blockSize,
        [weak = juce::WeakReference<PluginHost> (this), id = loadId, finish] (Plugin plugin, const juce::String& message)
        {
            if (weak != nullptr && weak->loadId == id)
                finish (std::move (plugin), message);
        });
}

//==============================================================================
void PluginHost::prepare (double newRate, int newBlockSize, int newChannels)
{
    const juce::ScopedLock guard (*pluginLock);
    const juce::ScopedLock audio (audioLock);
    rate = newRate;
    blockSize = juce::jmax (1, newBlockSize);
    channels = juce::jmax (1, newChannels);
    gain = targetGain;

    if (current != nullptr)
    {
        juce::String problem;
        usable = setUp (*current, problem);
        work.setSize (juce::jmax (1, current->getTotalNumInputChannels(), current->getTotalNumOutputChannels()), blockSize);
    }
    setDelay (current != nullptr && usable ? current->getLatencySamples() : 0);
    owner.setLatencySamples (delayLength);
}

void PluginHost::release()
{
    const juce::ScopedLock guard (*pluginLock);
    const juce::ScopedLock audio (audioLock);
    if (current != nullptr)
        current->releaseResources();
}

void PluginHost::reset()
{
    const juce::ScopedLock audio (audioLock);
    if (current != nullptr)
        current->reset();
    delay.clear();
}

void PluginHost::setNonRealtime (bool offline)
{
    const juce::ScopedLock guard (*pluginLock);
    const juce::ScopedLock audio (audioLock);
    nonRealtime = offline;
    if (current != nullptr)
        current->setNonRealtime (offline);
}

void PluginHost::applySlots()
{
    if (slotsChanged.exchange (false))
        for (auto* slot : slots)
            slot->apply();
}

void PluginHost::process (juce::AudioBuffer<float>& buffer, bool bypassed)
{
    lastProcess = juce::Time::getMillisecondCounter();

    const juce::ScopedTryLock audio (audioLock);
    if (! audio.isLocked())
        return buffer.clear(); // only while plugins are swapped, and that is already faded to silence

    if (current != nullptr && usable && buffer.getNumChannels() >= channels)
    {
        applySlots();
        for (int start = 0; start < buffer.getNumSamples(); start += blockSize)
        {
            juce::AudioBuffer<float> part (buffer.getArrayOfWritePointers(), channels, start,
                                           juce::jmin (blockSize, buffer.getNumSamples() - start));
            processBlock (part, bypassed);
        }
    }

    const auto target = targetGain.load();
    ramp (buffer, gain, target, static_cast<float> (1.0 / (fadeSeconds * rate)));
    if (juce::exactlyEqual (gain, 0.0f))
        faded = true;
}

void PluginHost::processBlock (juce::AudioBuffer<float>& buffer, bool bypassed)
{
    const auto samples = buffer.getNumSamples();

    // The untouched signal, delayed like the plugin's.
    for (int c = 0; c < channels; ++c)
    {
        const auto* in = buffer.getReadPointer (c);
        auto* out = dry.getWritePointer (c);
        if (delayLength == 0)
        {
            juce::FloatVectorOperations::copy (out, in, samples);
            continue;
        }
        auto* ring = delay.getWritePointer (c);
        for (int i = 0, position = delayPosition; i < samples; ++i)
        {
            out[i] = std::exchange (ring[position], in[i]);
            if (++position == delayLength)
                position = 0;
        }
    }
    if (delayLength > 0)
        delayPosition = (delayPosition + samples) % delayLength;

    // Main input first, then a sidechain, which stays silent.
    const auto width = juce::jmax (current->getTotalNumInputChannels(), current->getTotalNumOutputChannels());
    juce::AudioBuffer<float> inOut (work.getArrayOfWritePointers(), width, samples);
    const auto inputs = current->getMainBusNumInputChannels();
    for (int c = 0; c < width; ++c)
    {
        if (c < inputs)
            inOut.copyFrom (c, 0, buffer, juce::jmin (c, channels - 1), 0, samples);
        else
            inOut.clear (c, 0, samples);
    }

    noMidi.clear();
    current->setPlayHead (owner.getPlayHead());
    // Bypassed too, so turning it back on doesn't start from stale audio.
    current->processBlock (inOut, noMidi);

    const auto target = bypassed ? 0.0f : 1.0f;
    const auto step = static_cast<float> (1.0 / (fadeSeconds * rate));
    const auto settled = juce::exactlyEqual (wet, target);
    auto level = wet;
    for (int c = 0; c < channels; ++c)
    {
        if (settled)
        {
            buffer.copyFrom (c, 0, bypassed ? dry : inOut, c, 0, samples);
            continue;
        }
        level = wet;
        const auto *plain = dry.getReadPointer (c), *processed = inOut.getReadPointer (c);
        auto* out = buffer.getWritePointer (c);
        for (int i = 0; i < samples; ++i)
        {
            level = level < target ? juce::jmin (target, level + step) : juce::jmax (target, level - step);
            out[i] = plain[i] + level * (processed[i] - plain[i]);
        }
    }
    wet = level;
}
