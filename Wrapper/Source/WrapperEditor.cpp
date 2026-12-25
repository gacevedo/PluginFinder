#include "WrapperEditor.h"
#include "AppLauncher.h"

namespace
{
const juce::Colour background { 0xff1e1f22 }, card { 0xff2a2c30 }, text { 0xfff0f0f2 }, dim { 0xffa3a6ad }, accent { 0xff6ea8fe };
constexpr int margin = 12, padding = 10, barHeight = 34;

juce::FontOptions font (float size, bool bold = false)
{
    return juce::FontOptions (size, bold ? juce::Font::bold : juce::Font::plain);
}
}

WrapperEditor::WrapperEditor (WrapperProcessor& p)
    : AudioProcessorEditor (p), wrapper (p), bypassAttachment (p.bypass, bypassButton)
{
    field.setPlaceholder (juce::String::fromUTF8 ("compress vocal with vintage color…"));
    field.setText (wrapper.question);
    field.onTextChange = [this] { wrapper.question = field.getText(); };
    field.onReturnKey = [this] { returnPressed(); };
    field.onEscapeKey = [this] { wrapper.connection.cancel(); };
    field.onArrowKey = [this] (int step)
    {
        results.select (results.getSelection() + step);
        const auto row = results.getRowBounds (results.getSelection());
        const auto top = viewport.getViewPositionY();
        viewport.setViewPosition (0, juce::jlimit (juce::jmax (0, row.getBottom() - viewport.getViewHeight()), juce::jmax (0, row.getY()), top));
    };

    askButton.onClick = [this] { askOrStop(); };
    openButton.onClick = [this] { openApp(); };
    viewButton.onClick = [this] { showView (showsPlugin()); };
    replaceButton.onClick = [this] { if (auto item = std::exchange (replacement, {})) load (*item); };
    keepButton.onClick = [this] { replacement.reset(); refresh(); };
    results.onChoose = [this] (int index) { choose (index); };

    status.setColour (juce::Label::textColourId, dim);
    status.setFont (juce::Font (font (13.0f)));
    status.setMinimumHorizontalScale (1.0f);
    pluginName.setColour (juce::Label::textColourId, text);
    pluginName.setFont (juce::Font (font (14.0f, true)));

    viewport.setViewedComponent (&results, false);
    viewport.setScrollBarsShown (true, false);

    for (auto* component : std::initializer_list<juce::Component*> { &field, &askButton, &status, &viewport })
        addAndMakeVisible (component);
    for (auto* component : std::initializer_list<juce::Component*> { &openButton, &viewButton, &pluginName, &bypassButton,
                                                                      &replaceButton, &keepButton })
        addChildComponent (component);

    wrapper.connection.addChangeListener (this);
    wrapper.host.addListener (this);
    wrapper.connection.start();
    showView (wrapper.showsResults);
}

WrapperEditor::~WrapperEditor()
{
    wrapper.host.removeListener (this);
    wrapper.connection.removeChangeListener (this);
    closePluginWindow();
}

//==============================================================================
void WrapperEditor::askOrStop()
{
    replacement.reset();
    if (wrapper.connection.getState().running)
        wrapper.connection.cancel();
    else
        wrapper.connection.ask (field.getText());
}

/** Asks a new question; once it is answered, loads the selected result, like the app's panel. */
void WrapperEditor::returnPressed()
{
    const auto state = wrapper.connection.getState();
    if (state.running)
        return;
    if (state.answered && ! state.items.empty() && field.getText().trim() == state.question)
        choose (results.getSelection());
    else
        askOrStop();
}

void WrapperEditor::openApp()
{
    if (openPluginFinderApp())
        wrapper.connection.retry();
    else
        status.setText ("PluginFinder isn't installed on this Mac.", juce::dontSendNotification);
}

void WrapperEditor::choose (int index)
{
    const auto items = wrapper.connection.getState().items;
    if (! juce::isPositiveAndBelow (index, static_cast<int> (items.size())) || wrapper.host.getLoading().isNotEmpty())
        return;

    const auto& item = items[static_cast<size_t> (index)];
    if (item.load.empty())
        return;
    if (wrapper.host.getTitle().isEmpty())
        return load (item);
    replacement = item;
    refresh();
}

void WrapperEditor::load (const AppConnection::Item& item) { wrapper.host.load (item.name, item.load); }

void WrapperEditor::hostedPluginChanged()
{
    const auto& host = wrapper.host;
    const auto justLoaded = host.getPlugin() != nullptr && host.getLoading().isEmpty() && host.getError().isEmpty() && ! showsPlugin();
    if (justLoaded)
        showView (false);
    else
        refresh();
}

//==============================================================================
void WrapperEditor::closePluginWindow()
{
    if (pluginWindow == nullptr)
        return;
    pluginWindow->removeComponentListener (this);
    pluginWindow.reset();
}

