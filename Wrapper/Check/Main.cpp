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
/** A plugin that is easy to predict: "Late" delays by 100 samples, "Side" adds its sidechain, both times a level. */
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

/** Like VST3 for the host: any path that exists holds both plugins. */
class TestFormat : public juce::AudioPluginFormat
{
public:
    juce::String getName() const override { return "Test"; }
    void findAllTypesForFile (juce::OwnedArray<juce::PluginDescription>& found, const juce::String& file) override
    {
        for (auto* name : { "Late", "Side" })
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
    check (PluginHost::shareSlots ({ 500 }) == Shares { 128 } && PluginHost::shareSlots ({ 3 }) == Shares { 128 }, "one plugin has them all");
    check (PluginHost::shareSlots ({ 500, 8, 500 }) == Shares { 60, 8, 60 }, "a small plugin gets what it needs, large ones the rest");
    check (PluginHost::shareSlots ({ 10, 20 }) == Shares { 59, 69 }, "spare ones are shared out");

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

            // The first slot of the third step, after two with one parameter each and a third of the spare ones.
            const auto shares = PluginHost::shareSlots ({ 1, 1, 1 });
            auto* third = processor.getParameters()[1 + shares[0] + shares[1]];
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
            for (auto* property : { "bypass", "firstSlot", "slots" })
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
        processor.showsResults = true;
        editor.reset();
        editor.reset (processor.createEditor());
        dynamic_cast<WrapperEditor&> (*editor).choose (1);
        pump (100);
        draw ("-replace");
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
