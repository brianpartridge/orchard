import Foundation

extension Snapshot {
  /// Reads the reply to `snapshotQuery`.
  init(graphQLResponse: Data, config: PearConfig) throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let data = try decoder.decode(Response.self, from: graphQLResponse).data
    let repository = data.repository
    let issueLists = [repository.ownerIssues, repository.robotIssues]
    let issues = issueLists.flatMap(\.nodes).sorted { $0.number < $1.number }
    let repo = repository.nameWithOwner
    // pear-robot can have PRs in other repos.
    let openPullRequests = data.robot.pullRequests.nodes.filter { $0.repository.nameWithOwner == repo }

    tickets = issues.filter(\.isTicket).map { Ticket($0, projectNumber: config.projectNumber) }
    pullRequests = openPullRequests.map { PullRequest($0, repo: repo, config: config) }
    epics = issues.filter { $0.labels.names.contains(Label.epic) }.map {
      EpicIssue($0, projectNumber: config.projectNumber)
    }
    let ideaLists = [data.inbox.ownerIdeas, data.inbox.robotIdeas]
    ideas = ideaLists.flatMap(\.nodes).sorted { $0.number < $1.number }.map {
      Idea($0, projectNumber: config.projectNumber)
    }
    hasMoreIdeas = ideaLists.contains(where: \.hasMore)
    // The oldest change first, as with the other lists.
    let merged = (data.specs.nodes + data.plans.nodes).sorted { $0.updatedAt < $1.updatedAt }
    mergedDocuments = merged.compactMap { node in
      let found = MergedDocument.kind(
        branch: node.headRefName,
        addedFiles: node.files.nodes.filter { $0.changeType == "ADDED" }.map(\.path)
      )
      // The files that GitHub cut off can hide the document, so a PR from a spec or a plan
      // branch stays in the list, cut off, and does not vanish.
      let hidden = found == nil && node.files.hasMore ? MergedDocument.kind(branch: node.headRefName) : nil
      guard node.repository.nameWithOwner == repo, !node.isCrossRepository, let kind = found ?? hidden
      else { return nil }
      return MergedDocument(
        number: node.number,
        kind: kind,
        labels: node.labels.names,
        comments: node.comments.nodes.map(Ticket.Comment.init),
        isCutOff: node.labels.hasMore || hidden != nil
      )
    }
    untrustedTickets = repository.newestTickets.nodes
      .filter { !config.trustedLogins.contains($0.author?.name ?? "") }
      .map(\.number)
    hasMoreUntrustedTickets = repository.newestTickets.hasMore

    let main = repository.defaultBranchRef?.target
    mainCommit = main?.oid
    newestPearCommit =
      ((main?.core.nodes ?? []) + (main?.tool.nodes ?? []))
      .max { $0.committedDate < $1.committedDate }?.oid

    truncated = []
    if issueLists.contains(where: \.hasMore) { truncated.append(Truncation(list: .openIssues)) }
    if data.robot.pullRequests.hasMore { truncated.append(Truncation(list: .openPullRequests)) }
    for issue in issues {
      truncated += issue.truncated.map { Truncation(list: $0, number: issue.number) }
    }
    for pullRequest in openPullRequests {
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
      (.comments, comments.hasMore),
      (.latestReviews, latestReviews.hasMore),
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
      comments: issue.comments.nodes.map(Comment.init),
      status: item?.status?.name.flatMap { Status(rawValue: $0) },
      priority: item?.priority?.name.flatMap { Priority(rawValue: $0) },
      size: item?.size?.name.flatMap { Size(rawValue: $0) },
      risk: item?.risk?.name.flatMap { Risk(rawValue: $0) },
      labelEvents: issue.labelEvents.nodes.map(PullRequest.LabelEvent.init)
    )
  }
}

extension Ticket.Comment {
  fileprivate init(_ comment: Response.Issue.Comment) {
    self.init(author: comment.author?.name, createdAt: comment.createdAt, body: comment.body)
  }
}

