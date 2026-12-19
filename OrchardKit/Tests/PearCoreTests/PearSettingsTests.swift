import Foundation
import Testing

@testable import PearCore

/// `settings.json`: what pear reads, what makes the file bad, and `pear settings --create`.
@Suite struct PearSettingsTests {
  private let home: TemporaryFolder
  private let file: URL

  init() throws {
    home = try TemporaryFolder()
    file = home.url.appending(path: "settings.json")
  }

  /// The keys and values of `template`, with mode `run`.
  private var running: [String: Any] {
    get throws {
      var object = try #require(
        try JSONSerialization.jsonObject(with: Data(PearSettings.template.utf8)) as? [String: Any]
      )
      object["mode"] = "run"
      return object
    }
  }

  private func read(_ object: [String: Any]) throws -> Result<PearSettings, PearSettings.Problem> {
    try JSONSerialization.data(withJSONObject: object).write(to: file)
    return PearSettings.read(file: file)
  }

  private func read(_ text: String) throws -> Result<PearSettings, PearSettings.Problem> {
    try Data(text.utf8).write(to: file)
    return PearSettings.read(file: file)
  }

  private func problem(_ text: String) -> Result<PearSettings, PearSettings.Problem> {
    .failure(PearSettings.Problem(text))
  }

  @Test func readsEveryValue() throws {
    #expect(try read(running) == .success(.running))
  }

  @Test(arguments: PearSettings.Mode.allCases)
  func eachModeIsAllowed(mode: PearSettings.Mode) throws {
    var object = try running
    object["mode"] = mode.rawValue

    #expect(try read(object).map(\.mode) == .success(mode))
  }

  @Test(arguments: PearSettings.Reviewer.allCases)
  func eachReviewerIsAllowed(reviewer: PearSettings.Reviewer) throws {
    var object = try running
    object["prReviewer"] = reviewer.rawValue

    #expect(try read(object).map(\.prReviewer) == .success(reviewer))
  }

  @Test func aMissingFileIsBad() {
    #expect(
      PearSettings.read(file: file) == problem("\(file.path) does not exist. Run pear settings --create.")
    )
  }

  @Test func aFolderInPlaceOfTheFileIsBad() throws {
    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)

    #expect(PearSettings.read(file: file) == problem("pear cannot read \(file.path)"))
  }

  @Test(arguments: ["", "{", #"["run"]"#, #""run""#, "mode: run"])
  func aFileThatIsNotAJSONObjectIsBad(text: String) throws {
    #expect(try read(text) == problem("\(file.path) is not a JSON object"))
  }

  @Test(
    arguments: [
      "mode", "workerCount", "openTickets", "usageReservePercent", "neededSpaceGB", "silenceMinutes",
      "runMinutes", "prReviewer",
    ]
  )
  func everyKeyIsRequired(key: String) throws {
    var object = try running
    object[key] = nil

    #expect(try read(object) == problem("\(file.path) has no \(key)"))
  }

  @Test(
    arguments: [
      ("workerCount", 0, "1 to 5"),
      ("workerCount", 6, "1 to 5"),
      ("openTickets", 0, "1 to 5"),
      ("openTickets", 6, "1 to 5"),
      ("usageReservePercent", -1, "0 to 50"),
      ("usageReservePercent", 51, "0 to 50"),
      ("neededSpaceGB", 9, "10 to 200"),
      ("neededSpaceGB", 201, "10 to 200"),
      ("silenceMinutes", 9, "10 to 120"),
      ("silenceMinutes", 121, "10 to 120"),
      ("runMinutes", 29, "30 to 480"),
      ("runMinutes", 481, "30 to 480"),
    ]
  )
  func aNumberOutOfItsRangeIsBad(key: String, value: Int, range: String) throws {
    var object = try running
    object[key] = value

    #expect(try read(object) == problem("\(key) is \(value), and it must be a whole number from \(range)"))
  }

  @Test(
    arguments: [
      (#"1.5"#, "1.5"),
      (#""1""#, #""1""#),
      (#"true"#, "true"),
      (#"null"#, "null"),
    ]
  )
  func aNumberThatIsNotAWholeNumberIsBad(json: String, shown: String) throws {
    let text = try #require(
      String(data: try JSONSerialization.data(withJSONObject: running), encoding: .utf8)
    )
    .replacingOccurrences(of: #""workerCount":1"#, with: #""workerCount":\#(json)"#)

    #expect(try read(text) == problem("workerCount is \(shown), and it must be a whole number from 1 to 5"))
  }

  @Test func aWholeNumberWithADecimalPointIsAllowed() throws {
    let text = try #require(
      String(data: try JSONSerialization.data(withJSONObject: running), encoding: .utf8)
    )
    .replacingOccurrences(of: #""workerCount":1"#, with: #""workerCount":1.0"#)

    #expect(try read(text).map(\.workerCount) == .success(1))
  }

  @Test(
    arguments: [
      ("mode", #""go""#, #"mode is "go", and it must be run, pause or stop"#),
      ("mode", #""Run""#, #"mode is "Run", and it must be run, pause or stop"#),
      ("mode", "1", "mode is 1, and it must be run, pause or stop"),
      ("prReviewer", #""gemini""#, #"prReviewer is "gemini", and it must be claude or copilot"#),
      ("prReviewer", #""Copilot""#, #"prReviewer is "Copilot", and it must be claude or copilot"#),
      ("prReviewer", "null", "prReviewer is null, and it must be claude or copilot"),
    ]
  )
  func anUnknownChoiceIsBad(key: String, json: String, message: String) throws {
    var object = try running
    object[key] = try JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed)

    #expect(try read(object) == problem(message))
  }

  @Test func aWorkerCountAboveTheOpenTicketsIsBad() throws {
    var object = try running
    object["workerCount"] = 4

    #expect(try read(object) == problem("workerCount is 4, and it must be at most openTickets, which is 3"))
  }

  @Test func aWorkerCountEqualToTheOpenTicketsIsAllowed() throws {
    var object = try running
    object["workerCount"] = 3

    #expect(try read(object).map(\.workerCount) == .success(3))
  }

  @Test func showsEveryValueOnOneLine() {
    #expect(
      PearSettings.line(.success(.running))
        == "Settings: mode run, workerCount 1, openTickets 3, usageReservePercent 10, neededSpaceGB 20, "
        + "silenceMinutes 30, runMinutes 120, prReviewer claude"
    )
  }

  @Test func namesTheProblemOnOneLine() {
    #expect(
      PearSettings.line(problem("/x/settings.json has no mode"))
        == "Error: /x/settings.json has no mode. pear acts as in mode stop."
    )
  }

  // MARK: pear settings --create

  @Test func createWritesTheFileWithModePause() throws {
    let nested = home.url.appending(path: "Development/pear/settings.json")

    #expect(try PearSettings.create(file: nested))

    var paused = PearSettings.running
    paused.mode = .pause
    #expect(PearSettings.read(file: nested) == .success(paused))
    #expect(try String(contentsOf: nested, encoding: .utf8) == PearSettings.template)
  }

  @Test func createNeverWritesOverAFile() throws {
    try Data("{}".utf8).write(to: file)

    #expect(try !PearSettings.create(file: file))

    #expect(try String(contentsOf: file, encoding: .utf8) == "{}")
  }

  // MARK: The PR reviewer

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
