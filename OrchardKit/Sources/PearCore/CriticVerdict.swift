import Foundation

/// What the critic decided about one commit. The critic posts nothing on GitHub: it ends with
/// this verdict, and pear checks it, posts its findings and sets `pear/pr-review`.
///
/// The form is in `.claude/agents/critic.md`: the critic's last message ends with a block
///
///     ```pear-verdict
///     {"verdict":"failure","summary":"…","findings":[{"path":"…","line":12,"tag":"bug","text":"…"}]}
///     ```
public struct CriticVerdict: Codable, Equatable, Sendable {
  public enum State: String, Codable, Sendable {
    case success
    case failure
  }

  /// The tags of `.claude/agents/critic.md`.
  public enum Tag: String, Codable, Sendable, CaseIterable {
    case bug
    case dataSafety = "data-safety"
    case security
    case concurrency
    case test
    case design
    case style

    /// A thread with this tag is not about a bug, data safety, security or concurrency.
    var isMinor: Bool { [.test, .design, .style].contains(self) }

    /// The tags of minor threads, as the critic starts a comment with them.
    static let minorPrefixes = allCases.filter(\.isMinor).map { "[\($0.rawValue)]" }
  }

  public struct Finding: Codable, Equatable, Sendable {
    /// From the root of the repo, as in the diff.
    public var path: String
    /// The line in the file at the commit, on the right side of the diff.
    public var line: Int
    public var tag: Tag
    /// The problem in one sentence and a concrete fix, without the tag.
    public var text: String

    public init(path: String, line: Int, tag: Tag, text: String) {
      self.path = path
      self.line = line
      self.tag = tag
      self.text = text
    }

    /// The text of the inline comment. It starts with the tag, which pear and the shepherd read.
    var body: String { "[\(tag.rawValue)] \(text)" }
  }

  public var state: State
  /// One paragraph that sums up the round.
  public var summary: String
  public var findings: [Finding]

  public init(state: State, summary: String, findings: [Finding]) {
    self.state = state
    self.summary = summary
    self.findings = findings
  }

  private enum CodingKeys: String, CodingKey {
    case state = "verdict"
    case summary, findings
  }

  /// A critic that finds nothing can leave out `findings`. A failure without it still does not
  /// pass `problems(in:)`, and a `findings` with a wrong form is still an error.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    state = try container.decode(State.self, forKey: .state)
    summary = try container.decode(String.self, forKey: .summary)
    findings = container.contains(.findings) ? try container.decode([Finding].self, forKey: .findings) : []
  }

  /// Why the output of a run has no verdict that pear can read.
  public struct Problem: Error, Equatable, CustomStringConvertible {
    public var description: String
  }

  /// The info string of the fenced block.
  static let blockName = "pear-verdict"
  static let fence = "```\(blockName)"

  /// The verdict in the last `result` event of the output of `claude`, from its last block.
  static func read(output: Data) throws(Problem) -> CriticVerdict {
    let decoder = JSONDecoder()
    // A line with no brace is no event, as for the usage limit.
    let results = output.split(separator: UInt8(ascii: "\n"))
      .filter { $0.contains(UInt8(ascii: "{")) }
      .compactMap { try? decoder.decode(ResultEvent.self, from: $0) }
      .filter { $0.type == "result" }
    guard let last = results.last else { throw Problem(description: "The critic ended with no result.") }
    guard last.isError != true, let result = last.result else {
      throw Problem(description: "The critic ended with an error.")
    }
    // The block can also be the whole message.
    let text = "\n" + result
    guard let start = text.range(of: "\n\(fence)\n", options: .backwards) else {
      throw Problem(description: "The last message of the critic has no block `\(blockName)`.")
    }
    // A JSON text has no line break in a string, so the first line that starts with the fence ends it.
    let rest = text[start.upperBound...]
    let end = rest.range(of: "\n```")?.lowerBound ?? rest.endIndex
    do {
      return try decoder.decode(CriticVerdict.self, from: Data(rest[..<end].utf8))
    } catch {
      throw Problem(description: "pear cannot read the block `\(blockName)` of the critic: \(error)")
    }
  }

  /// What keeps pear from posting the verdict for this diff. Nothing when it can post it.
  ///
  /// GitHub takes an inline comment only on a line of the diff, so each finding must be on one.
  /// A failure needs a finding that is not `[style]`, and a success may have only `[style]` ones,
  /// so that the status and the findings tell the same.
  func problems(in diff: CommitDiff) -> [String] {
    var problems: [String] = []
    let serious = findings.filter { $0.tag != .style }
    switch state {
    case .failure where serious.isEmpty:
      problems.append("A failure needs a finding that is not [style].")
    case .success where !serious.isEmpty:
      problems.append("A success may have only [style] findings, and it has \(serious.count) others.")
    default:
      break
    }
    if summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      problems.append("The summary is empty.")
    }
    for finding in findings {
      if finding.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        problems.append("The finding on line \(finding.line) of \(finding.path) has no text.")
      }
      guard let lines = diff.lines[finding.path] else {
        problems.append("\(finding.path) is not in the diff of commit \(diff.sha).")
        continue
      }
      if !lines.contains(finding.line) {
        problems.append("Line \(finding.line) of \(finding.path) is not in the diff of commit \(diff.sha).")
      }
    }
    return problems
  }

  /// The body of `POST /repos/{owner}/{repo}/pulls/{number}/reviews`: one review with the summary
  /// and every finding, so that GitHub takes all of it or nothing.
  func review(sha: String) throws -> Data {
    let request = ReviewRequest(
      commitID: sha,
      body: summary,
      event: "COMMENT",
      comments: findings.map {
        ReviewRequest.Comment(path: $0.path, line: $0.line, side: "RIGHT", body: $0.body)
      }
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(request)
  }

  /// The description of `pear/pr-review`. GitHub takes at most 140 characters.
  var statusDescription: String {
    let serious = findings.count { $0.tag != .style }
    switch state {
    case .failure:
      return "The critic found \(serious) problem\(serious == 1 ? "" : "s")"
    case .success where findings.isEmpty:
      return "The critic found no problem"
    case .success:
      return "The critic found only [style] problems"
    }
  }
}