void WrapperEditor::showView (bool showResults)
{
    closePluginWindow();
    if (auto* plugin = wrapper.host.getPlugin(); plugin != nullptr && ! showResults)
    {
        pluginWindow.reset (plugin->hasEditor() ? plugin->createEditorAndMakeActive() : nullptr);
        if (pluginWindow == nullptr)
            pluginWindow = std::make_unique<juce::GenericAudioProcessorEditor> (*plugin);
    }
    wrapper.showsResults = pluginWindow == nullptr;

    {
        // Sizes ourselves, so our own resized() must not write the size back meanwhile.
        const juce::ScopedValueSetter<bool> guard (resizing, true);
        if (pluginWindow != nullptr)
        {
            addAndMakeVisible (*pluginWindow);
            pluginWindow->setTopLeftPosition (0, barHeight);
            pluginWindow->addComponentListener (this);
            setResizable (pluginWindow->isResizable(), false);
            setResizeLimits (200, barHeight + 50, 8000, 8000);
            setSize (juce::jmax (320, pluginWindow->getWidth()), pluginWindow->getHeight() + barHeight);
        }
        else
        {
            const auto size = wrapper.resultsSize;
            setResizable (true, true);
            setResizeLimits (380, 260, 900, 1000);
            setSize (size.x, size.y);
        }
    }
    refresh();
}

/** The plugin resized its own window: follow it. */
void WrapperEditor::componentMovedOrResized (juce::Component&, bool, bool wasResized)
{
    if (! wasResized || resizing || pluginWindow == nullptr)
        return;
    const juce::ScopedValueSetter<bool> guard (resizing, true);
    setSize (juce::jmax (320, pluginWindow->getWidth()), pluginWindow->getHeight() + barHeight);
}

void WrapperEditor::refresh()
{
    using Link = AppConnection::Link;
    const auto state = wrapper.connection.getState();
    const auto& host = wrapper.host;
    const auto loading = host.getLoading();

    juce::String line;
    if (replacement.has_value())               line = "Replace " + host.getTitle() + " with " + replacement->name + "? Its settings are lost, and its automation will move the new controls.";
    else if (loading.isNotEmpty())             line = "Loading " + loading + juce::String::fromUTF8 ("…");
    else if (host.getError().isNotEmpty())     line = host.getError();
    else if (state.link == Link::connecting)   line = juce::String::fromUTF8 ("Connecting to PluginFinder…");
    else if (state.link == Link::notRunning)   line = "PluginFinder isn't running.";
    else if (state.link == Link::updateApp)    line = "Update the PluginFinder app to use this plugin.";
    else if (state.link == Link::updatePlugin) line = "Update this plugin to use it with your PluginFinder app.";
    else if (state.running)                    line = state.status.isNotEmpty() ? state.status : juce::String::fromUTF8 ("Asking…");
    else if (state.error.isNotEmpty())         line = state.error;
    else if (state.note.isNotEmpty())          line = state.note;
    else if (state.answered && state.items.empty()) line = "Nothing installed fits. Try describing the sound differently.";
    else if (state.chain.isNotEmpty())         line = state.chain + ", first to last. Double-click a step to load it.";
    else if (state.answered)                   line = "Double-click a plugin to load it here.";
    else                                       line = juce::String::fromUTF8 ("Describe a problem or a goal, then press ↩.");
    status.setText (line, juce::dontSendNotification);

    const auto plugin = showsPlugin(), chosen = host.getTitle().isNotEmpty(), asking = replacement.has_value();
    for (auto* component : std::initializer_list<juce::Component*> { &field, &askButton, &status, &viewport })
        component->setVisible (! plugin);
    askButton.setButtonText (state.running ? "Stop" : "Ask");
    askButton.setEnabled (state.link == Link::ready);
    openButton.setVisible (! plugin && ! asking && state.link == Link::notRunning);
    replaceButton.setVisible (! plugin && asking);
    keepButton.setVisible (! plugin && asking);

    viewButton.setVisible (chosen);
    viewButton.setEnabled (host.getPlugin() != nullptr && loading.isEmpty());
    viewButton.setButtonText (plugin ? "Results" : "Show plugin");
    pluginName.setVisible (chosen);
    pluginName.setText (host.getTitle() + (host.getPlugin() == nullptr ? " (not loaded)" : ""), juce::dontSendNotification);
    bypassButton.setVisible (host.getPlugin() != nullptr);

    results.show (state.items);
    resized();
    repaint();
}

void WrapperEditor::paint (juce::Graphics& g)
{
    g.fillAll (background);
    if (viewButton.isVisible())
    {
        g.setColour (card);
        g.fillRect (getLocalBounds().removeFromTop (barHeight));
    }
}

