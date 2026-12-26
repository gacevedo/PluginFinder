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
    /** With the text selected, to type another question. */
    void focus();
    /** With the cursor at the end: the space bar, meant to play, mustn't replace the question. */
    void focusAtEnd();
    bool hasFocus() const;

    /** REAPER handles many keys before any view sees them. Its API, which only a VST3 can reach, lets the field have
        its editing shortcuts first. Takes REAPER's `plugin_register`; call before creating a field. */
    static void setReaperRegister (void* pluginRegister);

    std::function<void()> onTextChange, onEscapeKey;
    std::function<void (bool shift)> onReturnKey;
    /** The up (-1) and down (1) arrows. */
    std::function<void (int)> onArrowKey;

    // For every component, not only this one: see restorePointer().
    void mouseEnter (const juce::MouseEvent& e) override { restorePointer (e); }
    void mouseMove (const juce::MouseEvent& e) override { restorePointer (e); }

private:
    static void restorePointer (const juce::MouseEvent&);
    struct Native;
    std::unique_ptr<Native> native;

    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR (QuestionField)
};
