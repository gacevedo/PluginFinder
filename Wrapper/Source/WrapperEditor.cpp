#include "WrapperEditor.h"
#include "AppLauncher.h"
#include "Theme.h"

using namespace theme;

namespace { constexpr int margin = 12, padding = 10, barHeight = 38, minWidth = 380; }

WrapperEditor::WrapperEditor (WrapperProcessor& p)
    : AudioProcessorEditor (p), wrapper (p), bypassAttachment (p.bypass, [this] (float) { refresh(); })
{
    field.setPlaceholder (juce::String::fromUTF8 ("compress vocal with vintage color…"));
    field.setText (wrapper.question);
    field.onTextChange = [this] { questionChanged(); };
    field.onReturnKey = [this] (bool shift) { returnPressed (shift); };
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
    askTab.onClick = [this] { backToAsk(); };
    chainTab.onClick = [this] { showView (View::chain); };
    bypassButton.onClick = [this] { toggleBypass(); };
    replaceAllButton.onClick = [this] { loadChain(); };
    chainButton.onClick = [this] { chooseChain(); };
    stepMenu.onChange = [this] { openStep (stepMenu.getSelectedId() - 1); };

    chain.onOpen = [this] (int step) { openStep (step); };
    chain.onBypass = [this] (int step, bool on) { wrapper.host.setBypassed (step, on); };
    chain.onAutomate = [this] (int step, bool on) { wrapper.host.setAutomated (step, on); };
    chain.onMove = [this] (int step, int to) { wrapper.host.move (step, to); };
    chain.onRemove = [this] (int step) { wrapper.host.remove (step); };
    chain.onReplace = [this] (int step) { replace (step); };
    chain.onInsert = [this] (int position) { insert (position); };
    addPluginButton.onClick = [this] { showView (View::ask); field.focus(); };
    removeAllButton.onClick = [this]
    {
        if (std::exchange (asksToRemoveAll, ! asksToRemoveAll))
            wrapper.host.removeAll();
        refresh();
    };
    cancelButton.onClick = [this]
    {
        // A plugin to place came from Ask: back to the other suggestions.
        if (replacement.has_value())
            backToAsk();
        else
            showView (View::chain);
    };
    results.onChoose = [this] (int index) { choose (index); };

    status.setColour (juce::Label::textColourId, dim);
    status.setFont (juce::Font (font (13.0f)));
    status.setMinimumHorizontalScale (1.0f);
    pluginName.setColour (juce::Label::textColourId, text);
    pluginName.setFont (juce::Font (font (14.0f, true)));

    viewport.setViewedComponent (&results, false);
    viewport.setScrollBarsShown (true, false);

    chainViewport.setViewedComponent (&chain, false);
    chainViewport.setScrollBarsShown (true, false);

    for (auto* button : { &askButton, &openButton, &askTab, &chainTab, &addPluginButton, &removeAllButton, &cancelButton,
                          &replaceAllButton, &chainButton })
        style (*button);
    style (bypassButton, bypassed);
    askTab.setConnectedEdges (juce::Button::ConnectedOnRight);
    chainTab.setConnectedEdges (juce::Button::ConnectedOnLeft);
    stepMenu.setColour (juce::ComboBox::backgroundColourId, control);
    stepMenu.setColour (juce::ComboBox::outlineColourId, juce::Colours::transparentBlack);
    stepMenu.setTitle ("Plugin");

    addAndMakeVisible (status);
    for (auto* component : std::initializer_list<juce::Component*> { &field, &askButton, &viewport, &openButton, &chainButton,
                                                                      &askTab, &chainTab, &stepMenu, &pluginName, &bypassButton,
                                                                      &chainViewport, &addPluginButton, &removeAllButton, &replaceAllButton, &cancelButton })
        addChildComponent (component);

    wrapper.connection.addChangeListener (this);
    wrapper.host.addListener (this);
    wrapper.connection.start();
    showView (wrapper.view);
}

WrapperEditor::~WrapperEditor()
{
    wrapper.host.removeListener (this);
    wrapper.connection.removeChangeListener (this);
    closePluginWindow();
}

//==============================================================================
/** Like the app's panel: emptying the field clears the answer, other edits keep it until the next question. */
void WrapperEditor::questionChanged()
{
    wrapper.question = field.getText();
    if (wrapper.question.trim().isNotEmpty())
        return;
    replacement.reset();
    wrapper.connection.clear();
    refresh();
}

void WrapperEditor::askOrStop()
{
    replacement.reset();
    wrapper.host.clearError();
    if (wrapper.connection.getState().running)
        wrapper.connection.cancel();
    else
        wrapper.connection.ask (field.getText());
}

