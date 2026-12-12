---
name: review-loop
description: How the critic and the shepherd take an Orchard PR from passed self-review to merge - critic rounds, triaging every thread, replies, resolving, the three-round cap and auto-merge. Load when a PR has critic comments, failing checks, or is ready to merge.
---

# The review loop

After the reviewer passes `pear/self-review` on the head commit, `pear` starts the critic. The critic posts one review with inline comments and sets `pear/pr-review`. The shepherd answers every thread. Each push goes back through self-review and then the critic, until nothing is left. Neither agent approves; the merge rules (required checks plus resolved conversations) do the blocking.

## Triage every thread

| The critic says | Do |
| --- | --- |
| `[bug]`, `[data-safety]`, `[security]` or `[concurrency]` | Fix it. If you cannot, add `needs:brian` and explain. Never resolve it by argument. |
| `[test]`: a missing test or unhandled case | Add the test or handle the case. |
| `[design]` inside the ticket's scope | Fix it, or reply with the specific reason it is right as it is. |
| Out of scope | Reply that it is out of scope, add it to "Follow-ups" in the PR, resolve. |
| Wrong, or conflicts with Orchard's rules | Reply with the specific reason (cite `AGENTS.md` or a skill), resolve. |
| `[style]` | Fix it if it is quick and clearly better; otherwise reply why not. Resolve. |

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

- A round is one critic review. From round 3 the critic raises only bug, data-safety, security and concurrency problems. If one is still open after round 3, add `needs:brian` with a summary.
- Every push clears `pear/self-review` and `pear/pr-review`: add `pear:needs-self-review` and stop until both agents pass the new commits.
- Never resolve a thread Brian opened. Never dismiss a review.

## Merge

Turn on auto-merge (`gh pr merge --auto --squash`) only when all of these hold on the head commit:

- `pear/self-review` is success,
- `pear/pr-review` is success,
- `lint` and `test` are green,
- no review thread is unresolved.

GitHub then merges; the release skill takes it from there.
