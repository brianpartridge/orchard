import Foundation

public enum Role: String, Codable, Sendable {
  case implementer
  /// pear starts none. The records of old runs have it.
  case reviewer
  case critic
  case shepherd
  /// Shapes an idea of the inbox repo into a spec PR.
  case shaper
  /// Plans a merged spec, or files the tickets of a merged plan.
  case planner
  /// Draws the wireframes of an epic in Figma.
  case designer

  /// One name for each worker of this role that can live at the same time. A name belongs to
  /// one worker of any role, so the shaper and the planner share one place.
  public var workers: [String] {
    switch self {
    case .implementer: ["1", "2"]
    case .reviewer: []
    case .critic: ["critic"]
    case .shepherd: ["shepherd"]
    case .shaper, .planner: ["plan"]
    case .designer: ["design"]
    }
  }

  /// Whether the worktree of this role holds work that is not on GitHub yet.
  var makesWork: Bool {
    [.implementer, .shepherd].contains(self)
  }

  /// Whether a worker of this role works on a ticket. The others work on an idea, a merged
  /// spec or plan, or an epic, and the number of their request is not a ticket.
  var worksOnTickets: Bool {
    [.implementer, .reviewer, .critic, .shepherd].contains(self)
  }
}

/// One worker for pear to start.
public struct WorkerRequest: Codable, Equatable, Sendable {
  public var role: Role
  public var worker: String
  /// The ticket. For the shaper, the idea in the inbox repo. For the planner, the merged PR.
  /// For the designer, the epic.
  public var ticket: Int
  /// Nothing when the ticket has no PR yet. Then `headSHA` is nothing too.
  public var pullRequest: Int?
  public var headSHA: String?
  /// What the merged PR of a planner added. Nothing for every other role.
  public var document: MergedDocument.Kind?

  /// What the worker gets to read first. Its agent file has the rest.
  public var prompt: String {
    switch (role, pullRequest) {
    case (.critic, let number?):
      "Review PR #\(number)\(headSHA.map { " at commit \($0)" } ?? "")."
        + " Post nothing on GitHub: no comment, no review, no status and no auto-merge."
        + " End your last message with the block `pear-verdict` that your agent file describes."
        + " pear checks it, posts your findings and sets pear/pr-review."
    case (.reviewer, let number?): "Review PR #\(number)."
    case (.shepherd, let number?): "Work on PR #\(number) for issue #\(ticket). Follow AGENTS.md."
    case (.shaper, _): "Shape idea #\(ticket) of the orchard-inbox repo. Follow AGENTS.md."
    case (.planner, _) where document == .plan:
      "File the tickets of the plan that PR #\(ticket) merged. Follow AGENTS.md."
        + PlannerSign.request(pullRequest: ticket)
    case (.planner, _):
      "Plan the spec that PR #\(ticket) merged. Follow AGENTS.md." + PlannerSign.request(pullRequest: ticket)
    case (.designer, _): "Draw the wireframes of epic #\(ticket). Follow AGENTS.md."
    default: "Work on issue #\(ticket). Follow AGENTS.md."
    }
  }

  /// The name of its log folder, and the start of its run id. An idea is in another repo, so its
  /// number can also be the number of a ticket.
  var subjectName: String {
    role == .shaper ? "idea-\(ticket)" : "\(ticket)"
  }

  /// The same idea, merged PR or epic, for the same role.
  func isSameSubject(as other: WorkerRequest) -> Bool {
    role == other.role && ticket == other.ticket && document == other.document
  }

  /// The same job. A new commit makes a new job. A PR that closes two tickets is
  /// one job, so the ticket counts only when there is no PR.
  func isSameJob(as other: WorkerRequest) -> Bool {
    role == other.role && pullRequest == other.pullRequest && headSHA == other.headSHA
      && (pullRequest != nil || ticket == other.ticket)
  }
}

/// A worker that pear started on this Mac.
public struct Run: Equatable, Sendable {
  public enum Outcome: String, Codable, Sendable {
    /// It did its job, so the next role can start.
    case finished
    /// It asked Brian a question and stopped.
    case askedBrian
    /// It ended before it did its job.
    case unfinished
    /// The usage limit of Claude stopped it. This does not count as a failure.
    case hitUsageLimit
  }

  public enum State: Equatable, Sendable {
    case live
    /// The process ended, and pear has not judged it yet.
    case ended
    case judged(Outcome)
  }

  public var id: String
  public var request: WorkerRequest
  public var startedAt: Date
  /// Read this before the snapshot. If not, a worker can end between the two, and
  /// the snapshot then does not show its work.
  public var state: State
  /// When the supervisor saved its end. Nothing while it runs, or when the supervisor died.
  public var endedAt: Date?
  /// The end of its log. pear shows this in a public comment.
  public var logTail: String
  /// Fable refused the run, so Opus did it.
  public var usedFallbackModel = false
  public var hitUsageLimit = false
  /// The newest log output or commit of a live worker. Nothing when it has neither.
  public var lastActivity: Date?
  /// When pear stopped it: it was silent or ran too long, or pear was in mode `stop`.
  public var stoppedAt: Date?
  /// What happened to the work of a stopped worker. Nothing until pear saved it.
  public var salvage: Salvage?
  /// The exit code of `claude`. Nothing while it runs, or when it did not start.
  public var exitCode: Int32?
  /// pear's check of the verdict of a critic. Nothing when the run has none.
  public var verdict: VerdictCheck?
  /// pear posted the findings of the verdict on the PR already.
  public var reviewIsPosted = false
}

/// Why pear stopped a worker.
public enum StopReason: String, Codable, Sendable {
  /// It had no log output and no commit for `PearSettings.silenceMinutes`.
  case silent
  /// It ran for `PearSettings.runMinutes`.
  case tooLong
  /// The settings say `stop`, or pear cannot use them.
  case stopMode
}

/// What pear did with the work of a stopped worker, before a retry could start.
public struct Salvage: Codable, Equatable, Sendable {
  public var at: Date
  /// The branch on GitHub with every commit and change of the worktree. Nothing when the
  /// worktree was gone.
  public var branch: String?
  /// Where the worktree is now, in the quarantine.
  public var folder: String?
  /// A step failed. The worktree stays where it was, and no retry starts.
  public var failed = false

  public init(at: Date, branch: String? = nil, folder: String? = nil, failed: Bool = false) {
    self.at = at
    self.branch = branch
    self.folder = folder
    self.failed = failed
  }
}
