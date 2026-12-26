#include "PluginHost.h"
#include <algorithm>
#include <numeric>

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
    // the IDs' hashes: that allows 999. Slots after the first 128 came later, and the higher version hint lists them after
    // Bypass, so that nothing older moves.
    Slot (PluginHost& h, int number)
        : AudioProcessorParameterWithID (juce::ParameterID ("slot" + juce::String (number).paddedLeft ('0', 3), number <= 128 ? 1 : 2), "Slot " + juce::String (number)),
          host (h), lock (h.pluginLock) {}

    /** With pluginLock and slotLock held. */
    void setTarget (juce::AudioProcessorParameter* parameter, bool isAudioUnit = false, const juce::String& namePrefix = {})
    {
        target = parameter;
        prefix = namePrefix;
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
        return target != nullptr ? (prefix + target->getName (length)).substring (0, length) : AudioProcessorParameterWithID::getName (length);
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
    juce::String prefix;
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
    const juce::SpinLock::ScopedLockType mapping (slotLock);
    for (auto* slot : slots)
        slot->setTarget (nullptr);
}

//==============================================================================
juce::String PluginHost::getTitle (int step) const
{
    return juce::isPositiveAndBelow (step, getNumSteps()) ? steps[static_cast<size_t> (step)]->saved.title : juce::String();
}

juce::AudioPluginInstance* PluginHost::getPlugin (int step) const
{
    return juce::isPositiveAndBelow (step, getNumSteps()) ? steps[static_cast<size_t> (step)]->plugin.get() : nullptr;
}

bool PluginHost::isBypassed (int step) const
{
    return juce::isPositiveAndBelow (step, getNumSteps()) && steps[static_cast<size_t> (step)]->bypassed;
}

void PluginHost::setBypassed (int step, bool bypassed)
{
    if (! juce::isPositiveAndBelow (step, getNumSteps()) || isBypassed (step) == bypassed)
        return;
    steps[static_cast<size_t> (step)]->bypassed = bypassed;
    owner.updateHostDisplay (juce::AudioProcessorListener::ChangeDetails().withNonParameterStateChanged (true));
    changed();
}

PluginHost::Automation PluginHost::getAutomation (int step) const
{
    const auto* plugin = getPlugin (step);
    if (plugin == nullptr)
        return {};
    const auto& saved = steps[static_cast<size_t> (step)]->saved;
    const auto controls = countAutomatable (*plugin);
    const auto used = std::count_if (saved.links.begin(), saved.links.end(), [&] (auto& link) { return link.control < controls; });
    return { saved.automated ? static_cast<int> (used) : 0, controls };
}

bool PluginHost::setAutomated (int index, bool automated)
{
    const auto old = getAutomation (index);
    if (fading || loading.isNotEmpty() || old.controls == 0)
        return false;
    if ((old.slots > 0) == automated)
        return true;

    auto& step = *steps[static_cast<size_t> (index)];
    const auto uses = [] (const Links& links, int slot) { return std::any_of (links.begin(), links.end(), [slot] (auto& link) { return link.slot == slot; }); };
    juce::StringArray lenders;
    juce::String given;
    for (auto* slot : slots)
        slot->listen (false);
    {
        const juce::ScopedLock guard (*pluginLock);
        for (auto& other : steps)
        {
            if (other.get() == &step || other->saved.automated != automated)
                continue;
            // On: take back what was lent. Off: give back what was borrowed.
            const auto& keeps = automated ? step.saved.links : other->saved.links;
            auto& loses = automated ? other->saved.links : step.saved.links;
            const auto count = std::erase_if (loses, [&] (auto& link) { return uses (keeps, link.slot); });
            if (automated && count > 0)
                lenders.add (other->saved.title + " (" + juce::String (count) + ")");
        }
        step.saved.automated = automated;
        given = shareFreeSlots (&step);
        mapSlots();
    }
    for (auto* slot : slots)
        slot->listen (true);

    const auto worked = (getAutomation (index).slots > 0) == automated;
    if (! worked)
        error = "All " + juce::String (numSlots) + " automation slots are in use. " + step.saved.title + " gets some when you turn off automation for another plugin.";
    else if (! lenders.isEmpty())
        error = step.saved.title + " took its automation slots back from " + lenders.joinIntoString (", ") + ". Automation you made with them in the meantime now moves " + step.saved.title + ".";
    else if (automated || given.isNotEmpty())
        error = given;
    else
        error = step.saved.title + "'s automation slots are free. Automation you already made with them will move whichever plugin gets them next.";
    owner.updateHostDisplay (juce::AudioProcessorListener::ChangeDetails().withParameterInfoChanged (true)
                                                                         .withNonParameterStateChanged (true));
    changed();
    return worked;
}

