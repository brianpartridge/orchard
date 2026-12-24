#!/bin/bash
# The database of each shipped schema version is fixed SQL text, in
# OrchardKit/Tests/<Name>AppletTests/ShippedSchemas/. A PR may add a file but
# never change, rename or delete a merged one, because that would hide data loss.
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
# Without rename detection, a renamed file is a deleted one.
changed="$(git diff --name-only --no-renames --diff-filter=DMT "$merge_base" HEAD -- ':(glob)OrchardKit/Tests/**/ShippedSchemas/**')"

if [ -n "$changed" ]; then
  echo "x a shipped schema never changes once merged; add a file for the new version instead:"
  echo "$changed" | sed 's/^/    /'
  exit 1
fi
echo "check-fixtures: shipped schemas unchanged"