extension PullRequest.LabelEvent {
  fileprivate init(_ event: Response.Issue.LabelEvent) {
    self.init(kind: .added, label: event.label.name, actor: event.actor?.login, createdAt: event.createdAt)
  }
}

extension EpicIssue {
  fileprivate init(_ issue: Response.Issue, projectNumber: Int) {
    let item = issue.projectItems.nodes.first { $0.project.number == projectNumber }
    self.init(
      number: issue.number,
      title: issue.title,
      labels: issue.labels.names,
      labelEvents: issue.labelEvents.nodes.map(PullRequest.LabelEvent.init),
      comments: issue.comments.nodes.map(Ticket.Comment.init),
      status: item?.status?.name.flatMap { Ticket.Status(rawValue: $0) }
    )
  }
}

extension Idea {
  fileprivate init(_ issue: Response.Idea, projectNumber: Int) {
    let item = issue.projectItems.nodes.first { $0.project.number == projectNumber }
    self.init(
      number: issue.number,
      title: issue.title,
      labels: issue.labels.names,
      comments: issue.comments.nodes.map(Ticket.Comment.init),
      status: item?.status?.name.flatMap { Ticket.Status(rawValue: $0) },
      isCutOff: issue.labels.hasMore || issue.projectItems.hasMore
    )
  }
}

extension PullRequest {
  fileprivate init(_ node: Response.PullRequest, repo: String, config: PearConfig) {
    let commit = node.commits.nodes.last?.commit
    // A push can arrive while GitHub answers. Checks of an older commit do not count.
    let contexts = (commit?.oid == node.headRefOid ? commit?.statusCheckRollup?.contexts.nodes : nil) ?? []
    let openThreads = node.reviewThreads.nodes.filter { !$0.isResolved }
    // An account that no longer exists has no name, so nobody knows who it was.
    let trustedThreads = openThreads.filter {
      config.trustedLogins.contains($0.comments.nodes.first?.author?.name ?? "")
    }
    let copilotThreads = trustedThreads.filter {
      $0.comments.nodes.first?.author?.name == config.copilotLogin
    }
    // The critic starts each comment with a tag. These are the ones that are not serious.
    let minorTags = CriticVerdict.Tag.minorPrefixes
    let newestChecks = newest(contexts.filter { !$0.isStatus })
    let bugThreads = trustedThreads.filter { thread in
      let body = thread.comments.nodes.first?.body.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return !minorTags.contains { body.hasPrefix($0) }
    }
    self.init(
      number: node.number,
      title: node.title,
      author: node.author?.name,
      isDraft: node.isDraft,
      isFromFork: node.isCrossRepository,
      headBranch: node.headRefName,
      headSHA: node.headRefOid,
      mergeability: Mergeability(node.mergeable),
      autoMergeIsOn: node.autoMergeRequest != nil,
      labels: node.labels.names,
      closingIssues: node.closingIssuesReferences.nodes.filter { $0.repository.nameWithOwner == repo }.map(
        \.number
      ),
      openThreadCount: trustedThreads.count,
      untrustedThreadCount: openThreads.count - trustedThreads.count,
      labelEvents: node.timelineItems.nodes.map {
        LabelEvent(
          kind: $0.type == "LabeledEvent" ? .added : .removed,
          label: $0.label.name,
          actor: $0.actor?.login,
          createdAt: $0.createdAt
        )
      },
      checks: newestChecks.mapValues(\.checkState),
      statuses: newest(contexts.filter(\.isStatus)).mapValues {
        CommitStatus(state: $0.checkState, createdAt: $0.date)
      },
      openBugThreadCount: bugThreads.count,
      history: node.history.nodes.map { CommitResult($0.commit) },
      openCopilotThreadCount: copilotThreads.count
    )
    jobsWithoutRunner = newestChecks.filter { name, check in
      ["lint", "test"].contains(name) && check.checkState == .cancelled && check.stepCount == 0
    }.compactMapValues(\.runID)
    // Only the jobs of pear's CI, by their names.
    let ciJobs = newestChecks.filter { name, check in ["lint", "test"].contains(name) && check.runID != nil }
    let jobsOfRuns = Dictionary(grouping: ciJobs.values) { $0.runID ?? 0 }
    finishedCIRuns = jobsOfRuns.filter { _, jobs in jobs.allSatisfy { $0.checkState != .pending } }
      .mapValues { jobs in jobs.map(\.date).filter { $0 != .distantFuture }.max() }
    comments = node.comments.nodes.map(Ticket.Comment.init)
    reviews = node.reviews.nodes.compactMap { review in
      review.submittedAt.map { Review(author: review.author?.name, submittedAt: $0) }
    }
    latestReviews = node.latestReviews.nodes.map {
      LatestReview(
        author: $0.author?.name,
        state: LatestReview.State(rawValue: $0.state),
        sha: $0.commit?.oid
      )
    }
    // Only a reply that says that GitHub has no more files shows every file. GitHub can give no
    // list at all, and then nobody knows the files either.
    if let files = node.files, files.pageInfo?.hasNextPage == false {
      changedFiles = files.nodes.map {
        ChangedFile(path: $0.path, change: ChangedFile.Change(rawValue: $0.changeType))
      }
    }
  }
}

