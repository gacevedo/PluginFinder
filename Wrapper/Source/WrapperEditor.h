#pragma once

#include <juce_gui_basics/juce_gui_basics.h>
#include "QuestionField.h"
#include "WrapperProcessor.h"

/** The question field and the app's answer. */
class WrapperEditor : public juce::AudioProcessorEditor, private juce::ChangeListener
{
public:
    explicit WrapperEditor (WrapperProcessor&);
    ~WrapperEditor() override;

    void paint (juce::Graphics&) override;
    void resized() override;

private:
    /** The answer's rows, as tall as their text needs. */
    class Results : public juce::Component
    {
    public:
        void show (const AppConnection::State&);
        void layOut (int width);
        void paint (juce::Graphics&) override;

    private:
        struct Row { juce::TextLayout text; int y = 0, height = 0; bool installed = true; };
        AppConnection::State state;
        std::vector<Row> rows;
    };

    void changeListenerCallback (juce::ChangeBroadcaster*) override { refresh(); }
    void refresh();
    void askOrStop();
    void openApp();

    WrapperProcessor& wrapper;
    QuestionField field { 1000 }; // WrapperProtocol.maxQuestionLength
    juce::TextButton askButton { "Ask" }, openButton { "Open PluginFinder" };
    juce::Label status;
    juce::Viewport viewport;
    Results results;

    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR (WrapperEditor)
};
