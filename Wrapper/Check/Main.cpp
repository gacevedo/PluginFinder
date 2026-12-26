// Runs the plugin's own code without a DAW.
//   WrapperCheck "vocal chain" [window.png]   asks the running app; also loads the first result or the chain and draws the windows
//   WrapperCheck --chain                      tests chains and the sidechain with plugins of its own
//   WrapperCheck --host AU aumf,FQ4p,FabF     loads a plugin and tests audio, state, bypass and swapping
#include "WrapperEditor.h"
#include <iostream>
#include <thread>

namespace
{
int failures = 0;

void check (bool passed, const juce::String& what)
{
    std::cout << (passed ? "  ok    " : "  FAIL  ") << what << std::endl;
    failures += passed ? 0 : 1;
}

void pump (int milliseconds) { juce::MessageManager::getInstance()->runDispatchLoopUntil (milliseconds); }

/** Runs noise through, a block at a time. Pumping lets a load finish while audio plays. */
struct Audio
{
    WrapperProcessor& processor;
    juce::Random random { 42 };
    std::vector<float> in {}, out {};

    void run (int blocks, bool pumping = false)
    {
        juce::MidiBuffer midi;
        for (int b = 0; b < blocks; ++b)
        {
            juce::AudioBuffer<float> buffer (processor.getMainBusNumInputChannels(), 512);
            for (int i = 0; i < 512; ++i)
            {
                const auto x = random.nextFloat() * 0.5f - 0.25f;
                in.push_back (x);
                for (int c = 0; c < buffer.getNumChannels(); ++c)
                    buffer.setSample (c, i, x);
            }
            processor.processBlock (buffer, midi);
            out.insert (out.end(), buffer.getReadPointer (0), buffer.getReadPointer (0) + 512);
            if (pumping)
                pump (5);
        }
    }

    /** The largest difference over the last `count` samples, allowing for latency. */
    float difference (int count, int latency) const
    {
        float worst = 0;
        for (size_t i = out.size() - static_cast<size_t> (count); i < out.size(); ++i)
            worst = juce::jmax (worst, std::abs (out[i] - in[i - static_cast<size_t> (latency)]));
        return worst;
    }

