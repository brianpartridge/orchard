#!/bin/zsh
# Xcode Cloud runs this after it clones the repo, before it resolves packages.
#
# 1. Nobody can answer Xcode's macro trust prompt on Xcode Cloud. Brian approves
#    every change to Package.resolved, so the macros are already reviewed.
# 2. The app shows which commit and build it is. Shared.xcconfig includes the
#    file written here; without it, a local build shows `local`.

set -euo pipefail

: "${CI_PRIMARY_REPOSITORY_PATH:?Xcode Cloud sets CI_PRIMARY_REPOSITORY_PATH}"
: "${CI_COMMIT:?Xcode Cloud sets CI_COMMIT}"
: "${CI_BUILD_NUMBER:?Xcode Cloud sets CI_BUILD_NUMBER}"

defaults write com.apple.dt.Xcode IDESkipMacroFingerprintValidation -bool YES

{
  echo "// Written by ci_scripts/ci_post_clone.sh on Xcode Cloud. Git ignores it."
  echo "ORCHARD_GIT_SHA = $CI_COMMIT"
  echo "CURRENT_PROJECT_VERSION = $CI_BUILD_NUMBER"
} >| "$CI_PRIMARY_REPOSITORY_PATH/App/Config/Generated.xcconfig"
