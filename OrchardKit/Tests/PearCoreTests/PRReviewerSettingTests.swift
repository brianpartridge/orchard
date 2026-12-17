import Foundation
import Testing

@testable import PearCore

/// The key `prReviewer` in `settings.json`, and when a change applies.
@Suite struct PRReviewerSettingTests {
  private let home: TemporaryFolder
  private let file: URL

  init() throws {
    home = try TemporaryFolder()
    file = home.url.appending(path: "settings.json")
  }

  private func setting(_ text: String) throws -> PRReviewerSetting {
    try Data(text.utf8).write(to: file)
    return PRReviewerSetting(file: file)
  }

  @Test(arguments: [PRReviewerSetting.Reviewer.claude, .copilot])
  func copilotIsAnAllowedValue(reviewer: PRReviewerSetting.Reviewer) throws {
    let setting = try setting(#"{"mode": "run", "prReviewer": "\#(reviewer.rawValue)"}"#)

    #expect(setting == PRReviewerSetting(reviewer))
    #expect(setting.description == "PR reviewer: \(reviewer.rawValue)")
  }

  @Test func noFileMeansClaude() {
    let setting = PRReviewerSetting(file: file)

    #expect(setting == PRReviewerSetting(.claude, problem: "\(file.path) does not exist"))
    #expect(setting.description == "PR reviewer: claude, because \(file.path) does not exist")
  }

  @Test(
    arguments: [
      (#"{"prReviewer": "gemini"}"#, #"prReviewer is "gemini", and pear knows only claude and copilot"#),
      (#"{"prReviewer": "Copilot"}"#, #"prReviewer is "Copilot", and pear knows only claude and copilot"#),
      (#"{"prReviewer": 1}"#, "prReviewer is 1, and pear knows only claude and copilot"),
      (#"{"prReviewer": null}"#, "prReviewer is null, and pear knows only claude and copilot"),
    ]
  )
  func anUnknownValueMeansClaudeAndIsShown(text: String, problem: String) throws {
    #expect(try setting(text) == PRReviewerSetting(.claude, problem: problem))
  }

  @Test func aMissingKeyMeansClaude() throws {
    #expect(
      try setting(#"{"mode": "run"}"#)
        == PRReviewerSetting(.claude, problem: "\(file.path) has no prReviewer")
    )
  }

  @Test(arguments: ["", "{", #"["copilot"]"#, #""copilot""#])
  func aFileThatIsNotAJSONObjectMeansClaude(text: String) throws {
    #expect(try setting(text) == PRReviewerSetting(.claude, problem: "\(file.path) is not a JSON object"))
  }

  @Test func aFolderInPlaceOfTheFileMeansClaude() throws {
    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)

    #expect(
      PRReviewerSetting(file: file) == PRReviewerSetting(.claude, problem: "pear cannot read \(file.path)")
    )
  }

  @Test func statusNamesThePRReviewer() {
    var snapshot = Snapshot(tickets: [], pullRequests: [], truncated: [])
    snapshot.prReviewer = PRReviewerSetting(.copilot)

    #expect(snapshot.summary.split(separator: "\n").contains("PR reviewer: copilot"))
  }

  /// The critic's verdict on a commit stays valid, and only the next commit goes to Copilot.
  @Test func aChangeAppliesToTheNextReview() {
    // The shepherd answered every thread of the critic without a push.
    let reviewedByTheCritic = unreviewedPullRequest { $0.statuses = ["pear/pr-review": status(.failure)] }
    let pushed = unreviewedPullRequest { $0.headSHA = "bbb" }

    #expect(plan(reviewing: reviewedByTheCritic) == [.start(request(.critic, "critic", sha: "aaa"))])
    #expect(plan(reviewing: pushed) == [.requestCopilotReview(pullRequest: 100, sha: "bbb")])
  }

  /// A commit that went to Copilot stays with Copilot, also when the setting is `claude` now.
  @Test func aChangeBackToClaudeAppliesToTheNextReview() {
    let asked = copilotRequest()

    #expect(plan(reviewing: unreviewedPullRequest(), reviewer: .claude, requests: [asked]) == [])
    #expect(
      plan(reviewing: unreviewedPullRequest { $0.headSHA = "bbb" }, reviewer: .claude, requests: [asked])
        == [.start(request(.critic, "critic", sha: "bbb"))]
    )
  }

  @Test func withClaudeTheCriticReviewsAsBefore() {
    #expect(
      plan(reviewing: unreviewedPullRequest(), reviewer: .claude) == [
        .start(request(.critic, "critic", sha: "aaa"))
      ]
    )
  }

  /// A worker writes only where the sandbox lets it. The file must be in none of those folders,
  /// and not in a worktree, where the Edit and Write tools work.
  @Test func noWorkerCanWriteTheFile() throws {
    let rules = URL(filePath: #filePath)
      .deletingLastPathComponent()
      .appending(path: "../../../.claude/worker-settings.json")
      .standardized
    let settings = try JSONSerialization.jsonObject(with: Data(contentsOf: rules)) as? [String: Any]
    let sandbox = settings?["sandbox"] as? [String: Any]
    let filesystem = sandbox?["filesystem"] as? [String: Any]
    let writable = try #require(filesystem?["allowWrite"] as? [String])
    let folder = PearFolder(home: URL(filePath: "/Users/someone"))
    let path = folder.settings.path

    let home = folder.home.path
    let folders = writable.map { $0.hasPrefix("~/") ? home + $0.dropFirst() : $0 } + [folder.worktrees.path]
    #expect(path == "/Users/someone/Development/pear/settings.json")
    #expect(folders.filter { path == $0 || path.hasPrefix($0 + "/") } == [])
  }
}