    float loudest (int count) const
    {
        float worst = 0;
        for (size_t i = out.size() - static_cast<size_t> (count); i < out.size(); ++i)
            worst = std::isfinite (out[i]) ? juce::jmax (worst, std::abs (out[i])) : 1000.0f;
        return worst;
    }
};

/** Clicks the button with this title or text, as VoiceOver would. */
bool click (juce::Component& parent, const juce::String& name)
{
    for (auto* child : parent.getChildren())
    {
        if (! child->isVisible())
            continue;
        if (auto* button = dynamic_cast<juce::Button*> (child); button != nullptr && button->isEnabled()
            && (button->getTitle() == name || button->getButtonText() == name))
        {
            button->triggerClick();
            pump (400); // it may fade first
            return true;
        }
        if (click (*child, name))
            return true;
    }
    return false;
}

int testHosting (const PluginChoice& choice)
{
    constexpr int tested = 512 * 40;
    for (int channels : { 2, 1 })
    {
        std::cout << choice.format << " " << choice.id << (channels == 1 ? ", mono" : ", stereo") << std::endl;
        WrapperProcessor processor;
        const auto set = juce::AudioChannelSet::canonicalChannelSet (channels);
        processor.setBusesLayout ({ { set, juce::AudioChannelSet::disabled() }, { set } });
        processor.setRateAndBufferSizeDetails (48000, 512);
        processor.prepareToPlay (48000, 512);
        Audio audio { processor };
        audio.run (50);
        check (juce::exactlyEqual (audio.difference (tested, 0), 0.0f), "empty: audio is untouched");

        processor.host.load ({ { "Test", { { "AU", "aufx,Zzzz,Zzzz", "" }, choice }, {} } }); // the first can't work
        for (int i = 0; i < 400 && processor.host.getPlugin() == nullptr && processor.host.getError().isEmpty(); ++i)
            audio.run (1, true);
        auto* plugin = processor.host.getPlugin();
        check (plugin != nullptr, "loads while audio runs, after a choice that doesn't work: " + processor.host.getError());
        if (plugin == nullptr)
            continue;

        audio.run (200);
        const auto latency = processor.getLatencySamples();
        check (latency == plugin->getLatencySamples(), "latency is passed on: " + juce::String (latency));
        check (audio.loudest (tested) > 0.01f && audio.loudest (tested) < 10.0f, "sound comes out: " + juce::String (audio.loudest (tested)));

        // Move controls through the slots until the sound changes, which shows audio really goes through it.
        auto& parameters = processor.getParameters();
        juce::Random random (7);
        const auto before = audio.difference (tested, latency);
        auto changed = before > 1.0e-4f;
        int moved = 0;
        for (int i = 1; i <= PluginHost::numSlots && ! changed; ++i)
        {
            const auto old = parameters[i]->getValue();
            if (old > 0.95f) // likely a switch that is on; turning it off would mute what follows
                continue;
            parameters[i]->setValue (old < 0.5f ? 0.9f : 0.1f);
            audio.run (60);
            changed = std::abs (audio.difference (tested, processor.getLatencySamples()) - before) > 1.0e-4f;
            moved = i;
        }
        check (changed, moved == 0 ? "the plugin processes the audio" : "automation reaches it: " + parameters[moved]->getName (40));
        pump (300); // a control may have changed the latency
        audio.run (100);

        processor.bypass = true;
        audio.run (200);
        check (juce::exactlyEqual (audio.difference (tested, processor.getLatencySamples()), 0.0f), "bypassed: the input, delayed by the latency");
        processor.bypass = false;
        audio.run (100);

        // A second instance, as when a project is opened.
        pump (500); // some plugins, such as Waves, finish a change on the message thread
        juce::MemoryBlock state;
        processor.getStateInformation (state);
        // As the plugin shows them: it rounds a switch set to 0.9.
        const auto settings = [] (juce::AudioProcessor& p)
        {
            juce::StringArray texts;
            for (auto* parameter : p.getParameters())
                texts.add (parameter->getName (60) + " = " + parameter->getText (parameter->getValue(), 60));
            return texts;
        };
        const auto wanted = settings (*plugin);
        {
            WrapperProcessor reopened;
            reopened.setBusesLayout ({ { set, juce::AudioChannelSet::disabled() }, { set } });
            reopened.setRateAndBufferSizeDetails (48000, 512);
            reopened.setStateInformation (state.getData(), static_cast<int> (state.getSize()));
            reopened.prepareToPlay (48000, 512);
            check (reopened.host.getPlugin() != nullptr, "comes back at once with the project: " + reopened.host.getError());
            pump (500);
            const auto got = reopened.host.getPlugin() != nullptr ? settings (*reopened.host.getPlugin()) : juce::StringArray();
            // Some plugins leave out display options. What the bare plugin doesn't bring back isn't ours to fix.
            juce::MemoryBlock inner;
            plugin->getStateInformation (inner);
            juce::AudioPluginFormatManager formats;
            juce::addDefaultFormatsToManager (formats);
            juce::String problem;
            auto bare = formats.createPluginInstance (plugin->getPluginDescription(), 48000, 512, problem);
            if (bare != nullptr)
            {
                bare->setStateInformation (inner.getData(), static_cast<int> (inner.getSize()));
                bare->prepareToPlay (48000, 512);
                pump (500);
            }
            const auto best = bare != nullptr ? settings (*bare) : wanted;
            int different = 0, notKept = 0;
            for (int i = 0; i < wanted.size(); ++i)
                notKept += best[i] != wanted[i] ? 1 : 0;
            if (notKept > 0)
                std::cout << "        the plugin itself doesn't bring back " << notKept << " settings" << std::endl;
            for (int i = 0; i < wanted.size(); ++i)
                if (got[i] != best[i] && ++different <= 5)
                    std::cout << "        " << best[i] << " came back as " << got[i] << std::endl;
            check (different == 0, "with the same settings (" + juce::String (different) + " differ)");
        }

        // Undo in the DAW: the same plugin gets its old state without being reloaded.
        processor.setStateInformation (state.getData(), static_cast<int> (state.getSize()));
        check (processor.host.getPlugin() == plugin, "the same plugin isn't reloaded for a new state");

        processor.host.load ({ { "Broken", { { "VST3", "/nowhere.vst3", "x" } }, {} } });
        audio.run (40, true);
        check (processor.host.getPlugin() == plugin && processor.host.getError().isNotEmpty(), "a failed load keeps it: " + processor.host.getError());

        processor.host.load ({ { "Again", { choice }, {} } });
        for (int i = 0; i < 400 && processor.host.getTitle() != "Again"; ++i)
            audio.run (1, true);
        audio.run (100);
        check (processor.host.getTitle() == "Again" && audio.loudest (tested) < 10.0f, "swaps while audio runs");

        // The plugin was removed from this Mac.
        auto tree = juce::ValueTree::readFromData (state.getData(), state.getSize());
        auto saved = tree.getChildWithName ("Plugin");
        saved.setProperty ("format", "AU", nullptr);
        saved.setProperty ("id", "aufx,Zzzz,Zzzz", nullptr);
        juce::MemoryBlock missing, savedAgain;
        { juce::MemoryOutputStream stream (missing, false); tree.writeToStream (stream); }
        processor.setStateInformation (missing.getData(), static_cast<int> (missing.getSize()));
        audio.run (100);
        check (juce::exactlyEqual (audio.difference (tested, 0), 0.0f), "missing: audio passes through. " + processor.host.getError());
        processor.getStateInformation (savedAgain);
        check (savedAgain == missing, "missing: its settings are kept");
    }
    std::cout << (failures == 0 ? "PASSED" : "FAILED") << std::endl;
    return failures == 0 ? 0 : 1;
}

//==============================================================================
/** A plugin that is easy to predict: "Late" delays by 100 samples, "Side" adds its sidechain, all times a level.
    "Big" has 400 controls, of which the first is the level. */
class TestPlugin : public juce::AudioPluginInstance
{
public:
    static constexpr int lateness = 100;

