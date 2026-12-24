PROJECT := PluginFinder.xcodeproj
SCHEME := PluginFinder
DERIVED := build
APP := $(DERIVED)/Build/Products/Debug/PluginFinder.app
XCODEBUILD := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'platform=macOS' -derivedDataPath $(DERIVED)

.PHONY: generate build test run coverage stop clean

## generate: regenerate the Xcode project from project.yml
generate:
	xcodegen generate

## build: build the Debug app
build: generate
	$(XCODEBUILD) build

## test: run the unit tests
test: generate
	$(XCODEBUILD) test

## run: build, quit any running copy (it holds the ⌥Space hot key), then launch
run: build stop
	open $(APP)

## coverage: scan this machine and list which plugins the knowledge base covers
coverage: build
	$(APP)/Contents/MacOS/PluginFinder --coverage-report $(DERIVED)/coverage.md

## stop: quit the running app, if any
stop:
	-pkill -x PluginFinder || true

## clean: remove build products
clean:
	rm -rf $(DERIVED)
