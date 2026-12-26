cmake_minimum_required(VERSION 3.22)
project(PluginFinderWrapper VERSION 0.2.0 LANGUAGES C CXX OBJCXX)

set(CMAKE_OSX_DEPLOYMENT_TARGET 26.0 CACHE STRING "" FORCE)
set(CMAKE_OSX_ARCHITECTURES arm64 CACHE STRING "" FORCE)

# JUCE 9.0.7, used under the AGPLv3 (see README.md). The commit is pinned, since a tag can move.
include(FetchContent)
FetchContent_Declare(JUCE
    GIT_REPOSITORY https://github.com/juce-framework/JUCE.git
    GIT_TAG ae9ad0d7bc5f7a96d11c69b23c1560132aadb99a)
FetchContent_MakeAvailable(JUCE)

set(WRAPPER_SOURCES
    Source/AppConnection.cpp
    Source/AppLauncher.mm
    Source/ChainList.cpp
    Source/PluginHost.cpp
    Source/QuestionField.mm
    Source/WrapperEditor.cpp
    Source/WrapperProcessor.cpp)
set(WRAPPER_DEFINITIONS JUCE_WEB_BROWSER=0 JUCE_USE_CURL=0 JUCE_PLUGINHOST_VST3=1)

# The app leaves out a plugin with this name and vendor when it scans (WrapperProtocol.isWrapper).
juce_add_plugin(PluginFinderWrapper
    PRODUCT_NAME "PluginFinder"
    COMPANY_NAME "PluginFinder"
    BUNDLE_ID com.gabrielacevedo.pluginfinder.wrapper
    PLUGIN_MANUFACTURER_CODE Pfnd
    PLUGIN_CODE Pfw1
    FORMATS AU VST3
    AU_MAIN_TYPE kAudioUnitType_Effect
    VST3_CATEGORIES Fx Tools
    # A Unix socket can't be declared in resourceUsage, so hosts must not sandbox on the strength of it.
    SUPPRESS_AU_PLIST_RESOURCE_USAGE TRUE
    PLUGINHOST_AU TRUE)
target_sources(PluginFinderWrapper PRIVATE ${WRAPPER_SOURCES} Source/PluginEntry.cpp)
target_compile_features(PluginFinderWrapper PUBLIC cxx_std_20)
target_compile_definitions(PluginFinderWrapper PUBLIC ${WRAPPER_DEFINITIONS} JUCE_VST3_CAN_REPLACE_VST2=0)
target_link_libraries(PluginFinderWrapper
    PRIVATE juce::juce_audio_utils "-framework AppKit"
    PUBLIC juce::juce_recommended_config_flags juce::juce_recommended_warning_flags)

# Runs the plugin's own code without a DAW: asks the running app, or loads a plugin and tests it.
juce_add_console_app(WrapperCheck PLUGINHOST_AU TRUE)
target_sources(WrapperCheck PRIVATE ${WRAPPER_SOURCES} Check/Main.cpp)
target_include_directories(WrapperCheck PRIVATE Source)
target_compile_features(WrapperCheck PRIVATE cxx_std_20)
target_compile_definitions(WrapperCheck PRIVATE ${WRAPPER_DEFINITIONS} JUCE_MODAL_LOOPS_PERMITTED=1)
target_link_libraries(WrapperCheck PRIVATE juce::juce_audio_utils "-framework AppKit"
    juce::juce_recommended_config_flags juce::juce_recommended_warning_flags)
