---
name: notifications
description: Local notifications and background refresh in Orchard - per-applet isolation and budgets under iOS's 64-pending limit, identifier prefixes, no remove-all, rolling schedules, time zone and daylight-saving handling, permission UX and tests. Load when an applet schedules notifications or registers background work.
---

# Notifications and background refresh

## Isolation

Each applet schedules its own local notifications through the scoped `NotificationClient`. No applet can see, replace or remove another applet's requests.

- **Prefixed identifiers.** The client adds `<applet-id>.` to every request id it schedules and filters every list to that prefix. Within an applet, ids read `<purpose>.<key>`, so `daily.2026-12-11` becomes `quotes.daily.2026-12-11`.
- **No "remove all".** The client has no wrapper for `removeAllPendingNotificationRequests()` or `removeAllDeliveredNotifications()`. Its `cancelAll()` lists the applet's own pending and delivered requests and removes exactly those ids. Lint bans both system calls everywhere, `Platform` and `Shell` included.
- **Shared pieces stay with the shell.** Permission, the delegate, notification categories and the app icon badge are app-wide. Ask the shell for permission, name categories `<applet-id>.<name>`, and report the applet's own badge count; the shell shows the sum.
- **Grouping.** Each request's `threadIdentifier` is its applet id, so Notification Center groups them per applet.

## Budgets

iOS keeps only the 64 soonest-firing pending local notifications per app and silently drops the rest, so one applet scheduling too many could push out another's. Each applet declares a budget in its manifest; the registry test fails if budgets add up to more than 64. `NotificationClient` refuses requests beyond the applet's budget. Re-scheduling the same id replaces the request, so scheduling is idempotent.

## Rolling windows

Notification content is fixed when scheduled. For recurring content, keep a window of the next N occurrences (N at most the budget) and top it up:

- when the applet opens and when the app comes to the foreground,
- from the applet's daily background refresh (never the only trigger: background time is not guaranteed on any platform),
- when the time zone, the clock or the user's chosen time changes.

Use `UNCalendarNotificationTrigger` with date components so a delivery time stays local across daylight-saving changes.

## Permission

The applet asks through the shell only when the user turns on something that needs notifications, with a sentence saying why. If permission is denied, the settings screen explains and links to iOS Settings. Never ask at launch.

## Opening

Each notification carries `userInfo["orchard.link"]`, a deep link printed from a `Route`. Tapping it goes through the normal router (see `deep-links`). Opening the applet this way runs its pending migrations first, like any other open.

## Background tasks

Identifiers are `net.brianpartridge.orchard.<applet-id>.<task>`, declared in the manifest and in `App/Info.plist`. Work must be idempotent, short, and finish or save progress when the system expires the task. Background work never deletes or overwrites data.

## Tests

- Fix `date`, `calendar`, `timeZone` and the clock with dependency overrides.
- Use a recording `NotificationClient` and assert on the exact identifiers, trigger components and links.
- Cover: the window refills to N; a daylight-saving week; a time-zone change; the budget limit; tapping opens the right route.
- `Platform` keeps a test that schedules requests for two applets and proves that list, replace, cancel and `cancelAll()` in one leave the other's requests untouched, and another that proves the budget refusal. Never weaken them.
