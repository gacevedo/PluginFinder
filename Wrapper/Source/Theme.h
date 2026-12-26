#pragma once

#include <juce_gui_basics/juce_gui_basics.h>

namespace theme
{
inline const juce::Colour background { 0xff1e1f22 }, card { 0xff2a2c30 }, control { 0xff3a3d43 }, text { 0xfff0f0f2 }, dim { 0xffa3a6ad },
                          accent { 0xff6ea8fe }, bypassed { 0xffe0a03c };

inline juce::FontOptions font (float size, bool bold = false)
{
    return juce::FontOptions (size, bold ? juce::Font::bold : juce::Font::plain);
}

/** Lit in `lit` while its toggle state is on. */
inline void style (juce::TextButton& b, juce::Colour lit = accent)
{
    b.setColour (juce::TextButton::buttonColourId, control);
    b.setColour (juce::TextButton::buttonOnColourId, lit);
    b.setColour (juce::TextButton::textColourOffId, text);
    b.setColour (juce::TextButton::textColourOnId, background);
    b.setColour (juce::ComboBox::outlineColourId, juce::Colours::transparentBlack);
}
}
