#pragma once

#include <juce_audio_processors/juce_audio_processors.h>
#include "AppConnection.h"
#include "PluginHost.h"

/** The plugin the DAW sees: runs the track through the plugins the user chose, if any, and holds the
    connection to the app so an answer outlives the window. */
class WrapperProcessor : public juce::AudioProcessor,
                         private juce::VST3ClientExtensions
{
public:
    WrapperProcessor();

    AppConnection connection;
    juce::AudioParameterBool& bypass;
    PluginHost host;

    // What the window shows; message thread only. The question is saved with the project.
    juce::String question;
    enum class View { ask, chain, plugin };
    View view = View::ask;
    /** The step whose window shows, or showed last. */
    int step = 0;
    juce::Point<int> resultsSize { 480, 420 };

    const juce::String getName() const override { return "PluginFinder"; }
    void prepareToPlay (double rate, int maxBlock) override { host.prepare (rate, maxBlock, getMainBusNumInputChannels(), getChannelCountOfBus (true, 1)); }
    void releaseResources() override { host.release(); }
    void reset() override { host.reset(); }
    void setNonRealtime (bool) noexcept override;
    bool isBusesLayoutSupported (const BusesLayout&) const override;
    void processBlock (juce::AudioBuffer<float>&, juce::MidiBuffer&) override;
    void processBlockBypassed (juce::AudioBuffer<float>&, juce::MidiBuffer&) override;
    juce::AudioProcessorParameter* getBypassParameter() const override { return &bypass; }
    double getTailLengthSeconds() const override { return host.getTailSeconds(); }
    bool acceptsMidi() const override { return false; }
    bool producesMidi() const override { return false; }

    juce::VST3ClientExtensions* getVST3ClientExtensions() override { return this; }

    bool hasEditor() const override { return true; }
    juce::AudioProcessorEditor* createEditor() override;

    int getNumPrograms() override { return 1; }
    int getCurrentProgram() override { return 0; }
    void setCurrentProgram (int) override {}
    const juce::String getProgramName (int) override { return {}; }
    void changeProgramName (int, const juce::String&) override {}

    void getStateInformation (juce::MemoryBlock&) override;
    void setStateInformation (const void*, int) override;

private:
    juce::AudioParameterBool& addBypass();
    void setIHostApplication (Steinberg::FUnknown*) override;

    JUCE_DECLARE_NON_COPYABLE_WITH_LEAK_DETECTOR (WrapperProcessor)
};
