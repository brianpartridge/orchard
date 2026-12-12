---
name: copilot-loop
description: How the shepherd triages GitHub Copilot review comments on Orchard PRs, replies, resolves threads, caps the rounds and turns on auto-merge. Load when a PR that passed self-review has Copilot comments, failing checks, or is ready to merge.
---

# The Copilot loop

Copilot reviews when a PR leaves draft and again on every push. It comments but never approves or blocks; the merge rules (required checks plus resolved conversations) do the blocking.

## Triage every thread

| Copilot says | Do |
| --- | --- |
| A real bug, crash, data-safety, security or concurrency problem | Fix it. If you cannot, add `needs:brian` and explain. Never resolve it by argument. |
| A missing test or an unhandled case | Add the test or handle the case. |
| A valid improvement inside the ticket's scope | Fix it. |
| Out of scope | Reply that it is out of scope, add it to "Follow-ups" in the PR, resolve. |
| Wrong, or conflicts with Orchard's rules | Reply with the specific reason (cite `AGENTS.md` or a skill), resolve. |
| Style that `swift format` already decides | Reply "Formatting is enforced by swift format", resolve. |

Reply in the thread before resolving it. Each reply is one or two sentences naming what changed or why not.

## Commands

```
# Threads, with ids and resolution state
gh api graphql -f query='query($o:String!,$r:String!,$n:Int!){repository(owner:$o,name:$r){pullRequest(number:$n){reviewThreads(first:100){nodes{id isResolved comments(first:20){nodes{databaseId author{login} body path line}}}}}}}' -F o=<owner> -F r=orchard -F n=<pr>

# Reply to a review comment
gh api repos/<owner>/orchard/pulls/<pr>/comments/<comment-id>/replies -f body="Fixed in <sha>: ..."

# Resolve a thread
gh api graphql -f query='mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{isResolved}}}' -f id=<thread-id>
```

## Rounds

- A round is one Copilot review. After round 3, answer and resolve the remaining style threads. Anything substantive gets `needs:brian` with a summary.
- Every push clears `pear/self-review`: add `pear:needs-self-review` and stop until the reviewer passes the new commits.
- Never resolve a thread Brian opened. Never dismiss a review.

## Merge

Turn on auto-merge (`gh pr merge --auto --squash`) only when all of these hold on the head commit:

- `pear/self-review` is success,
- `pear/copilot-reviewed` is success,
- `lint` and `test` are green,
- no review thread is unresolved.

GitHub then merges; the release skill takes it from there.
