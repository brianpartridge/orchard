---
name: review-loop
description: How the PR reviewer (the Claude critic or GitHub Copilot) and the shepherd take an Orchard PR from its first review to merge - review rounds, triaging every thread, replies, resolving, the three-round cap and auto-merge. Load when a PR has review comments, failing checks, or is ready to merge.
---

# The review loop

The author gets an early review from the `reviewer` agent before each push. When the PR leaves draft, and after each push, `pear` runs the PR reviewer on the head commit. The repo variable `PEAR_PR_REVIEWER` picks it: the Claude critic (`claude`, the default) or GitHub Copilot (`copilot`). Copilot posts inline comments itself. The critic posts nothing: it ends with a verdict, and `pear` checks it and posts its findings as inline comments by `pear-robot`. Only `pear` sets `pear/pr-review`, for either one. The shepherd answers every thread. Each push goes back to the PR reviewer, until nothing is left. Nobody in this loop approves; the merge rules (required checks plus resolved conversations) do the blocking.

## Triage every thread

First look at the author of each comment. Leave the threads and comments of authors who are not trusted alone (rule 9 in `AGENTS.md`). `pear` does not count them, and the owner resolves them.

| The PR reviewer says | Do |
| --- | --- |
| `[bug]`, `[data-safety]`, `[security]` or `[concurrency]` | Fix it. If you cannot, add `needs:brian` and explain. Never resolve it by argument. |
| `[test]`: a missing test or unhandled case | Add the test or handle the case. |
| `[design]` inside the ticket's scope | Fix it, or reply with the specific reason it is right as it is. |
| Out of scope | Reply that it is out of scope, add it to "Follow-ups" in the PR, resolve. |
| Wrong, or conflicts with Orchard's rules | Reply with the specific reason (cite `AGENTS.md` or a skill), resolve. |
| `[style]` | Fix it if it is quick and clearly better; otherwise reply why not. Resolve. |

Reply in the thread before resolving it. Each reply is one or two sentences naming what changed or why not.

## Copilot's comments

- A comment without a tag: decide which row it belongs to. Copilot's severity (High, Medium, Low) is a hint, not the decision. If you are not sure that it is harmless, treat it as `[bug]`.
- Copilot can be wrong. Resolve its `[bug]`, `[data-safety]`, `[security]` or `[concurrency]` comment without a fix only when you can prove that it is wrong, with a test or the exact line of code. Put the proof in the reply. If you cannot prove it, fix it or add `needs:brian`.
- Copilot does not read replies, and it can repeat a comment after a push. Reply to a repeat with a link to the first answer, then resolve it.
- Never request a Copilot review yourself; `pear` does it. `pear/pr-review` turns to success on the next tick after the last Copilot thread is resolved.

## Commands

```
# Threads, with ids and resolution state
gh api graphql -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){reviewThreads(first:100){nodes{id isResolved comments(first:20){nodes{databaseId author{login __typename} body path line}}}}}}}' -F o=brianpartridge -F r=orchard -F n=<pr>

# Reply to a review comment
gh api repos/brianpartridge/orchard/pulls/<pr>/comments/<comment-id>/replies -f body="Fixed in <sha>: ..."

# Resolve a thread
gh api graphql -f query='mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{isResolved}}}' -f id=<thread-id>
```

## Rounds

- A round is one finished review by the critic or by Copilot. From round 3 the critic raises only bug, data-safety, security and concurrency problems. Copilot has no such limit, so answer and resolve its other comments. If a serious problem is still open after round 3, add `needs:brian` with a summary.
- Every push clears `pear/pr-review`, so push all fixes of a round together. Then stop until the PR reviewer passes the new commits.
- Never resolve a thread Brian opened, or one from an author who is not trusted. Never dismiss a review.

## Merge

Turn on auto-merge (`gh pr merge --auto --squash`) only when all of these hold on the head commit:

- `pear/pr-review` is success,
- `lint` and `test` are green,
- no review thread is unresolved.

GitHub then merges; the release skill takes it from there.