void WrapperEditor::resized()
{
    auto area = getLocalBounds();
    if (viewButton.isVisible())
    {
        auto bar = area.removeFromTop (barHeight).reduced (6, 4);
        viewButton.setBounds (bar.removeFromLeft (96));
        bypassButton.setBounds (bar.removeFromRight (84));
        pluginName.setBounds (bar);
    }

    if (pluginWindow != nullptr)
    {
        if (! resizing && pluginWindow->isResizable())
        {
            const juce::ScopedValueSetter<bool> guard (resizing, true);
            pluginWindow->setSize (area.getWidth(), area.getHeight());
        }
        return;
    }
    if (! resizing && ! getBounds().isEmpty())
        wrapper.resultsSize = { getWidth(), getHeight() };

    area.reduce (margin, margin);
    auto top = area.removeFromTop (36);
    askButton.setBounds (top.removeFromRight (72));
    top.removeFromRight (8);
    field.setBounds (top.withSizeKeepingCentre (top.getWidth(), 28));
    area.removeFromTop (6);

    auto line = area.removeFromTop (34);
    if (openButton.isVisible())
        openButton.setBounds (line.removeFromRight (150).reduced (0, 3));
    if (replaceButton.isVisible())
    {
        keepButton.setBounds (line.removeFromRight (70).reduced (0, 3));
        line.removeFromRight (6);
        replaceButton.setBounds (line.removeFromRight (76).reduced (0, 3));
    }
    status.setBounds (line);
    area.removeFromTop (6);
    viewport.setBounds (area);
    results.layOut (viewport.getMaximumVisibleWidth());
}

//==============================================================================
void WrapperEditor::Results::show (const std::vector<AppConnection::Item>& newItems)
{
    const auto sameList = newItems.size() >= items.size()
        && std::equal (items.begin(), items.end(), newItems.begin(), [] (auto& a, auto& b) { return a.name == b.name && a.vendor == b.vendor; });
    items = newItems;
    if (! sameList) // a new answer, not more of the one that is streaming
        selection = 0;
}

void WrapperEditor::Results::layOut (int width)
{
    rows.clear();
    int y = 0;
    for (auto& item : items)
    {
        juce::AttributedString line;
        line.setLineSpacing (2.0f);
        const auto loadable = ! item.load.empty();
        const auto add = [&line] (const juce::String& words, float size, juce::Colour colour, bool bold = false)
        {
            line.append (words, juce::Font (font (size, bold)), colour);
        };
        add (item.name, 15.0f, loadable ? text : dim, true);
        add ("  " + item.vendor, 13.0f, dim);
        add ("   " + (loadable ? item.formats.joinIntoString (" ") : item.blocked), 11.0f, dim);
        if (item.reason.isNotEmpty())
            add ("\n" + item.reason, 13.0f, loadable ? text : dim);
        if (item.settings.isNotEmpty())
            add ("\nAim for: " + item.settings, 13.0f, accent);

        Row row;
        row.text.createLayout (line, static_cast<float> (juce::jmax (50, width - 2 * padding)));
        row.y = y;
        row.height = juce::roundToInt (std::ceil (row.text.getHeight())) + 2 * padding;
        row.loadable = loadable;
        y += row.height + 6;
        rows.push_back (std::move (row));
    }
    setSize (width, y);
    repaint();
}

void WrapperEditor::Results::select (int index)
{
    selection = juce::jlimit (0, juce::jmax (0, static_cast<int> (rows.size()) - 1), index);
    repaint();
}

juce::Rectangle<int> WrapperEditor::Results::getRowBounds (int index) const
{
    if (! juce::isPositiveAndBelow (index, static_cast<int> (rows.size())))
        return {};
    const auto& row = rows[static_cast<size_t> (index)];
    return { 0, row.y, getWidth(), row.height };
}

int WrapperEditor::Results::rowAt (int y) const
{
    for (size_t i = 0; i < rows.size(); ++i)
        if (y >= rows[i].y && y < rows[i].y + rows[i].height)
            return static_cast<int> (i);
    return -1;
}

void WrapperEditor::Results::mouseDown (const juce::MouseEvent& event)
{
    if (const auto row = rowAt (event.y); row >= 0)
        select (row);
}

void WrapperEditor::Results::mouseDoubleClick (const juce::MouseEvent& event)
{
    if (const auto row = rowAt (event.y); row >= 0 && onChoose != nullptr)
        onChoose (row);
}

void WrapperEditor::Results::paint (juce::Graphics& g)
{
    for (size_t i = 0; i < rows.size(); ++i)
    {
        const auto& row = rows[i];
        const auto box = getRowBounds (static_cast<int> (i));
        g.setColour (row.loadable ? card : card.withAlpha (0.45f));
        g.fillRoundedRectangle (box.toFloat(), 6.0f);
        if (static_cast<int> (i) == selection)
        {
            g.setColour (accent.withAlpha (0.7f));
            g.drawRoundedRectangle (box.toFloat().reduced (0.5f), 6.0f, 1.0f);
        }
        row.text.draw (g, box.reduced (padding).toFloat());
    }
}
