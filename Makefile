# Orchard developer commands. `make verify` runs everything CI runs.

SHELL := /bin/bash
.SHELLFLAGS := -o pipefail -c

PEAR_WORKER ?= local
SIM_NAME ?= pear-$(PEAR_WORKER)
# One pinned simulator model for every machine, so snapshots match.
SIM_DEVICE ?= iPhone 17 Pro
WORKSPACE ?= Orchard.xcworkspace
SCHEME ?= Orchard
TEST_PLAN ?= Orchard
# A short plan that launches the Mac Catalyst app and checks the launcher appears.
MAC_TEST_PLAN ?= MacSmoke
# Build products stay inside the worktree, so parallel workers never share
# DerivedData and the sandbox needs no extra write access.
DERIVED_DATA ?= .build/xcode
PACKAGE := OrchardKit
FORMAT_DIRS := $(wildcard App OrchardKit Tools)
BEAUTIFY := $(shell command -v xcbeautify >/dev/null 2>&1 && echo "| xcbeautify" || echo "")
XCODEBUILD := xcodebuild -workspace $(WORKSPACE) -scheme $(SCHEME) -derivedDataPath $(DERIVED_DATA) -quiet

.PHONY: verify format format-check lint build build-mac test test-host test-ios test-mac simulator

verify: format-check lint build build-mac test

format:
	@if [ -n "$(FORMAT_DIRS)" ]; then swift format --in-place --recursive $(FORMAT_DIRS); fi

format-check:
	@if [ -n "$(FORMAT_DIRS)" ]; then swift format lint --strict --recursive $(FORMAT_DIRS); else echo "format-check: nothing to check yet"; fi

lint:
	Scripts/lint-sandbox.sh
	Scripts/check-deps.sh
	Scripts/check-fixtures.sh
	python3 Scripts/tests/test_guard.py

build:
	@if [ -d $(WORKSPACE) ]; then \
	  $(XCODEBUILD) build -destination 'generic/platform=iOS Simulator' $(BEAUTIFY); \
	else echo "build: no $(WORKSPACE) yet"; fi

# The same target, built for Mac Catalyst.
build-mac:
	@if [ -d $(WORKSPACE) ]; then \
	  $(XCODEBUILD) build -destination 'generic/platform=macOS,variant=Mac Catalyst' $(BEAUTIFY); \
	else echo "build-mac: no $(WORKSPACE) yet"; fi

test: test-host test-ios test-mac

# Logic tests on the Mac host: no simulator, seconds not minutes.
test-host:
	@if [ -f $(PACKAGE)/Package.swift ]; then cd $(PACKAGE) && swift test --parallel; else echo "test-host: no package yet"; fi

# Views and snapshots in the pinned simulator.
test-ios: simulator
	@if [ -d $(WORKSPACE) ]; then \
	  $(XCODEBUILD) test -testPlan $(TEST_PLAN) -destination "platform=iOS Simulator,name=$(SIM_NAME)" $(BEAUTIFY); \
	else echo "test-ios: no $(WORKSPACE) yet"; fi

# Launch smoke test of the Mac Catalyst app. Snapshots stay on the iOS simulator.
test-mac:
	@if [ -d $(WORKSPACE) ]; then \
	  $(XCODEBUILD) test -testPlan $(MAC_TEST_PLAN) -destination 'platform=macOS,variant=Mac Catalyst' $(BEAUTIFY); \
	else echo "test-mac: no $(WORKSPACE) yet"; fi

# Creates this worker's simulator if it does not exist. Never erases one.
simulator:
	@xcrun simctl list devices | grep -q "$(SIM_NAME) (" || xcrun simctl create "$(SIM_NAME)" "$(SIM_DEVICE)" >/dev/null
