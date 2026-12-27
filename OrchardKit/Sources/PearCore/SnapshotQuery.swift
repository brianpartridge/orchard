/// One query for the whole snapshot. It costs about 90 of the 5,000 points in an hour: each
/// list in the 50 PRs adds half a point.
/// A list inside a list inside a list costs the most, so add one with care. The authors of
/// the review threads cost 50.
/// Each `first:` list asks for `hasNextPage`, so `Snapshot.truncated` can name it. The searches
/// for merged PRs do not: a cut-off list there only finds less. The labels and the files of a
/// merged PR do, so that the planner skips one that hides `needs:brian` or its document. The
/// files of an open PR do too, but they are not in `Snapshot.truncated`, because only a spec or
/// plan PR needs them: a cut-off list makes them unknown, so the owner's approval passes nothing.
/// `timelineItems` and `comments` read from the end, so they ask for `hasPreviousPage`.
/// `assignees` does not need it, because one assignee is enough to skip a ticket.
let snapshotQuery = """
  query(
    $owner: String!, $repo: String!, $inbox: String!, $gate: String!, $robot: String!, $specs: String!,
    $plans: String!
  ) {
    repository(owner: $owner, name: $repo) {
      nameWithOwner
      defaultBranchRef {
        target {
          ... on Commit {
            oid
            core: history(first: 1, path: "OrchardKit/Sources/PearCore") { nodes { oid committedDate } }
            tool: history(first: 1, path: "OrchardKit/Sources/pear") { nodes { oid committedDate } }
          }
        }
      }
      # One list for each person who can write a ticket. Other people cannot fill them.
      ownerIssues: issues(
        states: OPEN, first: 100, filterBy: {createdBy: $gate}, orderBy: {field: CREATED_AT, direction: ASC}
      ) { ...issues }
      robotIssues: issues(
        states: OPEN, first: 100, filterBy: {createdBy: $robot}, orderBy: {field: CREATED_AT, direction: ASC}
      ) { ...issues }
      # The ticket form gives the label to an issue from anyone. Only `pear status` reads this.
      newestTickets: issues(states: OPEN, last: 100, labels: ["ticket"]) {
        pageInfo { hasPreviousPage }
        nodes { number author { ...account } }
      }
    }
    # The ideas for the shaper. The repo is private.
    inbox: repository(owner: $owner, name: $inbox) {
      ownerIdeas: issues(
        states: OPEN, first: 50, filterBy: {createdBy: $gate}, orderBy: {field: CREATED_AT, direction: ASC}
      ) { ...ideas }
      robotIdeas: issues(
        states: OPEN, first: 50, filterBy: {createdBy: $robot}, orderBy: {field: CREATED_AT, direction: ASC}
      ) { ...ideas }
    }
    # For the planner: the merged PRs of pear-robot from a spec or a plan branch, the newest
    # first. Other merged PRs do not push one out of the list, and Brian's answer moves it to
    # the front.
    specs: search(type: ISSUE, query: $specs, first: 20) { nodes { ...merged } }
    plans: search(type: ISSUE, query: $plans, first: 20) { nodes { ...merged } }
    # Not the list of the repo, because anyone can fill that one.
    robot: user(login: $robot) {
      pullRequests(states: OPEN, first: 50, orderBy: {field: CREATED_AT, direction: ASC}) {
        pageInfo { hasNextPage }
        nodes {
          number
          title
          repository { nameWithOwner }
          author { ...account }
          isDraft
          isCrossRepository
          headRefName
          headRefOid
          mergeable
          autoMergeRequest { enabledAt }
          labels(first: 20) { pageInfo { hasNextPage } nodes { name } }
          closingIssuesReferences(first: 10) { pageInfo { hasNextPage } nodes { number repository { nameWithOwner } } }
          reviewThreads(first: 100) {
            pageInfo { hasNextPage }
            nodes { isResolved comments(first: 1) { nodes { author { ...account } body } } }
          }
          # For an answer of the owner on the PR.
          comments(last: 50) { pageInfo { hasPreviousPage } nodes { author { ...account } createdAt body } }
          # A reply in a review thread is a review too. No `hasPreviousPage`: the author is the owner, so these are the newest reviews that he
          # started. One that he started long ago and submitted later can be missing.
          reviews(last: 5, author: $gate, states: [APPROVED, CHANGES_REQUESTED, COMMENTED, DISMISSED]) {
            nodes { author { ...account } submittedAt }
          }
          # For the owner's approval of the head commit. `reviewDecision` stays null under the
          # ruleset of `main`, also after his approval. `latestReviews` would also count a plain
          # comment, such as a reply in a thread, so a comment after the approval would hide it.
          latestReviews: latestOpinionatedReviews(first: 20) {
            pageInfo { hasNextPage }
            nodes { author { ...account } state commit { oid } }
          }
          # Is it a spec or plan PR, whose review is the owner's approval? A spec or a plan
          # changes a few files.
          files(first: 30) { pageInfo { hasNextPage } nodes { path changeType } }
          timelineItems(last: 50, itemTypes: [LABELED_EVENT, UNLABELED_EVENT]) {
            pageInfo { hasPreviousPage }
            nodes {
              type: __typename
              ... on LabeledEvent { createdAt actor { login } label { name } }
              ... on UnlabeledEvent { createdAt actor { login } label { name } }
            }
          }
          commits(last: 1) {
            nodes {
              commit {
                oid
                statusCheckRollup {
                  contexts(first: 100) {
                    pageInfo { hasNextPage }
                    nodes {
                      type: __typename
                      # A job with no step never got a runner. The CI run is the one to start again.
                      ... on CheckRun {
                        name status conclusion startedAt
                        steps(first: 1) { totalCount }
                        checkSuite { workflowRun { databaseId } }
                      }
                      ... on StatusContext { context state createdAt }
                    }
                  }
                }
              }
            }
          }
          # For the limits of stuck detection: red pushes in a row, and review rounds. A CI job
          # runs on the last commit of a push. No `hasNextPage`: a cut-off list only counts less.
          history: commits(last: 30) {
            nodes {
              commit {
                oid
                statusCheckRollup {
                  contexts(first: 10) {
                    nodes {
                      type: __typename
                      ... on CheckRun { name status conclusion startedAt }
                      ... on StatusContext { context state createdAt }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  fragment issues on IssueConnection {
    pageInfo { hasNextPage }
    nodes {
      number
      title
      body
      labels(first: 20) { pageInfo { hasNextPage } nodes { name } }
      assignees(first: 5) { nodes { login } }
      parent { number labels(first: 20) { pageInfo { hasNextPage } nodes { name } } }
      blockedBy(first: 50) { pageInfo { hasNextPage } nodes { number state } }
      projectItems(first: 20) {
        pageInfo { hasNextPage }
        nodes {
          project { number }
          status: fieldValueByName(name: "Status") { ...option }
          priority: fieldValueByName(name: "Priority") { ...option }
          size: fieldValueByName(name: "Size") { ...option }
          risk: fieldValueByName(name: "Risk") { ...option }
        }
      }
      comments(last: 50) { pageInfo { hasPreviousPage } nodes { author { ...account } createdAt body } }
      # Who added `approved:design`. No `hasPreviousPage`: an older label only counts less.
      labelEvents: timelineItems(last: 20, itemTypes: [LABELED_EVENT]) {
        nodes { ... on LabeledEvent { createdAt actor { login } label { name } } }
      }
    }
  }

  fragment ideas on IssueConnection {
    pageInfo { hasNextPage }
    nodes {
      number
      title
      labels(first: 20) { pageInfo { hasNextPage } nodes { name } }
      projectItems(first: 20) {
        pageInfo { hasNextPage }
        nodes { project { number } status: fieldValueByName(name: "Status") { ...option } }
      }
      comments(last: 20) { nodes { author { ...account } createdAt body } }
    }
  }

  fragment merged on PullRequest {
    number
    updatedAt
    repository { nameWithOwner }
    isCrossRepository
    headRefName
    labels(first: 20) { pageInfo { hasNextPage } nodes { name } }
    comments(last: 10) { nodes { author { ...account } createdAt body } }
    files(first: 30) { pageInfo { hasNextPage } nodes { path changeType } }
  }

  fragment account on Actor { login type: __typename }

  fragment option on ProjectV2ItemFieldSingleSelectValue { name }
  """
