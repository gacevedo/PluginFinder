// Runs the plugin's own code without a DAW.
//   WrapperCheck "vocal chain" [window.png]   asks the running app; also loads the first result and draws the windows
//   WrapperCheck --host AU aumf,FQ4p,FabF     loads a plugin and tests audio, state, bypass and swapping
#include "WrapperEditor.h"
#include <iostream>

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
        processor.setBusesLayout ({ { set }, { set } });
        processor.setRateAndBufferSizeDetails (48000, 512);
        processor.prepareToPlay (48000, 512);
        Audio audio { processor };
        audio.run (50);
        check (juce::exactlyEqual (audio.difference (tested, 0), 0.0f), "empty: audio is untouched");

        processor.host.load ("Test", { { "AU", "aufx,Zzzz,Zzzz", "" }, choice }); // the first can't work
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
            reopened.setBusesLayout ({ { set }, { set } });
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

        processor.host.load ("Broken", { { "VST3", "/nowhere.vst3", "x" } });
        audio.run (40, true);
        check (processor.host.getPlugin() == plugin && processor.host.getError().isNotEmpty(), "a failed load keeps it: " + processor.host.getError());

        processor.host.load ("Again", { choice });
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
}

int main (int argc, char* argv[])
{
    const juce::ScopedJuceInitialiser_GUI juce;
    if (argc < 2)
    {
        std::cerr << "usage: WrapperCheck question [window.png]\n";
        return 2;
    }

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

        // Load the first result, then start to replace it with the second.
        auto& window = dynamic_cast<WrapperEditor&> (*editor);
        window.choose (0);
        for (int i = 0; i < 200 && processor.host.getPlugin() == nullptr && processor.host.getError().isEmpty(); ++i)
            pump (50);
        std::cout << "loaded: " << processor.host.getTitle() << " " << processor.host.getError() << " window "
                  << editor->getWidth() << "x" << editor->getHeight() << std::endl;
        draw ("-loaded");
        processor.showsResults = true;
        editor.reset();
        editor.reset (processor.createEditor());
        dynamic_cast<WrapperEditor&> (*editor).choose (1);
        pump (100);
        draw ("-replace");
    }
    return ok && state.error.isEmpty() ? 0 : 1;
}
