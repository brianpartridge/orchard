import Foundation

extension Snapshot {
  /// Reads the reply to `snapshotQuery`.
  init(graphQLResponse: Data, projectNumber: Int) throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let repository = try decoder.decode(Response.self, from: graphQLResponse).data.repository

    let issues = repository.issues.nodes.filter { $0.labels.names.contains("ticket") }
    tickets = issues.map { Ticket($0, projectNumber: projectNumber) }
    pullRequests = repository.pullRequests.nodes.map { PullRequest($0) }

    truncated = []
    if repository.issues.hasMore { truncated.append("open issues") }
    if repository.pullRequests.hasMore { truncated.append("open PRs") }
    for issue in issues where issue.blockedBy.hasMore {
      truncated.append("blockers of #\(issue.number)")
    }
    for pullRequest in repository.pullRequests.nodes {
      if pullRequest.reviewThreads.hasMore {
        truncated.append("review threads on #\(pullRequest.number)")
      }
      if pullRequest.commits.nodes.last?.commit.statusCheckRollup?.contexts.hasMore == true {
        truncated.append("checks on #\(pullRequest.number)")
      }
    }
  }
}

extension Ticket {
  fileprivate init(_ issue: Response.Issue, projectNumber: Int) {
    let item = issue.projectItems.nodes.first { $0.project.number == projectNumber }
    self.init(
      number: issue.number,
      title: issue.title,
      body: TicketBody(markdown: issue.body),
      labels: issue.labels.names,
      assignees: issue.assignees.nodes.map(\.login),
      epic: issue.parent.map { Epic(number: $0.number, labels: $0.labels.names) },
      blockers: issue.blockedBy.nodes.map { Blocker(number: $0.number, isClosed: $0.state == "CLOSED") },
      comments: issue.comments.nodes.map {
        Comment(author: $0.author?.login, createdAt: $0.createdAt, body: $0.body)
      },
      status: item?.status.flatMap { Status(rawValue: $0.name) },
      priority: item?.priority.flatMap { Priority(rawValue: $0.name) },
      size: item?.size.flatMap { Size(rawValue: $0.name) },
      risk: item?.risk.flatMap { Risk(rawValue: $0.name) }
    )
  }
}

extension PullRequest {
  fileprivate init(_ node: Response.PullRequest) {
    let commit = node.commits.nodes.last?.commit
    // A push can arrive while GitHub answers. Checks of an older commit do not count.
    let contexts = commit?.oid == node.headRefOid ? commit?.statusCheckRollup?.contexts.nodes : nil
    self.init(
      number: node.number,
      title: node.title,
      author: node.author?.login,
      isDraft: node.isDraft,
      isFromFork: node.isCrossRepository,
      headBranch: node.headRefName,
      headSHA: node.headRefOid,
      mergeability: Mergeability(node.mergeable),
      reviewDecision: node.reviewDecision.flatMap { ReviewDecision(rawValue: $0) },
      autoMergeIsOn: node.autoMergeRequest != nil,
      labels: node.labels.names,
      closingIssues: node.closingIssuesReferences.nodes.map(\.number),
      openThreadCount: node.reviewThreads.nodes.count { !$0.isResolved },
      labelEvents: node.timelineItems.nodes.map {
        LabelEvent(
          kind: $0.type == "LabeledEvent" ? .added : .removed,
          label: $0.label.name,
          actor: $0.actor?.login,
          createdAt: $0.createdAt
        )
      },
      checks: newestStates(contexts ?? [])
    )
  }
}

extension PullRequest.Mergeability {
  fileprivate init(_ value: String) {
    switch value {
    case "MERGEABLE": self = .mergeable
    case "CONFLICTING": self = .conflicting
    default: self = .unknown
    }
  }
}

