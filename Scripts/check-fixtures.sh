#!/bin/bash
# Migration fixtures are snapshots of an applet's sandbox directory at each
# shipped schema version (OrchardKit/Tests/Fixtures/<applet-id>/v<N>/). A PR may
# add fixtures but never change, rename or delete a file in one, because that
# would hide data loss.
# Usage: Scripts/check-fixtures.sh [base-ref]   (default: origin/main)

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
base="${1:-origin/main}"
cd "$root"

if ! git rev-parse --verify --quiet "$base" >/dev/null; then
  echo "check-fixtures: $base not found; skipping"
  exit 0
fi

merge_base="$(git merge-base HEAD "$base")"
changed="$(git diff --name-only --diff-filter=DMRT "$merge_base" HEAD -- OrchardKit/Tests/Fixtures)"

if [ -n "$changed" ]; then
  echo "x fixtures are immutable once merged; add a new v<N>/ fixture instead:"
  echo "$changed" | sed 's/^/    /'
  exit 1
fi
echo "check-fixtures: shipped fixtures unchanged"