    explicit TestPlugin (const juce::String& n)
        : AudioPluginInstance (n == "Side" ? BusesProperties().withInput ("In", juce::AudioChannelSet::stereo())
                                                              .withInput ("Side", juce::AudioChannelSet::stereo())
                                                              .withOutput ("Out", juce::AudioChannelSet::stereo())
                                           : BusesProperties().withInput ("In", juce::AudioChannelSet::stereo())
                                                              .withOutput ("Out", juce::AudioChannelSet::stereo())), name (n)
    {
        addHostedParameter (std::make_unique<Level>());
        for (int i = 1; name == "Big" && i < 400; ++i)
            addHostedParameter (std::make_unique<Level>());
        if (name == "Late")
            setLatencySamples (lateness);
    }

    struct Level : juce::AudioPluginInstance::HostedParameter
    {
        std::atomic<float> value { 1 };
        float getValue() const override { return value; }
        void setValue (float v) override { value = v; }
        float getDefaultValue() const override { return 1; }
        juce::String getName (int) const override { return "Level"; }
        juce::String getLabel() const override { return {}; }
        juce::String getText (float v, int) const override { return juce::String (v, 3); }
        float getValueForText (const juce::String& t) const override { return t.getFloatValue(); }
        juce::String getParameterID() const override { return "level"; }
    };

    bool isBusesLayoutSupported (const BusesLayout& layout) const override
    {
        const auto main = layout.getMainOutputChannelSet();
        return main == layout.getMainInputChannelSet() && (main == juce::AudioChannelSet::mono() || main == juce::AudioChannelSet::stereo());
    }

    void prepareToPlay (double, int) override { ring.setSize (2, lateness); ring.clear(); position = 0; }

    void processBlock (juce::AudioBuffer<float>& buffer, juce::MidiBuffer&) override
    {
        const auto level = getParameters()[0]->getValue();
        const auto channels = getMainBusNumInputChannels();
        const auto side = name == "Side" ? getChannelCountOfBus (true, 1) : 0;
        for (int i = 0; i < buffer.getNumSamples(); ++i)
        {
            for (int c = 0; c < channels; ++c)
            {
                auto& x = buffer.getWritePointer (c)[i];
                if (name == "Late")
                    std::swap (x, ring.getWritePointer (c)[position]);
                if (side > 0)
                    x += buffer.getSample (channels + juce::jmin (c, side - 1), i);
                x *= level;
            }
            position = (position + 1) % lateness;
        }
    }

