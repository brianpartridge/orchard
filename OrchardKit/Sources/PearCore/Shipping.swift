import Foundation

/// A closed ticket in the Project whose Status is not Shipped.
struct ClosedTicket: Equatable, Sendable {
  var number: Int
  var title: String
  /// The commit on `main` of the merged PR that closed the ticket. Nothing when no merged PR
  /// closed it, so no build can ship it.
  var mergeCommit: String?
  /// pear-robot said already that a build shipped it.
  var hasShippedComment = false
}

/// An open epic in the Project, with its sub-issues.
struct OpenEpic: Equatable, Sendable {
  struct SubIssue: Equatable, Sendable {
    var number: Int
    var isClosed: Bool
    /// Closed as not planned or as a duplicate, so it never ships.
    var isNotPlanned = false
    /// Its Status in the Project is Shipped.
    var isShipped = false
    /// An issue of this repo. pear cannot know if an issue of another repo shipped.
    var isInRepo = true

    /// Closed, and shipped or never to ship. `shippedNow` holds the tickets that this check set
    /// to Shipped.
    func isDone(shippedNow: Set<Int>) -> Bool {
      isInRepo && isClosed && (isNotPlanned || isShipped || shippedNow.contains(number))
    }
  }

  var number: Int
  var subIssues: [SubIssue]
  /// GitHub cut off the list, so pear cannot know that every sub-issue shipped.
  var subIssuesAreTruncated = false
}

/// What the Project says about shipping: the closed tickets that did not ship, and the open epics.
struct ShippingSnapshot: Equatable, Sendable {
  var unshipped: [ClosedTicket]
  /// GitHub cut off the list. The tickets past it wait until earlier ones are Shipped, and a
  /// ticket that no merged PR closed never is by itself, so pear says so in the log.
  var unshippedIsTruncated = false
  var epics: [OpenEpic]

  /// A merged ticket did not ship yet. Only then does pear ask Xcode Cloud.
  var hasMergedWork: Bool { unshipped.contains { $0.mergeCommit != nil } }
}

/// A build that TestFlight processed from a run of the workflow Release.
struct ShippedBuild: Codable, Equatable, Sendable {
  /// The build number, from `CI_BUILD_NUMBER`.
  var number: String
  /// The build run of Xcode Cloud.
  var run: String
  /// The commit of `main` that the run built.
  var commit: String
  /// When Xcode Cloud started the run. Nothing when asc did not say.
  var startedAt: Date?
}

/// One step on GitHub for a shipped build.
enum ShippingAction: Equatable, Sendable, CustomStringConvertible {
  case comment(String, ticket: Int)
  /// Sets the Status of the ticket to Shipped.
  case markShipped(ticket: Int)
  case closeEpic(Int)

  var description: String {
    switch self {
    case .comment(let text, let ticket): "comment \"\(text)\" on #\(ticket)"
    case .markShipped(let ticket): "set the Status of #\(ticket) to Shipped"
    case .closeEpic(let number): "close the epic #\(number)"
    }
  }
}

enum Shipping {
  /// pear-robot's comment on a shipped ticket starts with this.
  static let commentPrefix = "Shipped in build "

  static func comment(build: String) -> String { "\(commentPrefix)\(build)." }

  /// pear asks about builds at most once in `interval`.
  static func isDue(checkedAt: Date?, now: Date, interval: TimeInterval) -> Bool {
    guard let checkedAt else { return true }
    return now.timeIntervalSince(checkedAt) >= interval || now < checkedAt
  }

  /// The steps for each ticket that `build` ships: one comment, then the Status. A ticket with
  /// pear-robot's comment gets only the Status, so a failed Status costs no second comment.
  ///
  /// - Parameter commits: The merge commits of `tickets` that the build has in its history.
  static func actions(shipping tickets: [ClosedTicket], in build: ShippedBuild, commits: Set<String>)
    -> [ShippingAction]
  {
    shipped(tickets, commits: commits).flatMap { ticket -> [ShippingAction] in
      let comment: [ShippingAction] =
        ticket.hasShippedComment ? [] : [.comment(Self.comment(build: build.number), ticket: ticket.number)]
      return comment + [.markShipped(ticket: ticket.number)]
    }
  }

