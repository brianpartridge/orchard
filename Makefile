# Orchard developer commands. `make verify` runs everything CI runs.

SHELL := /bin/bash

PEAR_WORKER ?= local
WORKSPACE ?= Orchard.xcworkspace
SCHEME ?= Orchard
# Build products stay inside the worktree, so parallel builds never share DerivedData.
DERIVED_DATA ?= .build/xcode
PACKAGE := OrchardKit
FORMAT_DIRS := $(wildcard App OrchardKit Tools)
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
# The compiler starts each macro in a sandbox of its own.
XCODE_PACKAGE_FLAGS += 'OTHER_SWIFT_FLAGS=$$(inherited) -disable-sandbox'
SWIFTPM_FLAGS += --disable-sandbox
# Packages are git repositories, and the worker's sandbox allows no new one inside the
# worktree. So each worktree has a folder for its build products outside it.
WORKER_BUILDS := $(HOME)/Development/pear/builds/$(notdir $(CURDIR))
DERIVED_DATA := $(WORKER_BUILDS)/xcode
SWIFTPM_FLAGS += --scratch-path $(WORKER_BUILDS)/swiftpm
# Workers share a package cache, but not with Brian's own builds: those run outside the
# sandbox, and git starts the hooks of a cached repository.
WORKER_CACHE := $(HOME)/Development/pear/builds/package-cache
XCODE_PACKAGE_FLAGS += -packageCachePath $(WORKER_CACHE)
SWIFTPM_FLAGS += --cache-path $(WORKER_CACHE)
endif

# pipefail keeps a failed build from hiding behind xcbeautify. It is set here
# because macOS's make 3.81 ignores .SHELLFLAGS.
XCODEBUILD = set -o pipefail; xcodebuild -workspace $(WORKSPACE) -scheme $(SCHEME) -derivedDataPath $(DERIVED_DATA) -quiet $(XCODE_FLAGS) $(XCODE_PACKAGE_FLAGS) ARCHS=arm64
# The Mac app runs on this machine only, so it needs no certificate. Its own
# bundle id and URL scheme keep this build away from the real app's data and links.
# macOS refuses to start an ad hoc signed app with iCloud or push. ORCHARD_CLOUDKIT=NO
# signs it with App/OrchardLocal.entitlements, which has neither, and the app then
# touches no CloudKit container (see App/Config/Shared.xcconfig). It has no HomeKit
# either, which is restricted too, and ORCHARD_HOMEKIT=NO keeps the app from asking
# for Home data.
MAC_SETTINGS := CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  ORCHARD_BUNDLE_ID=net.brianpartridge.orchard.smoke-$(PEAR_WORKER) ORCHARD_URL_SCHEME=orchard-smoke-$(PEAR_WORKER) \
  ORCHARD_CLOUDKIT=NO ORCHARD_HOMEKIT=NO

# Release archives with no signing. Xcode Cloud signs its own; these show that the
# app archives for both platforms. They are not part of verify.
ARCHIVES = $(DERIVED_DATA)/Archives
ARCHIVE_SETTINGS := CODE_SIGNING_ALLOWED=NO

.PHONY: verify format format-check lint resolve build build-mac archive archive-mac test test-host install-pear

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
	python3 Scripts/check-privacy-manifest.py
	python3 Scripts/tests/test_guard.py
	python3 Scripts/tests/test_makefile.py
	python3 Scripts/tests/test_ci_scripts.py
	python3 Scripts/tests/test_ci_scope.py
	python3 Scripts/tests/test_lints.py
	python3 Scripts/tests/test_privacy_manifest.py

# Downloads the packages for SwiftPM and for Xcode, so CI can save them.
resolve:
	swift package resolve --package-path $(PACKAGE) $(SWIFTPM_FLAGS)
	$(XCODEBUILD) -resolvePackageDependencies $(BEAUTIFY)

# Compiles the iOS app for the simulator. No simulator starts.
build:
	@if [ -d $(WORKSPACE) ]; then \
	  $(XCODEBUILD) build -destination 'generic/platform=iOS Simulator' $(BEAUTIFY); \
	else echo "build: no $(WORKSPACE) yet"; fi

# The same target, built for Mac Catalyst.
build-mac:
	@if [ -d $(WORKSPACE) ]; then \
	  $(XCODEBUILD) build -destination 'generic/platform=macOS,variant=Mac Catalyst' $(MAC_SETTINGS) $(BEAUTIFY); \
	else echo "build-mac: no $(WORKSPACE) yet"; fi

archive:
	$(XCODEBUILD) archive -destination 'generic/platform=iOS' -archivePath $(ARCHIVES)/Orchard-iOS.xcarchive $(ARCHIVE_SETTINGS) $(BEAUTIFY)

archive-mac:
	$(XCODEBUILD) archive -destination 'generic/platform=macOS,variant=Mac Catalyst' -archivePath $(ARCHIVES)/Orchard-Mac.xcarchive $(ARCHIVE_SETTINGS) $(BEAUTIFY)

test: test-host

# Every test is in the package and runs on the Mac host, with no app and no
# simulator. One at a time, because TestStore changes a hook that the whole process shares.
# Then the speed budget: a warning over 60 seconds for the suite (see the testing skill).
# swift test writes a results file only for a kind of test that ran, so the marker
# lets the budget skip a file from an earlier run.
TEST_RESULTS := .build/test-results/host.xml
TEST_STARTED := .build/test-results/started
test-host:
	@if [ -f $(PACKAGE)/Package.swift ]; then \
	  mkdir -p $(dir $(TEST_RESULTS)) && \
	  touch $(TEST_STARTED) && \
	  swift test --package-path $(PACKAGE) --no-parallel --xunit-output $(TEST_RESULTS) $(SWIFTPM_FLAGS) && \
	  python3 Scripts/check-test-budget.py $(TEST_RESULTS) --since $(TEST_STARTED); \
	else echo "test-host: no package yet"; fi

# Builds the dispatcher for this Mac. Brian runs it; pear never updates itself.
# The second file lets pear see that main has newer code than this build.
install-pear:
	swift build -c release --package-path $(PACKAGE) --product pear $(SWIFTPM_FLAGS)
	git log -1 --format=%H -- $(PACKAGE)/Sources/PearCore $(PACKAGE)/Sources/pear >$(PACKAGE)/.build/release/pear.commit
