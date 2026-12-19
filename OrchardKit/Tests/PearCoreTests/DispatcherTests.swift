import Testing

@testable import PearCore

/// pear turns on auto-merge as soon as the PR reviewer passed the head commit and no thread is
/// open. GitHub then waits for the required checks, the resolved conversations and the owner.
@Suite struct DispatcherTests {
  private let ticket = claimedTicket(1) { $0.status = .inReview }

  @Test func turnsOnAutoMergeWhenTheReviewPassesWhileCIRuns() {
    let running = reviewedPullRequest { $0.checks["test"] = .pending }
    let passed = unreviewedPullRequest {
      $0.copilotReviews = [CopilotReview(sha: "aaa", submittedAt: minute(5))]
      $0.checks["test"] = .pending
    }

    #expect(plan([ticket], [running]) == [.turnOnAutoMerge(pullRequest: 100, sha: "aaa")])
    #expect(
      plan(reviewing: passed, requests: [copilotRequest()]) == [
        .setPRReviewStatus(.success, pullRequest: 100, sha: "aaa"),
        .turnOnAutoMerge(pullRequest: 100, sha: "aaa"),
      ]
    )
  }

  @Test func startsNoShepherdOnlyForAutoMerge() {
    #expect(plan([ticket], [reviewedPullRequest()]) == [.turnOnAutoMerge(pullRequest: 100, sha: "aaa")])
    #expect(plan([ticket], [reviewedPullRequest { $0.autoMergeIsOn = true }]) == [])
  }

  @Test(
    arguments: [
      { $0.openThreadCount = 1 },
      { $0.untrustedThreadCount = 1 },
      { $0.statuses["pear/pr-review"] = status(.failure) },
      { $0.isDraft = true },
    ] as [@Sendable (inout PullRequest) -> Void]
  )
  func turnsOnNoAutoMergeBeforeTheReviewPassed(change: @Sendable (inout PullRequest) -> Void) {
    let actions = plan([ticket], [reviewedPullRequest(change)])

    #expect(!actions.contains(.turnOnAutoMerge(pullRequest: 100, sha: "aaa")))
  }

  /// Copilot passed the commit, but a thread of another trusted author is still open.
  @Test func copilotWithAnotherOpenThreadTurnsOnNoAutoMerge() {
    let passed = unreviewedPullRequest {
      $0.copilotReviews = [CopilotReview(sha: "aaa", submittedAt: minute(5))]
      $0.openThreadCount = 1
    }

    #expect(
      plan(reviewing: passed, requests: [copilotRequest()]) == [
        .setPRReviewStatus(.success, pullRequest: 100, sha: "aaa")
      ]
    )
  }

  @Test(arguments: ["lint", "test"])
  func aFailedJobAfterAutoMergeStartsTheShepherd(check: String) {
    let failed = reviewedPullRequest {
      $0.autoMergeIsOn = true
      $0.checks[check] = .failure
    }

    #expect(plan([ticket], [failed]) == [.start(request(.shepherd, "shepherd", sha: "aaa"))])
  }

  @Test func theCriticTurnsOnAutoMergeAfterItsVerdict() {
    let critic = request(.critic, "critic", sha: "aaa")

    #expect(critic.prompt.hasPrefix("Review PR #100. "))
    #expect(critic.prompt.contains("gh pr merge 100 --auto --squash --match-head-commit aaa"))
  }

  @Test func theCriticTurnsOnNoAutoMergeWhileAThreadIsOpen() {
    let critic = request(.critic, "critic", sha: "aaa")

    #expect(
      critic.prompt.contains(
        "only when no review thread of the PR is open, also none of your [style] comments"
      )
    )
    #expect(critic.prompt.contains("Do not turn it on after a failure or while a thread is open"))
  }
}