  /// The tickets whose merge commit is in the build.
  static func shipped(_ tickets: [ClosedTicket], commits: Set<String>) -> [ClosedTicket] {
    tickets.filter { $0.mergeCommit.map(commits.contains) ?? false }
  }

  /// The open epics whose sub-issues are all of this repo, closed, and shipped or never to ship.
  /// Each sub-issue's own Status decides, so a sub-issue outside the list of unshipped tickets
  /// does not count as shipped.
  ///
  /// - Parameter shippedNow: The tickets that this check set to Shipped.
  static func epicsToClose(_ snapshot: ShippingSnapshot, shippedNow: Set<Int>) -> [Int] {
    snapshot.epics.filter { epic in
      !epic.subIssuesAreTruncated && !epic.subIssues.isEmpty
        && epic.subIssues.allSatisfy { $0.isDone(shippedNow: shippedNow) }
    }.map(\.number)
  }

  /// The newest finished Release run, of the last `limit`, that has a build TestFlight processed.
  /// Nothing when none has one yet.
  static func newestShippedBuild(
    of runs: [BuildRun],
    limit: Int = 3,
    builds: (String) async throws -> [TestFlightBuild]
  ) async throws -> ShippedBuild? {
    let finished = runs.filter { $0.isComplete && $0.commit != nil }.sorted { $0.number > $1.number }
    for run in finished.prefix(limit) {
      guard let commit = run.commit,
        let build = try await builds(run.id).first(where: { $0.processingState == .valid })
      else { continue }
      return ShippedBuild(number: build.version, run: run.id, commit: commit, startedAt: run.createdAt)
    }
    return nil
  }
}

// MARK: The record

/// `state/shipping.json`: what pear knows about the builds of Xcode Cloud. Each check writes it
/// again, and `StatusFile.Shipping` shows it.
struct ShippingRecord: Codable, Equatable, Sendable {
  struct Ticket: Codable, Equatable, Sendable {
    var number: Int
    var title: String
  }

  struct LastBuild: Codable, Equatable, Sendable {
    var build: ShippedBuild
    /// The tickets that pear marked as shipped in this build.
    var tickets: [Ticket]
  }

  /// The start times of the newest runs of one workflow.
  struct WorkflowRuns: Codable, Equatable, Sendable {
    var workflow: String
    var startedAt: [Date]
    /// Xcode Cloud has older runs than these.
    var isCutOff: Bool
  }

  /// When pear last asked GitHub and Xcode Cloud. Nothing before the first time.
  var checkedAt: Date?
  var lastBuild: LastBuild?
  /// When pear last read the runs of every workflow. pear asks Xcode Cloud only when a merged
  /// ticket did not ship, so this can be older than `checkedAt`.
  var runsReadAt: Date?
  /// From the last time that pear asked Xcode Cloud.
  var runs: [WorkflowRuns] = []

  /// Keeps the tickets of the same build, and starts a new list for a new build.
  mutating func record(_ build: ShippedBuild, tickets: [Ticket]) {
    if let lastBuild, lastBuild.build.number == build.number {
      let known = Set(lastBuild.tickets.map(\.number))
      self.lastBuild?.build = build
      self.lastBuild?.tickets += tickets.filter { !known.contains($0.number) }
    } else {
      lastBuild = LastBuild(build: build, tickets: tickets)
    }
  }
}

/// The file of `ShippingRecord`. No worker can write it, because it is in `state`.
struct ShippingStore: Sendable {
  var file: URL

