#include "WrapperProcessor.h"
#include "WrapperEditor.h"
#include "QuestionField.h"

JUCE_BEGIN_IGNORE_WARNINGS_GCC_LIKE ("-Wnon-virtual-dtor", "-Wextra-semi")
#include <pluginterfaces/base/funknown.h>

/** From REAPER's reaper_vst3_interfaces.h. */
class IReaperHostApplication : public Steinberg::FUnknown
{
public:
    virtual void* PLUGIN_API getReaperApi (const char* name) = 0;
    virtual void* PLUGIN_API getReaperParent (Steinberg::uint32) = 0;
    virtual void* PLUGIN_API reaperExtended (Steinberg::uint32, void*, void*, void*) = 0;
};
JUCE_END_IGNORE_WARNINGS_GCC_LIKE

WrapperProcessor::WrapperProcessor()
    : AudioProcessor (BusesProperties().withInput ("Input", juce::AudioChannelSet::stereo())
                                       .withInput ("Sidechain", juce::AudioChannelSet::stereo())
                                       .withOutput ("Output", juce::AudioChannelSet::stereo())),
      bypass (addBypass()),
      host (*this) {}

juce::AudioParameterBool& WrapperProcessor::addBypass()
{
    auto* parameter = new juce::AudioParameterBool (juce::ParameterID ("bypass", 1), "Bypass", false);
    addParameter (parameter);
    return *parameter;
}

bool WrapperProcessor::isBusesLayoutSupported (const BusesLayout& layout) const
{
    const auto out = layout.getMainOutputChannelSet();
    const auto isMonoOrStereo = [] (const juce::AudioChannelSet& set) { return set == juce::AudioChannelSet::mono() || set == juce::AudioChannelSet::stereo(); };
    const auto side = layout.getChannelSet (true, 1);
    return out == layout.getMainInputChannelSet() && isMonoOrStereo (out) && (side.isDisabled() || isMonoOrStereo (side));
}

void WrapperProcessor::processBlock (juce::AudioBuffer<float>& buffer, juce::MidiBuffer&)
{
    const juce::ScopedNoDenormals noDenormals;
    host.process (buffer, bypass.get());
}

void WrapperProcessor::processBlockBypassed (juce::AudioBuffer<float>& buffer, juce::MidiBuffer&)
{
    const juce::ScopedNoDenormals noDenormals;
    host.process (buffer, true);
}

void WrapperProcessor::setNonRealtime (bool offline) noexcept
{
    AudioProcessor::setNonRealtime (offline);
    host.setNonRealtime (offline);
}

void WrapperProcessor::setIHostApplication (Steinberg::FUnknown* application)
{
    static const Steinberg::FUID reaper (0x79655E36, 0x77EE4267, 0xA573FEF7, 0x4912C27C);
    void* found = nullptr;
    if (application == nullptr || application->queryInterface (reaper, &found) != Steinberg::kResultOk || found == nullptr)
        return; // another host
    auto* api = static_cast<IReaperHostApplication*> (found);
    QuestionField::setReaperRegister (api->getReaperApi ("plugin_register"));
    api->release();
}

juce::AudioProcessorEditor* WrapperProcessor::createEditor() { return new WrapperEditor (*this); }

void WrapperProcessor::getStateInformation (juce::MemoryBlock& data)
{
    juce::ValueTree tree ("PluginFinder");
    tree.setProperty ("question", question, nullptr);
    tree.setProperty ("bypass", bypass.get(), nullptr);
    host.save (tree);
    juce::MemoryOutputStream stream (data, false);
    tree.writeToStream (stream);
}

void WrapperProcessor::setStateInformation (const void* data, int size)
{
    const auto tree = juce::ValueTree::readFromData (data, static_cast<size_t> (size));
    if (! tree.hasType ("PluginFinder"))
        return;
    question = tree["question"].toString();
    bypass = static_cast<bool> (tree["bypass"]);
    view = tree.getNumChildren() > 1 ? View::chain : tree.getNumChildren() == 1 ? View::plugin : View::ask;
    host.restore (tree);
}
