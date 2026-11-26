# Thin wrappers around Apple's built-in xcodebuild. No third-party tools required.
PROJECT     := ShortcutManager.xcodeproj
SCHEME      := ShortcutManager
DERIVED     := build/DerivedData
DESTINATION := platform=macOS
APP         := $(DERIVED)/Build/Products/Debug/ShortcutManager.app
CONCEPT     ?= A

.PHONY: build release test test-sanitize ui-test run clean icon screenshots site test-site

icon:
	swift Config/generate_app_icon.swift "$(CONCEPT)"
	@set -e; for c in A B C; do \
		cp "ShortcutManager/Assets.xcassets/AppIcon$${c}.imageset/AppIcon$${c}.png" "docs/assets/AppIcon$${c}.png"; \
		cp "ShortcutManager/Assets.xcassets/MenuBarIcon$${c}.imageset/menubar_18x18@2x.png" "docs/assets/MenuBarIcon$${c}.png"; \
	done

screenshots:
	TEST_RUNNER_EXPORT_SCREENSHOTS=1 xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
		-derivedDataPath $(DERIVED) -destination '$(DESTINATION)' \
		-only-testing:ShortcutManagerTests/ScreenshotGeneratorTests/testExportShowcaseScreenshots test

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
	@for i in 1 2 3 4 5 6 7 8 9 10; do \
		pgrep -x ShortcutManager >/dev/null || break; \
		sleep 0.05; \
	done
	open "$(APP)"

clean:
	rm -rf build

site:
	@echo "Serving showcase site at http://localhost:$${PORT:-8080} ..."
	@if command -v node >/dev/null 2>&1; then \
		node docs/serve.mjs; \
	else \
		nix-shell --run "node docs/serve.mjs"; \
	fi

test-site:
	@if command -v node >/dev/null 2>&1; then \
		node --check docs/app.js && node --test docs/verify.test.mjs; \
	else \
		nix-shell --run "node --check docs/app.js && node --test docs/verify.test.mjs"; \
	fi
