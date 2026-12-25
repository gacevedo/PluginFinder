#pragma once

#include <juce_audio_utils/juce_audio_utils.h>
#include "QuestionField.h"
#include "WrapperProcessor.h"

/** The question field and the app's answer, or a loaded plugin's own window under a slim bar. */
class WrapperEditor : public juce::AudioProcessorEditor,
                      private juce::ChangeListener,
                      private PluginHost::Listener,
                      private juce::ComponentListener
{
public:
    explicit WrapperEditor (WrapperProcessor&);
    ~WrapperEditor() override;

    void paint (juce::Graphics&) override;
    void resized() override;

    /** Loads a result, asking first when that replaces a plugin. */
    void choose (int index);
    /** Loads the whole answer, when it is a chain. */
    void chooseChain();

private:
    /** The answer's rows, as tall as their text needs. */
    class Results : public juce::Component
    {
    public:
        std::function<void (int)> onChoose;

        void show (const std::vector<AppConnection::Item>&);
        void layOut (int width);
        void select (int index);
        int getSelection() const { return selection; }
        juce::Rectangle<int> getRowBounds (int index) const;
        void paint (juce::Graphics&) override;
        void mouseDown (const juce::MouseEvent&) override;
        void mouseDoubleClick (const juce::MouseEvent&) override;

    private:
        struct Row { juce::TextLayout text; int y = 0, height = 0; bool loadable = true; };
        int rowAt (int y) const;
        std::vector<AppConnection::Item> items;
        std::vector<Row> rows;
        int selection = 0;
    };

    void changeListenerCallback (juce::ChangeBroadcaster*) override { refresh(); }
    void hostedPluginWillGo() override { closePluginWindow(); }
    void hostedPluginChanged() override;
    void componentMovedOrResized (juce::Component&, bool moved, bool resized) override;

    void refresh();
    /** Switches between the results and the plugin's window, and sizes ours to match. */
    void showView (bool results);
    void closePluginWindow();
    bool showsPlugin() const { return pluginWindow != nullptr; }
    void askOrStop();
    void returnPressed (bool shift);
    void questionChanged();
    void openApp();
    /** Loads it, or asks first when that replaces something. */
    void offer (juce::String name, std::vector<PluginHost::Request>, bool isChain);
    void replace (bool everything);
    int getBarHeight() const;
    void updateSteps();

    WrapperProcessor& wrapper;
    QuestionField field { 1000 }; // WrapperProtocol.maxQuestionLength
    juce::TextButton askButton { "Ask" }, openButton { "Open PluginFinder" };
    juce::Label status;
    juce::Viewport viewport;
    Results results;

    // The bar, shown once a plugin is chosen
    juce::TextButton viewButton;
    juce::Label pluginName;
    juce::ToggleButton bypassButton { "Bypass" };
    juce::ButtonParameterAttachment bypassAttachment;

    // Its second row, for a chain: which step's window shows
    juce::ComboBox stepMenu;
    juce::ToggleButton stepBypassButton { "Skip step" };

    // Replacing a plugin asks first
    struct Replacement
    {
        juce::String name;
        std::vector<PluginHost::Request> requests;
        bool isChain = false;
    };
    std::optional<Replacement> replacement;
    juce::TextButton replaceButton { "Replace" }, replaceAllButton { "Replace chain" }, keepButton { "Cancel" };
    juce::TextButton chainButton { "Load chain" };

    std::unique_ptr<juce::AudioProcessorEditor> pluginWindow;
    bool resizing = false;

    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR (WrapperEditor)
};
