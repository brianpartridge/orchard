import Foundation

// What the shaper, the planner and the designer work on, before a ticket exists.

/// An open issue of the inbox repo, from a trusted person.
public struct Idea: Equatable, Sendable {
  public var number: Int
  public var title: String
  public var labels: Set<String>
  /// The last 20, oldest first.
  public var comments: [Ticket.Comment]
  /// Nothing when it is empty in the Project.
  public var status: Ticket.Status?
  /// GitHub cut off its labels or its Project items, so pear leaves it alone.
  public var isCutOff = false
}

/// An open issue with the label `epic`, from a trusted person.
public struct EpicIssue: Equatable, Sendable {
  public var number: Int
  public var title: String
  public var labels: Set<String>
  /// The last 20 times that someone added a label, oldest first.
  public var labelEvents: [PullRequest.LabelEvent]
  /// The last 50, oldest first.
  public var comments: [Ticket.Comment]
  /// Nothing when it is empty in the Project.
  public var status: Ticket.Status?
}

/// A merged PR of pear-robot that added a spec or a plan. The planner works on each one once.
public struct MergedDocument: Equatable, Sendable {
  public enum Kind: String, Codable, Sendable {
    /// The branch is `pear/spec-<slug>`, and it added a file in `docs/specs/`.
    case spec
    /// The branch is `pear/plan-<slug>`, and it added a file in `docs/plans/`.
    case plan
  }

  public var number: Int
  public var kind: Kind
  public var labels: Set<String>
  /// The last 10, oldest first.
  public var comments: [Ticket.Comment]
  /// GitHub cut off its labels, so they can hide `needs:brian` or `pear:stuck`, or its files,
  /// so they can hide the document. pear leaves it alone, and `pear status` names it.
  public var isCutOff = false

  /// What a PR adds, from its branch and the files that it added. Nothing when it is neither.
  /// A PR that only changes a spec or a plan, such as the one that writes the issue numbers into
  /// a plan, adds no file, so it starts nothing.
  static func kind(branch: String, addedFiles: [String]) -> Kind? {
    guard let kind = kind(branch: branch) else { return nil }
    let folder = kind == .spec ? "docs/specs/" : "docs/plans/"
    let adds = addedFiles.contains { path in
      path.hasPrefix(folder) && path.hasSuffix(".md") && !path.hasSuffix("/_template.md")
        && !path.dropFirst(folder.count).contains("/")
    }
    return adds ? kind : nil
  }

  /// What a PR from this branch can add, before pear reads its files.
  static func kind(branch: String) -> Kind? {
    if branch.hasPrefix("pear/spec-") { return .spec }
    if branch.hasPrefix("pear/plan-") { return .plan }
    return nil
  }
}

extension Ticket.Comment {
  /// The time of the newest comment by this login.
  static func newest(in comments: [Ticket.Comment], by login: String) -> Date? {
    comments.filter { $0.author == login }.map(\.createdAt).max()
  }
}