/** Asks a new question; once it is answered, loads the selected result, or with shift the whole chain, like the app's panel. */
void WrapperEditor::returnPressed (bool shift)
{
    const auto state = wrapper.connection.getState();
    if (state.running)
        return;
    if (state.answered && ! state.items.empty() && field.getText().trim() == state.question)
    {
        if (shift && state.chain.isNotEmpty())
            chooseChain();
        else
            choose (results.getSelection());
    }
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
    if (! item.load.empty())
        offer (item.name, { { item.name, item.load, {} } }, false);
}

void WrapperEditor::chooseChain()
{
    const auto state = wrapper.connection.getState();
    if (state.running || state.chain.isEmpty() || wrapper.host.getLoading().isNotEmpty())
        return;

    // What can't be loaded goes along, so that the host names it with the rest it leaves out.
    std::vector<PluginHost::Request> requests;
    for (auto& item : state.items)
        requests.push_back ({ item.name, item.load, item.blocked });
    if (std::any_of (requests.begin(), requests.end(), [] (auto& r) { return ! r.choices.empty(); }))
        offer ("this " + state.chain.toLowerCase(), std::move (requests), true);
}

void WrapperEditor::offer (juce::String name, std::vector<PluginHost::Request> requests, bool isChain)
{
    if (wrapper.host.getNumSteps() == 0)
        return wrapper.host.load (std::move (requests));
    showView (View::chain);
    replacement = Replacement { std::move (name), std::move (requests), isChain };
    refresh();
}

void WrapperEditor::replace (int step)
{
    if (auto chosen = std::exchange (replacement, {}); chosen.has_value())
        wrapper.host.load (std::move (chosen->requests), step);
}

void WrapperEditor::insert (int position)
{
    if (auto chosen = std::exchange (replacement, {}); chosen.has_value())
        wrapper.host.add (std::move (chosen->requests.front()), position);
}

void WrapperEditor::loadChain()
{
    if (auto chosen = std::exchange (replacement, {}); chosen.has_value())
        wrapper.host.load (std::move (chosen->requests));
}

void WrapperEditor::openStep (int step)
{
    if (wrapper.host.getPlugin (step) == nullptr)
        return;
    wrapper.step = step;
    showView (View::plugin);
}

/** This plugin's while its window shows, else everything's. Turning it off while all are bypassed lets them all through. */
void WrapperEditor::toggleBypass()
{
    if (getView() == View::plugin && ! wrapper.bypass.get())
        return wrapper.host.setBypassed (wrapper.step, ! wrapper.host.isBypassed (wrapper.step));
    bypassAttachment.setValueAsCompleteGesture (wrapper.bypass.get() ? 0.0f : 1.0f);
    refresh();
}

void WrapperEditor::hostedPluginChanged()
{
    auto& host = wrapper.host;
    const auto hadField = field.isVisible();
    asksToRemoveAll = false;
    const auto loaded = host.getLoading().isEmpty() ? host.takeLoaded() : std::nullopt;
    if (loaded.has_value())
        wrapper.step = loaded->step;
    wrapper.step = juce::jlimit (0, juce::jmax (0, host.getNumSteps() - 1), wrapper.step);

    if (loaded.has_value()) // the chain also has room to say what is wrong
        showView (loaded->isChain || host.getError().isNotEmpty() ? View::chain : View::plugin);
    else if (getView() == View::plugin && pluginWindow != nullptr)
        refresh();
    else
        showView (wrapper.view);

    if (! hadField && field.isVisible()) // the last plugin was removed
        field.focusAtEnd();
}

void WrapperEditor::backToAsk()
{
    showView (View::ask);
    field.focusAtEnd();
}

//==============================================================================
void WrapperEditor::closePluginWindow()
{
    if (pluginWindow == nullptr)
        return;
    pluginWindow->removeComponentListener (this);
    pluginWindow.reset();
}

int WrapperEditor::getBarHeight() const { return wrapper.host.getNumSteps() > 0 ? barHeight : 0; }

WrapperEditor::View WrapperEditor::getView() const
{
    if (wrapper.host.getNumSteps() == 0)
        return View::ask;
    return wrapper.view == View::plugin && wrapper.host.getPlugin (wrapper.step) == nullptr ? View::chain : wrapper.view;
}

