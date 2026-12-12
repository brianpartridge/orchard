#!/bin/bash
# Orchard has one package manifest and one lockfile, both in OrchardKit. Xcode
# looks for a lockfile in the workspace, so a link to the real one may live there.
# Usage: Scripts/check-package.sh [repo-root]   (default: this repo)

set -euo pipefail

root="$(cd "${1:-$(dirname "$0")/..}" && pwd -P)"
manifest="OrchardKit/Package.swift"
lockfile="OrchardKit/Package.resolved"
cd "$root"

# Tracked files, and new ones that git does not ignore.
files_named() {
  git ls-files --cached --others --exclude-standard -- ":(glob)**/$1"
}

# Plain assignments, so a git failure stops the script instead of passing it.
manifests="$(files_named Package.swift)"
lockfiles="$(files_named Package.resolved)"

failures=0
fail() {
  echo "x $1"
  failures=$((failures + 1))
}

while IFS= read -r file; do
  [ -z "$file" ] || [ "$file" = "$manifest" ] || fail "$file is a second manifest; add a target to $manifest instead"
done <<<"$manifests"

while IFS= read -r file; do
  if [ -z "$file" ] || [ "$file" = "$lockfile" ]; then continue; fi
  if [ ! -L "$file" ]; then
    fail "$file is a second lockfile; make it a relative link to $lockfile"
  elif [[ "$(readlink "$file")" = /* ]]; then
    fail "$file is an absolute link, which breaks in every other checkout; make it relative"
  elif [ ! "$file" -ef "$lockfile" ]; then
    fail "$file must link to $lockfile"
  fi
done <<<"$lockfiles"

if [ -L "$lockfile" ]; then fail "$lockfile must be the real file, not a link"; fi

if [ "$failures" -gt 0 ]; then
  echo "check-package: $failures problem(s)"
  exit 1
fi
echo "check-package: one manifest and one lockfile at most"
