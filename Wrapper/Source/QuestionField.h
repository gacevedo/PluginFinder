#pragma once

#include <juce_gui_extra/juce_gui_extra.h>

/** A native macOS text field. Hosts such as REAPER keep the space bar and other shortcuts for
    themselves unless the focus is in one, and can't tell that a JUCE TextEditor takes text. */
class QuestionField : public juce::NSViewComponent
{
public:
    explicit QuestionField (int maxLength);
    ~QuestionField() override;

    juce::String getText() const;
    void setText (const juce::String&);
    void setPlaceholder (const juce::String&);
    void focus();

    std::function<void()> onTextChange, onReturnKey, onEscapeKey;

private:
    struct Native;
    std::unique_ptr<Native> native;

    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR (QuestionField)
};