/** Sizes our window to match. */
void WrapperEditor::showView (View wanted)
{
    closePluginWindow();
    wrapper.view = wanted;
    asksToRemoveAll = false;
    chain.askToRemove ({});
    replacement.reset();

    if (getView() == View::plugin)
    {
        auto& plugin = *wrapper.host.getPlugin (wrapper.step);
        pluginWindow.reset (plugin.hasEditor() ? plugin.createEditorAndMakeActive() : nullptr);
        if (pluginWindow == nullptr)
            pluginWindow = std::make_unique<juce::GenericAudioProcessorEditor> (plugin);
    }

    {
        // Sizes ourselves, so our own resized() must not write the size back meanwhile.
        const juce::ScopedValueSetter<bool> guard (resizing, true);
        if (pluginWindow != nullptr)
        {
            addAndMakeVisible (*pluginWindow);
            pluginWindow->setTopLeftPosition (0, getBarHeight());
            pluginWindow->addComponentListener (this);
            setResizable (pluginWindow->isResizable(), false);
            setResizeLimits (minWidth, getBarHeight() + 50, 8000, 8000);
            setSize (juce::jmax (minWidth, pluginWindow->getWidth()), pluginWindow->getHeight() + getBarHeight());
        }
        else
        {
            const auto size = wrapper.resultsSize;
            setResizable (true, true);
            setResizeLimits (minWidth, 260, 900, 1000);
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
    setSize (juce::jmax (minWidth, pluginWindow->getWidth()), pluginWindow->getHeight() + getBarHeight());
}

void WrapperEditor::refresh()
{
    const auto view = getView();
    refreshBar (view);
    refreshAsk (view);
    refreshChain (view);
    status.setVisible (view != View::plugin);
    resized();
    repaint();
}

void WrapperEditor::refreshBar (View view)
{
    const auto& host = wrapper.host;
    const auto count = host.getNumSteps();
    askTab.setVisible (count > 0);
    chainTab.setVisible (count > 0);
    askTab.setToggleState (view == View::ask, juce::dontSendNotification);
    chainTab.setToggleState (view == View::chain, juce::dontSendNotification);

    // Everything's bypass is the DAW's too, so while it is on, it shows everywhere.
    const auto all = wrapper.bypass.get();
    bypassButton.setVisible (view == View::plugin || (count > 0 && all) || (view == View::chain && count > 1));
    bypassButton.setButtonText (all ? "All bypassed" : view == View::plugin ? "Bypass" : "Bypass all");
    bypassButton.setToggleState (all || (view == View::plugin && host.isBypassed (wrapper.step)), juce::dontSendNotification);

    pluginName.setVisible (view == View::plugin && count == 1);
    pluginName.setText (host.getTitle (wrapper.step), juce::dontSendNotification);
    stepMenu.setVisible (view == View::plugin && count > 1);
    if (! stepMenu.isVisible())
        return;
    stepMenu.clear (juce::dontSendNotification);
    for (int i = 0; i < count; ++i)
    {
        const auto isLoaded = host.getPlugin (i) != nullptr;
        stepMenu.addItem (juce::String (i + 1) + ". " + host.getTitle (i) + (! isLoaded ? " (not loaded)" : host.isBypassed (i) ? " (bypassed)" : ""), i + 1);
        stepMenu.setItemEnabled (i + 1, isLoaded);
    }
    stepMenu.setSelectedId (wrapper.step + 1, juce::dontSendNotification);
}

void WrapperEditor::refreshAsk (View view)
{
    using Link = AppConnection::Link;
    const auto state = wrapper.connection.getState();
    const auto& host = wrapper.host;
    const auto loading = host.getLoading();

    juce::String line;
    if (loading.isNotEmpty())                  line = "Loading " + loading + juce::String::fromUTF8 ("…");
    else if (host.getError().isNotEmpty())     line = host.getError();
    else if (state.link == Link::connecting)   line = juce::String::fromUTF8 ("Connecting to PluginFinder…");
    else if (state.link == Link::notRunning)   line = "PluginFinder isn't running.";
    else if (state.link == Link::updateApp)    line = "Update the PluginFinder app to use this plugin.";
    else if (state.link == Link::updatePlugin) line = "Update this plugin to use it with your PluginFinder app.";
    else if (state.running)                    line = state.status.isNotEmpty() ? state.status : juce::String::fromUTF8 ("Asking…");
    else if (state.error.isNotEmpty())         line = state.error;
    else if (state.note.isNotEmpty())          line = state.note;
    else if (state.answered && state.items.empty()) line = "Nothing installed fits. Try describing the sound differently.";
    else if (state.chain.isNotEmpty())         line = "Suggested " + state.chain.toLowerCase() + ". Load it all, or double-click a plugin.";
    else if (state.answered)                   line = "Suggestions. Double-click a plugin to load it.";
    else                                       line = juce::String::fromUTF8 ("Describe a problem or a goal, then press ↩.");
    if (view == View::ask)
        status.setText (line, juce::dontSendNotification);

    const auto shows = view == View::ask;
    for (auto* component : std::initializer_list<juce::Component*> { &field, &askButton, &viewport })
        component->setVisible (shows);
    askButton.setButtonText (state.running ? "Stop" : "Ask");
    askButton.setEnabled (state.link == Link::ready);
    openButton.setVisible (shows && state.link == Link::notRunning);
    chainButton.setVisible (shows && ! state.running && state.chain.isNotEmpty() && state.link == Link::ready
                            && std::any_of (state.items.begin(), state.items.end(), [] (auto& item) { return ! item.load.empty(); }));
    chainButton.setEnabled (loading.isEmpty());
    results.show (state.items);
}

void WrapperEditor::refreshChain (View view)
{
    const auto& host = wrapper.host;
    const auto count = host.getNumSteps();
    const auto shows = view == View::chain, idle = host.getLoading().isEmpty();

    const auto placing = replacement.has_value() && ! replacement->isChain, replacingAll = replacement.has_value() && replacement->isChain;
    const auto asking = placing || replacingAll || asksToRemoveAll;
    const auto everything = count > 1 ? "all " + juce::String (count) + " plugins" : host.getTitle();

    juce::String line;
    if (placing)                           line = "Where should " + replacement->name + " go? A plugin you replace loses its settings, and its automation will move the new controls.";
    else if (replacingAll)                 line = "Replace " + everything + " with " + replacement->name + "? The old settings are lost, and the old automation will move the new controls.";
    else if (asksToRemoveAll)              line = "Remove " + everything + (count > 1 ? "? Their" : "? Its") + " settings are lost.";
    else if (! idle)                       line = "Loading " + host.getLoading() + juce::String::fromUTF8 ("…");
    else if (host.getError().isNotEmpty()) line = host.getError();
    else if (count > 1)                    line = "Audio goes from top to bottom. Click a plugin to open it.";
    else                                   line = "Click the plugin to open it.";
    if (shows)
        status.setText (line, juce::dontSendNotification);

    chainViewport.setVisible (shows);
    addPluginButton.setVisible (shows && ! asking);
    removeAllButton.setVisible (shows && ((count > 1 && ! asking) || asksToRemoveAll));
    removeAllButton.setEnabled (idle);
    replaceAllButton.setVisible (shows && replacingAll);
    cancelButton.setVisible (shows && asking);

    std::vector<ChainList::Item> items;
    for (int i = 0; i < count; ++i)
    {
        const auto automation = host.getAutomation (i);
        items.push_back ({ host.getTitle (i), host.getPlugin (i) != nullptr, host.isBypassed (i), automation.slots, automation.controls });
    }
    chain.show (items, idle, placing);
}

void WrapperEditor::paint (juce::Graphics& g)
{
    g.fillAll (background);
    g.setColour (card);
    g.fillRect (getLocalBounds().removeFromTop (getBarHeight()));
}

void WrapperEditor::resized()
{
    auto area = getLocalBounds();
    auto bar = area.removeFromTop (getBarHeight()).reduced (margin, 6);
    if (! bar.isEmpty())
    {
        askTab.setBounds (bar.removeFromLeft (50));
        chainTab.setBounds (bar.removeFromLeft (58));
        bar.removeFromLeft (8);
        if (bypassButton.isVisible())
        {
            bypassButton.setBounds (bar.removeFromRight (bypassButton.getButtonText() == "Bypass" ? 68 : 96));
            bar.removeFromRight (8);
        }
        stepMenu.setBounds (bar);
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
    if (getView() == View::chain)
        layOutChain (area);
    else
        layOutAsk (area);
}

void WrapperEditor::layOutAsk (juce::Rectangle<int> area)
{
    auto top = area.removeFromTop (28);
    askButton.setBounds (top.removeFromRight (72));
    top.removeFromRight (8);
    field.setBounds (top);
    area.removeFromTop (6);

    auto line = area.removeFromTop (34);
    if (openButton.isVisible())
        openButton.setBounds (line.removeFromRight (150).reduced (0, 3));
    if (chainButton.isVisible())
        chainButton.setBounds (line.removeFromRight (96).reduced (0, 3));
    status.setBounds (line);
    area.removeFromTop (6);
    viewport.setBounds (area);
    results.layOut (viewport.getMaximumVisibleWidth());
}

void WrapperEditor::layOutChain (juce::Rectangle<int> area)
{
    status.setBounds (area.removeFromTop (replacement.has_value() || wrapper.host.getError().isNotEmpty() ? 50 : 34)); // longer texts
    area.removeFromTop (6);

    auto buttons = area.removeFromBottom (28).withTrimmedRight (12); // clear of the resize corner
    area.removeFromBottom (8);
    addPluginButton.setBounds (buttons.removeFromLeft (100));
    if (cancelButton.isVisible())
    {
        cancelButton.setBounds (buttons.removeFromRight (72));
        buttons.removeFromRight (6);
    }
    const auto right = buttons.removeFromRight (96);
    removeAllButton.setBounds (right);
    replaceAllButton.setBounds (right);

    chainViewport.setBounds (area);
    chain.setSize (area.getWidth() - (chain.getIdealHeight() > area.getHeight() ? chainViewport.getScrollBarThickness() + 4 : 0), chain.getIdealHeight());
    chain.resized();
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
