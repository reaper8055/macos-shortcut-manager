# Thin wrappers around Apple's built-in xcodebuild. No third-party tools required.
PROJECT     := ShortcutManager.xcodeproj
SCHEME      := ShortcutManager
DERIVED     := build/DerivedData
DESTINATION := platform=macOS
APP         := $(DERIVED)/Build/Products/Debug/ShortcutManager.app
CONCEPT     ?= A

.PHONY: build release test test-sanitize ui-test run clean icon

icon:
	swift Config/generate_app_icon.swift $(CONCEPT)

build:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Debug \
		-derivedDataPath $(DERIVED) -destination '$(DESTINATION)' build
	touch "$(APP)"

release:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
		-derivedDataPath $(DERIVED) -destination '$(DESTINATION)' build
	touch "$(DERIVED)/Build/Products/Release/ShortcutManager.app"

test:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
		-derivedDataPath $(DERIVED) -destination '$(DESTINATION)' test

test-sanitize:
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
		-derivedDataPath $(DERIVED) -destination '$(DESTINATION)' \
		-enableAddressSanitizer YES -enableUndefinedBehaviorSanitizer YES test

ui-test:
	xcodebuild -project $(PROJECT) -scheme ShortcutManagerUITests \
		-derivedDataPath $(DERIVED) -destination '$(DESTINATION)' test

run: build
	-pkill -x ShortcutManager
	open "$(APP)"

clean:
	rm -rf build