/// A check that ran twice on one commit appears twice. The newest one counts, and
/// one that waits for a runner is newer than every one that started.
private func newestStates(_ contexts: [Response.Context]) -> [String: CheckState] {
  contexts
    .sorted { $0.date < $1.date }
    .reduce(into: [:]) { states, context in states[context.name] = context.checkState }
}

private struct Response: Decodable {
  var data: Payload

  struct Payload: Decodable {
    var repository: Repository
  }

  struct Repository: Decodable {
    var issues: Connection<Issue>
    var pullRequests: Connection<PullRequest>
  }

  struct Connection<Node: Decodable>: Decodable {
    struct PageInfo: Decodable { var hasNextPage: Bool }

    var pageInfo: PageInfo?
    var nodes: [Node]

    var hasMore: Bool { pageInfo?.hasNextPage ?? false }
  }

  struct Account: Decodable { var login: String }
  struct Named: Decodable { var name: String }
  struct Numbered: Decodable { var number: Int }

  struct Issue: Decodable {
    struct Parent: Decodable {
      var number: Int
      var labels: Connection<Named>
    }

    struct Blocker: Decodable {
      var number: Int
      var state: String
    }

    struct ProjectItem: Decodable {
      var project: Numbered
      var status: Named?
      var priority: Named?
      var size: Named?
      var risk: Named?
    }

    struct Comment: Decodable {
      var author: Account?
      var createdAt: Date
      var body: String
    }

    var number: Int
    var title: String
    var body: String
    var labels: Connection<Named>
    var assignees: Connection<Account>
    var parent: Parent?
    var blockedBy: Connection<Blocker>
    var projectItems: Connection<ProjectItem>
    var comments: Connection<Comment>
  }

  struct PullRequest: Decodable {
    struct AutoMerge: Decodable {}
    struct ReviewThread: Decodable { var isResolved: Bool }

    struct LabelEvent: Decodable {
      var type: String
      var createdAt: Date
      var actor: Account?
      var label: Named
    }

    struct CommitNode: Decodable { var commit: Commit }

    struct Commit: Decodable {
      struct Rollup: Decodable { var contexts: Connection<Context> }

      var oid: String
      var statusCheckRollup: Rollup?
    }

    var number: Int
    var title: String
    var author: Account?
    var isDraft: Bool
    var isCrossRepository: Bool
    var headRefName: String
    var headRefOid: String
    var mergeable: String
    var reviewDecision: String?
    var autoMergeRequest: AutoMerge?
    var labels: Connection<Named>
    var closingIssuesReferences: Connection<Numbered>
    var reviewThreads: Connection<ReviewThread>
    var timelineItems: Connection<LabelEvent>
    var commits: Connection<CommitNode>
  }

  /// A check from GitHub Actions, or a commit status.
  struct Context: Decodable {
    var name: String
    var date: Date
    var checkState: CheckState

    private enum CodingKeys: CodingKey {
      case type, name, status, conclusion, startedAt, context, state, createdAt
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      if try container.decode(String.self, forKey: .type) == "CheckRun" {
        name = try container.decode(String.self, forKey: .name)
        date = try container.decodeIfPresent(Date.self, forKey: .startedAt) ?? .distantFuture
        if try container.decode(String.self, forKey: .status) == "COMPLETED" {
          switch try container.decodeIfPresent(String.self, forKey: .conclusion) {
          // GitHub lets a PR merge with each of these.
          case "SUCCESS", "NEUTRAL", "SKIPPED": checkState = .success
          default: checkState = .failure
          }
        } else {
          checkState = .pending
        }
      } else {
        name = try container.decode(String.self, forKey: .context)
        date = try container.decode(Date.self, forKey: .createdAt)
        switch try container.decode(String.self, forKey: .state) {
        case "SUCCESS": checkState = .success
        case "PENDING", "EXPECTED": checkState = .pending
        default: checkState = .failure
        }
      }
    }
  }
}

extension Response.Connection where Node == Response.Named {
  fileprivate var names: Set<String> { Set(nodes.map(\.name)) }
}
