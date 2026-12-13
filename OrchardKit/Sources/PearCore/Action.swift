/// One step for pear to take. A list of actions is in order: do not start a worker
/// when an action before it for the same ticket failed.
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