    void fillInPluginDescription (juce::PluginDescription& d) const override { d.name = name; d.pluginFormatName = "Test"; }
    const juce::String getName() const override { return name; }
    void releaseResources() override {}
    double getTailLengthSeconds() const override { return 1; }
    bool acceptsMidi() const override { return false; }
    bool producesMidi() const override { return false; }
    bool hasEditor() const override { return false; }
    juce::AudioProcessorEditor* createEditor() override { return nullptr; }
    int getNumPrograms() override { return 1; }
    int getCurrentProgram() override { return 0; }
    void setCurrentProgram (int) override {}
    const juce::String getProgramName (int) override { return {}; }
    void changeProgramName (int, const juce::String&) override {}
    void getStateInformation (juce::MemoryBlock& data) override { const auto v = getParameters()[0]->getValue(); data.replaceAll (&v, sizeof (v)); }
    void setStateInformation (const void* data, int size) override
    {
        if (size == sizeof (float))
            getParameters()[0]->setValue (*static_cast<const float*> (data));
    }

private:
    const juce::String name;
    juce::AudioBuffer<float> ring;
    int position = 0;
};

/** Like VST3 for the host: any path that exists holds all these plugins. */
class TestFormat : public juce::AudioPluginFormat
{
public:
    juce::String getName() const override { return "Test"; }
    void findAllTypesForFile (juce::OwnedArray<juce::PluginDescription>& found, const juce::String& file) override
    {
        for (auto* name : { "Late", "Side", "Big" })
        {
            auto d = std::make_unique<juce::PluginDescription>();
            d->name = name;
            d->pluginFormatName = "Test";
            d->fileOrIdentifier = file;
            found.add (std::move (d));
        }
    }
    bool fileMightContainThisPluginType (const juce::String&) override { return true; }
    juce::String getNameOfPluginFromIdentifier (const juce::String& id) override { return id; }
    bool pluginNeedsRescanning (const juce::PluginDescription&) override { return false; }
    bool doesPluginStillExist (const juce::PluginDescription&) override { return true; }
    bool canScanForPlugins() const override { return false; }
    bool isTrivialToScan() const override { return true; }
    juce::StringArray searchPathsForPlugins (const juce::FileSearchPath&, bool, bool) override { return {}; }
    juce::FileSearchPath getDefaultLocationsToSearch() override { return {}; }
    bool requiresUnblockedMessageThreadDuringCreation (const juce::PluginDescription&) const override { return false; }

private:
    void createPluginInstance (const juce::PluginDescription& d, double, int, PluginCreationCallback callback) override
    {
        callback (std::make_unique<TestPlugin> (d.name), {});
    }
};

int testChains()
{
    using Set = juce::AudioChannelSet;
    const auto request = [] (const juce::String& name) { return PluginHost::Request { name, { { "Test", "/usr", name } }, {} }; };
    const PluginHost::Request missing { "Gone", {}, "not installed" };

    std::cout << "slots" << std::endl;
    using Shares = std::vector<int>;
    check (PluginHost::shareSlots ({ 3 }, 512) == Shares { 3 } && PluginHost::shareSlots ({ 600 }, 512) == Shares { 512 }, "one plugin gets what it needs, or all of them");
    check (PluginHost::shareSlots ({ 500, 8, 500 }, 512) == Shares { 252, 8, 252 }, "a small plugin gets what it needs, large ones the rest");
    check (PluginHost::shareSlots ({ 10, 20 }, 0) == Shares { 0, 0 }, "none are left");

    {
        // Projects find their automation by these, and Audio Units list the lower version hint first.
        WrapperProcessor processor;
        const auto& parameters = processor.getParameters();
        bool same = parameters.size() == PluginHost::numSlots + 1;
        for (int i = 1; same && i < parameters.size(); ++i)
        {
            const auto* slot = dynamic_cast<juce::AudioProcessorParameterWithID*> (parameters[i]);
            same = slot != nullptr && slot->paramID == "slot" + juce::String (i).paddedLeft ('0', 3) && slot->getVersionHint() == (i <= 128 ? 1 : 2);
        }
        check (same, "the first 128 keep their place, and later ones come after them");
    }

    for (int channels : { 2, 1 })
        for (int side : { 0, 1, 2 })
        {
            std::cout << (channels == 1 ? "mono" : "stereo") << ", sidechain channels: " << side << std::endl;
            const auto prepare = [&] (WrapperProcessor& p)
            {
                p.host.getFormats().addFormat (std::make_unique<TestFormat>());
                const auto main = Set::canonicalChannelSet (channels);
                check (p.setBusesLayout ({ { main, side == 0 ? Set::disabled() : Set::canonicalChannelSet (side) }, { main } }), "the layout is accepted");
                p.setRateAndBufferSizeDetails (48000, 512);
                p.prepareToPlay (48000, 512);
            };
            WrapperProcessor processor;
            prepare (processor);
            auto& host = processor.host;

            juce::Random random (1);
            std::vector<float> in, out;
            // The sidechain is the input upside down, so adding it gives silence only when the two are in time.
            const auto run = [&] (WrapperProcessor& p, int blocks, bool pumping = false)
            {
                juce::MidiBuffer midi;
                for (int b = 0; b < blocks; ++b)
                {
                    const auto size = b % 3 == 0 ? 512 : b % 3 == 1 ? 77 : 100;
                    juce::AudioBuffer<float> buffer (channels + side, size);
                    for (int i = 0; i < size; ++i)
                    {
                        const auto x = random.nextFloat() - 0.5f;
                        in.push_back (x);
                        for (int c = 0; c < channels + side; ++c)
                            buffer.setSample (c, i, c < channels ? x : -x);
                    }
                    p.processBlock (buffer, midi);
                    out.insert (out.end(), buffer.getReadPointer (0), buffer.getReadPointer (0) + size);
                    if (pumping)
                        pump (5);
                }
            };
            /** The output is the input, this late and at this level. */
            const auto outputIs = [&] (size_t late, float level)
            {
                for (size_t i = out.size() - 2000; i < out.size(); ++i)
                    if (std::abs (out[i] - level * in[i - late]) > 1.0e-6f)
                        return false;
                return true;
            };
            const auto load = [&] (std::vector<PluginHost::Request> requests, std::optional<int> replacing = {})
            {
                host.load (std::move (requests), replacing);
                for (int i = 0; i < 400 && host.getLoading().isNotEmpty(); ++i)
                    run (processor, 1, true);
                run (processor, 40);
            };

            load ({ request ("Late"), missing, request ("Side"), request ("Late") });
            const auto summed = side == 0 ? 1.0f : 0.0f;
            check (host.getNumSteps() == 3, "loads a chain: " + host.getError());
            check (host.getError().contains ("Gone (not installed)"), "names what it leaves out");
            check (processor.getLatencySamples() == 200, "adds up the latency");
            check (juce::exactlyEqual (processor.getTailLengthSeconds(), 3.0), "adds up the tail");
            check (outputIs (200, summed), side == 0 ? "audio goes through in order" : "the sidechain arrives in time with the audio");

            host.setBypassed (1, true);
            run (processor, 40);
            check (outputIs (200, 1), "a skipped step passes audio");
            host.setBypassed (0, true);
            run (processor, 40);
            check (outputIs (200, 1) && processor.getLatencySamples() == 200, "and keeps its latency");
            host.setBypassed (0, false);
            processor.bypass = true;
            run (processor, 40);
            check (outputIs (200, 1), "bypassed: the input, delayed");
            processor.bypass = false;

            // After two with one parameter each.
            auto* third = processor.getParameters()[3];
            check (third->getName (100) == "3: Level" && third->getName (4) == "3: L", "slots name their step: " + third->getName (100));
            third->setValue (0.5f);
            run (processor, 40);
            check (outputIs (200, 0.5f), "automation reaches the right step");

            juce::MemoryBlock state, again;
            processor.getStateInformation (state);
            {
                WrapperProcessor reopened;
                prepare (reopened);
                reopened.setStateInformation (state.getData(), static_cast<int> (state.getSize()));
                run (reopened, 40);
                check (reopened.host.getNumSteps() == 3 && reopened.host.isBypassed (1) && outputIs (200, 0.5f), "comes back with the project");
                reopened.getStateInformation (again);
                check (again == state, "and saves the same again");
            }

            auto* first = host.getPlugin (0);
            auto* last = host.getPlugin (2);
            load ({ request ("Side") }, 0);
            check (host.getNumSteps() == 3 && host.getPlugin (0) != first && host.getPlugin (2) == last && host.getTitle (0) == "Side", "replaces one step");
            check (processor.getLatencySamples() == 100 && outputIs (100, side == 0 ? 0.5f : 0.0f), "with its latency and sidechain");
            check (processor.getParameters()[1]->getName (100) == "1: Level" && third->getName (100) == "3: Level", "slots stay where they were");

            load ({ missing }, 1);
            check (host.getNumSteps() == 3 && host.getTitle (1) == "Side" && host.getError().isNotEmpty(), "a failed replacement changes nothing: " + host.getError());

            // Edit the chain by hand: Side, Side, Late, with the last at half level.
            const auto settle = [&] { for (int i = 0; i < 100; ++i) run (processor, 1, true); };
            const auto titles = [&] (PluginHost& h)
            {
                juce::StringArray names;
                for (int i = 0; i < h.getNumSteps(); ++i)
                    names.add (h.getTitle (i));
                return names.joinIntoString (" ");
            };
            const auto stateOf = [] (WrapperProcessor& p) { juce::MemoryBlock block; p.getStateInformation (block); return block; };
            last = host.getPlugin (2);
            host.move (2, 0);
            settle();
            check (titles (host) == "Late Side Side" && host.getPlugin (0) == last, "moves a step");
            check (third->getName (100) == "1: Level" && juce::exactlyEqual (third->getValue(), 0.5f), "which keeps its slot and settings");
            check (host.isBypassed (2) && ! host.isBypassed (1), "and the others whether they are skipped");
            third->setValue (0.25f);
            run (processor, 40);
            check (juce::exactlyEqual (last->getParameters()[0]->getValue(), 0.25f), "automation still reaches it");
            third->setValue (0.5f);

            host.remove (1);
            settle();
            check (titles (host) == "Late Side" && processor.getLatencySamples() == 100 && outputIs (100, 0.5f), "removes a step");
            check (third->getName (100) == "1: Level" && processor.getParameters()[1]->getName (100) == "Slot 1", "and frees only its slots");

            host.add (request ("Late"), 1);
            for (int i = 0; i < 400 && host.getLoading().isNotEmpty(); ++i)
                run (processor, 1, true);
            run (processor, 40);
            check (titles (host) == "Late Late Side" && host.getPlugin (0) == last && host.takeLoaded().value_or (PluginHost::Loaded()).step == 1 && host.getError().isEmpty(), "adds a step after another");
            check (processor.getLatencySamples() == 200 && outputIs (200, 0.5f), "and audio goes through it");
            int levels = 0;
            juce::AudioProcessorParameter* added = nullptr;
            for (int i = 1; i <= PluginHost::numSlots; ++i)
            {
                const auto name = processor.getParameters()[i]->getName (100);
                levels += name.endsWith ("Level") ? 1 : 0;
                if (name == "2: Level")
                    added = processor.getParameters()[i];
            }
            check (levels == 3 && added != nullptr && third->getName (100) == "1: Level", "with a slot of its own");
            if (added != nullptr)
                added->setValue (0.5f);
            run (processor, 40);
            check (outputIs (200, 0.25f), "that automates it");
            {
                const auto edited = stateOf (processor);
                WrapperProcessor reopened;
                prepare (reopened);
                reopened.setStateInformation (edited.getData(), static_cast<int> (edited.getSize()));
                run (reopened, 40);
                check (titles (reopened.host) == "Late Late Side" && outputIs (200, 0.25f) && stateOf (reopened) == edited, "an edited chain comes back with the project");
                check (reopened.getParameters()[added != nullptr ? added->getParameterIndex() : 1]->getName (100) == "2: Level", "on the same slots");
            }

            host.add (missing, 0);
            for (int i = 0; i < 400 && host.getLoading().isNotEmpty(); ++i)
                run (processor, 1, true);
            check (titles (host) == "Late Late Side" && host.getError().isNotEmpty(), "a failed addition changes nothing: " + host.getError());

            host.add (request ("Side"), 0);
            for (int i = 0; i < 400 && host.getLoading().isNotEmpty(); ++i)
                run (processor, 1, true);
            check (titles (host) == "Side Late Late Side" && host.getPlugin (1) == last && third->getName (100) == "2: Level", "adds a step before the first");

            host.removeAll();
            settle();
            run (processor, 40);
            check (host.getNumSteps() == 0 && processor.getLatencySamples() == 0 && outputIs (0, 1), "removes everything");
            check (third->getName (100).startsWith ("Slot ") && ! juce::ValueTree::readFromData (stateOf (processor).getData(), stateOf (processor).getSize()).getChildWithName ("Plugin").isValid(), "and saves an empty project");
            host.add (request ("Late"), 0);
            for (int i = 0; i < 400 && host.getLoading().isNotEmpty(); ++i)
                run (processor, 1, true);
            check (host.getNumSteps() == 1 && processor.getParameters()[1]->getName (100) == "Level", "then loads again from the first slot");

            // Two that use every slot, and a third that wants one.
            load ({ request ("Big"), request ("Big") });
            host.add (request ("Late"), 2);
            settle();
            const auto automation = [&] (int step) { const auto a = host.getAutomation (step); return std::pair { a.slots, a.controls }; };
            using Of = std::pair<int, int>;
            const auto nameOf = [&] (WrapperProcessor& p, int slot) { return p.getParameters()[slot]->getName (100); };
            check (automation (0) == Of { 256, 400 } && automation (2) == Of { 0, 1 } && host.getError().contains ("turn off automation"), "no slots are left: " + host.getError());
            check (! host.setAutomated (2, true) && automation (2) == Of { 0, 1 }, "so it can't be automated: " + host.getError());
            const auto full = stateOf (processor);
            // Slot 1 + n is the first plugin's control n, slot 257 + n the second's.
            check (host.setAutomated (0, false) && automation (0) == Of { 0, 400 } && automation (1) == Of { 400, 400 } && automation (2) == Of { 1, 1 }, "its slots go to the plugins that are short: " + host.getError());
            check (nameOf (processor, 1) == "Slot 1" && nameOf (processor, 257) == "2: Level" && nameOf (processor, 256) == "3: Level" && nameOf (processor, 255).startsWith ("2: "), "its last ones first, and no others move");
            processor.getParameters()[1]->setValue (0.5f);
            run (processor, 40);
            check (outputIs (100, 1), "and the DAW no longer moves it");
            processor.getParameters()[256]->setValue (0.5f);
            run (processor, 40);
            check (outputIs (100, 0.5f), "but moves the one that got a slot");
            const auto freed = stateOf (processor);
            {
                WrapperProcessor reopened;
                prepare (reopened);
                reopened.setStateInformation (freed.getData(), static_cast<int> (freed.getSize()));
                run (reopened, 40);
                check (reopened.host.getAutomation (0).slots == 0 && reopened.host.getAutomation (1).slots == 400 && nameOf (reopened, 256) == "3: Level" && stateOf (reopened) == freed, "it comes back with the project");
                check (reopened.host.setAutomated (0, true) && reopened.host.getAutomation (0).slots == 255 && reopened.host.getAutomation (1).slots == 256, "which still knows what was lent");
            }
            check (host.setAutomated (0, true) && automation (0) == Of { 255, 400 } && automation (1) == Of { 256, 400 } && automation (2) == Of { 1, 1 }, "on again, it takes back what was lent: " + host.getError());
            check (nameOf (processor, 1) == "1: Level" && nameOf (processor, 257) == "2: Level" && nameOf (processor, 256) == "3: Level", "but not a plugin's only one");
            const auto before = stateOf (processor);
            host.setAutomated (0, false);
            host.setAutomated (1, false);
            check (host.setAutomated (0, true) && host.setAutomated (1, true) && stateOf (processor) == before, "in any order, each gets its own back");
            host.setAutomated (0, false);
            const auto secondLevel = nameOf (processor, 257);
            host.remove (0);
            settle();
            check (automation (0) == Of { 400, 400 } && nameOf (processor, 257) == "1: Level" && secondLevel == "2: Level", "a removed plugin's are kept by who has them");
            load ({ request ("Big"), request ("Big") });
            host.remove (0);
            settle();
            check (automation (0) == Of { 400, 400 } && nameOf (processor, 257) == "Level" && host.getError().contains ("Big (144)"), "removing one gives its slots to one that is short: " + host.getError());
            processor.setStateInformation (freed.getData(), static_cast<int> (freed.getSize()));
            run (processor, 40);
            host.setAutomated (0, true);
            auto* kept = host.getPlugin (0);
            processor.setStateInformation (freed.getData(), static_cast<int> (freed.getSize()));
            check (host.getPlugin (0) == kept && automation (0) == Of { 0, 400 } && nameOf (processor, 1) == "Slot 1", "undo brings it back");
            load ({ request ("Side") }, 0);
            check (automation (0) == Of { 0, 1 } && nameOf (processor, 1) == "Slot 1", "a replacement stays off");
            check (host.setAutomated (0, true) && automation (0) == Of { 1, 1 } && nameOf (processor, 1) == "1: Level", "until it is turned on");

            // A chain saved when there were 128 slots: two that shared them all.
            load ({ request ("Big"), request ("Big") });
            auto smaller = juce::ValueTree::readFromData (stateOf (processor).getData(), stateOf (processor).getSize());
            for (int i = 0, step = 0; i < smaller.getNumChildren(); ++i)
                if (auto child = smaller.getChild (i); child.hasType ("Plugin"))
                    {
                    child.removeProperty ("links", nullptr);
                    child.setProperty ("firstSlot", 64 * step++, nullptr).setProperty ("slots", 64, nullptr);
                }
            juce::MemoryBlock from128;
            { juce::MemoryOutputStream stream (from128, false); smaller.writeToStream (stream); }
            {
                WrapperProcessor reopened;
                prepare (reopened);
                reopened.setStateInformation (from128.getData(), static_cast<int> (from128.getSize()));
                run (reopened, 40);
                check (nameOf (reopened, 64).startsWith ("1: ") && nameOf (reopened, 65) == "2: Level" && nameOf (reopened, 129) == "Slot 129",
                       "a chain from when there were 128 slots keeps its own");
                check (reopened.host.setAutomated (1, false) && reopened.host.setAutomated (1, true) && reopened.host.getAutomation (1).slots > 64 && nameOf (reopened, 64).startsWith ("1: ") && nameOf (reopened, 65) == "2: Level",
                       "and can have more, without moving those");
            }

            // One step is no longer installed.
            auto tree = juce::ValueTree::readFromData (state.getData(), state.getSize());
            tree.getChild (0).setProperty ("id", "/nowhere", nullptr);
            juce::MemoryBlock broken;
            { juce::MemoryOutputStream stream (broken, false); tree.writeToStream (stream); }
            processor.setStateInformation (broken.getData(), static_cast<int> (broken.getSize()));
            run (processor, 40);
            check (host.getNumSteps() == 3 && host.getPlugin (0) == nullptr && outputIs (100, 0.5f), "a missing step passes audio: " + host.getError());
            processor.getStateInformation (again);
            check (again == broken, "and its settings are kept");

            // A project saved before chains: one plugin that doesn't say which slots it has.
            while (tree.getNumChildren() > 1)
                tree.removeChild (0, nullptr);
            for (auto* property : { "bypass", "links", "automated" })
                tree.getChild (0).removeProperty (property, nullptr);
            juce::MemoryBlock old;
            { juce::MemoryOutputStream stream (old, false); tree.writeToStream (stream); }
            processor.setStateInformation (old.getData(), static_cast<int> (old.getSize()));
            run (processor, 40);
            check (host.getNumSteps() == 1 && processor.getParameters()[1]->getName (100) == "Level" && outputIs (100, 0.5f), "opens a project from before chains");

            // Hosts may restore from another thread, and save again before that is done.
            std::thread ([&]
            {
                processor.setStateInformation (state.getData(), static_cast<int> (state.getSize()));
                processor.getStateInformation (again);
            }).join();
            check (again == state, "saving before a restore is done loses nothing");
            pump (100);
            check (host.getNumSteps() == 3, "and it is done later");
        }
    std::cout << (failures == 0 ? "PASSED" : "FAILED") << std::endl;
    return failures == 0 ? 0 : 1;
}
}

