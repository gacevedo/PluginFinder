// Asks the running app a question with the plugin's own code, and can draw its window to a PNG.
//   WrapperCheck "vocal chain" [window.png]
#include "WrapperProcessor.h"
#include <iostream>

int main (int argc, char* argv[])
{
    const juce::ScopedJuceInitialiser_GUI juce;
    if (argc < 2)
    {
        std::cerr << "usage: WrapperCheck question [window.png]\n";
        return 2;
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
        std::cout << "- " << item.name << " (" << item.vendor << ")" << (item.installed ? "" : " [not installed]")
                  << (item.reason.isEmpty() ? "" : ": ") << item.reason << "\n";

    if (argc > 2)
    {
        juce::File file (juce::File::getCurrentWorkingDirectory().getChildFile (juce::String::fromUTF8 (argv[2])));
        file.deleteFile();
        juce::FileOutputStream stream (file);
        juce::PNGImageFormat().writeImageToStream (editor->createComponentSnapshot (editor->getLocalBounds(), true, 2.0f), stream);
    }
    return ok && state.error.isEmpty() ? 0 : 1;
}
