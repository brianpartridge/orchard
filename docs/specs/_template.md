# Spec NNNN: <Feature name>

- **Idea:** <link to the orchard-inbox issue>
- **Applet:** <id, or "new: <id>", or "shell">
- **Visual score:** <0-5> (see the write-spec skill)
- **Platforms:** <iPhone, iPad, Mac; or say which is left out and why>
- **iCloud sync:** <no; or yes, and what syncs>

## Problem

<Two or three sentences: when Brian reaches for this and what he wants done.>

## Scope

<What the first version does, as a short list.>

## Non-goals

<What it explicitly does not do yet.>

## Screens and flow

<Each screen, its main content and actions, and how you move between them.>

## Data and data safety

| Table or store | Fields | Notes |
| --- | --- | --- |
| | | |

- What is soft-deleted, and how it is restored:
- What must survive an app update:
- Anything sensitive (keychain) or large (files):
- Tables follow CloudKit's rules: UUID primary keys, no `UNIQUE`, defaults on `NOT NULL`.

## Deep links

| Link | Opens or does |
| --- | --- |
| `orchard://<id>` | Root screen |

Links never delete, reset or overwrite data.

## Notifications and background work

<Budget, schedule, content, what tapping opens. Or "None".>

## Acceptance criteria

- [ ] <Observable outcome in Brian's words>

## Assumptions

<Everything decided without asking Brian.>

## Open questions

<Anything left for Brian. Empty when the spec is ready to approve.>
