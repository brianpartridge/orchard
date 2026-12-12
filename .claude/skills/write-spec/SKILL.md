---
name: write-spec
description: How the shaper turns an idea into an Orchard spec - which questions to ask Brian, how to ask them asynchronously, and how to fill docs/specs/_template.md. Load when shaping an idea or revising a spec PR.
---

# Writing a spec

A spec is good when Brian can approve it from his phone in five minutes and the planner can break it into tickets without asking anything.

## Questions worth asking

Ask only what changes the build. Pick from these, at most five per round, each with your recommended answer:

- **Job:** when would Brian open this, and what does he want to have done when he closes it?
- **Data:** what must be kept, for how long, and what would losing it cost? Is any of it sensitive (keychain) or large (files)?
- **Screens:** the one screen that must exist on day one; what can wait.
- **Time:** anything scheduled, recurring or time-zone sensitive? Notifications? How many pending at once?
- **Links:** what should `orchard://<id>/...` open or do? Which actions must never be a link?
- **Outside world:** network, HealthKit, location, contacts? (Each is a new capability and needs a plan decision.)
- **Sync:** should this applet's data follow Brian to his other devices through iCloud? Recommend "no" unless he asked for it; sync can be turned on later without migrating data.
- **Platforms:** anything the Mac cannot do that this applet needs? Default: iPhone, iPad and Mac.
- **Look:** is there an existing app or screen it should feel like? This sets the visual score.
- **Not doing:** what is explicitly out of scope for the first version?

## Asking asynchronously

Post one comment, numbered, with a recommended answer per question, so "1-4 yes, 5: weekly" is a complete reply. Add `needs:brian` and stop. `pear` then reopens you in a Remote Control session (`PEAR_SESSION=question`), where you ask the same questions with `AskUserQuestion`, recommended answer first, so Brian can answer with a tap. Copy his answers onto the idea. Never ask the same question twice; if an answer was unclear, quote it and offer two concrete readings.

## Filling the template

Use `docs/specs/_template.md`. Every section is filled, even with "None".

- **Visual score (0–5):** 0 no UI change; 1 copy or a control on an existing screen; 2 one new simple screen; 3 a new flow or custom layout; 4 a new applet with standard screens; 5 a new applet with custom interaction or data visualisation.
- **Data and data safety:** tables and fields, what is soft-deleted, what a migration from nothing looks like, what must survive an app update. Tables follow CloudKit's rules (UUID keys, no `UNIQUE`, defaults on `NOT NULL`) even when nothing syncs.
- **Platforms and sync:** which platforms (default all three) and whether data syncs (default no).
- **Acceptance criteria:** observable outcomes in Brian's words ("After a relaunch, counters keep their values"), not implementation steps.
- **Assumptions:** everything you decided without asking. Brian scans this first.

Number specs `NNNN` in order, starting from the highest existing number plus one.
