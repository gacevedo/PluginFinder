#include "WrapperEditor.h"
#include "AppLauncher.h"

namespace
{
const juce::Colour background { 0xff1e1f22 }, card { 0xff2a2c30 }, text { 0xfff0f0f2 }, dim { 0xffa3a6ad }, accent { 0xff6ea8fe };
constexpr int margin = 12, padding = 10;

juce::FontOptions font (float size, bool bold = false)
{
    return juce::FontOptions (size, bold ? juce::Font::bold : juce::Font::plain);
}
}

WrapperEditor::WrapperEditor (WrapperProcessor& p) : AudioProcessorEditor (p), wrapper (p)
{
    field.setPlaceholder (juce::String::fromUTF8 ("compress vocal with vintage color…"));
    field.setText (wrapper.question);
    field.onTextChange = [this] { wrapper.question = field.getText(); };
    field.onReturnKey = [this] { if (! wrapper.connection.getState().running) askOrStop(); };
    field.onEscapeKey = [this] { wrapper.connection.cancel(); };

    askButton.onClick = [this] { askOrStop(); };
    openButton.onClick = [this] { openApp(); };
    status.setColour (juce::Label::textColourId, dim);
    status.setFont (juce::Font (font (13.0f)));
    status.setMinimumHorizontalScale (1.0f);

    viewport.setViewedComponent (&results, false);
    viewport.setScrollBarsShown (true, false);

    addAndMakeVisible (field);
    addAndMakeVisible (askButton);
    addAndMakeVisible (status);
    addAndMakeVisible (viewport);
    addChildComponent (openButton);

    setResizable (true, true);
    setResizeLimits (380, 260, 900, 1000);
    setSize (480, 420);

    wrapper.connection.addChangeListener (this);
    wrapper.connection.start();
    refresh();
}

WrapperEditor::~WrapperEditor() { wrapper.connection.removeChangeListener (this); }

void WrapperEditor::askOrStop()
{
    if (wrapper.connection.getState().running)
        wrapper.connection.cancel();
    else
        wrapper.connection.ask (field.getText());
}

void WrapperEditor::openApp()
{
    if (openPluginFinderApp())
        wrapper.connection.retry();
    else
        status.setText ("PluginFinder isn't installed on this Mac.", juce::dontSendNotification);
}

void WrapperEditor::refresh()
{
    using Link = AppConnection::Link;
    const auto state = wrapper.connection.getState();

    juce::String line;
    if (state.link == Link::connecting)        line = juce::String::fromUTF8 ("Connecting to PluginFinder…");
    else if (state.link == Link::notRunning)   line = "PluginFinder isn't running.";
    else if (state.link == Link::updateApp)    line = "Update the PluginFinder app to use this plugin.";
    else if (state.link == Link::updatePlugin) line = "Update this plugin to use it with your PluginFinder app.";
    else if (state.running)                    line = state.status.isNotEmpty() ? state.status : juce::String::fromUTF8 ("Asking…");
    else if (state.error.isNotEmpty())         line = state.error;
    else if (state.note.isNotEmpty())          line = state.note;
    else if (state.chain.isNotEmpty())         line = state.chain + ", first to last";
    else if (state.answered && state.items.empty()) line = "Nothing installed fits. Try describing the sound differently.";
    else if (! state.answered)                 line = juce::String::fromUTF8 ("Describe a problem or a goal, then press ↩.");
    status.setText (line, juce::dontSendNotification);

    askButton.setButtonText (state.running ? "Stop" : "Ask");
    askButton.setEnabled (state.link == Link::ready);
    if (openButton.isVisible() != (state.link == Link::notRunning))
    {
        openButton.setVisible (state.link == Link::notRunning);
        resized();
    }
    results.show (state);
    results.layOut (viewport.getMaximumVisibleWidth());
}

void WrapperEditor::paint (juce::Graphics& g) { g.fillAll (background); }

void WrapperEditor::resized()
{
    auto area = getLocalBounds().reduced (margin);
    auto top = area.removeFromTop (36);
    askButton.setBounds (top.removeFromRight (72));
    top.removeFromRight (8);
    field.setBounds (top.withSizeKeepingCentre (top.getWidth(), 28));
    area.removeFromTop (6);

    auto line = area.removeFromTop (34);
    if (openButton.isVisible())
        openButton.setBounds (line.removeFromRight (150).reduced (0, 3));
    status.setBounds (line);
    area.removeFromTop (6);
    viewport.setBounds (area);
    results.layOut (viewport.getMaximumVisibleWidth());
}

void WrapperEditor::Results::show (const AppConnection::State& newState) { state = newState; }

void WrapperEditor::Results::layOut (int width)
{
    rows.clear();
    int y = 0;
    for (auto& item : state.items)
    {
        juce::AttributedString line;
        line.setLineSpacing (2.0f);
        const auto add = [&line] (const juce::String& words, float size, juce::Colour colour, bool bold = false)
        {
            line.append (words, juce::Font (font (size, bold)), colour);
        };
        add (item.name, 15.0f, text, true);
        add ("  " + item.vendor, 13.0f, dim);
        add ("   " + (item.installed ? item.formats.joinIntoString (" ") : juce::String ("not installed")), 11.0f, dim);
        if (item.reason.isNotEmpty())
            add ("\n" + item.reason, 13.0f, text);
        if (item.settings.isNotEmpty())
            add ("\nAim for: " + item.settings, 13.0f, accent);

        Row row;
        row.text.createLayout (line, static_cast<float> (juce::jmax (50, width - 2 * padding)));
        row.y = y;
        row.height = juce::roundToInt (std::ceil (row.text.getHeight())) + 2 * padding;
        row.installed = item.installed;
        y += row.height + 6;
        rows.push_back (std::move (row));
    }
    setSize (width, y);
    repaint();
}

void WrapperEditor::Results::paint (juce::Graphics& g)
{
    for (auto& row : rows)
    {
        const juce::Rectangle<int> box (0, row.y, getWidth(), row.height);
        g.setColour (row.installed ? card : card.withAlpha (0.45f));
        g.fillRoundedRectangle (box.toFloat(), 6.0f);
        row.text.draw (g, box.reduced (padding).toFloat());
    }
}
