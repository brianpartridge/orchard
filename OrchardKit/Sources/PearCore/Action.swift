/// One step for pear to take. A list of actions is in order: when one fails, skip
/// each later one for the same ticket or its PR. The next tick plans them again.
public enum Action: Equatable, Sendable {
  /// Write the outcome into the run's record.
  case finishRun(id: String, Run.Outcome)
  case start(WorkerRequest)
  /// The number is an issue or a PR.
  case addLabel(String, to: Int)
  case removeLabel(String, from: Int)
  case comment(String, on: Int)
  case setStatus(Ticket.Status, ticket: Int)
}

extension Action: CustomStringConvertible {
  /// One line of the output of `pear tick`.
  public var description: String {
    switch self {
    case .finishRun(let id, let outcome):
      switch outcome {
      case .finished: return "Run \(id) did its job"
      case .askedBrian: return "Run \(id) asked Brian"
      case .unfinished: return "Run \(id) ended before it did its job"
      case .hitUsageLimit: return "Run \(id) stopped at the usage limit"
      }
    case .start(let request):
      let place = request.pullRequest.map { " on PR #\($0)" } ?? ""
      return "Start \(request.role.rawValue) \(request.worker) for #\(request.ticket)\(place)"
    case .addLabel(let label, let number): return "Add \(label) to #\(number)"
    case .removeLabel(let label, let number): return "Remove \(label) from #\(number)"
    case .comment(_, let number): return "Comment on #\(number)"
    case .setStatus(let status, let ticket): return "Set the Status of #\(ticket) to \(status.rawValue)"
    }
  }
}
