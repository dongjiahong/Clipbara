SHELL := /bin/bash
DEVELOPER_DIR ?= /Applications/Xcode.app/Contents/Developer
export DEVELOPER_DIR

APP_NAME := Clipbara
PROJECT := Clipbara.xcodeproj
INFO_PLIST := Clipbara/Info.plist
INFO_MAS_PLIST := Clipbara/Info-MAS.plist

CURRENT_VERSION := $(shell /usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" $(INFO_PLIST) 2>/dev/null)
CURRENT_BUILD := $(shell /usr/libexec/PlistBuddy -c "Print CFBundleVersion" $(INFO_PLIST) 2>/dev/null)
LATEST_TAG := $(shell git describe --tags --abbrev=0 2>/dev/null || echo "none")
GIT_SHA := $(shell git rev-parse --short HEAD 2>/dev/null || echo "untracked")

# Support both `make release v=1.5.7` and `make release V=1.5.7`
VERSION_ARG := $(or $(v),$(V))

.PHONY: help version gen build run test dmg install bump release clean

help: ## Show available commands
	@echo "Clipbara Makefile (current: v$(CURRENT_VERSION) build $(CURRENT_BUILD))"
	@echo ""
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36mmake %-18s\033[0m %s\n", $$1, $$2}'
	@echo ""
	@echo "Examples:"
	@echo "  make version"
	@echo "  make test"
	@echo "  make run"
	@echo "  make dmg"
	@echo "  make release v=1.5.7"
	@echo "  make release v=1.5.7 notes=\"Fix hotkey wakeup & optimize battery\""

version: ## Show current app version, build number, and git tag
	@echo "App Version : $(CURRENT_VERSION)"
	@echo "Build Number: $(CURRENT_BUILD)"
	@echo "Latest Tag  : $(LATEST_TAG)"
	@echo "Git Commit  : $(GIT_SHA)"

gen: ## Generate Xcode project via xcodegen
	@xcodegen generate

build: gen ## Build Debug app
	@xcodebuild -project $(PROJECT) -scheme $(APP_NAME) -configuration Debug build

run: build ## Build Debug app and relaunch Clipbara
	@pkill -f "$(APP_NAME).app" || true
	@sleep 1
	@APP_BIN=$$(ls -dt ~/Library/Developer/Xcode/DerivedData/Clipbara-*/Build/Products/Debug/$(APP_NAME).app 2>/dev/null | head -n 1); \
	if [ -z "$$APP_BIN" ]; then \
		echo "ERROR: Debug $(APP_NAME).app not found in DerivedData"; \
		exit 1; \
	fi; \
	echo "==> Launching $$APP_BIN"; \
	open "$$APP_BIN"

test: gen ## Run ClipbaraTests unit test suite
	@xcodebuild -project $(PROJECT) -scheme ClipbaraTests -configuration Debug test

dmg: ## Build signed Release DMG (no version bump or git tag)
	@bash scripts/build-release.sh

install: dmg ## Build Release DMG and install Clipbara.app to /Applications
	@pkill -f "$(APP_NAME).app" || true
	@sleep 1
	@rm -rf "/Applications/$(APP_NAME).app"
	@cp -R "build/dmg/$(APP_NAME).app" "/Applications/$(APP_NAME).app"
	@xattr -cr "/Applications/$(APP_NAME).app"
	@echo "==> Installed /Applications/$(APP_NAME).app (v$(CURRENT_VERSION))"
	@open "/Applications/$(APP_NAME).app"

bump: ## Bump version only: make bump v=1.5.7
	@if [ -z "$(VERSION_ARG)" ]; then \
		echo "ERROR: missing version. Usage: make bump v=1.5.7"; \
		exit 1; \
	fi
	@NEXT_BUILD=$$(( $(CURRENT_BUILD) + 1 )); \
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION_ARG)" $(INFO_PLIST); \
	/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $$NEXT_BUILD" $(INFO_PLIST); \
	if [ -f "$(INFO_MAS_PLIST)" ]; then \
		MAS_BUILD=$$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" $(INFO_MAS_PLIST)); \
		/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION_ARG)" $(INFO_MAS_PLIST); \
		/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $$((MAS_BUILD + 1))" $(INFO_MAS_PLIST); \
	fi; \
	echo "Bumped version: $(CURRENT_VERSION) ($(CURRENT_BUILD)) -> $(VERSION_ARG) ($$NEXT_BUILD)"

release: ## Test, bump version, build DMG, tag, push & publish GitHub Release: make release v=1.5.7
	@SKIP_TEST="$(skip_test)" bash scripts/release.sh "$(VERSION_ARG)" "$(notes)"

clean: ## Remove build artifacts and generated .xcodeproj
	@rm -rf build $(PROJECT)
	@echo "Cleaned build/ and $(PROJECT)"
