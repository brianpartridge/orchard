#!/bin/bash
# Fails when code reaches storage outside Platform, or uses patterns Orchard
# bans (see AGENTS.md "Non-negotiables"). Prints file:line for every hit.
#
# Usage: lint-sandbox.sh [root]. The root is the repo by default; tests pass a
# small tree of their own.

set -uo pipefail

root="$(cd "${1:-$(dirname "$0")/..}" && pwd)"
sources="$root/OrchardKit/Sources"
tests="$root/OrchardKit/Tests"
app="$root/App"

if [ ! -d "$sources" ] && [ ! -d "$app" ]; then
  echo "lint-sandbox: no OrchardKit/Sources or App yet; skipping"
  exit 0
fi

failures=0

check() {
  local pattern="$1" why="$2"
  shift 2
  local hits
  hits="$(grep -rnE --include='*.swift' "$pattern" "$@" 2>/dev/null || true)"
  report "$why" "$hits"
}

report() {
  local why="$1" hits="$2"
  if [ -n "$hits" ]; then
    echo "x $why"
    echo "$hits" | sed "s|$root/|    |"
    failures=$((failures + 1))
  fi
}

# Every module except the named ones.
modules_except() {
  local directory name keep
  for directory in "$sources"/*; do
    [ -d "$directory" ] || continue
    name="$(basename "$directory")"
    keep=1
    for excluded in "$@"; do
      [ "$name" = "$excluded" ] && keep=0
    done
    [ "$keep" -eq 1 ] && echo "$directory"
  done
}

outside_platform=()
while IFS= read -r directory; do outside_platform+=("$directory"); done < <(modules_except Platform)
# PearCore and pear are a Mac tool that the app never imports, so the storage and
# print rules are not for them.
app_outside_platform=()
while IFS= read -r directory; do app_outside_platform+=("$directory"); done < <(modules_except Platform PearCore pear)
# The app target is as thin as an applet: it reaches storage through Platform too.
if [ -d "$app" ]; then
  outside_platform+=("$app")
  app_outside_platform+=("$app")
fi

if [ "${#app_outside_platform[@]}" -gt 0 ]; then
  check 'UserDefaults(\.standard|\(suiteName)' "Only Platform touches UserDefaults; use the injected KeyValueStore or @Shared(.appStorage)" "${app_outside_platform[@]}"
  check 'NSUbiquitousKeyValueStore' "Only Platform touches iCloud key-value storage; use the scoped KeyValueStore" "${app_outside_platform[@]}"
  check 'FileManager\.default' "Only Platform resolves directories; use AppletFileSystem" "${app_outside_platform[@]}"
  check 'SecItem(Add|Update|CopyMatching|Delete)' "Only Platform touches the keychain; use KeychainClient" "${app_outside_platform[@]}"
fi
if [ "${#outside_platform[@]}" -gt 0 ]; then
  check 'UNUserNotificationCenter' "Only Platform talks to UNUserNotificationCenter; use NotificationClient" "${outside_platform[@]}"
  check 'BGTaskScheduler' "Only Platform registers background tasks" "${outside_platform[@]}"
fi

# Platform differences live in DesignSystem, Platform and Shell only.
platform_neutral=()
while IFS= read -r directory; do platform_neutral+=("$directory"); done < <(modules_except DesignSystem Platform Shell)
if [ "${#platform_neutral[@]}" -gt 0 ]; then
  check 'targetEnvironment\(macCatalyst\)|os\((iOS|macOS)\)' "Platform checks belong in DesignSystem, Platform or Shell; applets are platform-agnostic" "${platform_neutral[@]}"
  check '^import (UIKit|AppKit)' "Applets and AppletKit are SwiftUI only; UIKit and AppKit stay in DesignSystem, Platform and Shell" "${platform_neutral[@]}"
fi

# HomeKit's classes stay in HomeKitClient, which gives the applets Sendable values.
# An import can have attributes, an access level or a kind, and an indent under #if.
outside_homekit=()
while IFS= read -r directory; do outside_homekit+=("$directory"); done < <(modules_except HomeKitClient)
for directory in "$tests" "$app"; do
  [ -d "$directory" ] && outside_homekit+=("$directory")
done
if [ "${#outside_homekit[@]}" -gt 0 ]; then
  check '^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*([a-z]+[[:space:]]+)?import[[:space:]]+([a-z]+[[:space:]]+)?HomeKit([^A-Za-z0-9_]|$)' "Only HomeKitClient imports HomeKit; a HomeKit applet uses HomeKitClient" "${outside_homekit[@]}"
fi

# Only Comfort Zone writes to HomeKit. HomeKit Browser's proof that it changes
# nothing is that it cannot reach the writer (plan 0003, #253).
writer_paths=()
for directory in "$sources" "$tests" "$app"; do
  [ -d "$directory" ] && writer_paths+=("$directory")
done
if [ "${#writer_paths[@]}" -gt 0 ]; then
  writers="$(grep -rnE --include='*.swift' 'HomeKitWriter|homeKitWriter' "${writer_paths[@]}" 2>/dev/null \
    | grep -vF -e "$sources/HomeKitClient/" -e "$sources/Applets/ComfortZone/" \
      -e "$tests/HomeKitClientTests/" -e "$tests/ComfortZoneAppletTests/" || true)"
  report "Only Comfort Zone writes to HomeKit; HomeKitWriter stays in HomeKitClient and ComfortZone" "$writers"
fi

# Notifications: no app-wide removal, not even in Platform or Shell.
check 'removeAllPendingNotificationRequests|removeAllDeliveredNotifications' "Never remove every notification; cancel this applet's own ids with NotificationClient.cancelAll()" "$sources"

# Data safety.
check 'eraseDatabaseOnSchemaChange' "Never erase databases, not even in DEBUG" "$sources"
check 'DROP[[:space:]]+(TABLE|INDEX|VIEW|TRIGGER)|ALTER[[:space:]]+TABLE.*DROP' "Migrations only add" "$sources"
check 'DELETE[[:space:]]+FROM' "Deletes are soft: set deletedAt" "$sources"
if [ -d "$sources/Applets" ]; then
  check '\.delete\(\)' "Deletes are soft: set deletedAt" "$sources/Applets"
  # With no path, SQLiteData opens a file outside the applet's sandbox directory.
  if hits="$(python3 "$(dirname "$0")/find-unscoped-databases.py" "$sources/Applets")"; then
    report "An applet opens its database with defaultDatabase(path:) inside its sandbox directory" "$hits"
  else
    echo "x find-unscoped-databases.py failed"
    failures=$((failures + 1))
  fi
fi
# pear deletes the build products of merged work (#77) with one call, in this one file.
build_products="$sources/PearCore/BuildProducts.swift"
removals="$(grep -rnE --include='*.swift' 'removeItem\(' "$sources" 2>/dev/null | grep -vF "$build_products:" || true)"
if [ -f "$build_products" ] && [ "$(grep -cE 'removeItem\(' "$build_products")" -gt 1 ]; then
  removals="$(printf '%s\n%s' "$removals" "$(grep -nE 'removeItem\(' "$build_products" | sed "s|^|$build_products:|")")"
fi
if [ -n "$removals" ]; then
  echo "x Never delete files; move them to quarantine through Platform"
  echo "$removals" | sed -e '/^$/d' -e "s|$root/|    |"
  failures=$((failures + 1))
fi

# CloudKit-ready schemas: UUID primary keys, no UNIQUE constraints.
check '[^A-Za-z_]UNIQUE([^A-Za-z_]|$)' "No UNIQUE constraints; CloudKit cannot enforce them across devices" "$sources"
check 'AUTOINCREMENT|INTEGER[[:space:]]+PRIMARY[[:space:]]+KEY' "Primary keys are UUIDs, never auto-incrementing integers" "$sources"

# Nobody opens previews, so they are only code to maintain.
check '#Preview|PreviewProvider|previewValue' "No SwiftUI previews" "$sources" "$tests" "$root/App"

# Structured concurrency and logging.
check '^import Combine' "No Combine; use structured concurrency" "$sources" "$tests"
check 'DispatchQueue|Task\.detached|Timer\.' "No DispatchQueue, Task.detached or Timer; use structured concurrency and clocks" "$sources"

app_modules=()
while IFS= read -r directory; do app_modules+=("$directory"); done < <(modules_except PearCore pear)
if [ "${#app_modules[@]}" -gt 0 ]; then
  check '(^|[^A-Za-z.])print\(' "No print; use the scoped os.Logger" "${app_modules[@]}"
fi

if [ -d "$tests" ]; then
  check 'Task\.sleep|(^|[^A-Za-z.])sleep\(|usleep\(' "Tests never sleep; advance a TestClock" "$tests"
  check 'XCTestExpectation|wait\(for:|fulfillment\(of:' "Tests never wait on expectations" "$tests"
fi

if [ "$failures" -gt 0 ]; then
  echo "lint-sandbox: $failures rule(s) broken"
  exit 1
fi
echo "lint-sandbox: clean"
