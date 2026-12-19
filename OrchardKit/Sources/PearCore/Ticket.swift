import Foundation

public struct Ticket: Equatable, Sendable {
  public enum Status: String, Sendable {
    case inbox = "Inbox"
    case shaping = "Shaping"
    case specReview = "Spec review"
    case planning = "Planning"
    case planReview = "Plan review"
    case design = "Design"
    case designReview = "Design review"
    case ready = "Ready"
    case inProgress = "In progress"
    case inReview = "In review"
    case shipped = "Shipped"
  }

  public enum Priority: String, Sendable {
    case p0 = "P0"
    case p1 = "P1"
    case p2 = "P2"
    case p3 = "P3"
  }

  public enum Size: String, Sendable {
    case small = "S"
    case medium = "M"
    case large = "L"
  }

  public enum Risk: String, Sendable {
    case low
    case high
  }

  public struct Epic: Equatable, Sendable {
    public var number: Int
    public var labels: Set<String>
  }

  public struct Blocker: Equatable, Sendable {
    public var number: Int
    public var isClosed: Bool
  }

  public struct Comment: Equatable, Sendable {
    /// Nothing when the account no longer exists.
    public var author: String?
    public var createdAt: Date
    public var body: String
  }

  public var number: Int
  public var title: String
  public var body: TicketBody
  public var labels: Set<String>
  public var assignees: [String]
  public var epic: Epic?
  public var blockers: [Blocker]
  /// The last 50, oldest first.
  public var comments: [Comment]

  /// The fields in the Project. Each is nothing when it is empty there, or when
  /// the Project has a value that pear does not know.
  public var status: Status?
  public var priority: Priority?
  public var size: Size?
  public var risk: Risk?
  /// The last 20 times that someone added a label, oldest first.
  public var labelEvents: [PullRequest.LabelEvent] = []

  /// What the ticket needs before pear can start it, in words for Brian.
  public var missing: [String] {
    var missing = body.missingSections.map(\.rawValue)
    if status == nil { missing.append("Status in the Project") }
    if size == nil { missing.append("Size in the Project") }
    return missing
  }

  /// The order in which pear takes tickets: the highest priority first, then the oldest.
  static func dispatchOrder(_ first: Ticket, _ second: Ticket) -> Bool {
    (first.priority?.rawValue ?? "P9", first.number) < (second.priority?.rawValue ?? "P9", second.number)
  }

  /// A worker owns it. The label stays until the ticket's PR merges.
  public var isRunning: Bool { labels.contains(Label.claimed) }

  /// pear can start it now. A ticket with an assignee belongs to that person.
  public var isReady: Bool {
    status == .ready
      && (size == .small || size == .medium)
      && missing.isEmpty
      && assignees.isEmpty
      && blockers.allSatisfy(\.isClosed)
      && labels.isDisjoint(with: [Label.claimed, Label.stuck, Label.needsBrian])
  }
}
