import Foundation

/// `www/status.json`, which the status page and the Pear applet read.
///
/// A new field that a reader can do without keeps `schemaVersion`. A change that an older
/// reader would get wrong needs a new version.
public struct StatusFile: Codable, Equatable, Sendable {
  public static let currentSchemaVersion = 1

  public var schemaVersion = Self.currentSchemaVersion
  /// When pear wrote this file.
  public var generatedAt: Date
  /// Nothing in a file that a pear from before the settings file wrote.
  public var settings: Settings?
  public var now: Now
  public var waitingOnBrian: [WaitingItem]
  public var pullRequests: [PipelineItem]
  public var queue: Queue
  /// The TestFlight builds. Empty until pear records them.
  public var shipping: Shipping
  /// The runs that ended on the last seven days, newest first.
  public var history: [HistoryEntry]
  /// The CI jobs that pear started again on the last seven days, newest first. Nothing in a file
  /// that a pear from before the restarts wrote.
  public var ciRestarts: [CIRestart]?

  /// The owner's settings of this tick: every value, or why pear cannot use the file.
  public struct Settings: Codable, Equatable, Sendable {
    /// Nothing when pear cannot use the file. Then pear acts as in mode `stop`.
    public var values: PearSettings?
    public var problem: String?
  }

  public struct Now: Codable, Equatable, Sendable {
    /// Nothing when no tick wrote a status file yet.
    public var lastTick: Date?
    public var workers: [Worker]
  }

  /// A worker that runs now.
  public struct Worker: Codable, Equatable, Sendable {
    public var run: String
    public var role: Role
    public var worker: String
    public var ticket: Int
    public var pullRequest: Int?
    /// The model that `claude` named when it started. Nothing until it says.
    public var model: String?
    public var startedAt: Date
    /// The last line that the worker said. Nothing when it said nothing yet.
    public var lastLine: String?
    /// The end of its log, as a path from the folder of this file.
    public var tail: String
  }

  /// A ticket or a PR with `needs:brian`, or a PR that waits for the owner's approval.
  public struct WaitingItem: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
      case ticket
      case pullRequest
    }

    public enum Reason: String, Codable, Sendable {
      /// It has `needs:brian`.
      case question
      /// Everything passed and auto-merge is on, but the owner did not approve the head commit.
      case approval
    }

    public var kind: Kind
    public var number: Int
    public var title: String
    public var url: String
    /// When the question came: pear-robot's newest comment on a ticket, or the label on a PR.
    /// For an approval, when the PR reviewer passed the head commit. Nothing when GitHub does
    /// not show it.
    public var since: Date?
    /// Nothing in a file that a pear from before the approvals wrote. Then it is a question.
    public var reason: Reason?
  }

  /// An open PR of pear-robot.
  public struct PipelineItem: Codable, Equatable, Sendable {
    /// The step that the PR waits for. The steps are in this order.
    public enum Stage: String, Codable, Sendable {
      case draft
      /// The PR reviewer has not passed the head commit, or a thread is open.
      case prReview
      /// `lint` or `test` has not passed.
      case ci
      /// GitHub merges it when the rules of `main` allow.
      case autoMerge
      /// Everything passed, and auto-merge is off.
      case readyToMerge
    }

    public var number: Int
    public var title: String
    public var url: String
    public var tickets: [Int]
    public var stage: Stage
    /// The commits that a PR reviewer finished.
    public var reviewRounds: Int
    /// `pear/pr-review` on the head commit. Nothing when no reviewer set it.
    public var prReview: CheckState?
    /// `lint` and `test` together. Nothing when neither reported.
    public var ci: CheckState?
    public var openThreads: Int
    public var autoMerge: Bool
  }

  public struct Queue: Codable, Equatable, Sendable {
    /// In the order in which pear takes them.
    public var ready: [QueuedTicket]
    public var blocked: [BlockedTicket]
    public var stuck: [StuckTicket]
  }

  public struct QueuedTicket: Codable, Equatable, Sendable {
    public var number: Int
    public var title: String
    public var url: String
    public var priority: String?
    public var size: String?
  }

  /// A ticket in Ready that waits for other tickets to close.
  public struct BlockedTicket: Codable, Equatable, Sendable {
    public var number: Int
    public var title: String
    public var url: String
    /// The open ones.
    public var blockers: [Int]
  }

  public struct StuckTicket: Codable, Equatable, Sendable {
    public var number: Int
    public var title: String
    public var url: String
    /// The first paragraph of pear-robot's newest comment on the ticket. Nothing when there is none.
    public var reason: String?
  }

  /// The TestFlight builds, from the last time that pear asked Xcode Cloud. Every field is empty
  /// until then.
  public struct Shipping: Codable, Equatable, Sendable {
    /// When pear last asked GitHub about shipped tickets.
    public var checkedAt: Date?
    /// The newest Release build that TestFlight processed.
    public var lastBuild: Build?
    /// The runs of Release, Release Mac and PR Build that started this month, in the time zone of
    /// the Mac, as of `runsReadAt`. A workflow that pear never read is missing.
    public var thisMonth: [WorkflowBuilds]?
    /// When pear last read the runs of every workflow in `thisMonth`. pear asks Xcode Cloud only when a merged
    /// ticket did not ship, so this can be older than `checkedAt`.
    public var runsReadAt: Date?

    public struct Build: Codable, Equatable, Sendable {
      /// The build number.
      public var number: String
      public var commit: String
      /// When Xcode Cloud started the run. Nothing when it did not say.
      public var startedAt: Date?
      /// The tickets that pear marked as shipped in this build.
      public var tickets: [ShippedTicket]
    }

    public struct ShippedTicket: Codable, Equatable, Sendable {
      public var number: Int
      public var title: String
      public var url: String
    }

    public struct WorkflowBuilds: Codable, Equatable, Sendable {
      public var workflow: String
      public var builds: Int
      /// Xcode Cloud has more runs this month than pear read, so there are at least `builds`.
      public var isAtLeast: Bool
    }

    public init(
      checkedAt: Date? = nil,
      lastBuild: Build? = nil,
      thisMonth: [WorkflowBuilds]? = nil,
      runsReadAt: Date? = nil
    ) {
      self.checkedAt = checkedAt
      self.lastBuild = lastBuild
      self.thisMonth = thisMonth
      self.runsReadAt = runsReadAt
    }
  }

  /// The form of the file. The page reads dates as ISO 8601.
  public static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return encoder
  }

  public static var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}

