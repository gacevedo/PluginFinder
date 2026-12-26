#include "ChainList.h"
#include "PluginHost.h"
#include "Theme.h"

namespace { constexpr int rowHeight = 44, gap = 6, insertHeight = 24, numberWidth = 20; }

namespace
{
/** The line under a plugin's name: a checkbox with how much of it the DAW can automate. */
class AutomationLine : public juce::ToggleButton
{
public:
    AutomationLine()
    {
        setClickingTogglesState (false); // turning it on can fail
        setToggleable (true);
        setTooltip ("How many of this plugin's controls your DAW can automate. All plugins in the chain share " + juce::String (PluginHost::numSlots)
                    + " automation slots: turn this off to give the ones this plugin uses to plugins that have too few.");
    }

    static juce::Font getFont() { return juce::Font (theme::font (11.0f)); }
    /** With some room after the words, but not the whole row, which opens the plugin. */
    int getIdealWidth() const { return textLeft + juce::GlyphArrangement::getStringWidthInt (getFont(), getButtonText()) + 10; }

    void paintButton (juce::Graphics& g, bool over, bool) override
    {
        const auto alpha = isEnabled() ? 1.0f : 0.4f;
        const auto box = juce::Rectangle<float> (0, (static_cast<float> (getHeight()) - boxSize) / 2, boxSize, boxSize).reduced (0.5f);
        const auto line = over && isEnabled() ? theme::text : theme::dim;
        g.setColour (line.withMultipliedAlpha (alpha));
        if (getToggleState())
        {
            g.fillRoundedRectangle (box, 2.5f);
            juce::Path tick;
            tick.startNewSubPath (box.getRelativePoint (0.24f, 0.52f));
            tick.lineTo (box.getRelativePoint (0.43f, 0.72f));
            tick.lineTo (box.getRelativePoint (0.77f, 0.3f));
            g.setColour (theme::card);
            g.strokePath (tick, juce::PathStrokeType (1.5f));
        }
        else
            g.drawRoundedRectangle (box, 2.5f, 1.0f);
        g.setColour (line);
        g.setFont (getFont());
        g.drawFittedText (getButtonText(), getLocalBounds().withTrimmedLeft (textLeft), juce::Justification::centredLeft, 1, 0.8f);
    }

private:
    static constexpr float boxSize = 11;
    static constexpr int textLeft = 16;
};
}

class ChainList::Row : public juce::Component
{
public:
    Row (ChainList& l, int i) : list (l), index (i)
    {
        for (auto* b : { &bypass, &up, &down, &remove, &replace, &confirm, &cancel })
        {
            theme::style (*b, theme::bypassed);
            addAndMakeVisible (b);
        }
        addAndMakeVisible (automate);
        up.setTooltip ("Move earlier in the chain");
        down.setTooltip ("Move later in the chain");
        remove.setTooltip ("Remove from the chain");
        // The list may update this row meanwhile, but never deletes it inside a click.
        bypass.onClick = [this] { list.onBypass (index, ! item.bypassed); };
        automate.onClick = [this] { list.onAutomate (index, item.slots == 0); };
        up.onClick = [this] { list.onMove (index, index - 1); };
        down.onClick = [this] { list.onMove (index, index + 1); };
        remove.onClick = [this] { list.askToRemove (index); };
        replace.onClick = [this] { list.onReplace (index); };
        confirm.onClick = [this] { list.onRemove (index); };
        cancel.onClick = [this] { list.askToRemove ({}); };
    }

    void update (const Item& newItem, int count, bool enabled)
    {
        item = newItem;
        up.setEnabled (enabled && index > 0);
        down.setEnabled (enabled && index < count - 1);
        remove.setEnabled (enabled);
        confirm.setEnabled (enabled);
        bypass.setToggleState (item.bypassed, juce::dontSendNotification);
        canAutomate = enabled;
        const auto amount = item.slots == item.controls ? "all " + juce::String (item.controls) : juce::String (item.slots) + " of " + juce::String (item.controls);
        const auto controls = item.controls == 1 ? " control" : " controls";
        automate.setButtonText ("Automation: " + (item.slots == 0 ? juce::String ("off") : amount + controls));
        automate.setToggleState (item.slots > 0, juce::dontSendNotification);
        const auto name = " " + item.title;
        bypass.setTitle ("Bypass" + name);
        automate.setTitle ("Automate" + name);
        up.setTitle ("Move" + name + " earlier");
        down.setTitle ("Move" + name + " later");
        remove.setTitle ("Remove" + name);
        replace.setTitle ("Replace" + name);
        setAsking (asking);
    }

    void setAsking (bool shouldAsk)
    {
        asking = shouldAsk;
        const auto edits = ! asking && ! list.isPlacing;
        bypass.setVisible (edits && item.loaded);
        automate.setVisible (! asking && item.controls > 0);
        automate.setEnabled (canAutomate && edits);
        remove.setVisible (edits);
        replace.setVisible (list.isPlacing);
        confirm.setVisible (asking);
        cancel.setVisible (asking);
        const auto moves = edits && list.rows.size() > 1;
        up.setVisible (moves);
        down.setVisible (moves);
        setMouseCursor (opens() ? juce::MouseCursor::PointingHandCursor : juce::MouseCursor::NormalCursor);
        resized();
        repaint();
    }