/// An event of `claude --output-format stream-json`. Only the `result` event matters here.
private struct ResultEvent: Decodable {
  var type: String
  var result: String?
  var isError: Bool?

  private enum CodingKeys: String, CodingKey {
    case type, result
    case isError = "is_error"
  }
}

private struct ReviewRequest: Encodable {
  struct Comment: Encodable {
    var path: String
    var line: Int
    var side: String
    var body: String
  }

  var commitID: String
  var body: String
  var event: String
  var comments: [Comment]

  private enum CodingKeys: String, CodingKey {
    case commitID = "commit_id"
    case body, event, comments
  }
}

/// pear's check of the verdict of a critic run that ended.
public enum VerdictCheck: Equatable, Sendable {
  /// pear can post it.
  case accepted(CriticVerdict)
  /// It counts as no verdict, so the critic runs again.
  case rejected(problems: [String])
  /// pear could not read the diff, or did not need to. The next tick reads it again.
  case unread
}

/// The lines of each file that a PR can comment on, for one commit: the right side of each hunk
/// of the diff between `main` and the commit, as GitHub shows it on the PR.
public struct CommitDiff: Equatable, Sendable {
  public var sha: String
  /// By path. A file without a patch, such as a binary file, has no lines.
  public var lines: [String: IndexSet]

  public init(sha: String, lines: [String: IndexSet]) {
    self.sha = sha
    self.lines = lines
  }

  /// From `GET /repos/{owner}/{repo}/compare/main...{sha}`, which has the patch of each file.
  /// GitHub lists at most 300 files there.
  static func read(sha: String, config: PearConfig, runner: CommandRunner, token: String?) async throws
    -> CommitDiff
  {
    let result = try await runner.run(
      Command(
        "gh",
        ["api", "repos/\(config.owner)/\(config.repo)/compare/main...\(sha)"],
        environment: token.map { ["GH_TOKEN": $0] } ?? [:]
      )
    )
    guard result.exitCode == 0 else { throw GitHubError(exitCode: result.exitCode, message: result.message) }
    return try CommitDiff(sha: sha, comparison: result.output)
  }

  init(sha: String, comparison: Data) throws {
    struct Comparison: Decodable {
      struct File: Decodable {
        var filename: String
        var patch: String?
      }
      var files: [File]
    }
    let files = try JSONDecoder().decode(Comparison.self, from: comparison).files
    self.init(
      sha: sha,
      lines: Dictionary(files.map { ($0.filename, Self.lines(inPatch: $0.patch ?? "")) }) { $0.union($1) }
    )
  }

  /// The lines of the new file that the hunks show: `@@ -a,b +c,d @@` shows `d` lines from `c`.
  static func lines(inPatch patch: String) -> IndexSet {
    var lines = IndexSet()
    for line in patch.split(separator: "\n") where line.hasPrefix("@@ ") {
      guard let range = line.split(separator: " ").dropFirst(2).first, range.hasPrefix("+") else { continue }
      let parts = range.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
      guard let start = parts.first.flatMap({ Int($0) }) else { continue }
      let count = parts.count > 1 ? Int(parts[1]) ?? 0 : 1
      if count > 0 { lines.insert(integersIn: start..<(start + count)) }
    }
    return lines
  }
}