//==============================================================================
void PluginHost::load (std::vector<Request> wanted, std::optional<int> replacing)
{
    const auto one = replacing.has_value() && wanted.size() == 1 && juce::isPositiveAndBelow (*replacing, getNumSteps());
    start (std::move (wanted), one ? Place { Place::Kind::replace, *replacing } : Place());
}

void PluginHost::add (Request wanted, int position)
{
    start ({ std::move (wanted) }, steps.empty() ? Place() : Place { Place::Kind::insert, juce::jlimit (0, getNumSteps(), position) });
}

bool PluginHost::remove (int step)
{
    std::vector<int> order;
    for (int i = 0; i < getNumSteps(); ++i)
        if (i != step)
            order.push_back (i);
    return arrange (std::move (order));
}

bool PluginHost::removeAll() { return arrange ({}); }

bool PluginHost::move (int step, int to)
{
    if (! juce::isPositiveAndBelow (step, getNumSteps()) || ! juce::isPositiveAndBelow (to, getNumSteps()) || step == to)
        return false;
    std::vector<int> order (steps.size());
    std::iota (order.begin(), order.end(), 0);
    order.erase (order.begin() + step);
    order.insert (order.begin() + to, step);
    return arrange (std::move (order));
}

bool PluginHost::arrange (std::vector<int> order)
{
    if (steps.empty() || fading || loading.isNotEmpty())
        return false;
    nextOrder = std::move (order);
    fadeOut();
    return true;
}

void PluginHost::arrangeNow()
{
    fading = false;
    const auto order = *std::exchange (nextOrder, {});
    Steps removed;
    juce::String problem;
    changeSteps (problem, [&]
    {
        Steps kept;
        for (auto index : order)
            kept.push_back (std::move (steps[static_cast<size_t> (index)]));
        removed = std::exchange (steps, std::move (kept));
        if (steps.size() < removed.size())
            problem = shareFreeSlots();
    });
    // The removed plugins are deleted here, on the message thread and outside the locks.
}

void PluginHost::start (std::vector<Request> wanted, Place place)
{
    ++loadId;
    next.clear();
    fading = false;
    targetGain = 1;
    error.clear();
    leftOut.clear();
    nextOrder.reset();
    justLoaded.reset();
    nextPlace = place;
    requests = std::move (wanted);
    nextRequest();
}

void PluginHost::nextRequest()
{
    if (requests.empty())
        return finishLoading();

    loading = requests.front().title;
    firstProblem = requests.front().problem;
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
    auto& request = requests.front();
    if (request.choices.empty())
    {
        leaveOut (request.title, firstProblem);
        requests.erase (requests.begin());
        return nextRequest();
    }

    const auto choice = request.choices.front();
    request.choices.erase (request.choices.begin());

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

    auto step = std::make_unique<Step>();
    step->saved.title = requests.front().title;
    step->saved.choice = choice;
    step->plugin = std::move (plugin);
    next.push_back (std::move (step));
    requests.erase (requests.begin());
    nextRequest();
}

void PluginHost::leaveOut (const juce::String& name, const juce::String& problem)
{
    leftOut.add (name + (problem.isEmpty() ? "" : " (" + problem.trimCharactersAtEnd (". ") + ")"));
}

void PluginHost::finishLoading()
{
    if (next.empty())
    {
        error = "Couldn't load " + leftOut.joinIntoString (", ") + ".";
        loading.clear();
        return changed();
    }

    fadeOut();
}

void PluginHost::fadeOut()
{
    faded = false;
    fading = true;
    targetGain = 0;
    fadeStarted = juce::Time::getMillisecondCounter();
    startTimer (5);
}