  /// An empty record when there is no file.
  func load() throws -> ShippingRecord {
    guard FileManager.default.fileExists(atPath: file.path) else { return ShippingRecord() }
    return try RunHistory.decoder.decode(ShippingRecord.self, from: Data(contentsOf: file))
  }

  /// To a temporary name, then over the old file.
  func save(_ record: ShippingRecord) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try RunHistory.encoder.encode(record).write(to: file, options: .atomic)
  }
}

// MARK: GitHub

extension ShippingSnapshot {
  /// The closed tickets of the Project that are not Shipped, and its open epics. The Project's own
  /// filter does the work, so shipped tickets do not fill the list.
  static func read(config: PearConfig, runner: CommandRunner, token: String) async throws -> ShippingSnapshot
  {
    let result = try await runner.run(
      Command(
        "gh",
        [
          "api", "graphql", "-F", "query=@-", "-f", "owner=\(config.owner)",
          "-F", "project=\(config.projectNumber)",
        ],
        input: shippingQuery,
        environment: ["GH_TOKEN": token]
      )
    )
    guard result.exitCode == 0 else { throw GitHubError(exitCode: result.exitCode, message: result.message) }
    return try ShippingSnapshot(graphQLResponse: result.output, config: config)
  }

  /// Only issues of the repo, written by a trusted login, count. pear-robot's comment counts.
  init(graphQLResponse data: Data, config: PearConfig) throws {
    let project = try JSONDecoder().decode(ShippingReply.self, from: data).data.user.projectV2
    let repo = "\(config.owner)/\(config.repo)"
    func counts(_ issue: ShippingReply.Issue) -> Bool {
      issue.repository?.nameWithOwner == repo
        && issue.author.map { config.trustedLogins.contains($0.login) } ?? false
    }
    unshipped = project.unshipped.nodes.compactMap(\.content).filter(counts).compactMap { issue in
      guard let number = issue.number, let title = issue.title else { return nil }
      let closer = issue.closer?.nodes.last?.closer
      return ClosedTicket(
        number: number,
        title: title,
        mergeCommit: closer?.merged == true ? closer?.mergeCommit?.oid : nil,
        hasShippedComment: (issue.comments?.nodes ?? []).contains {
          $0.author?.login == config.robotLogin && $0.body.hasPrefix(Shipping.commentPrefix)
        }
      )
    }
    unshippedIsTruncated = project.unshipped.pageInfo?.hasNextPage ?? false
    epics = project.epics.nodes.compactMap(\.content).filter(counts).compactMap { issue in
      guard let number = issue.number, let subIssues = issue.subIssues else { return nil }
      return OpenEpic(
        number: number,
        subIssues: subIssues.nodes.map { subIssue in
          OpenEpic.SubIssue(
            number: subIssue.number,
            isClosed: subIssue.state == "CLOSED",
            isNotPlanned: ["NOT_PLANNED", "DUPLICATE"].contains(subIssue.stateReason ?? ""),
            // Project numbers are unique only for one owner, and anyone can add a public issue
            // to a Project of their own.
            isShipped: (subIssue.projectItems?.nodes ?? []).contains {
              $0.project?.number == config.projectNumber && $0.project?.owner?.login == config.owner
                && $0.status?.name == Ticket.Status.shipped.rawValue
            },
            isInRepo: subIssue.repository?.nameWithOwner == repo
          )
        },
        subIssuesAreTruncated: subIssues.pageInfo.hasNextPage
      )
    }
  }
}

/// Is `commit` in the history of `build`? From `GET /repos/{owner}/{repo}/compare/{commit}...{build}`.
func buildContains(
  _ commit: String,
  build: String,
  config: PearConfig,
  runner: CommandRunner,
  token: String
) async throws -> Bool {
  let result = try await runner.run(
    Command(
      "gh",
      ["api", "repos/\(config.owner)/\(config.repo)/compare/\(commit)...\(build)", "--jq", ".status"],
      environment: ["GH_TOKEN": token]
    )
  )
  guard result.exitCode == 0 else { throw GitHubError(exitCode: result.exitCode, message: result.message) }
  // `ahead`: the build came after the commit. `behind` and `diverged`: the build lacks it.
  return ["ahead", "identical"].contains(result.text.trimmingCharacters(in: .whitespacesAndNewlines))
}

