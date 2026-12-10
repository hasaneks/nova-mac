.PHONY: ax-probe test project derived build release run install saver install-saver clean

# Spotlight never indexes a folder ending in .noindex, so a build product is never offered instead of
# /Applications/Nova.app. build/DerivedData stays as a link to it for existing paths.
DERIVED = build/DerivedData.noindex
APP_DEBUG = $(DERIVED)/Build/Products/Debug/Nova.app
APP_RELEASE = $(DERIVED)/Build/Products/Release/Nova.app
# Xcode registers each product with Launch Services; unregister it so only the installed app is offered.
LSREGISTER = /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# Stable local identity keeps macOS privacy (Automation) grants across rebuilds.
# WeatherKit needs a provisioning profile, so local signing omits that entitlement.
# Forks: NOVA_TEAM_ID / NOVA_BUNDLE_ID pick the signing team and bundle identifier (App Group = team.bundle).
NOVA_BUNDLE_ID ?= com.limoncreatif.nova
export NOVA_TEAM_ID NOVA_BUNDLE_ID
SIGN_IDENTITY ?= $(shell security find-identity -v -p codesigning | awk '/Apple Development/ {print $$2; exit}')

test:
	swift test

project:
	python3 scripts/generate_project.py

derived:
	@if [ -d build/DerivedData ] && [ ! -L build/DerivedData ] && [ ! -e $(DERIVED) ]; then mv build/DerivedData $(DERIVED); fi
	@if [ -d build/DerivedData ] && [ ! -L build/DerivedData ]; then rm -rf build/DerivedData; fi
	@mkdir -p $(DERIVED)
	@ln -sfn DerivedData.noindex build/DerivedData

build: project derived
	xcodebuild -project Nova.xcodeproj -scheme Nova -configuration Debug -derivedDataPath $(DERIVED) CODE_SIGNING_ALLOWED=NO build
	-@$(LSREGISTER) -u $(APP_DEBUG) 2>/dev/null

release: project derived
	xcodebuild -project Nova.xcodeproj -scheme Nova -configuration Release -derivedDataPath $(DERIVED) CODE_SIGNING_ALLOWED=NO build
	-@$(LSREGISTER) -u $(APP_RELEASE) 2>/dev/null

run: build
	open $(APP_DEBUG) --args --dev-instance

# Release derlemesini /Applications'a kurar ve açar.
install: release
	-osascript -e 'if application id "$(NOVA_BUNDLE_ID)" is running then tell application id "$(NOVA_BUNDLE_ID)" to quit'
	rm -rf /Applications/Nova.app
	ditto $(APP_RELEASE) /Applications/Nova.app
	@if [ -n "$(SIGN_IDENTITY)" ]; then \
		python3 scripts/sign_local.py /Applications/Nova.app "$(SIGN_IDENTITY)"; \
	else echo "Apple Development kimliği yok; ad-hoc imza kullanılıyor"; \
		python3 scripts/sign_local.py /Applications/Nova.app -; fi
	open /Applications/Nova.app
	@# The WidgetKit extension registers once Launch Services sees the installed app; list it to confirm.
	-@$(LSREGISTER) -f /Applications/Nova.app 2>/dev/null
	-@pluginkit -m -p com.apple.widgetkit-extension -i $(NOVA_BUNDLE_ID).widgets

# macOS screen saver bundle (Sistem Ayarları › Ekran Koruyucu › Nova).
SAVER = build/NovaSaver.saver
saver:
	rm -rf $(SAVER)
	mkdir -p $(SAVER)/Contents/MacOS
	/usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string $(NOVA_BUNDLE_ID).saver" \
		-c "Add :CFBundleName string Nova" -c "Add :CFBundleExecutable string NovaSaver" \
		-c "Add :CFBundlePackageType string BNDL" -c "Add :CFBundleShortVersionString string 1.0.1" \
		-c "Add :CFBundleVersion string 1" -c "Add :NSPrincipalClass string NovaSaverView" \
		-c "Add :LSMinimumSystemVersion string 15.0" $(SAVER)/Contents/Info.plist >/dev/null
	xcrun swiftc -O -swift-version 6 -target arm64-apple-macos15.0 -module-name NovaSaver \
		-emit-library -Xlinker -bundle -o $(SAVER)/Contents/MacOS/NovaSaver Sources/NovaSaver/*.swift
	codesign --force --sign "$(if $(SIGN_IDENTITY),$(SIGN_IDENTITY),-)" $(SAVER)

install-saver: saver
	rm -rf "$(HOME)/Library/Screen Savers/NovaSaver.saver"
	mkdir -p "$(HOME)/Library/Screen Savers"
	ditto $(SAVER) "$(HOME)/Library/Screen Savers/NovaSaver.saver"

clean:
	rm -rf $(DERIVED) build/DerivedData
	swift package clean

# Notification mirror spike: dumps Notification Center banners via Accessibility.
AX_PROBE = build/ax-banner-probe
ax-probe:
	@mkdir -p build
	swiftc -O scripts/AXBannerProbe/main.swift -o $(AX_PROBE)
	@echo "→ $(AX_PROBE) check | watch [--raw] [--out DIR] | reply --app NAME --text TEXT"
