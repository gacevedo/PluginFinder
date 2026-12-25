#include "WrapperProcessor.h"
#include "WrapperEditor.h"

WrapperProcessor::WrapperProcessor()
    : AudioProcessor (BusesProperties().withInput ("Input", juce::AudioChannelSet::stereo())
                                       .withOutput ("Output", juce::AudioChannelSet::stereo())) {}

bool WrapperProcessor::isBusesLayoutSupported (const BusesLayout& layout) const
{
    const auto out = layout.getMainOutputChannelSet();
    return out == layout.getMainInputChannelSet()
        && (out == juce::AudioChannelSet::mono() || out == juce::AudioChannelSet::stereo());
}

juce::AudioProcessorEditor* WrapperProcessor::createEditor() { return new WrapperEditor (*this); }

void WrapperProcessor::getStateInformation (juce::MemoryBlock& data)
{
    juce::ValueTree tree ("PluginFinder");
    tree.setProperty ("question", question, nullptr);
    juce::MemoryOutputStream stream (data, false);
    tree.writeToStream (stream);
}

void WrapperProcessor::setStateInformation (const void* data, int size)
{
    if (auto tree = juce::ValueTree::readFromData (data, static_cast<size_t> (size)); tree.hasType ("PluginFinder"))
        question = tree["question"].toString();
}