extension PullRequest.CommitResult {
  fileprivate init(_ commit: Response.PullRequest.Commit) {
    let contexts = commit.statusCheckRollup?.contexts.nodes ?? []
    let checks = newest(contexts.filter { !$0.isStatus })
    let ci = ["lint", "test"].compactMap { checks[$0] }
    // A job that waits for a runner has no start.
    let started = ci.map(\.date).filter { $0 != .distantFuture }.max() ?? .distantFuture
    self.init(
      sha: commit.oid,
      ci: CheckState.ci(checks.mapValues(\.checkState)).map {
        PullRequest.CommitStatus(state: $0, createdAt: started)
      },
      prReview: newest(contexts.filter(\.isStatus))["pear/pr-review"].map {
        PullRequest.CommitStatus(state: $0.checkState, createdAt: $0.date)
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
    struct Robot: Decodable {
      var pullRequests: Connection<PullRequest>
    }

    struct Inbox: Decodable {
      var ownerIdeas: Connection<Idea>
      var robotIdeas: Connection<Idea>
    }

    var repository: Repository
    var inbox: Inbox
    var specs: Connection<MergedPullRequest>
    var plans: Connection<MergedPullRequest>
    var robot: Robot
  }

  struct RepositoryName: Decodable { var nameWithOwner: String }

  struct Repository: Decodable {
    struct AuthoredIssue: Decodable {
      var number: Int
      var author: Author?
    }

    struct Branch: Decodable { var target: Target? }

    struct Target: Decodable {
      struct Commit: Decodable {
        var oid: String
        var committedDate: Date
      }

      var oid: String
      var core: Connection<Commit>
      var tool: Connection<Commit>
    }

    var nameWithOwner: String
    var defaultBranchRef: Branch?
    var ownerIssues: Connection<Issue>
    var robotIssues: Connection<Issue>
    var newestTickets: Connection<AuthoredIssue>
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

  /// GitHub gives the login of a bot without `[bot]`, and a person can have that login.
  struct Author: Decodable {
    var login: String
    var type: String

    var name: String { type == "Bot" ? "\(login)[bot]" : login }
  }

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
      var author: Author?
      var createdAt: Date
      var body: String
    }

    struct LabelEvent: Decodable {
      var createdAt: Date
      var actor: Account?
      var label: Named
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
    var labelEvents: Connection<LabelEvent>
  }

  struct Idea: Decodable {
    struct ProjectItem: Decodable {
      var project: Numbered
      var status: Issue.ProjectItem.Option?
    }

    var number: Int
    var title: String
    var labels: Connection<Named>
    var projectItems: Connection<ProjectItem>
    var comments: Connection<Issue.Comment>
  }

  struct MergedPullRequest: Decodable {
    struct File: Decodable {
      var path: String
      var changeType: String
    }

    var number: Int
    var updatedAt: Date
    var repository: RepositoryName
    var isCrossRepository: Bool
    var headRefName: String
    var labels: Connection<Named>
    var comments: Connection<Issue.Comment>
    var files: Connection<File>
  }

  struct PullRequest: Decodable {
    struct AutoMerge: Decodable {}

    struct ClosingIssue: Decodable {
      var number: Int
      var repository: RepositoryName
    }

    struct ReviewThread: Decodable {
      struct Comment: Decodable {
        var author: Author?
        var body: String
      }

      var isResolved: Bool
      var comments: Connection<Comment>
    }

    struct LabelEvent: Decodable {
      var type: String
      var createdAt: Date
      var actor: Account?
      var label: Named
    }

    struct Review: Decodable {
      var author: Author?
      /// Nothing while the author has not submitted it.
      var submittedAt: Date?
    }

    struct LatestReview: Decodable {
      struct Commit: Decodable { var oid: String }

      var author: Author?
      var state: String
      var commit: Commit?
    }

    struct CommitNode: Decodable { var commit: Commit }

    struct Commit: Decodable {
      struct Rollup: Decodable { var contexts: Connection<Context> }

      var oid: String
      var statusCheckRollup: Rollup?
    }

    var number: Int
    var title: String
    var repository: RepositoryName
    var author: Author?
    var isDraft: Bool
    var isCrossRepository: Bool
    var headRefName: String
    var headRefOid: String
    var mergeable: String
    var autoMergeRequest: AutoMerge?
    var labels: Connection<Named>
    var closingIssuesReferences: Connection<ClosingIssue>
    var reviewThreads: Connection<ReviewThread>
    var comments: Connection<Issue.Comment>
    var reviews: Connection<Review>
    var latestReviews: Connection<LatestReview>
    /// Nothing when GitHub could not list them.
    var files: Connection<MergedPullRequest.File>?
    var timelineItems: Connection<LabelEvent>
    var commits: Connection<CommitNode>
    var history: Connection<CommitNode>
  }

  /// A CI job, or a commit status.
  struct Context: Decodable {
    struct Steps: Decodable { var totalCount: Int }
    struct Suite: Decodable { var workflowRun: Run? }
    struct Run: Decodable { var databaseId: Int }

    var isStatus: Bool
    var name: String
    var date: Date
    var checkState: CheckState
    /// The steps of a CI job. Nothing for a status, and for a job of `history`, which does not ask.
    var stepCount: Int?
    /// The id of the CI run of a job. Nothing when GitHub Actions did not run it.
    var runID: Int?

    private enum CodingKeys: CodingKey {
      case type, name, status, conclusion, startedAt, context, state, createdAt, steps, checkSuite
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      isStatus = try container.decode(String.self, forKey: .type) == "StatusContext"
      if !isStatus {
        name = try container.decode(String.self, forKey: .name)
        date = try container.decode(Date?.self, forKey: .startedAt) ?? .distantFuture
        stepCount = try container.decodeIfPresent(Steps.self, forKey: .steps)?.totalCount
        runID = try container.decodeIfPresent(Suite.self, forKey: .checkSuite)?.workflowRun?.databaseId
        if try container.decode(String.self, forKey: .status) == "COMPLETED" {
          switch try container.decode(String?.self, forKey: .conclusion) {
          // GitHub lets a PR merge with each of these.
          case "SUCCESS", "NEUTRAL", "SKIPPED": checkState = .success
          case "CANCELLED": checkState = .cancelled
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