extension StatusFile {
  /// Builds the file from values. It does no input or output.
  ///
  /// - Parameters:
  ///   - workers: The runs that live now.
  ///   - home: Text that has this path gets `~` for it.
  init(
    snapshot: Snapshot,
    settings: Result<PearSettings, PearSettings.Problem>,
    workers: [Worker],
    history: [HistoryEntry],
    ciRestarts: [CIRestart] = [],
    shipping: ShippingRecord = ShippingRecord(),
    lastTick: Date?,
    generatedAt: Date,
    timeZone: TimeZone = .current,
    config: PearConfig,
    home: URL
  ) {
    let links = Links(config: config, home: home)
    // The number of a shaper, planner or designer is not a ticket.
    let busy = Set(workers.filter(\.role.worksOnTickets).map(\.ticket))
    let tickets = snapshot.tickets.sorted(by: Ticket.dispatchOrder)
    let pullRequests = snapshot.pullRequests.filter { $0.isFromWorker(config) }

    func pullRequest(of ticket: Ticket) -> PullRequest? {
      pullRequests.last { $0.closingIssues.contains(ticket.number) }
    }
    func isStuck(_ ticket: Ticket) -> Bool {
      ticket.labels.contains(Label.stuck) || pullRequest(of: ticket)?.labels.contains(Label.stuck) ?? false
    }

    self.generatedAt = generatedAt
    switch settings {
    case .success(let values): self.settings = Settings(values: values)
    case .failure(let problem): self.settings = Settings(problem: links.clean(problem.description))
    }
    now = Now(lastTick: lastTick, workers: workers.map { links.clean($0) })
    waitingOnBrian =
      tickets.filter { $0.labels.contains(Label.needsBrian) }.map { ticket in
        WaitingItem(
          kind: .ticket,
          number: ticket.number,
          title: links.clean(ticket.title),
          url: links.issue(ticket.number),
          since: ticket.comments.filter { $0.author == config.robotLogin }.map(\.createdAt).max(),
          reason: .question
        )
      }
      + pullRequests.filter { $0.labels.contains(Label.needsBrian) }.map { pullRequest in
        WaitingItem(
          kind: .pullRequest,
          number: pullRequest.number,
          title: links.clean(pullRequest.title),
          url: links.pullRequest(pullRequest.number),
          since: pullRequest.labelEvents.filter { $0.kind == .added && $0.label == Label.needsBrian }
            .map(\.createdAt).max(),
          reason: .question
        )
      }
      // A PR with a question is in the list already.
      + pullRequests.filter {
        !$0.labels.contains(Label.needsBrian) && $0.waitsForApproval(of: config.gateLogin)
      }.map { pullRequest in
        WaitingItem(
          kind: .pullRequest,
          number: pullRequest.number,
          title: links.clean(pullRequest.title),
          url: links.pullRequest(pullRequest.number),
          since: pullRequest.statuses[Status.prReview]?.createdAt,
          reason: .approval
        )
      }
    self.pullRequests = pullRequests.map { links.pipelineItem($0) }
    queue = Queue(
      ready: tickets.filter { $0.isReady && !busy.contains($0.number) }.map {
        QueuedTicket(
          number: $0.number,
          title: links.clean($0.title),
          url: links.issue($0.number),
          priority: $0.priority?.rawValue,
          size: $0.size?.rawValue
        )
      },
      blocked: tickets.filter {
        $0.status == .ready && !$0.isRunning && !isStuck($0) && !$0.blockers.allSatisfy(\.isClosed)
      }.map {
        BlockedTicket(
          number: $0.number,
          title: links.clean($0.title),
          url: links.issue($0.number),
          blockers: $0.blockers.filter { !$0.isClosed }.map(\.number)
        )
      },
      stuck: tickets.filter(isStuck).map {
        StuckTicket(
          number: $0.number,
          title: links.clean($0.title),
          url: links.issue($0.number),
          reason: links.reason(of: $0)
        )
      }
    )
    self.shipping = links.shipping(shipping, now: generatedAt, timeZone: timeZone)
    self.history = history
    self.ciRestarts = ciRestarts
  }
}

