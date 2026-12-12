#!/bin/zsh
# Xcode Cloud runs this after each xcodebuild action. For a signed archive, it
# writes the tester notes TestFlight shows ("What to Test"):
#   Release      the most recent squash-merged PR titles on main
#   Release Mac  the PR titles merged in the last day (it runs nightly)
#   PR Build     the pull request number, its commits, and whether it adds
#                migrations, so Brian can decide before opening an applet

set -euo pipefail

if [[ -z "${CI_APP_STORE_SIGNED_APP_PATH:-}" ]]; then
  exit 0
fi

cd "$CI_PRIMARY_REPOSITORY_PATH"
git fetch --deepen 50 >/dev/null 2>&1 || true
mkdir -p TestFlight
notes=TestFlight/WhatToTest.en-US.txt

case "${CI_WORKFLOW:-}" in
  "Release")
    {
      echo "Build $CI_BUILD_NUMBER from ${CI_COMMIT:0:7}"
      echo
      git log -10 --first-parent --pretty=format:'- %s'
      echo
    } >| "$notes"
    ;;
  "Release Mac")
    {
      echo "Mac build $CI_BUILD_NUMBER from ${CI_COMMIT:0:7}"
      echo
      git log --since="25 hours ago" --first-parent --pretty=format:'- %s'
      echo
    } >| "$notes"
    ;;
  "PR Build")
    # Only the PR's own commits, when the target branch can be fetched.
    range=(-10)
    if [[ -n "${CI_PULL_REQUEST_TARGET_BRANCH:-}" ]] &&
      git fetch --depth 50 origin "$CI_PULL_REQUEST_TARGET_BRANCH" >/dev/null 2>&1; then
      range=(-20 FETCH_HEAD..HEAD)
    fi
    migrations="no"
    if [[ "${range[-1]}" == *..* ]] &&
      git diff --name-only "${range[-1]}" -- OrchardKit/Sources | grep -qi migration; then
      migrations="yes: opening a changed applet migrates its data (after a backup)"
    elif [[ "${range[-1]}" != *..* ]]; then
      migrations="unknown"
    fi
    {
      echo "PR #${CI_PULL_REQUEST_NUMBER:-?}, not merged yet. Build $CI_BUILD_NUMBER."
      echo "Adds migrations: $migrations"
      echo
      git log "${range[@]}" --no-merges --pretty=format:'- %s'
      echo
    } >| "$notes"
    ;;
esac