    void resized() override
    {
        auto area = getLocalBounds().reduced (8, 9);
        const auto place = [&area] (juce::Component& c, int width)
        {
            if (! c.isVisible())
                return;
            c.setBounds (area.removeFromRight (width));
            area.removeFromRight (4);
        };
        place (cancel, 64);
        place (confirm, 72);
        place (replace, 76);
        place (remove, 26);
        place (down, 26);
        place (up, 26);
        place (bypass, 62);
        words = area.withTrimmedLeft (4);
        // Down to the edge of the row, so that a near miss doesn't open the plugin.
        const auto line = words.withTrimmedLeft (numberWidth);
        automate.setBounds (line.withTop (23).withBottom (getHeight() - 2).withWidth (juce::jmin (line.getWidth(), automate.getIdealWidth())));
    }

    void paint (juce::Graphics& g) override
    {
        const auto box = getLocalBounds().toFloat().reduced (0.5f);
        g.setColour (isMouseOver (false) && opens() ? theme::card.brighter (0.08f) : theme::card);
        g.fillRoundedRectangle (box, 6);
        if (asking)
        {
            g.setColour (theme::text);
            g.setFont (juce::Font (theme::font (13.0f)));
            return g.drawFittedText ("Remove " + item.title + "? Its settings are lost.", words, juce::Justification::centredLeft, 2);
        }
        auto area = words;
        g.setColour (theme::dim);
        g.setFont (juce::Font (theme::font (13.0f)));
        g.drawText (juce::String (index + 1), area.removeFromLeft (numberWidth), juce::Justification::centredLeft);
        if (item.controls > 0)
            area = area.withTop (5).withBottom (automate.getY());
        g.setColour (item.loaded && ! item.bypassed ? theme::text : theme::dim);
        g.setFont (juce::Font (theme::font (15.0f, true)));
        g.drawFittedText (item.title + (item.loaded ? "" : " (not loaded)"), area, juce::Justification::centredLeft, 1, 0.8f);
    }

    void mouseEnter (const juce::MouseEvent&) override { repaint(); }
    void mouseExit (const juce::MouseEvent&) override { repaint(); }
    void mouseUp (const juce::MouseEvent& e) override
    {
        if (opens() && ! e.mouseWasDraggedSinceMouseDown())
            list.onOpen (index);
    }

private:
    bool opens() const { return item.loaded && ! asking && ! list.isPlacing; }

    ChainList& list;
    const int index;
    Item item;
    bool asking = false, canAutomate = false;
    juce::Rectangle<int> words;
    AutomationLine automate;
    juce::TextButton bypass { "Bypass" }, up { juce::String::fromUTF8 ("↑") }, down { juce::String::fromUTF8 ("↓") },
                     remove { juce::String::fromUTF8 ("✕") }, replace { "Replace" }, confirm { "Remove" }, cancel { "Cancel" };
};

ChainList::~ChainList() = default;
ChainList::ChainList() = default;

void ChainList::show (const std::vector<Item>& items, bool enabled, bool placing)
{
    juce::StringArray newTitles;
    for (auto& item : items)
        newTitles.add (item.title);
    const auto changed = newTitles != titles || placing != isPlacing;
    titles = newTitles;
    isPlacing = placing;

    while (rows.size() > items.size())
        rows.pop_back();
    while (rows.size() < items.size())
    {
        rows.push_back (std::make_unique<Row> (*this, static_cast<int> (rows.size())));
        addAndMakeVisible (*rows.back());
    }
    while (gaps.size() > items.size() + 1)
        gaps.pop_back();
    while (gaps.size() < items.size() + 1)
    {
        auto& button = *gaps.emplace_back (std::make_unique<juce::TextButton> ("+ Add here"));
        theme::style (button);
        button.setColour (juce::TextButton::buttonColourId, theme::accent.withAlpha (0.16f));
        button.setColour (juce::TextButton::textColourOffId, theme::accent);
        button.onClick = [this, position = static_cast<int> (gaps.size()) - 1] { onInsert (position); };
        addChildComponent (button);
    }
    for (size_t i = 0; i < gaps.size(); ++i)
    {
        gaps[i]->setVisible (placing);
        gaps[i]->setTitle (i == 0 ? "Add first" : "Add after " + items[i - 1].title);
    }
    if (changed)
        askToRemove ({}); // it named a row by its place
    for (size_t i = 0; i < items.size(); ++i)
        rows[i]->update (items[i], static_cast<int> (items.size()), enabled);
}

void ChainList::askToRemove (std::optional<int> step)
{
    for (size_t i = 0; i < rows.size(); ++i)
        rows[i]->setAsking (step == static_cast<int> (i));
}

int ChainList::getIdealHeight() const
{
    const auto count = static_cast<int> (rows.size());
    return count * (rowHeight + gap) + (isPlacing ? (count + 1) * (insertHeight + gap) : 0);
}

void ChainList::resized()
{
    auto area = getLocalBounds();
    const auto next = [&area] (int height)
    {
        const auto bounds = area.removeFromTop (height);
        area.removeFromTop (gap);
        return bounds;
    };
    for (size_t i = 0; i < gaps.size(); ++i)
    {
        if (isPlacing)
            gaps[i]->setBounds (next (insertHeight));
        if (i < rows.size())
            rows[i]->setBounds (next (rowHeight));
    }
}
