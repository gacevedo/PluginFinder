#pragma once

#include <juce_audio_utils/juce_audio_utils.h>
#include "ChainList.h"
#include "QuestionField.h"
#include "WrapperProcessor.h"

/** One of three views: Ask (the question field and the app's answer), Chain (what is loaded) or a loaded plugin's own
    window. The bar above them shows once something is loaded, and is the same in all three. */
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

    /** Loads a result, asking where it goes when something is loaded. */
    void choose (int index);
    /** Loads the whole answer, when it is a chain. */
    void chooseChain();
    using View = WrapperProcessor::View;
    void showView (View);
    /** Ask, ready for Return: hiding the field took its focus. */
    void backToAsk();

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
    /** The view asked for, or the nearest one there is something to show in. */
    View getView() const;
    void closePluginWindow();
    void openStep (int);
    void toggleBypass();
    void askOrStop();
    void returnPressed (bool shift);
    void questionChanged();
    void openApp();
    /** Loads it, or when something is loaded, asks in the Chain view where it goes. */
    void offer (juce::String name, std::vector<PluginHost::Request>, bool isChain);
    /** The place chosen for the plugin in `replacement`. */
    void replace (int step);
    void insert (int position);
    void loadChain();
    int getBarHeight() const;
    void refreshAsk (View);
    void refreshChain (View);
    void refreshBar (View);
    void layOutAsk (juce::Rectangle<int>);
    void layOutChain (juce::Rectangle<int>);

    WrapperProcessor& wrapper;
    QuestionField field { 1000 }; // WrapperProtocol.maxQuestionLength
    juce::TextButton askButton { "Ask" }, openButton { "Open PluginFinder" };
    juce::Label status;
    juce::Viewport viewport;
    Results results;

    // The bar
    juce::TextButton askTab { "Ask" }, chainTab { "Chain" }, bypassButton { "Bypass" };
    juce::ComboBox stepMenu;
    juce::Label pluginName; // instead of the menu when there is only one
    juce::ParameterAttachment bypassAttachment;

    // The chain
    ChainList chain;
    juce::Viewport chainViewport;
    juce::TextButton addPluginButton { "Add plugin" }, removeAllButton { "Remove all" }, cancelButton { "Cancel" };
    bool asksToRemoveAll = false;

    // Waiting for a place in the chain, or for a yes to replace all of it
    struct Replacement
    {
        juce::String name;
        std::vector<PluginHost::Request> requests;
        bool isChain = false;
    };
    std::optional<Replacement> replacement;
    juce::TextButton replaceAllButton { "Replace all" };
    juce::TextButton chainButton { "Load chain" };

    std::unique_ptr<juce::AudioProcessorEditor> pluginWindow;
    juce::TooltipWindow tooltips { this };
    bool resizing = false;

    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR (WrapperEditor)
};
