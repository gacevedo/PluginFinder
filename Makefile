PROJECT := PluginFinder.xcodeproj
SCHEME := PluginFinder
DERIVED := build
APP := $(DERIVED)/Build/Products/Debug/PluginFinder.app
RELEASE_APP := $(DERIVED)/Build/Products/Release/PluginFinder.app
WRAPPER := $(DERIVED)/wrapper
ARTEFACTS := $(WRAPPER)/PluginFinderWrapper_artefacts/Release
PLUGINS := $(HOME)/Library/Audio/Plug-Ins
XCODEBUILD := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'platform=macOS' -derivedDataPath $(DERIVED)

# yes signs the Release app with a Developer ID certificate and has Apple notarize the DMG (Release/Notarizing.md).
NOTARIZE ?= no

.PHONY: generate build test run coverage ask-report ask-eval claude-report claude-eval stop clean release-build check-signing dmg release reset-install wrapper wrapper-install wrapper-check wrapper-host-check wrapper-chain-check

## generate: regenerate the Xcode project from project.yml
generate:
	xcodegen generate

## build: build the Debug app
build: generate
	$(XCODEBUILD) build

## release-build: build the Release app, with the hardened runtime and the wrapper plugin inside, and check its signature
release-build: check-signing generate wrapper
ifeq ($(NOTARIZE),yes)
	identity=$$(Release/check-signing.sh) && team=$${identity##*\(} && \
	$(XCODEBUILD) -configuration Release build CODE_SIGN_IDENTITY="$$identity" DEVELOPMENT_TEAM="$${team%)}" \
		OTHER_CODE_SIGN_FLAGS="--options runtime --timestamp"
else
	$(XCODEBUILD) -configuration Release build
endif
	codesign --verify --strict --deep $(RELEASE_APP)
	codesign -dv $(RELEASE_APP) 2>&1 | grep -q 'flags=.*runtime' || { echo "The hardened runtime is off"; exit 1; }
	! codesign -d --entitlements - $(RELEASE_APP) 2>/dev/null | grep -q get-task-allow

# Before the long build, not after it.
check-signing:
ifeq ($(NOTARIZE),yes)
	Release/check-signing.sh
endif

## dmg: build the Release app and package it as build/PluginFinder-<version>.dmg, to try it out (NOTARIZE=yes: signed and notarized)
dmg: release-build
	NOTARIZE=$(NOTARIZE) Release/package.sh

## release: the same, for others to download: only from a commit whose version tag is on GitHub
release: NOTARIZE := no
release:
	Release/check-source.sh
	$(MAKE) dmg NOTARIZE=$(NOTARIZE)

## reset-install: set aside the installed app, its DAW plugin, data and settings, to test a download as a new user (keeps the Claude key)
reset-install:
	Release/reset-install.sh

## test: run the unit tests
test: generate
	$(XCODEBUILD) test

## run: build, quit any running copy (it holds the ⌥Space hot key), then launch
run: build stop
	open $(APP)

## coverage: scan this machine and list which plugins the knowledge base covers
coverage: build
	$(APP)/Contents/MacOS/PluginFinder --coverage-report $(DERIVED)/coverage.md

## ask-report: ask the on-device model fixed questions about this machine's plugins
ask-report: build
	$(APP)/Contents/MacOS/PluginFinder --ask-report $(DERIVED)/ask-report.md

## ask-eval: grade the on-device model on questions with known good answers, about a made-up set of plugins
ask-eval: build
	$(APP)/Contents/MacOS/PluginFinder --ask-eval $(DERIVED)/ask-eval.md

## claude-report: ask Claude a few questions with the saved API key (costs a few cents, needs Keychain access; MODEL=claude-haiku-5-5 for another model)
claude-report: build
	$(APP)/Contents/MacOS/PluginFinder --claude-report $(DERIVED)/claude-report.md $(if $(MODEL),-claudeModel $(MODEL))

## claude-eval: grade Claude on the same questions as ask-eval (billed: about $$0.35 on Opus, stops at $$1.50; MODEL=claude-haiku-5-5 for another model)
claude-eval: build
	$(APP)/Contents/MacOS/PluginFinder --claude-eval $(DERIVED)/claude-eval.md $(if $(MODEL),-claudeModel $(MODEL))

## wrapper: build the AU and VST3 plugin (needs cmake; downloads JUCE the first time)
wrapper:
	cmake -S Wrapper -B $(WRAPPER) -G Xcode
	cmake --build $(WRAPPER) --config Release -- -quiet

## wrapper-install: copy the plugin into your user plug-in folders
wrapper-install: wrapper
	mkdir -p "$(PLUGINS)/Components" "$(PLUGINS)/VST3"
	rm -rf "$(PLUGINS)/Components/PluginFinder.component" "$(PLUGINS)/VST3/PluginFinder.vst3"
	cp -R $(ARTEFACTS)/AU/PluginFinder.component "$(PLUGINS)/Components/"
	cp -R $(ARTEFACTS)/VST3/PluginFinder.vst3 "$(PLUGINS)/VST3/"
	codesign --force --sign - "$(PLUGINS)/Components/PluginFinder.component" "$(PLUGINS)/VST3/PluginFinder.vst3"

## wrapper-check: ask the running app Q="vocal chain" with the plugin's code, without a DAW
Q ?= vocal chain
wrapper-check: wrapper
	$(WRAPPER)/WrapperCheck_artefacts/Release/WrapperCheck "$(Q)" $(WRAPPER)/window.png

## wrapper-host-check: load a plugin with the wrapper's code and test audio, state, bypass and swapping
FORMAT ?= AU
ID ?= aumf,FQ4p,FabF
wrapper-host-check: wrapper
	$(WRAPPER)/WrapperCheck_artefacts/Release/WrapperCheck --host "$(FORMAT)" "$(ID)" "$(NAME)"

## wrapper-chain-check: test chains, the sidechain and saved projects with the tool's own plugins
wrapper-chain-check: wrapper
	$(WRAPPER)/WrapperCheck_artefacts/Release/WrapperCheck --chain

## stop: quit the running app, if any
stop:
	-pkill -x PluginFinder || true

## clean: remove build products
clean:
	rm -rf $(DERIVED)
