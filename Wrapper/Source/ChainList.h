#pragma once

#include <juce_gui_basics/juce_gui_basics.h>
#include <optional>

/** The loaded plugins in the order audio goes through them. Each row opens, bypasses, moves or removes its plugin,
    and says whether the DAW can automate it. While a new plugin is being placed, it shows where that can go instead. */
class ChainList : public juce::Component
{
public:
    ChainList();
    ~ChainList() override;

    struct Item
    {
        juce::String title;
        bool loaded = true, bypassed = false;
        /** How many of its controls the DAW can automate, of how many. */
        int slots = 0, controls = 0;
    };

    std::function<void (int)> onOpen, onRemove, onReplace;
    /** Which step the new plugin becomes. */
    std::function<void (int)> onInsert;
    std::function<void (int, bool)> onBypass, onAutomate;
    std::function<void (int step, int to)> onMove;

    void show (const std::vector<Item>&, bool enabled, bool placing);
    /** Asks in the row itself before removing the plugin; without a step, stops asking. */
    void askToRemove (std::optional<int> step);

    int getIdealHeight() const;
    void resized() override;

private:
    class Row;
    std::vector<std::unique_ptr<Row>> rows;
    /** Before each row and after the last. */
    std::vector<std::unique_ptr<juce::TextButton>> gaps;
    bool isPlacing = false;
    juce::StringArray titles;
};
