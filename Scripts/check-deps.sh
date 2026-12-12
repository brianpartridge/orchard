#!/bin/bash
# Enforces Orchard's module rules (orchard-architecture skill):
#   - an applet target (<Name>Applet) never depends on Shell, AppletRegistry or another applet
#   - Shell reaches applets only through AppletRegistry
#   - AppletKit, Platform and DesignSystem never depend on Shell, the registry or an applet

set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
package="$root/OrchardKit"

if [ ! -f "$package/Package.swift" ]; then
  echo "check-deps: no OrchardKit/Package.swift yet; skipping"
  exit 0
fi

violations="$(cd "$package" && swift package dump-package | jq -r '
  .targets[]
  | select(.type == "regular")
  | .name as $target
  | [(.dependencies // [])[] | ((.byName // .target // .product) | .[0])] as $deps
  | if ($target | endswith("Applet")) then
      $deps[] | select(. == "Shell" or . == "AppletRegistry" or endswith("Applet"))
      | "\($target) must not depend on \(.)"
    elif $target == "Shell" then
      $deps[] | select(endswith("Applet"))
      | "Shell must reach \(.) through AppletRegistry"
    elif ($target == "AppletKit" or $target == "Platform" or $target == "DesignSystem") then
      $deps[] | select(. == "Shell" or . == "AppletRegistry" or endswith("Applet"))
      | "\($target) is a foundation module and must not depend on \(.)"
    else empty end
')"

if [ -n "$violations" ]; then
  echo "x module rules broken:"
  echo "$violations" | sed 's/^/    /'
  exit 1
fi
echo "check-deps: module rules hold"
