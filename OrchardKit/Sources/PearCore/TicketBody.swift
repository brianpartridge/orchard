import Foundation

/// The parts of a ticket's text that pear reads. The ticket form and the planner
/// write the same headings.
public struct TicketBody: Equatable, Sendable {
  public enum Section: String, Sendable {
    case epic = "Epic"
    case summary = "Summary"
    case acceptanceCriteria = "Acceptance criteria"
    case testPlan = "Test plan"
    case modules = "Modules touched"
    case size = "Size"
    case risk = "Risk"
    case blockedBy = "Blocked by"
    case design = "Design"
    case notes = "Notes for the implementer"
  }

  /// Only the sections that someone filled in.
  public var sections: [Section: String]

  public init(sections: [Section: String]) {
    self.sections = sections
  }

  public init(markdown: String) {
    var lines: [Section: [Substring]] = [:]
    var current: Section?
    var isInCodeBlock = false
    for line in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      if line.hasPrefix("```") { isInCodeBlock.toggle() }
      // Any other heading is part of the section around it. So is a repeated one,
      // and an example in a code block.
      if !isInCodeBlock, let section = Section(headingLine: line), lines[section] == nil {
        current = section
        lines[section] = []
      } else if let current {
        lines[current, default: []].append(line)
      }
    }
    sections = lines.compactMapValues { lines in
      lines.allSatisfy(\.isPlaceholder) ? nil : lines.joined(separator: "\n").trimmed
    }
  }

  /// The modules, from a list with commas or with one bullet on each line.
  public var modules: [String] {
    var modules: [String] = []
    for part in (sections[.modules] ?? "").split(whereSeparator: { $0 == "," || $0.isNewline }) {
      var name = String(part).trimmed
      if name.hasPrefix("- ") || name.hasPrefix("* ") { name = String(name.dropFirst(2)).trimmed }
      name = name.trimmingCharacters(in: ["`", "."])
      if !name.isEmpty, !modules.contains(name) { modules.append(name) }
    }
    return modules
  }

  /// The sections that a worker needs and this ticket does not have.
  public var missingSections: [Section] {
    var missing = [Section.acceptanceCriteria, .testPlan].filter { sections[$0] == nil }
    if modules.isEmpty { missing.append(.modules) }
    return missing
  }
}

extension TicketBody.Section {
  fileprivate init?(headingLine line: Substring) {
    guard line.hasPrefix("### ") else { return nil }
    self.init(rawValue: String(line.dropFirst(4)).trimmed)
  }
}

extension Substring {
  /// The ticket form starts some fields with an empty checkbox, and GitHub writes
  /// "No response" for a field that was left empty.
  fileprivate var isPlaceholder: Bool {
    ["", "-", "*", "- [ ]", "* [ ]", "- [x]", "* [x]", "_No response_"].contains(String(self).trimmed)
  }
}

extension String {
  fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