void PluginHost::swapInNext()
{
    fading = false;
    // The DAW may have changed the rate or channels since they were set up.
    Steps ready;
    for (auto& step : next)
    {
        juce::String problem;
        step->usable = setUp (*step->plugin, problem);
        if (step->usable)
            ready.push_back (std::move (step));
        else
            leaveOut (step->saved.title, problem);
    }
    next.clear();
    if (ready.empty())
    {
        targetGain = 1;
        startTimer (100);
        return finishLoading();
    }

    const auto problem = leftOut.isEmpty() ? juce::String() : "Loaded without " + leftOut.joinIntoString (", ") + ".";
    justLoaded = Loaded { nextPlace.step, ready.size() > 1 };
    swapIn (std::move (ready), nextPlace, problem);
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
    using Set = juce::AudioChannelSet;
    /** No set for the sidechain leaves it as the plugin has it. */
    const auto arrange = [&plugin] (const Set& main, std::optional<Set> side)
    {
        auto layout = plugin.getBusesLayout();
        if (layout.inputBuses.isEmpty() || layout.outputBuses.isEmpty())
            return false;
        layout.inputBuses.set (0, main);
        layout.outputBuses.set (0, main);
        if (side.has_value())
        {
            for (int i = 1; i < layout.inputBuses.size(); ++i)
                layout.inputBuses.set (i, i == 1 ? *side : Set::disabled());
            for (int i = 1; i < layout.outputBuses.size(); ++i)
                layout.outputBuses.set (i, Set::disabled());
        }
        return plugin.setBusesLayout (layout);
    };
    const auto arrangeEither = [&] (const Set& main)
    {
        if (sidechain > 0 && plugin.getBusCount (true) > 1
            && (arrange (main, Set::canonicalChannelSet (sidechain)) || arrange (main, Set::canonicalChannelSet (sidechain == 1 ? 2 : 1))))
            return true;
        // Some plugins won't let go of their sidechain. processStep() gives it silence when the track has none.
        return arrange (main, Set::disabled()) || arrange (main, std::nullopt);
    };

    plugin.releaseResources();
    juce::ignoreUnused (arrangeEither (Set::canonicalChannelSet (channels)) || (channels == 1 && arrangeEither (Set::stereo())));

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

//==============================================================================
std::vector<int> PluginHost::shareSlots (const std::vector<int>& needed, int available)
{
    const auto count = needed.size();
    std::vector<size_t> order (count);
    std::iota (order.begin(), order.end(), size_t { 0 });
    std::stable_sort (order.begin(), order.end(), [&] (size_t a, size_t b) { return needed[a] < needed[b]; });

    // The smallest first: what one doesn't need goes to the larger ones.
    std::vector<int> shares (count, 0);
    for (size_t i = 0; i < count; ++i)
    {
        const auto share = juce::jmin (needed[order[i]], available / static_cast<int> (count - i));
        shares[order[i]] = share;
        available -= share;
    }
    return shares;
}

int PluginHost::countAutomatable (const juce::AudioPluginInstance& plugin)
{
    const auto& parameters = plugin.getParameters();
    return static_cast<int> (std::count_if (parameters.begin(), parameters.end(), [] (auto* p) { return p->isAutomatable(); }));
}

juce::String PluginHost::shareFreeSlots (const Step* newest)
{
    std::vector<bool> used (numSlots, false);
    std::vector<int> lendable (numSlots, -1); // the control it moves when its plugin is on
    std::vector<std::vector<int>> missing;
    std::vector<int> needed;
    for (auto& step : steps)
    {
        auto& saved = step->saved;
        // One that isn't installed may use all of its slots when it is back.
        const auto controls = step->plugin != nullptr ? countAutomatable (*step->plugin) : 0;
        if (step->plugin != nullptr)
            std::erase_if (saved.links, [&] (auto& link) { return link.control >= controls; });

        std::vector<bool> has (static_cast<size_t> (controls), false);
        for (auto& link : saved.links)
        {
            if (saved.automated)
                used[static_cast<size_t> (link.slot)] = true;
            else
                lendable[static_cast<size_t> (link.slot)] = link.control;
            if (step->plugin != nullptr)
                has[static_cast<size_t> (link.control)] = true;
        }
        auto& lacks = missing.emplace_back();
        for (int i = 0; saved.automated && i < controls; ++i)
            if (! has[static_cast<size_t> (i)])
                lacks.push_back (i);
        needed.push_back (static_cast<int> (lacks.size()));
    }

    std::vector<int> free;
    std::vector<std::pair<int, int>> lent;
    for (int i = 0; i < numSlots; ++i)
    {
        if (used[static_cast<size_t> (i)])
            continue;
        if (const auto control = lendable[static_cast<size_t> (i)]; control >= 0)
            lent.push_back ({ control, i });
        else
            free.push_back (i);
    }

    const auto shares = shareSlots (needed, static_cast<int> (free.size() + lent.size()));
    const auto total = static_cast<size_t> (std::accumulate (shares.begin(), shares.end(), 0));
    if (total > free.size())
    {
        // A plugin's last controls are the least likely to be missed.
        std::sort (lent.begin(), lent.end());
        lent.erase (lent.begin(), lent.end() - static_cast<std::ptrdiff_t> (total - free.size()));
        std::sort (lent.begin(), lent.end(), [] (auto& a, auto& b) { return a.second < b.second; });
        for (auto& [control, slot] : lent)
            free.push_back (slot);
    }

    juce::StringArray others;
    size_t taken = 0;
    for (size_t i = 0; i < steps.size(); ++i)
    {
        if (shares[i] == 0)
            continue;
        auto& links = steps[i]->saved.links;
        const auto keeps = links.empty();
        for (size_t n = 0; n < static_cast<size_t> (shares[i]); ++n)
        {
            const auto slot = free[taken++];
            links.push_back ({ slot, missing[i][n] });
            // With none of its own, it would be left without any when they go back.
            if (keeps)
                for (auto& other : steps)
                    if (! other->saved.automated)
                        std::erase_if (other->saved.links, [slot] (auto& link) { return link.slot == slot; });
        }
        std::sort (links.begin(), links.end(), [] (auto& a, auto& b) { return a.slot < b.slot; });
        if (steps[i].get() != newest)
            others.add (steps[i]->saved.title + " (" + juce::String (shares[i]) + ")");
    }
    if (others.isEmpty())
        return {};
    return "Free automation slots went to " + others.joinIntoString (", ") + ". Automation you already made with them now moves " + (others.size() == 1 ? "that plugin." : "those plugins.");
}

/** Unless it replaces everything, there is one new step. */
void PluginHost::swapIn (Steps newSteps, Place place, juce::String problem, bool restoring)
{
    for (auto& step : newSteps)
    {
        step->bypassed = step->saved.bypassed;
        step->wet = step->bypassed ? 0.0f : 1.0f;
    }
    changeSteps (problem, [&]
    {
        const auto* newest = newSteps.empty() ? nullptr : newSteps.front().get();
        if (place.kind == Place::Kind::everything)
            std::swap (steps, newSteps);
        else if (place.kind == Place::Kind::replace)
        {
            // The same slots, so that the project's automation goes on.
            auto& old = steps[static_cast<size_t> (place.step)];
            newSteps.front()->saved.links = old->saved.links;
            newSteps.front()->saved.automated = old->saved.automated;
            std::swap (old, newSteps.front());
        }
        else
            steps.insert (steps.begin() + place.step, std::move (newSteps.front()));

        if (restoring)
            return;
        const auto given = shareFreeSlots (newest);
        if (place.kind == Place::Kind::replace && given.isNotEmpty())
            problem = given;
        else if (place.kind == Place::Kind::insert && newest->saved.links.empty() && countAutomatable (*newest->plugin) > 0)
            problem = "Added " + newest->saved.title + ". The other plugins use all " + juce::String (numSlots) + " automation slots. To automate it, turn off automation for another plugin.";
    });
    // The old plugins are deleted here, on the message thread and outside the locks.
}

template <typename Change> void PluginHost::changeSteps (const juce::String& problem, Change&& change)
{
    listeners.call (&Listener::hostedPluginWillGo);
    for (auto* slot : slots)
        slot->listen (false);
    {
        const juce::ScopedLock guard (*pluginLock);
        const juce::ScopedLock audio (audioLock);
        change();
        unfinished.reset();
        mapSlots();
        setUpBuffers();
    }
    for (auto* slot : slots)
        slot->listen (true);

    loading.clear();
    error = problem;
    updateTail();
    targetGain = 1;
    owner.setLatencySamples (totalLatency);
    owner.updateHostDisplay (juce::AudioProcessorListener::ChangeDetails().withParameterInfoChanged (true)
                                                                         .withNonParameterStateChanged (true));
    startTimer (100);
    changed();
}

void PluginHost::mapSlots()
{
    const juce::SpinLock::ScopedLockType mapping (slotLock);
    std::vector<bool> used (slots.size(), false);
    for (size_t i = 0; i < steps.size(); ++i)
    {
        const auto& step = *steps[i];
        if (step.plugin == nullptr || ! step.saved.automated)
            continue;
        const auto isAudioUnit = step.plugin->getPluginDescription().pluginFormatName == "AudioUnit";
        const auto prefix = steps.size() > 1 ? juce::String (i + 1) + ": " : juce::String();
        std::vector<juce::AudioProcessorParameter*> controls;
        for (auto* parameter : step.plugin->getParameters())
            if (parameter->isAutomatable())
                controls.push_back (parameter);
        for (auto& link : step.saved.links)
            if (static_cast<size_t> (link.control) < controls.size())
            {
                used[static_cast<size_t> (link.slot)] = true;
                slots[static_cast<size_t> (link.slot)]->setTarget (controls[static_cast<size_t> (link.control)], isAudioUnit, prefix);
            }
    }
    for (size_t i = 0; i < slots.size(); ++i)
        if (! used[i])
            slots[i]->setTarget (nullptr);
}

void PluginHost::setUpBuffers()
{
    int width = 1;
    totalLatency = 0;
    for (auto& step : steps)
    {
        step->latency = step->currentLatency();
        step->delayPosition = 0;
        step->delay.setSize (channels + sidechain, juce::jmax (1, step->latency));
        step->delay.clear();
        totalLatency += step->latency;
        if (step->plugin != nullptr)
            width = juce::jmax (width, step->plugin->getTotalNumInputChannels(), step->plugin->getTotalNumOutputChannels());
    }
    work.setSize (width, blockSize);
    dry.setSize (channels + sidechain, blockSize);
}

void PluginHost::updateTail()
{
    double total = 0;
    for (auto& step : steps)
        if (step->plugin != nullptr)
            total += step->plugin->getTailLengthSeconds();
    tail = total;
}

void PluginHost::timerCallback()
{
    if (fading)
    {
        // Don't wait for a fade that isn't happening because the DAW isn't running audio.
        if (faded || juce::Time::getMillisecondCounter() - fadeStarted > 150)
            nextOrder.has_value() ? arrangeNow() : swapInNext();
        return;
    }
    if (steps.empty())
        return stopTimer();

    updateTail();
    if (std::any_of (steps.begin(), steps.end(), [] (auto& step) { return step->currentLatency() != step->latency; }))
    {
        {
            const juce::ScopedLock audio (audioLock);
            setUpBuffers();
        }
        owner.setLatencySamples (totalLatency);
    }
    // While audio runs, process() does this.
    if (juce::Time::getMillisecondCounter() - lastProcess > 200)
    {
        const juce::ScopedLock audio (audioLock);
        applySlots();
    }
}

//==============================================================================
/** Runs of "first slot, first control, how many", since most plugins have one or two. */
juce::String PluginHost::writeLinks (const Links& links)
{
    juce::StringArray runs;
    for (size_t i = 0; i < links.size();)
    {
        const auto [slot, control] = links[i];
        int count = 1;
        for (++i; i < links.size() && links[i] == Link { slot + count, control + count }; ++i)
            ++count;
        runs.add (juce::String (slot) + "," + juce::String (control) + "," + juce::String (count));
    }
    return runs.joinIntoString (";");
}

PluginHost::Links PluginHost::readLinks (const juce::ValueTree& plugin)
{
    Links links;
    const auto add = [&links] (int slot, int control, int count)
    {
        for (int i = 0; i < juce::jmin (count, numSlots); ++i)
            if (juce::isPositiveAndBelow (slot + i, numSlots) && control >= 0)
                links.push_back ({ slot + i, control + i });
    };
    if (! plugin.hasProperty ("links"))
    {
        // Older projects have one range for each plugin. From before chains they don't say, and their one plugin has all.
        add (plugin.getProperty ("firstSlot", 0), 0, plugin.getProperty ("slots", numSlots));
        return links;
    }
    for (auto& run : juce::StringArray::fromTokens (plugin["links"].toString(), ";", {}))
        if (const auto numbers = juce::StringArray::fromTokens (run, ",", {}); numbers.size() == 3)
            add (numbers[0].getIntValue(), numbers[1].getIntValue(), numbers[2].getIntValue());
    return links;
}

void PluginHost::save (juce::ValueTree& tree) const
{
    const auto add = [&tree] (const Saved& saved, const juce::MemoryBlock& state, bool bypassed)
    {
        juce::ValueTree plugin ("Plugin");
        plugin.setProperty ("title", saved.title, nullptr);
        plugin.setProperty ("format", saved.choice.format, nullptr);
        plugin.setProperty ("id", saved.choice.id, nullptr);
        plugin.setProperty ("name", saved.choice.name, nullptr);
        plugin.setProperty ("bypass", bypassed, nullptr);
        plugin.setProperty ("links", writeLinks (saved.links), nullptr);
        plugin.setProperty ("automated", saved.automated, nullptr);
        plugin.setProperty ("state", state, nullptr);
        tree.appendChild (plugin, nullptr);
    };

    const juce::ScopedLock guard (*pluginLock);
    if (unfinished.has_value())
    {
        for (auto& saved : *unfinished)
            add (saved, saved.state, saved.bypassed);
        return;
    }
    for (auto& step : steps)
    {
        auto state = step->saved.state;
        if (step->plugin != nullptr)
        {
            state.reset();
            step->plugin->getStateInformation (state);
        }
        add (step->saved, state, step->bypassed);
    }
}

void PluginHost::restore (const juce::ValueTree& tree)
{
    std::vector<Saved> wanted;
    for (const auto& plugin : tree)
    {
        if (! plugin.hasType ("Plugin") || plugin["id"].toString().isEmpty())
            continue;
        Saved saved;
        saved.title = plugin["title"].toString();
        saved.choice = { plugin["format"].toString(), plugin["id"].toString(), plugin["name"].toString() };
        if (auto* state = plugin["state"].getBinaryData())
            saved.state = *state;
        saved.bypassed = plugin["bypass"];
        saved.links = readLinks (plugin);
        saved.automated = plugin.getProperty ("automated", saved.automated);
        wanted.push_back (std::move (saved));
    }

    if (juce::MessageManager::getInstance()->isThisTheMessageThread())
        return restoreSaved (std::move (wanted));

    {
        const juce::ScopedLock guard (*pluginLock);
        unfinished = wanted;
    }
    juce::MessageManager::callAsync ([weak = juce::WeakReference<PluginHost> (this), wanted]
    {
        if (weak != nullptr)
            weak->restoreSaved (wanted);
    });
}

/** At once where possible, so a project that renders straight after opening has its plugins. */
void PluginHost::restoreSaved (std::vector<Saved> wanted)
{
    ++loadId;
    next.clear();
    requests.clear();
    loading.clear();
    leftOut.clear();
    nextOrder.reset();
    justLoaded.reset();
    fading = false;
    targetGain = 1;

    if (restoreInPlace (wanted))
        return;

    restoredSteps.clear();
    {
        const juce::ScopedLock guard (*pluginLock);
        unfinished = wanted;
    }
    toRestore = std::move (wanted);
    restoreNext();
}

/** Undo, or a preset for the same plugins: they get their settings without being loaded again. */
bool PluginHost::restoreInPlace (const std::vector<Saved>& wanted)
{
    if (std::none_of (steps.begin(), steps.end(), [] (auto& step) { return step->plugin != nullptr; }))
        return false;
    if (! std::equal (steps.begin(), steps.end(), wanted.begin(), wanted.end(),
                      [] (auto& step, auto& saved) { return step->saved.choice == saved.choice; }))
        return false;

    auto slotsMove = false;
    for (size_t i = 0; i < steps.size(); ++i)
    {
        const auto& old = steps[i]->saved;
        slotsMove = slotsMove || old.links != wanted[i].links || old.automated != wanted[i].automated;
    }

    for (auto* slot : slots)
        slot->listen (false);
    for (size_t i = 0; i < steps.size(); ++i)
        if (auto* plugin = steps[i]->plugin.get())
            plugin->setStateInformation (wanted[i].state.getData(), static_cast<int> (wanted[i].state.getSize()));
    {
        const juce::ScopedLock guard (*pluginLock);
        const juce::ScopedLock audio (audioLock);
        for (size_t i = 0; i < steps.size(); ++i)
        {
            steps[i]->saved = wanted[i];
            if (steps[i]->plugin != nullptr)
                steps[i]->saved.state.reset();
            steps[i]->bypassed = wanted[i].bypassed;
        }
        unfinished.reset();
        mapSlots();
    }
    for (auto* slot : slots)
        slot->listen (true);
    if (slotsMove)
        owner.updateHostDisplay (juce::AudioProcessorListener::ChangeDetails().withParameterInfoChanged (true));
    startTimer (100);
    changed();
    return true;
}

void PluginHost::restoreNext()
{
    while (restoredSteps.size() < toRestore.size())
    {
        const auto& wanted = toRestore[restoredSteps.size()];
        // Only the saved format: another one's settings and parameter order can differ.
        juce::AudioPluginFormat* format = nullptr;
        juce::PluginDescription description;
        juce::String problem;
        if (! describe (wanted.choice, format, description, problem))
        {
            restored (nullptr, problem);
            continue;
        }
        if (auto plugin = format->createInstanceFromDescription (description, rate, blockSize, problem))
        {
            restored (std::move (plugin), {});
            continue;
        }

        // Version 3 Audio Units can't be created at once.
        loading = wanted.title;
        changed();
        return format->createPluginInstanceAsync (description, rate, blockSize,
            [weak = juce::WeakReference<PluginHost> (this), id = loadId] (Plugin plugin, const juce::String& message)
            {
                if (weak == nullptr || weak->loadId != id)
                    return;
                weak->restored (std::move (plugin), message);
                weak->restoreNext();
            });
    }

    juce::String problem;
    if (! leftOut.isEmpty())
        problem = "Couldn't load " + leftOut.joinIntoString (", ") + (leftOut.size() == 1 ? ". Its settings are kept." : ". Their settings are kept.");
    swapIn (std::exchange (restoredSteps, {}), {}, problem, true);
}

void PluginHost::restored (Plugin plugin, juce::String problem)
{
    auto step = std::make_unique<Step>();
    step->saved = toRestore[restoredSteps.size()];
    if (plugin != nullptr)
    {
        // Before and after preparing: plugins differ in which one they respect.
        const auto& state = step->saved.state;
        plugin->setStateInformation (state.getData(), static_cast<int> (state.getSize()));
        step->usable = setUp (*plugin, problem);
        // Too early to give up on one that only runs in mono: prepare() tries again.
        if (step->usable || ! prepared)
        {
            step->plugin = std::move (plugin);
            step->saved.state.reset();
        }
    }
    if (step->plugin == nullptr)
        leaveOut (step->saved.title, problem);
    restoredSteps.push_back (std::move (step));
}

//==============================================================================
void PluginHost::prepare (double newRate, int newBlockSize, int newChannels, int newSidechain)
{
    const juce::ScopedLock guard (*pluginLock);
    const juce::ScopedLock audio (audioLock);
    rate = newRate;
    blockSize = juce::jmax (1, newBlockSize);
    channels = juce::jmax (1, newChannels);
    sidechain = juce::jlimit (0, 2, newSidechain);
    gain = targetGain;
    prepared = true;

    for (auto& step : steps)
    {
        juce::String problem;
        step->usable = step->plugin != nullptr && setUp (*step->plugin, problem);
    }
    setUpBuffers();
    owner.setLatencySamples (totalLatency);
}

void PluginHost::release()
{
    const juce::ScopedLock guard (*pluginLock);
    const juce::ScopedLock audio (audioLock);
    for (auto& step : steps)
        if (step->plugin != nullptr)
            step->plugin->releaseResources();
}

void PluginHost::reset()
{
    const juce::ScopedLock audio (audioLock);
    for (auto& step : steps)
    {
        if (step->plugin != nullptr)
            step->plugin->reset();
        step->delay.clear();
    }
}

void PluginHost::setNonRealtime (bool offline)
{
    const juce::ScopedLock guard (*pluginLock);
    const juce::ScopedLock audio (audioLock);
    nonRealtime = offline;
    for (auto& step : steps)
        if (step->plugin != nullptr)
            step->plugin->setNonRealtime (offline);
}

void PluginHost::applySlots()
{
    const juce::SpinLock::ScopedTryLockType mapping (slotLock);
    if (mapping.isLocked() && slotsChanged.exchange (false))
        for (auto* slot : slots)
            slot->apply();
}

void PluginHost::process (juce::AudioBuffer<float>& buffer, bool bypassed)
{
    lastProcess = juce::Time::getMillisecondCounter();

    const juce::ScopedTryLock audio (audioLock);
    if (! audio.isLocked())
        return buffer.clear(); // only while plugins are swapped, and that is already faded to silence

    if (! steps.empty() && buffer.getNumChannels() >= channels + sidechain)
    {
        applySlots();
        for (int start = 0; start < buffer.getNumSamples(); start += blockSize)
        {
            juce::AudioBuffer<float> part (buffer.getArrayOfWritePointers(), channels + sidechain, start,
                                           juce::jmin (blockSize, buffer.getNumSamples() - start));
            for (auto& step : steps)
                if (step->usable)
                    processStep (*step, part, bypassed || step->bypassed);
        }
    }

    const auto target = targetGain.load();
    ramp (buffer, gain, target, static_cast<float> (1.0 / (fadeSeconds * rate)));
    if (juce::exactlyEqual (gain, 0.0f))
        faded = true;
}

void PluginHost::processStep (Step& step, juce::AudioBuffer<float>& buffer, bool bypassed)
{
    auto& plugin = *step.plugin;
    const auto samples = buffer.getNumSamples();

    const auto width = juce::jmax (plugin.getTotalNumInputChannels(), plugin.getTotalNumOutputChannels());
    juce::AudioBuffer<float> inOut (work.getArrayOfWritePointers(), width, samples);
    const auto inputs = plugin.getMainBusNumInputChannels();
    const auto sideInputs = sidechain > 0 ? plugin.getChannelCountOfBus (true, 1) : 0;
    for (int c = 0; c < width; ++c)
    {
        if (c < inputs)
            inOut.copyFrom (c, 0, buffer, juce::jmin (c, channels - 1), 0, samples);
        else if (c - inputs < sideInputs)
            inOut.copyFrom (c, 0, buffer, channels + juce::jmin (c - inputs, sidechain - 1), 0, samples);
        else
            inOut.clear (c, 0, samples);
    }
    if (sideInputs == 1 && sidechain == 2)
    {
        inOut.addFrom (inputs, 0, buffer, channels + 1, 0, samples);
        inOut.applyGain (inputs, 0, samples, 0.5f);
    }

    // The untouched signal, delayed like the plugin's so that bypassing keeps the track in time. The sidechain is
    // delayed too: the next plugin hears it with the audio it belongs to.
    for (int c = 0; c < channels + sidechain; ++c)
    {
        const auto* in = buffer.getReadPointer (c);
        auto* out = dry.getWritePointer (c);
        if (step.latency == 0)
        {
            juce::FloatVectorOperations::copy (out, in, samples);
            continue;
        }
        auto* ring = step.delay.getWritePointer (c);
        for (int i = 0, position = step.delayPosition; i < samples; ++i)
        {
            out[i] = std::exchange (ring[position], in[i]);
            if (++position == step.latency)
                position = 0;
        }
    }
    if (step.latency > 0)
    {
        step.delayPosition = (step.delayPosition + samples) % step.latency;
        for (int c = channels; c < channels + sidechain; ++c)
            buffer.copyFrom (c, 0, dry, c, 0, samples);
    }

    noMidi.clear();
    plugin.setPlayHead (owner.getPlayHead());
    // Bypassed too, so turning it back on doesn't start from stale audio.
    plugin.processBlock (inOut, noMidi);

    const auto target = bypassed ? 0.0f : 1.0f;
    const auto change = static_cast<float> (1.0 / (fadeSeconds * rate));
    const auto settled = juce::exactlyEqual (step.wet, target);
    auto level = step.wet;
    for (int c = 0; c < channels; ++c)
    {
        if (settled)
        {
            buffer.copyFrom (c, 0, bypassed ? dry : inOut, c, 0, samples);
            continue;
        }
        level = step.wet;
        const auto *plain = dry.getReadPointer (c), *processed = inOut.getReadPointer (c);
        auto* out = buffer.getWritePointer (c);
        for (int i = 0; i < samples; ++i)
        {
            level = level < target ? juce::jmin (target, level + change) : juce::jmax (target, level - change);
            out[i] = plain[i] + level * (processed[i] - plain[i]);
        }
    }
    step.wet = level;
}
