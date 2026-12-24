import Foundation
import Testing

@testable import PearCore

/// The critic ends with its verdict, and pear reads it from the last `result` event of the log,
/// then checks it against the diff of the commit before it posts anything.
@Suite struct CriticVerdictTests {
  private static func fixture(_ name: String, _ type: String) throws -> Data {
    try Data(
      contentsOf: try #require(
        Bundle.module.url(forResource: name, withExtension: type, subdirectory: "Fixtures")
      )
    )
  }

  /// The verdict in `critic-verdict.jsonl`.
  private static let recorded = CriticVerdict(
    state: .failure,
    summary: "The change does the ticket, but `save` can lose a record when the disk is full.",
    findings: [
      CriticVerdict.Finding(
        path: "OrchardKit/Sources/PearCore/RunRecord.swift",
        line: 77,
        tag: .dataSafety,
        text: "A failed write leaves no record: write to a temporary name, then rename."
      ),
      CriticVerdict.Finding(
        path: "docs/pear/README.md",
        line: 12,
        tag: .style,
        text: "Say `pear` and not pear here, as in the rest of the file."
      ),
    ]
  )

  private static func diff() throws -> CommitDiff {
    try CommitDiff(sha: "aaa", comparison: fixture("compare", "json"))
  }

  /// A `result` event whose text is this.
  private static func output(_ text: String, isError: Bool = false) throws -> Data {
    struct Event: Encodable {
      var type = "result"
      var result: String
      var isError: Bool

      enum CodingKeys: String, CodingKey {
        case type, result
        case isError = "is_error"
      }
    }
    return try JSONEncoder().encode(Event(result: text, isError: isError)) + Data("\n".utf8)
  }

  private static func problem(_ output: Data) -> String? {
    do {
      _ = try CriticVerdict.read(output: output)
      return nil
    } catch {
      return error.description
    }
  }

  // MARK: Reading

  /// The diff in a tool result has a block too, but only the `result` event counts.
  @Test func readsTheVerdictFromTheLastResultOfARecordedLog() throws {
    #expect(try CriticVerdict.read(output: Self.fixture("critic-verdict", "jsonl")) == Self.recorded)
  }

  @Test func aLogWithoutABlockInTheResultHasNoVerdict() throws {
    #expect(
      Self.problem(try Self.fixture("critic-without-verdict", "jsonl"))
        == "The last message of the critic has no block `pear-verdict`."
    )
  }

  @Test func aLogWithoutAResultHasNoVerdict() throws {
    let output = Data(#"{"type": "assistant", "message": {"content": []}}"#.utf8)

    #expect(Self.problem(output) == "The critic ended with no result.")
  }

  @Test func aResultWithAnErrorHasNoVerdict() throws {
    let block = "```pear-verdict\n{\"verdict\":\"success\",\"summary\":\"Good.\",\"findings\":[]}\n```"

    #expect(Self.problem(try Self.output(block, isError: true)) == "The critic ended with an error.")
  }

  @Test func theLastBlockCountsAndCanBeTheWholeMessage() throws {
    let first = "```pear-verdict\n{\"verdict\":\"failure\",\"summary\":\"Old.\",\"findings\":[]}\n```"
    let last = "```pear-verdict\n{\"verdict\":\"success\",\"summary\":\"New.\",\"findings\":[]}\n```"

    #expect(
      try CriticVerdict.read(output: Self.output(last))
        == CriticVerdict(state: .success, summary: "New.", findings: [])
    )
    #expect(try CriticVerdict.read(output: Self.output("\(first)\n\n\(last)\n")).summary == "New.")
  }

  @Test(arguments: [
    #"{"verdict":"pending","summary":"Good.","findings":[]}"#,
    #"{"verdict":"success","summary":"Good.","findings":[{"path":"a","line":1,"tag":"nit","text":"t"}]}"#,
    #"{"verdict":"success","findings":[]}"#,
    #"{"verdict":"success","summary":"Good.","findings":"none"}"#,
    #"{"verdict":"success","summary":"Good.","findings":null}"#,
    "not JSON",
  ])
  func aBlockThatPearCannotReadIsNoVerdict(json: String) throws {
    let problem = Self.problem(try Self.output("Done.\n```pear-verdict\n\(json)\n```"))

    #expect(problem?.hasPrefix("pear cannot read the block `pear-verdict` of the critic:") == true)
  }

  /// A critic that finds nothing can leave out the key.
  @Test func aSuccessWithoutTheFindingsKeyIsAPass() throws {
    let block = "```pear-verdict\n{\"verdict\":\"success\",\"summary\":\"Good.\"}\n```"

    let verdict = try CriticVerdict.read(output: Self.output(block))

    #expect(verdict == CriticVerdict(state: .success, summary: "Good.", findings: []))
    #expect(verdict.problems(in: try Self.diff()) == [])
  }

  @Test func aFailureWithoutTheFindingsKeyIsRejected() throws {
    let block = "```pear-verdict\n{\"verdict\":\"failure\",\"summary\":\"Bad.\"}\n```"

    let verdict = try CriticVerdict.read(output: Self.output(block))

    #expect(verdict.problems(in: try Self.diff()) == ["A failure needs a finding that is not [style]."])
  }

  // MARK: The diff

  @Test func readsTheLinesOfEachFileThatAPRCanCommentOn() throws {
    #expect(
      try Self.diff().lines == [
        "OrchardKit/Sources/PearCore/RunRecord.swift": IndexSet(integersIn: 70...78),
        "docs/pear/README.md": IndexSet(integersIn: 10...17).union(IndexSet(integer: 42)),
        "App/Assets.xcassets/AppIcon.png": IndexSet(),
        "Old.swift": IndexSet(),
      ]
    )
  }

  @Test func readsTheDiffOfTheCommitFromGitHub() async throws {
    let reply = try Self.fixture("compare", "json")
    let runner = CommandRunner { command in
      #expect(
        command
          == Command(
            "gh",
            ["api", "repos/brianpartridge/orchard/compare/main...aaa"],
            environment: ["GH_TOKEN": "t"]
          )
      )
      return CommandResult(output: reply)
    }

    let diff = try await CommitDiff.read(sha: "aaa", config: PearConfig(), runner: runner, token: "t")

    #expect(diff == (try Self.diff()))
  }

  // MARK: The check

  @Test func aVerdictOnLinesOfTheDiffPasses() throws {
    #expect(Self.recorded.problems(in: try Self.diff()) == [])
  }

  @Test func aFindingOutsideTheDiffFails() throws {
    var verdict = Self.recorded
    verdict.findings[0].line = 79
    verdict.findings[1].path = "docs/pear/OTHER.md"
    verdict.findings.append(
      CriticVerdict.Finding(path: "Old.swift", line: 1, tag: .bug, text: "A removed line has no right side.")
    )

    #expect(
      verdict.problems(in: try Self.diff()) == [
        "Line 79 of OrchardKit/Sources/PearCore/RunRecord.swift is not in the diff of commit aaa.",
        "docs/pear/OTHER.md is not in the diff of commit aaa.",
        "Line 1 of Old.swift is not in the diff of commit aaa.",
      ]
    )
  }

  @Test func aFailureNeedsAFindingThatIsNotStyle() throws {
    let onlyStyle = CriticVerdict(state: .failure, summary: "Nits.", findings: [Self.recorded.findings[1]])
    let none = CriticVerdict(state: .failure, summary: "Bad.", findings: [])

    #expect(onlyStyle.problems(in: try Self.diff()) == ["A failure needs a finding that is not [style]."])
    #expect(none.problems(in: try Self.diff()) == ["A failure needs a finding that is not [style]."])
  }

  @Test func aSuccessHasOnlyStyleFindings() throws {
    var verdict = Self.recorded
    verdict.state = .success

    #expect(
      verdict.problems(in: try Self.diff()) == [
        "A success may have only [style] findings, and it has 1 others."
      ]
    )
    verdict.findings.removeFirst()
    #expect(verdict.problems(in: try Self.diff()) == [])
  }

  @Test func aVerdictNeedsItsTexts() throws {
    var verdict = Self.recorded
    verdict.summary = " \n"
    verdict.findings[1].text = ""

    #expect(
      verdict.problems(in: try Self.diff()) == [
        "The summary is empty.", "The finding on line 12 of docs/pear/README.md has no text.",
      ]
    )
  }

  // MARK: What pear posts

  @Test func postsOneReviewWithEveryFindingOnTheCommit() throws {
    let review = String(decoding: try Self.recorded.review(sha: "aaa"), as: UTF8.self)

    #expect(
      review
        == #"{"body":"The change does the ticket, but `save` can lose a record when the disk is full.","#
        + #""comments":[{"body":"[data-safety] A failed write leaves no record: write to a temporary name, then rename.","#
        + #""line":77,"path":"OrchardKit\/Sources\/PearCore\/RunRecord.swift","side":"RIGHT"},"#
        + #"{"body":"[style] Say `pear` and not pear here, as in the rest of the file.","#
        + #""line":12,"path":"docs\/pear\/README.md","side":"RIGHT"}],"commit_id":"aaa","event":"COMMENT"}"#
    )
  }

  @Test func theStatusSaysWhatTheCriticFound() {
    let style = Self.recorded.findings[1]

    #expect(Self.recorded.statusDescription == "The critic found 1 problem")
    #expect(
      CriticVerdict(
        state: .failure,
        summary: "s",
        findings: Self.recorded.findings + [Self.recorded.findings[0]]
      )
      .statusDescription == "The critic found 2 problems"
    )
    #expect(
      CriticVerdict(state: .success, summary: "s", findings: []).statusDescription
        == "The critic found no problem"
    )
    #expect(
      CriticVerdict(state: .success, summary: "s", findings: [style]).statusDescription
        == "The critic found only [style] problems"
    )
  }

  // MARK: The agent file

  /// `.claude/agents/critic.md` on this commit. Brian commits the file, because its path is protected.
  private static func agentFile() throws -> String {
    let file = URL(filePath: #filePath)
      .deletingLastPathComponent()
      .appending(path: "../../../.claude/agents/critic.md")
      .standardized
    return try String(contentsOf: file, encoding: .utf8)
  }

  /// The example in the agent file is a verdict that pear reads, and the file names every tag.
  @Test func theAgentFileDescribesTheVerdictThatPearReads() throws {
    let text = try Self.agentFile()
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    let fence = try #require(
      lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == "```pear-verdict" }
    )
    let example = try #require(lines.dropFirst(fence + 1).first)

    let verdict = try JSONDecoder().decode(CriticVerdict.self, from: Data(example.utf8))

    #expect(verdict.findings.count == 1)
    for tag in CriticVerdict.Tag.allCases {
      #expect(text.contains("`\(tag.rawValue)`"), "The agent file does not name the tag \(tag.rawValue).")
    }
  }

  /// pear posts the findings and sets the status, so the critic has no command that does.
  @Test func theAgentFileHasTheCriticPostNothing() throws {
    let text = try Self.agentFile()

    #expect(!text.contains("/statuses/"))
    #expect(!text.contains("/comments -X POST"))
    #expect(!text.contains("gh pr review"))
    #expect(text.contains("Post nothing on GitHub"))
  }
}
