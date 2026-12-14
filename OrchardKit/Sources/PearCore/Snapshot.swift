/// Everything that pear knows about the repo at one moment.
public struct Snapshot: Equatable, Sendable {
  /// The open issues with the label `ticket`, oldest first.
  public var tickets: [Ticket]
  /// The open PRs, oldest first.
  public var pullRequests: [PullRequest]
  /// What GitHub has more of than one query returns. When this is not empty,
  /// the snapshot is not complete.
  public var truncated: [Truncation]
  /// The newest commit on `main` that changed the code of pear.
  public var newestPearCommit: String?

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
      case checks
    }

    public var list: List
    /// The issue or PR that has the list. Nothing for the two lists of the repo.
    public var number: Int?

    public var description: String { list.rawValue + (number.map { " of #\($0)" } ?? "") }
  }
}

extension Snapshot {
  /// The text of `pear status`.
  public var summary: String {
    var lines = [
      "Ready tickets: \(tickets.count(where: \.isReady))",
      "Running tickets: \(tickets.count(where: \.isRunning))",
      "Open PRs: \(pullRequests.count)",
    ]
    lines += tickets.filter { !$0.missing.isEmpty }.map { ticket in
      "#\(ticket.number) has no \(ticket.missing.joined(separator: ", "))"
    }
    lines += truncated.map { "Not complete: GitHub has more \($0) than pear reads" }
    return lines.joined(separator: "\n")
  }
}
