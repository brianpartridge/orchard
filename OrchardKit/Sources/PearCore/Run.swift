import Foundation

public enum Role: String, Codable, Sendable {
  case implementer
  /// pear starts none. The records of old runs have it.
  case reviewer
  case critic
  case shepherd

  /// One name for each worker of this role that can live at the same time.
  public var workers: [String] {
    switch self {
    case .implementer: ["1", "2"]
    case .reviewer: []
    case .critic: ["critic"]
    case .shepherd: ["shepherd"]
    }
  }
}

/// One worker for pear to start.
public struct WorkerRequest: Codable, Equatable, Sendable {
  public var role: Role
  public var worker: String
  public var ticket: Int
  /// Nothing when the ticket has no PR yet. Then `headSHA` is nothing too.
  public var pullRequest: Int?
  public var headSHA: String?

  /// What the worker gets to read first. Its agent file has the rest.
  public var prompt: String {
    switch (role, pullRequest) {
    case (.reviewer, let number?), (.critic, let number?): "Review PR #\(number)."
    case (.shepherd, let number?): "Work on PR #\(number) for issue #\(ticket). Follow AGENTS.md."
    default: "Work on issue #\(ticket). Follow AGENTS.md."
    }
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
  /// The end of its log. pear shows this in a public comment.
  public var logTail: String
  /// Fable refused the run, so Opus did it.
  public var usedFallbackModel = false
  public var hitUsageLimit = false
}
