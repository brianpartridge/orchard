import Foundation
import Synchronization
import Testing

@testable import PearCore

/// With the setting `copilot`, pear asks Copilot for the review of each head commit and sets
/// `pear/pr-review` from its review and its threads.
@Suite struct CopilotReviewTests {
  private func review(of sha: String = "aaa", didReview: Bool = true) -> CopilotReview {
    CopilotReview(sha: sha, submittedAt: minute(5), didReview: didReview)
  }

  @Test func requestsOneReviewPerCommit() {
    let pullRequest = unreviewedPullRequest()
    let older = copilotRequest { $0.sha = "old" }

    #expect(plan(reviewing: pullRequest) == [.requestCopilotReview(pullRequest: 100, sha: "aaa")])
    #expect(
      plan(reviewing: pullRequest, requests: [older]) == [.requestCopilotReview(pullRequest: 100, sha: "aaa")]
    )
    #expect(plan(reviewing: pullRequest, requests: [older, copilotRequest()]) == [])
  }

  /// A critic that died left `pending`. Copilot reviews the commit in its place.
  @Test func aPendingStatusOfACriticAsksCopilot() {
    let pullRequest = unreviewedPullRequest { $0.statuses = ["pear/pr-review": status(.pending)] }

    #expect(plan(reviewing: pullRequest) == [.requestCopilotReview(pullRequest: 100, sha: "aaa")])
  }

  @Test func asksNothingForADraft() {
    #expect(plan(reviewing: pullRequest()) == [])
  }

  /// 409 means that a review is on its way already. A status line can have no reason phrase.
  @Test(arguments: [
    "HTTP/2.0 201 Created\n", "HTTP/2.0 409 Conflict\n", "HTTP/2.0 201\r\n", "HTTP/1.1 409\n",
  ])
  func aPendingRequestIsNotAnError(statusLine: String) async throws {
    let github = writer(replying: "\(statusLine)Content-Type: application/json\n\n{}", exitCode: 1)

    #expect(try await github.requestCopilotReview(pullRequest: 100) == .accepted)
    #expect(plan(reviewing: unreviewedPullRequest(), requests: [copilotRequest()]) == [])
  }

  @Test func sendsTheRequestAsPearRobot() async throws {
    let commands = Commands()
    let github = GitHubWriter(
      config: PearConfig(),
      runner: CommandRunner { command in
        commands.add(command)
        return CommandResult(output: Data("HTTP/2.0 201 Created\n\n{}".utf8))
      },
      token: "robot"
    )

    _ = try await github.requestCopilotReview(pullRequest: 100)

    #expect(
      commands.all == [
        Command(
          "gh",
          ["api", "--include", "-X", "POST", "repos/brianpartridge/orchard/pulls/100/copilot-code-review"],
          environment: ["GH_TOKEN": "robot"]
        )
      ]
    )
  }

  @Test(
    arguments: [
      (
        "HTTP/2.0 422 Unprocessable Entity\r\nContent-Type: application/json\r\n\r\n"
          + #"{"message": "No quota", "failure_reason": "QUOTA_EXCEEDED"}"#,
        "GitHub refused the request with HTTP 422: QUOTA_EXCEEDED"
      ),
      (
        "HTTP/2.0 403 Forbidden\n\n" + #"{"message": "Resource not accessible"}"#,
        "GitHub refused the request with HTTP 403: Resource not accessible"
      ),
      ("HTTP/2.0 403 Forbidden\n\n", "GitHub refused the request with HTTP 403"),
    ]
  )
  func readsWhyGitHubRefused(reply: String, reason: String) async throws {
    #expect(
      try await writer(replying: reply, exitCode: 1).requestCopilotReview(pullRequest: 100)
        == .refused(reason)
    )
  }

  /// The next tick tries again, until the wait ends.
  @Test(arguments: ["HTTP/2.0 429 Too Many Requests\n\n{}", "HTTP/2.0 503 Service Unavailable\n\n{}", ""])
  func aBusyCopilotIsAnError(reply: String) async {
    await #expect(throws: GitHubError.self) {
      try await writer(replying: reply, exitCode: 1).requestCopilotReview(pullRequest: 100)
    }
  }

  @Test func aRequestThatGitHubDidNotTakeIsTriedAgain() {
    let sent = copilotRequest { $0.isAccepted = false }

    #expect(
      plan(reviewing: unreviewedPullRequest(), requests: [sent]) == [
        .requestCopilotReview(pullRequest: 100, sha: "aaa")
      ]
    )
  }

  @Test func waitsForTheReview() {
    #expect(plan(reviewing: unreviewedPullRequest(), requests: [copilotRequest()], now: minute(30)) == [])
  }

  @Test func anOpenThreadFails() {
    let pullRequest = unreviewedPullRequest {
      $0.copilotReviews = [review()]
      $0.openThreadCount = 1
      $0.openCopilotThreadCount = 1
    }

    #expect(
      plan(reviewing: pullRequest, requests: [copilotRequest()])
        == [.setPRReviewStatus(.failure, pullRequest: 100, sha: "aaa")]
    )
  }

  @Test func aReviewWithNoThreadPasses() {
    let pullRequest = unreviewedPullRequest { $0.copilotReviews = [review()] }

    #expect(
      plan(reviewing: pullRequest, requests: [copilotRequest()]) == [
        .setPRReviewStatus(.success, pullRequest: 100, sha: "aaa"),
        .turnOnAutoMerge(pullRequest: 100, sha: "aaa"),
      ]
    )
  }

  /// The shepherd answers the threads, and the commit needs no new review.
  @Test func resolvingTheLastThreadPasses() {
    let open = unreviewedPullRequest {
      $0.copilotReviews = [review()]
      $0.statuses = ["pear/pr-review": status(.failure)]
      $0.openThreadCount = 1
      $0.openCopilotThreadCount = 1
    }
    var resolved = open
    resolved.openThreadCount = 0
    resolved.openCopilotThreadCount = 0

    #expect(
      plan(reviewing: open, requests: [copilotRequest()]) == [
        .start(request(.shepherd, "shepherd", sha: "aaa"))
      ]
    )
    #expect(
      plan(reviewing: resolved, requests: [copilotRequest()]) == [
        .setPRReviewStatus(.success, pullRequest: 100, sha: "aaa"),
        .turnOnAutoMerge(pullRequest: 100, sha: "aaa"),
      ]
    )
  }

  /// pear writes the status only when it changes. Then the PR goes on as with the critic.
  @Test func writesTheStatusOnce() {
    let pullRequest = unreviewedPullRequest {
      $0.copilotReviews = [review()]
      $0.statuses = ["pear/pr-review": status(.success)]
    }

    #expect(
      plan(reviewing: pullRequest, requests: [copilotRequest()]) == [
        .turnOnAutoMerge(pullRequest: 100, sha: "aaa")
      ]
    )
  }

  /// The snapshot read the threads before the review came, so it shows none of them.
  @Test func aReviewFromAfterTheThreadsWaitsForTheNextTick() {
    let pullRequest = unreviewedPullRequest { $0.copilotReviews = [review()] }

    #expect(plan(reviewing: pullRequest, requests: [copilotRequest()], threadsReadAt: minute(5)) == [])
    #expect(
      plan(reviewing: pullRequest, requests: [copilotRequest()], threadsReadAt: minute(6)) == [
        .setPRReviewStatus(.success, pullRequest: 100, sha: "aaa"),
        .turnOnAutoMerge(pullRequest: 100, sha: "aaa"),
      ]
    )
  }

  @Test func aReviewOfAnOlderCommitDoesNotCount() {
    let pullRequest = unreviewedPullRequest { $0.copilotReviews = [review(of: "old")] }

    #expect(plan(reviewing: pullRequest, requests: [copilotRequest()]) == [])
  }

  @Test func aReviewThatCouldNotRunDoesNotCount() {
    let pullRequest = unreviewedPullRequest { $0.copilotReviews = [review(didReview: false)] }

    #expect(
      !plan(reviewing: pullRequest, requests: [copilotRequest()]).contains { action in
        if case .setPRReviewStatus = action { return true }
        return false
      }
    )
  }

  @Test(
    arguments: [
      "Copilot wasn't able to review any files in this pull request.",
      "Copilot encountered an error and was unable to review this pull request.",
      "<!-- ccr-overview-v2 -->\n\nCopilot was not able to review this pull request.",
      "<!-- ccr-overview-v2 -->\n\nCopilot encountered an error and was unable to review this pull request.",
      "<!-- ccr-overview-v3 -->\n\nCopilot is unable to review this pull request.",
      "<!-- ccr-overview-v2 -->\n\n### Not reviewed\n\nCOPILOT COULDN'T REVIEW the files.",
      "<!-- ccr-overview-v2 -->\n\nCopilot wasn\u{2019}t able to review any files in this pull request.",
      "<!-- ccr-overview-v2 -->\n\nCopilot couldn\u{2018}t review the files.",
      "<!-- ccr-overview-v2 -->\n\nCopilot can\u{2019}t review this pull request.",
      "A text that pear does not know.",
      "",
    ]
  )
  func readsAReviewThatCouldNotRun(body: String) {
    #expect(!CopilotReview.didReview(body))
  }

  /// The overview tells what the code does, with any words.
  @Test func aReviewThatTalksAboutErrorsCounts() {
    let body = """
      <!-- ccr-overview-v2 -->

      ### 🟡 Changes recommended

      The upload returns nil when it encountered an error, and the parser is unable to review its own input.
      The tick starts the critic when Copilot cannot review a commit.

      <details>
      <summary><strong>What changed in this PR</strong></summary>

      - Copilot cannot review a commit after its credits run out, so the critic takes over.
      </details>
      """

    #expect(CopilotReview.didReview(body))
  }

  /// One review of a commit can come before the threads, and a second one after them.
  @Test func everyReviewOfTheCommitWaitsForItsThreads() {
    let pullRequest = unreviewedPullRequest {
      $0.copilotReviews = [review(), CopilotReview(sha: "aaa", submittedAt: minute(7))]
    }

    #expect(plan(reviewing: pullRequest, requests: [copilotRequest()], threadsReadAt: minute(6)) == [])
  }

  // MARK: The recorded reviews

  /// Copilot's review of PR #73, with one comment. The reviews of pear-robot and Brian do not count.
  @Test func readsARecordedReviewWithComments() throws {
    #expect(
      try recordedReviews("copilot-review-with-comments") == [
        CopilotReview(
          sha: "8d01476b23a18187bc513e9f1766fe0769a05ec9",
          submittedAt: try Date("2026-12-14T02:17:25Z", strategy: .iso8601)
        )
      ]
    )
  }

  /// Copilot's review of PR #61, with no comment.
  @Test func readsARecordedReviewWithoutComments() throws {
    #expect(
      try recordedReviews("copilot-review-without-comments") == [
        CopilotReview(
          sha: "d458a3386a46a3117e1823aa832152163b72d2e9",
          submittedAt: try Date("2026-12-12T18:56:58Z", strategy: .iso8601)
        )
      ]
    )
  }

  /// GitHub says that the login of the bot alone does not prove that Copilot code review wrote it.
  @Test(
    arguments: [
      (#""is_copilot_code_review":true"#, #""is_copilot_code_review":false"#),
      (#""type":"Bot""#, #""type":"User""#),
    ]
  )
  func onlyCopilotCodeReviewCounts(old: String, new: String) throws {
    #expect(try recordedReviews("copilot-review-with-comments", replacing: old, with: new) == [])
  }

  @Test func readsEveryPage() throws {
    let page = try Data(contentsOf: fixture("copilot-review-with-comments"))
    let other = try Data(contentsOf: fixture("copilot-review-without-comments"))
    let pages = Data("[".utf8) + page + Data(",".utf8) + other + Data("]".utf8)

    #expect(try CopilotReview.reviews(inPages: pages, config: PearConfig()).count == 2)
  }

  @Test func countsTheOpenThreadsOfCopilot() throws {
    let snapshot = try Snapshot(graphQLResponse: recordedReply(), config: PearConfig())

    // #64 has an open thread of the bot, and one of a person with the login of the bot.
    #expect(snapshot.pullRequests.map(\.openCopilotThreadCount) == [0, 1])
  }

  // MARK: The record

  @Test func recordsEachStepOfARequest() throws {
    let home = try TemporaryFolder()
    let store = CopilotRequestStore(file: home.url.appending(path: "state/pr-reviews.jsonl"))

    for (sha, event) in [
      ("aaa", .sent), ("bbb", .sent), ("aaa", .accepted), ("bbb", .refused), ("bbb", .explained),
    ]
      as [(String, CopilotRequestEvent.Kind)]
    {
      try store.add(
        CopilotRequestEvent(pullRequest: 100, sha: sha, at: minute(1), event: event, reason: "No quota")
      )
    }

    #expect(
      try store.requests() == [
        CopilotRequest(pullRequest: 100, sha: "aaa", requestedAt: minute(1), isAccepted: true),
        CopilotRequest(
          pullRequest: 100,
          sha: "bbb",
          requestedAt: minute(1),
          refusal: "No quota",
          isExplained: true
        ),
      ]
    )
  }

  // MARK: Parts

  private func writer(replying reply: String, exitCode: Int32) -> GitHubWriter {
    GitHubWriter(
      config: PearConfig(),
      runner: CommandRunner { _ in
        CommandResult(exitCode: exitCode, output: Data(reply.utf8), errorOutput: Data("gh: failed".utf8))
      },
      token: "robot"
    )
  }

  private func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
  }

  /// One page of `GET .../pulls/{number}/reviews`, as `gh api --paginate --slurp` gives it.
  private func recordedReviews(_ name: String, replacing old: String = "", with new: String = "") throws
    -> [CopilotReview]
  {
    var page = try String(contentsOf: fixture(name), encoding: .utf8)
    if !old.isEmpty { page = page.replacing(old, with: new) }
    return try CopilotReview.reviews(inPages: Data("[\(page)]".utf8), config: PearConfig())
  }
}

/// The commands that a fake runner got.
final class Commands: Sendable {
  private let commands = Mutex<[Command]>([])

  var all: [Command] { commands.withLock { $0 } }

  func add(_ command: Command) { commands.withLock { $0.append(command) } }
}