/// Costs about 25 points, most of them for the Project items of the sub-issues. The Project's
/// filter has the same words as its views. A sub-issue in more Projects than it reads holds its
/// epic open.
let shippingQuery = """
  query($owner: String!, $project: Int!) {
    user(login: $owner) {
      projectV2(number: $project) {
        unshipped: items(first: 100, query: "is:issue is:closed label:ticket -status:Shipped") {
          pageInfo { hasNextPage }
          nodes {
            content {
              ... on Issue {
                number
                title
                author { login }
                repository { nameWithOwner }
                closer: timelineItems(last: 1, itemTypes: [CLOSED_EVENT]) {
                  nodes { ... on ClosedEvent { closer { ... on PullRequest { merged mergeCommit { oid } } } } }
                }
                comments(last: 30) { nodes { author { login } body } }
              }
            }
          }
        }
        epics: items(first: 20, query: "is:issue is:open label:epic") {
          nodes {
            content {
              ... on Issue {
                number
                author { login }
                repository { nameWithOwner }
                subIssues(first: 100) {
                  pageInfo { hasNextPage }
                  nodes {
                    number
                    state
                    stateReason
                    repository { nameWithOwner }
                    projectItems(first: 10) {
                      nodes {
                        project { number owner { ... on User { login } } }
                        status: fieldValueByName(name: "Status") {
                          ... on ProjectV2ItemFieldSingleSelectValue { name }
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
    }
  }
  """

private struct ShippingReply: Decodable {
  struct Payload: Decodable { var user: User }
  struct User: Decodable { var projectV2: Project }

  struct Project: Decodable {
    var unshipped: Items
    var epics: Items
  }

  struct Items: Decodable {
    struct PageInfo: Decodable { var hasNextPage: Bool }
    struct Item: Decodable { var content: Issue? }

    /// Only the list of unshipped tickets reads it.
    var pageInfo: PageInfo?
    var nodes: [Item]
  }

  struct Login: Decodable { var login: String }
  struct Repository: Decodable { var nameWithOwner: String }

  /// A draft issue or a PR in the Project decodes with no number.
  struct Issue: Decodable {
    var number: Int?
    var title: String?
    var author: Login?
    var repository: Repository?
    var closer: Closer?
    var comments: Comments?
    var subIssues: SubIssues?
  }

  struct Closer: Decodable {
    struct Event: Decodable { var closer: PullRequest? }
    struct PullRequest: Decodable {
      struct Commit: Decodable { var oid: String }
      var merged: Bool?
      var mergeCommit: Commit?
    }

    var nodes: [Event]
  }

  struct Comments: Decodable {
    struct Comment: Decodable {
      var author: Login?
      var body: String
    }

    var nodes: [Comment]
  }

  struct SubIssues: Decodable {
    struct PageInfo: Decodable { var hasNextPage: Bool }
    struct SubIssue: Decodable {
      struct ProjectItems: Decodable {
        struct Item: Decodable {
          struct Project: Decodable {
            /// The login is only read for a user, so an organization has none.
            struct Owner: Decodable { var login: String? }
            var number: Int
            var owner: Owner?
          }
          struct Option: Decodable { var name: String? }
          /// Nothing for a Project that pear-robot cannot read.
          var project: Project?
          var status: Option?
        }

        var nodes: [Item]
      }

      var number: Int
      var state: String
      var stateReason: String?
      var repository: Repository?
      var projectItems: ProjectItems?
    }

    var pageInfo: PageInfo
    var nodes: [SubIssue]
  }

  var data: Payload
}
