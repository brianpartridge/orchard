/// Everything that pear knows about the repo at one moment.
public struct Snapshot: Equatable, Sendable {
  /// The open issues with the label `ticket`, oldest first.
  public var tickets: [Ticket]
  /// The open PRs, oldest first.
  public var pullRequests: [PullRequest]
  /// What GitHub has more of than one query returns. When this is not empty,
  /// the snapshot is not complete.
  public var truncated: [String]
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