/// The links and the clean text of the status file.
private struct Links {
  let config: PearConfig
  let home: URL

  func issue(_ number: Int) -> String {
    "https://github.com/\(config.owner)/\(config.repo)/issues/\(number)"
  }

  func pullRequest(_ number: Int) -> String {
    "https://github.com/\(config.owner)/\(config.repo)/pull/\(number)"
  }

  func clean(_ text: String) -> String { Redaction.clean(text, home: home) }

  func clean(_ worker: StatusFile.Worker) -> StatusFile.Worker {
    var worker = worker
    worker.lastLine = worker.lastLine.map(clean)
    return worker
  }

  /// The first paragraph of pear-robot's newest comment, without the hidden lease.
  func reason(of ticket: Ticket) -> String? {
    guard
      let comment = ticket.comments.filter({ $0.author == config.robotLogin })
        .max(by: { $0.createdAt < $1.createdAt })
    else { return nil }
    let paragraph = comment.body
      .split(separator: "\n\n", omittingEmptySubsequences: true)
      .first { !$0.hasPrefix(Lease.marker) }
      .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
    return paragraph.map { String(clean($0).prefix(500)) }
  }

  /// The record, with the runs of each workflow counted for the month of `now`.
  func shipping(_ record: ShippingRecord, now: Date, timeZone: TimeZone) -> StatusFile.Shipping {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let thisMonth = record.runs.map { runs in
      let builds = runs.startedAt.count { calendar.isDate($0, equalTo: now, toGranularity: .month) }
      return StatusFile.Shipping.WorkflowBuilds(
        workflow: runs.workflow,
        builds: builds,
        // Every run that pear read is from this month, and Xcode Cloud has older ones.
        isAtLeast: runs.isCutOff && builds == runs.startedAt.count
      )
    }
    return StatusFile.Shipping(
      checkedAt: record.checkedAt,
      lastBuild: record.lastBuild.map { last in
        StatusFile.Shipping.Build(
          number: last.build.number,
          commit: last.build.commit,
          startedAt: last.build.startedAt,
          tickets: last.tickets.map {
            StatusFile.Shipping.ShippedTicket(
              number: $0.number,
              title: clean($0.title),
              url: issue($0.number)
            )
          }
        )
      },
      thisMonth: thisMonth.isEmpty ? nil : thisMonth,
      runsReadAt: record.runsReadAt
    )
  }

  func pipelineItem(_ pullRequest: PullRequest) -> StatusFile.PipelineItem {
    let prReview = pullRequest.statuses[Status.prReview]?.state
    let ci = CheckState.ci(pullRequest.checks)
    let stage: StatusFile.PipelineItem.Stage =
      if pullRequest.isDraft {
        .draft
      } else if prReview != .success || pullRequest.openThreadCount + pullRequest.untrustedThreadCount > 0 {
        .prReview
      } else if ci != .success {
        .ci
      } else if pullRequest.autoMergeIsOn {
        .autoMerge
      } else {
        .readyToMerge
      }
    return StatusFile.PipelineItem(
      number: pullRequest.number,
      title: clean(pullRequest.title),
      url: self.pullRequest(pullRequest.number),
      tickets: pullRequest.closingIssues,
      stage: stage,
      reviewRounds: pullRequest.history.count { ($0.prReview?.state).map { $0 != .pending } ?? false },
      prReview: prReview,
      ci: ci,
      openThreads: pullRequest.openThreadCount + pullRequest.untrustedThreadCount,
      autoMerge: pullRequest.autoMergeIsOn
    )
  }
}
