# Orchard developer commands. `make verify` runs everything CI runs.

SHELL := /bin/bash

PEAR_WORKER ?= local
SIM_NAME ?= pear-$(PEAR_WORKER)
# One pinned simulator model and runtime for every machine, so snapshots match.
SIM_DEVICE ?= iPhone 17 Pro
SIM_OS ?= 27.2
SIM_RUNTIME ?= com.apple.CoreSimulator.SimRuntime.iOS-$(subst .,-,$(SIM_OS))
WORKSPACE ?= Orchard.xcworkspace
SCHEME ?= Orchard
TEST_PLAN ?= Orchard
# A short plan that launches the Mac Catalyst app and checks the launcher appears.
MAC_TEST_PLAN ?= MacSmoke
# Build products stay inside the worktree, so parallel workers never share
# DerivedData and the sandbox needs no extra write access.
DERIVED_DATA ?= .build/xcode
PACKAGE := OrchardKit
FORMAT_DIRS := $(wildcard App AppUITests OrchardKit Tools)
BEAUTIFY := $(shell command -v xcbeautify >/dev/null 2>&1 && echo "| xcbeautify" || echo "")
# Extra xcodebuild flags. CI skips the macro trust prompt here; see ci.yml.
XCODE_FLAGS ?=
# Ours stay apart from it: make drops += on a variable set on the command line.
XCODE_PACKAGE_FLAGS :=
SWIFTPM_FLAGS :=

# Build exactly what the lockfile says, once there is one.
ifneq ($(wildcard $(PACKAGE)/Package.resolved),)
XCODE_PACKAGE_FLAGS += -onlyUsePackageVersionsFromResolvedFile
SWIFTPM_FLAGS += --only-use-versions-from-resolved-file
endif

# pear's workers already run in a sandbox, and macOS does not allow a second one
# inside it. SwiftPM and Xcode then rely on the worker's sandbox.
ifeq ($(PEAR_OUTER_SANDBOX),1)
XCODE_PACKAGE_FLAGS += -IDEPackageSupportDisableManifestSandbox=1 -IDEPackageSupportDisablePluginExecutionSandbox=1
SWIFTPM_FLAGS += --disable-sandbox
endif

# pipefail keeps a failed build from hiding behind xcbeautify. It is set here
# because macOS's make 3.81 ignores .SHELLFLAGS.
XCODEBUILD = set -o pipefail; xcodebuild -workspace $(WORKSPACE) -scheme $(SCHEME) -derivedDataPath $(DERIVED_DATA) -quiet $(XCODE_FLAGS) $(XCODE_PACKAGE_FLAGS) ARCHS=arm64
# The Mac app runs on this machine only, so it needs no certificate. Its own
# bundle id keeps tests away from the real app's data.
MAC_SETTINGS := CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  ORCHARD_BUNDLE_ID=net.brianpartridge.orchard.smoke-$(PEAR_WORKER)

.PHONY: verify format format-check lint build build-mac test test-host test-ios test-mac simulator install-pear

verify: format-check lint build build-mac test

format:
	@if [ -n "$(FORMAT_DIRS)" ]; then swift format --in-place --recursive $(FORMAT_DIRS); fi

format-check:
	@if [ -n "$(FORMAT_DIRS)" ]; then swift format lint --strict --recursive $(FORMAT_DIRS); else echo "format-check: nothing to check yet"; fi

lint:
	Scripts/lint-sandbox.sh
	Scripts/check-package.sh
	Scripts/check-deps.sh
	Scripts/check-fixtures.sh
	python3 Scripts/tests/test_guard.py
	python3 Scripts/tests/test_makefile.py

# Builds the app and its tests, so `make test-ios` has nothing left to build while
# the simulator runs.
build:
	@if [ -d $(WORKSPACE) ]; then \
	  $(XCODEBUILD) build-for-testing -testPlan $(TEST_PLAN) -destination 'generic/platform=iOS Simulator' $(BEAUTIFY); \
	else echo "build: no $(WORKSPACE) yet"; fi

# The same target, built for Mac Catalyst.
build-mac:
	@if [ -d $(WORKSPACE) ]; then \
	  $(XCODEBUILD) build-for-testing -testPlan $(MAC_TEST_PLAN) -destination 'generic/platform=macOS,variant=Mac Catalyst' $(MAC_SETTINGS) $(BEAUTIFY); \
	else echo "build-mac: no $(WORKSPACE) yet"; fi

test: test-host test-ios test-mac

# Logic tests on the Mac host: no simulator, seconds not minutes. One at a time,
# because TestStore changes a hook that the whole process shares.
test-host:
	@if [ -f $(PACKAGE)/Package.swift ]; then swift test --package-path $(PACKAGE) --no-parallel $(SWIFTPM_FLAGS); else echo "test-host: no package yet"; fi

# Views and snapshots in the pinned simulator.
test-ios: simulator
	@if [ -d $(WORKSPACE) ]; then \
	  $(XCODEBUILD) test -testPlan $(TEST_PLAN) -destination "platform=iOS Simulator,name=$(SIM_NAME),OS=$(SIM_OS)" $(BEAUTIFY); \
	else echo "test-ios: no $(WORKSPACE) yet"; fi

# Launch smoke test of the Mac Catalyst app. Snapshots stay on the iOS simulator.
test-mac:
	@if [ -d $(WORKSPACE) ]; then \
	  $(XCODEBUILD) test -testPlan $(MAC_TEST_PLAN) -destination 'platform=macOS,variant=Mac Catalyst' $(MAC_SETTINGS) $(BEAUTIFY); \
	else echo "test-mac: no $(WORKSPACE) yet"; fi

# Creates this worker's simulator if it does not exist. Never erases one.
# No pipefail here: grep -q stops reading early, which would look like a failure.
simulator:
	@xcrun simctl list devices "iOS $(SIM_OS)" | grep -q "^ *$(SIM_NAME) (" \
	  || xcrun simctl create "$(SIM_NAME)" "$(SIM_DEVICE)" "$(SIM_RUNTIME)" >/dev/null

# Builds the dispatcher for this Mac. Brian runs it; pear never updates itself.
install-pear:
	swift build -c release --package-path $(PACKAGE) --product pear $(SWIFTPM_FLAGS)
