APP      := Daymark
CONFIG   := release
BIN      := .build/$(CONFIG)/$(APP)
BUNDLE   := $(APP).app
CONTENTS := $(BUNDLE)/Contents
VERSION  := $(shell /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist 2>/dev/null || echo dev)
BUILD_NUMBER := $(shell /usr/libexec/PlistBuddy -c "Print CFBundleVersion" Resources/Info.plist 2>/dev/null || echo invalid)
DIST     := $(APP)-v$(VERSION).zip
CHECKSUM := $(DIST).sha256

.PHONY: build test app-icon bundle run relaunch validate-version dist clean

## Compile the executable.
build:
	swift build -c $(CONFIG)

## Run the headless logic tests (plain executable; no XCTest needed).
test:
	swift run DaymarkCheck

## Regenerate the checked-in macOS icon from the same checklist symbol as the menu bar.
app-icon:
	rm -rf .build/AppIcon.iconset
	swift Scripts/generate-app-icon.swift .build/AppIcon.iconset
	iconutil -c icns .build/AppIcon.iconset -o Resources/AppIcon.icns

## Assemble a double-clickable .app bundle (menu-bar-only via LSUIElement).
bundle: build
	rm -rf $(BUNDLE)
	mkdir -p $(CONTENTS)/MacOS
	mkdir -p $(CONTENTS)/Resources
	cp $(BIN) $(CONTENTS)/MacOS/$(APP)
	cp Resources/Info.plist $(CONTENTS)/Info.plist
	cp Resources/AppIcon.icns $(CONTENTS)/Resources/AppIcon.icns
	@echo "Built $(BUNDLE)"

## Build the bundle and launch it (appears in the menu bar).
run: bundle
	open $(BUNDLE)

## Kill any running instance, then rebuild and relaunch.
relaunch:
	-pkill -x $(APP) || true
	$(MAKE) run

## Fail before building a release if source-controlled bundle metadata is malformed.
validate-version:
	@printf '%s\n' '$(VERSION)' | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$$' || \
		{ echo "Invalid CFBundleShortVersionString: $(VERSION) (expected X.Y.Z)" >&2; exit 1; }
	@printf '%s\n' '$(BUILD_NUMBER)' | grep -Eq '^[1-9][0-9]*$$' || \
		{ echo "Invalid CFBundleVersion: $(BUILD_NUMBER) (expected a positive integer)" >&2; exit 1; }

## Validate, test, build, ad-hoc sign, verify, zip, and checksum. Not notarized.
dist: validate-version
	$(MAKE) test
	$(MAKE) bundle
	codesign --force --deep --sign - $(BUNDLE)
	codesign --verify --deep --strict $(BUNDLE)
	rm -f $(DIST) $(CHECKSUM) $(CHECKSUM).tmp
	ditto -c -k --sequesterRsrc --keepParent $(BUNDLE) $(DIST)
	shasum -a 256 $(DIST) > $(CHECKSUM).tmp
	mv $(CHECKSUM).tmp $(CHECKSUM)
	@echo "Created $(DIST) and $(CHECKSUM)"

clean:
	rm -rf .build $(BUNDLE) $(APP)-*.zip*
