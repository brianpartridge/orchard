/// One query for the whole snapshot. It costs 9 of the 5,000 points in an hour.
/// A list inside a list inside a list costs the most, so add one with care.
/// Each `first:` list asks for `hasNextPage`, so `Snapshot.truncated` can name it.
/// `timelineItems` and `comments` read from the end, so they ask for `hasPreviousPage`.
/// `assignees` does not need it, because one assignee is enough to skip a ticket.
let snapshotQuery = """
  query($owner: String!, $repo: String!) {
    repository(owner: $owner, name: $repo) {
      nameWithOwner
      defaultBranchRef {
        target {
          ... on Commit {
            core: history(first: 1, path: "OrchardKit/Sources/PearCore") { nodes { oid committedDate } }
            tool: history(first: 1, path: "OrchardKit/Sources/pear") { nodes { oid committedDate } }
          }
        }
      }
      issues(states: OPEN, first: 100, orderBy: {field: CREATED_AT, direction: ASC}) {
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
          comments(last: 50) { pageInfo { hasPreviousPage } nodes { author { login } createdAt body } }
        }
      }
      pullRequests(states: OPEN, first: 50, orderBy: {field: CREATED_AT, direction: ASC}) {
        pageInfo { hasNextPage }
        nodes {
          number
          title
          author { login }
          isDraft
          isCrossRepository
          headRefName
          headRefOid
          mergeable
          reviewDecision
          autoMergeRequest { enabledAt }
          labels(first: 20) { pageInfo { hasNextPage } nodes { name } }
          closingIssuesReferences(first: 10) { pageInfo { hasNextPage } nodes { number repository { nameWithOwner } } }
          reviewThreads(first: 100) { pageInfo { hasNextPage } nodes { isResolved } }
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

  fragment option on ProjectV2ItemFieldSingleSelectValue { name }
  """
