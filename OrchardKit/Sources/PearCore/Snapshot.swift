import Foundation

/// Everything that pear knows about the repo at one moment.
public struct Snapshot: Equatable, Sendable {
  /// The open issues with the label `ticket` from a trusted person, oldest first.
  public var tickets: [Ticket]
  /// The open PRs of pear-robot, oldest first.
  public var pullRequests: [PullRequest]
  /// What GitHub has more of than one query returns. When this is not empty,
  /// the snapshot is not complete.
  public var truncated: [Truncation]
  /// The newest commit on `main` that changed the code of pear.
  public var newestPearCommit: String?
  /// The commit of `main`. pear merges this one into a PR with a conflict, never the local
  /// `origin/main`, because a worker can change that ref.
  public var mainCommit: String? = nil
  /// Open issues with the label `ticket` from anyone else. pear never works on them.
  public var untrustedTickets: [Int] = []
  /// GitHub has older tickets than the ones in `untrustedTickets`. This is not in `truncated`,
  /// because anyone can cause it, and it must not stop the work.
  public var hasMoreUntrustedTickets = false
  /// The threads in this snapshot have every review from before this time. A tick reads the
  /// reviews of Copilot after the snapshot, so a newer review can come without its threads.
  /// Nothing when every review is older than the threads.
  public var threadsReadAt: Date?
  /// When this Mac started to read the snapshot, by its own clock. The steps after the snapshot
  /// can take many seconds, so the time of the plan can be much later. Nothing in a snapshot
  /// that no tick read: the plan then uses its own time.
  public var readAt: Date?
  /// The open ideas of the inbox repo, oldest first.
  public var ideas: [Idea] = []
  /// The inbox repo has more open ideas than `ideas`. This is not in `truncated`, because the
  /// ideas do not stop the work on tickets.
  public var hasMoreIdeas = false
  /// The open epics of this repo, oldest first.
  public var epics: [EpicIssue] = []
  /// The newest merged PRs of pear-robot that added a spec or a plan.
  public var mergedDocuments: [MergedDocument] = []

  /// A list that GitHub cut off.
  public struct Truncation: Equatable, Sendable, CustomStringConvertible {
    public enum List: String, Sendable {
      case openIssues = "open issues"
      case openPullRequests = "open PRs"
      case labels
      case epicLabels = "epic labels"
      case blockers
      case comments
      case projects = "Projects"
      case closingIssues = "closing issues"
      case reviewThreads = "review threads"
      case labelEvents = "label events"
      case latestReviews = "latest reviews"
      case checks
    }

    public var list: List
    /// The issue or PR that has the list. Nothing for the two lists of the repo.
    public var number: Int?

    public var description: String { list.rawValue + (number.map { " of #\($0)" } ?? "") }
  }
}

extension Snapshot {
  /// One line for each CI job that a person must start again.
  var cancelledJobs: [String] { cancelledJobs(apartFrom: []) }

  /// One line for each CI job that a person must start again, without the ones that these
  /// actions start again. A job without a runner is not one yet while the other job runs,
  /// because pear can start it again when the run ends.
  func cancelledJobs(apartFrom actions: [Action]) -> [String] {
    pullRequests.flatMap { pullRequest in
      let restarted = actions.flatMap { action -> [String] in
        guard case .restartCIJobs(pullRequest.number, _, _, let jobs) = action else { return [] }
        return jobs
      }
      return ["lint", "test"].filter { job in
        pullRequest.checks[job] == .cancelled && !restarted.contains(job)
          && !(pullRequest.ciRuns && pullRequest.jobsWithoutRunner[job] != nil)
      }.map {
        "PR #\(pullRequest.number) waits for you: GitHub cancelled the CI job \($0). Start it again."
      }
    }
  }

  /// The text of `pear status`.
  public func summary(config: PearConfig = PearConfig()) -> String {
    var lines = [
      "Ready tickets: \(tickets.count(where: \.isReady))",
      "Running tickets: \(tickets.count(where: \.isRunning))",
      "Open PRs: \(pullRequests.count)",
    ]
    lines += tickets.filter { !$0.missing.isEmpty }.map { ticket in
      "#\(ticket.number) has no \(ticket.missing.joined(separator: ", "))"
    }
    lines += untrustedTickets.map { "Ignored: the author of ticket #\($0) is not trusted" }
    if hasMoreUntrustedTickets {
      lines.append("Ignored: more tickets can have an author who is not trusted")
    }
    lines += pullRequests.filter { $0.untrustedThreadCount > 0 }.map {
      "PR #\($0.number) waits for you: the author of an open thread is not trusted"
    }
    lines += cancelledJobs
    lines += pullRequests.filter { $0.waitsForApproval(of: config.gateLogin) }.map {
      "PR #\($0.number) waits for your approval"
    }
    lines += truncated.map { "Not complete: GitHub has more \($0) than pear reads" }
    if hasMoreIdeas { lines.append("Not complete: GitHub has more open ideas than pear reads") }
    lines += mergedDocuments.filter(\.isCutOff).map {
      "Merged PR #\($0.number) waits for you: GitHub cut off its labels or files, so pear leaves it alone."
        + " Remove labels until it has 20 or fewer, or start the planner by hand."
    }
    return lines.joined(separator: "\n")
  }
}