int main (int argc, char* argv[])
{
    const juce::ScopedJuceInitialiser_GUI juce;
    if (argc < 2)
    {
        std::cerr << "usage: WrapperCheck question [window.png]\n";
        return 2;
    }

    if (juce::String (argv[1]) == "--chain")
        return testChains();

    if (juce::String (argv[1]) == "--host")
    {
        if (argc < 4)
            return 2;
        return testHosting ({ argv[2], juce::String::fromUTF8 (argv[3]), argc > 4 ? juce::String::fromUTF8 (argv[4]) : juce::String() });
    }

    WrapperProcessor processor;
    processor.question = juce::String::fromUTF8 (argv[1]);
    std::unique_ptr<juce::AudioProcessorEditor> editor (processor.createEditor());

    const auto waitFor = [&] (int seconds, auto condition)
    {
        const auto end = juce::Time::getMillisecondCounter() + static_cast<juce::uint32> (seconds * 1000);
        while (! condition (processor.connection.getState()) && juce::Time::getMillisecondCounter() < end)
            juce::MessageManager::getInstance()->runDispatchLoopUntil (20);
        juce::MessageManager::getInstance()->runDispatchLoopUntil (50); // let the window catch up
        return condition (processor.connection.getState());
    };

    bool ok = waitFor (5, [] (const auto& s) { return s.link == AppConnection::Link::ready; });
    if (ok)
    {
        processor.connection.ask (processor.question);
        ok = waitFor (90, [] (const auto& s) { return ! s.running; });
    }

    const auto state = processor.connection.getState();
    if (state.link != AppConnection::Link::ready)
        std::cout << "not connected\n";
    for (auto& line : { state.chain, state.note, state.error })
        if (line.isNotEmpty())
            std::cout << line << "\n";
    for (auto& item : state.items)
        std::cout << "- " << item.name << " (" << item.vendor << ")" << (item.load.empty() ? " [" + item.blocked + "]" : " <" + item.load[0].format + " " + item.load[0].id + ">")
                  << (item.reason.isEmpty() ? "" : ": ") << item.reason << "\n";

    if (argc > 2)
    {
        const auto target = juce::File::getCurrentWorkingDirectory().getChildFile (juce::String::fromUTF8 (argv[2]));
        const auto draw = [&] (const juce::String& suffix)
        {
            const auto file = target.getSiblingFile (target.getFileNameWithoutExtension() + suffix + ".png");
            file.deleteFile();
            juce::FileOutputStream stream (file);
            juce::PNGImageFormat().writeImageToStream (editor->createComponentSnapshot (editor->getLocalBounds(), true, 2.0f), stream);
        };
        draw ({});

        // Load the first result, or the whole chain, then start to replace a plugin with the second.
        auto& window = dynamic_cast<WrapperEditor&> (*editor);
        if (state.chain.isNotEmpty())
            window.chooseChain();
        else
            window.choose (0);
        for (int i = 0; i < 1200 && (processor.host.getNumSteps() == 0 || processor.host.getLoading().isNotEmpty()) && processor.host.getError().isEmpty(); ++i)
            pump (50);
        pump (500);
        juce::StringArray titles;
        for (int i = 0; i < processor.host.getNumSteps(); ++i)
            titles.add (processor.host.getTitle (i));
        std::cout << "loaded: " << titles.joinIntoString (" > ") << " " << processor.host.getError() << " window "
                  << editor->getWidth() << "x" << editor->getHeight() << std::endl;
        draw ("-loaded");
        window.showView (WrapperEditor::View::plugin);
        pump (100);
        draw ("-plugin");
        window.showView (WrapperEditor::View::ask);
        window.choose (1);
        pump (100);
        const auto count = processor.host.getNumSteps();
        if (count > 2)
        {
            window.setSize (380, 420);
            const auto second = processor.host.getTitle (1), third = processor.host.getTitle (2);
            draw ("-place");
            ok = click (window, "Cancel") && processor.view == WrapperEditor::View::ask && ok;
            window.chooseChain();
            pump (100);
            draw ("-replace-all");
            ok = click (window, "Cancel") && processor.host.getNumSteps() == count && ok;
            window.choose (0);
            ok = click (window, "Add after " + second) && ok;
            for (int i = 0; i < 200 && processor.host.getLoading().isNotEmpty(); ++i)
                pump (50);
            ok = processor.host.getNumSteps() == count + 1 && processor.host.getTitle (2) == state.items[0].name && processor.step == 2
                 && processor.view == (processor.host.getError().isEmpty() ? WrapperEditor::View::plugin : WrapperEditor::View::chain) && ok;
            std::cout << "added: " << processor.host.getTitle (2) << " " << processor.host.getError() << std::endl;
            draw ("-added");
            ok = click (window, "Chain") && processor.host.remove (2) && ok;
            pump (400);
            ok = click (window, "Chain") && click (window, "Move " + third + " earlier") && processor.host.getTitle (1) == third && ok;
            ok = click (window, "Bypass " + third) && processor.host.isBypassed (1) && ok;
            const auto slots = processor.host.getAutomation (1).slots;
            ok = slots > 0 && click (window, "Automate " + third) && processor.host.getAutomation (1).slots == 0 && ok;
            draw ("-automation-off");
            ok = click (window, "Automate " + third) && processor.host.getAutomation (1).slots >= slots && ok;
            ok = click (window, "Remove " + second) && processor.host.getNumSteps() == count && ok;
            draw ("-remove");
            ok = click (window, "Remove") && processor.host.getNumSteps() == count - 1 && ok;
            draw ("-removed");
            ok = click (window, "Remove all") && processor.host.getNumSteps() == count - 1 && ok;
            draw ("-remove-all");

            // Return must work whenever Ask is back. Only a real window has a keyboard focus.
            window.addToDesktop (0);
            window.setVisible (true);
            QuestionField* field = nullptr;
            for (auto* child : window.getChildren())
                if (auto* found = dynamic_cast<QuestionField*> (child))
                    field = found;
            const auto focused = [&] (const juce::String& when)
            {
                if (! field->hasFocus())
                    std::cout << "the question field has no focus after " << when << std::endl;
                return field->hasFocus();
            };
            ok = click (window, "Ask") && focused ("the Ask tab") && ok;
            window.choose (0);
            ok = click (window, "Cancel") && focused ("Cancel") && ok;
            ok = click (window, "Chain") && ! field->hasFocus() && click (window, "Remove all") && ok;
            ok = click (window, "Remove all") && processor.host.getNumSteps() == 0 && focused ("Remove all") && ok;
            window.removeFromDesktop();
            draw ("-empty");
            std::cout << "editing by hand: " << (ok ? "ok" : "FAILED") << std::endl;
        }
    }

    // Emptying the field forgets the answer, even one still on its way. Only with a chain, which asks no model.
    if (ok && state.chain.isNotEmpty())
    {
        const auto isEmpty = [] (const auto& s) { return ! s.running && s.items.empty() && s.question.isEmpty() && s.link == AppConnection::Link::ready; };
        processor.connection.clear();
        ok = isEmpty (processor.connection.getState());
        processor.connection.ask (processor.question);
        processor.connection.clear();
        pump (1000);
        ok = ok && isEmpty (processor.connection.getState());
        processor.connection.ask (processor.question);
        ok = waitFor (5, [] (const auto& s) { return s.answered && ! s.items.empty(); }) && ok;
        std::cout << "clearing: " << (ok ? "ok" : "FAILED") << std::endl;
    }
    return ok && state.error.isEmpty() ? 0 : 1;
}
