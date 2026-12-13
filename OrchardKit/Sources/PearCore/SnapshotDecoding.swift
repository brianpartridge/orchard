import Foundation

extension Snapshot {
  /// Reads the reply to `snapshotQuery`.
  init(graphQLResponse: Data, projectNumber: Int) throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let repository = try decoder.decode(Response.self, from: graphQLResponse).data.repository

    tickets = repository.issues.nodes.filter(\.isTicket).map { Ticket($0, projectNumber: projectNumber) }
    pullRequests = repository.pullRequests.nodes.map { PullRequest($0, repo: repository.nameWithOwner) }

    let main = repository.defaultBranchRef?.target
    newestPearCommit =
      ((main?.core.nodes ?? []) + (main?.tool.nodes ?? []))
      .max { $0.committedDate < $1.committedDate }?.oid

    truncated = []
    if repository.issues.hasMore { truncated.append(Truncation(list: .openIssues)) }
    if repository.pullRequests.hasMore { truncated.append(Truncation(list: .openPullRequests)) }
    for issue in repository.issues.nodes {
      truncated += issue.truncated.map { Truncation(list: $0, number: issue.number) }
    }
    for pullRequest in repository.pullRequests.nodes {
      truncated += pullRequest.truncated.map { Truncation(list: $0, number: pullRequest.number) }
    }
  }
}

extension Response.Issue {
  fileprivate var isTicket: Bool { labels.names.contains("ticket") }

  /// The label `ticket` can be one that GitHub cut off, so the labels count for
  /// every issue. The other lists count only for a ticket.
  fileprivate var truncated: [Snapshot.Truncation.List] {
    guard isTicket else { return labels.hasMore ? [.labels] : [] }
    let lists: [(Snapshot.Truncation.List, Bool)] = [
      (.labels, labels.hasMore),
      (.epicLabels, parent?.labels.hasMore ?? false),
      (.blockers, blockedBy.hasMore),
      (.projects, projectItems.hasMore),
      (.comments, comments.hasMore),
    ]
    return lists.filter(\.1).map(\.0)
  }
}

extension Response.PullRequest {
  fileprivate var truncated: [Snapshot.Truncation.List] {
    let lists: [(Snapshot.Truncation.List, Bool)] = [
      (.labels, labels.hasMore),
      (.closingIssues, closingIssuesReferences.hasMore),
      (.reviewThreads, reviewThreads.hasMore),
      (.labelEvents, timelineItems.hasMore),
      (.checks, commits.nodes.last?.commit.statusCheckRollup?.contexts.hasMore ?? false),
    ]
    return lists.filter(\.1).map(\.0)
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
      status: item?.status?.name.flatMap { Status(rawValue: $0) },
      priority: item?.priority?.name.flatMap { Priority(rawValue: $0) },
      size: item?.size?.name.flatMap { Size(rawValue: $0) },
      risk: item?.risk?.name.flatMap { Risk(rawValue: $0) }
    )
  }
}

extension PullRequest {
  fileprivate init(_ node: Response.PullRequest, repo: String) {
    let commit = node.commits.nodes.last?.commit
    // A push can arrive while GitHub answers. Checks of an older commit do not count.
    let contexts = (commit?.oid == node.headRefOid ? commit?.statusCheckRollup?.contexts.nodes : nil) ?? []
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
      closingIssues: node.closingIssuesReferences.nodes.filter { $0.repository.nameWithOwner == repo }.map(
        \.number
      ),
      openThreadCount: node.reviewThreads.nodes.count { !$0.isResolved },
      labelEvents: node.timelineItems.nodes.map {
        LabelEvent(
          kind: $0.type == "LabeledEvent" ? .added : .removed,
          label: $0.label.name,
          actor: $0.actor?.login,
          createdAt: $0.createdAt
        )
      },
      checks: newest(contexts.filter { !$0.isStatus }).mapValues(\.checkState),
      statuses: newest(contexts.filter(\.isStatus)).mapValues {
        CommitStatus(state: $0.checkState, createdAt: $0.date)
      }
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
private func newest(_ contexts: [Response.Context]) -> [String: Response.Context] {
  contexts
    .sorted { $0.date < $1.date }
    .reduce(into: [:]) { newest, context in newest[context.name] = context }
}

private struct Response: Decodable {
  var data: Payload

  struct Payload: Decodable {
    var repository: Repository
  }

  struct Repository: Decodable {
    struct Branch: Decodable { var target: Target? }

    struct Target: Decodable {
      struct Commit: Decodable {
        var oid: String
        var committedDate: Date
      }

      var core: Connection<Commit>
      var tool: Connection<Commit>
    }

    var nameWithOwner: String
    var defaultBranchRef: Branch?
    var issues: Connection<Issue>
    var pullRequests: Connection<PullRequest>
  }

  struct Connection<Node: Decodable>: Decodable {
    /// A list asks for the page after it, or the page before it.
    struct PageInfo: Decodable {
      var hasNextPage: Bool?
      var hasPreviousPage: Bool?
    }

    var pageInfo: PageInfo?
    var nodes: [Node]

    var hasMore: Bool { pageInfo?.hasNextPage ?? pageInfo?.hasPreviousPage ?? false }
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
      /// It has no name when the field is not a list of options. Another Project
      /// can have such a field, and it must not stop the run.
      struct Option: Decodable { var name: String? }

      var project: Numbered
      var status: Option?
      var priority: Option?
      var size: Option?
      var risk: Option?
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

    struct ClosingIssue: Decodable {
      struct Repository: Decodable { var nameWithOwner: String }

      var number: Int
      var repository: Repository
    }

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
    var closingIssuesReferences: Connection<ClosingIssue>
    var reviewThreads: Connection<ReviewThread>
    var timelineItems: Connection<LabelEvent>
    var commits: Connection<CommitNode>
  }

  /// A CI job, or a commit status.
  struct Context: Decodable {
    var isStatus: Bool
    var name: String
    var date: Date
    var checkState: CheckState

    private enum CodingKeys: CodingKey {
      case type, name, status, conclusion, startedAt, context, state, createdAt
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      isStatus = try container.decode(String.self, forKey: .type) == "StatusContext"
      if !isStatus {
        name = try container.decode(String.self, forKey: .name)
        date = try container.decode(Date?.self, forKey: .startedAt) ?? .distantFuture
        if try container.decode(String.self, forKey: .status) == "COMPLETED" {
          switch try container.decode(String?.self, forKey: .conclusion) {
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
