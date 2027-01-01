#!/bin/bash
# Enforces Orchard's module rules (orchard-architecture skill):
#   - an applet target (<Name>Applet) never depends on Shell, AppletRegistry or another applet
#   - Shell reaches applets only through AppletRegistry
#   - Platform and DesignSystem never depend on Shell, the registry or an applet
#   - AppletKit depends on no other module here: only on Apple's and Point-Free's libraries
#   - only the HomeKit applets depend on HomeKitClient, and it depends on no other module here
#   - pear and the app's modules never depend on each other, also not in tests
#
# Usage: check-deps.sh [root]. The root is the repo by default; tests pass a
# small tree of their own.

set -euo pipefail

root="$(cd "${1:-$(dirname "$0")/..}" && pwd)"
package="$root/OrchardKit"

if [ ! -f "$package/Package.swift" ]; then
  echo "check-deps: no OrchardKit/Package.swift yet; skipping"
  exit 0
fi

# A pear worker already runs in a sandbox, and macOS does not allow a second one.
swiftpm_flags=()
if [ "${PEAR_OUTER_SANDBOX:-}" = "1" ]; then
  swiftpm_flags+=(--disable-sandbox --cache-path "$HOME/Development/pear/builds/package-cache")
fi

violations="$(swift package --package-path "$package" ${swiftpm_flags[@]+"${swiftpm_flags[@]}"} dump-package | jq -r '
  def is_pear: IN("PearCore", "pear", "PearCoreTests");
  def uses_homekit: IN("HomeKitBrowserApplet", "ComfortZoneApplet");
  [.targets[].name] as $modules
  | .targets[]
  | .name as $target
  | [(.dependencies // [])[] | ((.byName // .target // .product) | .[0])] as $deps
  | ($deps[] | select(IN($modules[]) and is_pear != ($target | is_pear))
      | "\($target) must not depend on \(.); pear and the app are separate"),
    (select(.type == "regular" and ($target | uses_homekit | not))
      | $deps[] | select(. == "HomeKitClient")
      | "\($target) must not depend on HomeKitClient; only the HomeKit applets use it"),
    if .type != "regular" then empty
    elif ($target | endswith("Applet")) then
      $deps[] | select(. == "Shell" or . == "AppletRegistry" or endswith("Applet"))
      | "\($target) must not depend on \(.)"
    elif $target == "Shell" then
      $deps[] | select(endswith("Applet"))
      | "Shell must reach \(.) through AppletRegistry"
    elif $target == "AppletKit" then
      $deps[] | select(IN($modules[]))
      | "AppletKit depends only on Apple and Point-Free libraries, not on \(.)"
    elif $target == "HomeKitClient" then
      $deps[] | select(IN($modules[]))
      | "HomeKitClient depends on no other module, not on \(.)"
    elif ($target == "Platform" or $target == "DesignSystem") then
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
