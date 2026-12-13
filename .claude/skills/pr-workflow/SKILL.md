---
name: pr-workflow
description: Branches, commits, make verify, the PR template, labels and required checks for Orchard PRs. Load before committing, pushing, or opening or updating a PR.
---

# PR workflow

## Branch and commits

- Branch `pear/<issue>-<slug>` from `origin/main` in your worktree. Spec and plan branches are `pear/spec-<slug>` and `pear/plan-<slug>`.
- Commit subjects are imperative and under 72 characters ("Add soft delete to counters"). The body says why. Add `Refs #<issue>`.
- Bring in `main` with `git merge origin/main`, after the check for protected files in `AGENTS.md`, *Environment*. Do not use `gh pr update-branch`: your worktree then cannot always follow the branch. Never rebase a pushed branch; force pushes are blocked.

## Before every push

1. `make verify` is green, including the iOS and Mac Catalyst builds.
2. `git diff origin/main...HEAD --stat` shows only what the ticket needs.
3. No secrets, personal data or pfw skill content in the diff.

## Opening the PR

- Draft, from `.github/pull_request_template.md`, titled like the ticket, with `Closes #<issue>`.
- Fill every section: what changed, why, how it was tested (test names), data safety, what changes on screen.
- Add `pear:needs-self-review`. `pear` runs the PR reviewer (the critic or Copilot) once self-review passes.

## Labels

| Label | Set by | Meaning |
| --- | --- | --- |
| `pear:claimed` | dispatcher | A worker owns the ticket |
| `pear:needs-self-review` | implementer, shepherd | The reviewer should look at the head commit |
| `pear:changes-requested` | reviewer | The implementer has work to do |
| `pear:stuck` | reviewer, watchdog | Needs re-planning or Brian |
| `needs:brian` | any agent | A question is waiting on Brian |
| `approved:*` | Brian only | A gate is passed |
| `testflight` | Brian only | `pear` builds this PR and sends it to TestFlight as the same Orchard app |
| `model:fallback` | `pear` | Fable was not available; the shaper, planner, high-risk reviewer or high-risk critic ran on Opus |
| `risk:high`, `ui:small` | planner | High-risk review on Fable; small UI change without wireframes |

## Required to merge

`lint`, `test`, `pear/self-review`, `pear/pr-review`, every conversation resolved, and Brian's review on code-owned paths (specs, plans, `Package.resolved`, agent rules, CI). The shepherd turns on auto-merge; nobody merges by hand.
