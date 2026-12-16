import Testing

@testable import PearCore

/// When Copilot cannot review a commit, the critic reviews it, and the PR says why once.
@Suite struct CopilotFallbackTests {
  private let critic = Action.start(request(.critic, "critic", sha: "aaa"))

  private func explanation(_ reason: String) -> Action {
    .explainCopilotFallback("\(reason) The Claude critic reviews it instead.", pullRequest: 100, sha: "aaa")
  }

  @Test func aRefusedRequestStartsTheCritic() {
    let refused = copilotRequest {
      $0.isAccepted = false
      $0.refusal = "GitHub refused the request with HTTP 422: QUOTA_EXCEEDED"
    }

    #expect(
      plan(reviewing: unreviewedPullRequest(), requests: [refused]) == [
        explanation(
          "Copilot cannot review commit aaa: GitHub refused the request with HTTP 422: QUOTA_EXCEEDED."
        ),
        critic,
      ]
    )
  }

  @Test func noReviewIn30MinutesStartsTheCritic() {
    // The request was at minute 1.
    #expect(plan(reviewing: unreviewedPullRequest(), requests: [copilotRequest()], now: minute(30)) == [])
    #expect(
      plan(reviewing: unreviewedPullRequest(), requests: [copilotRequest()], now: minute(31)) == [
        explanation("Copilot did not review commit aaa within 30 minutes."), critic,
      ]
    )
  }

  /// Copilot answered, so the critic does not wait for the end of the 30 minutes.
  @Test func aReviewThatSaysCopilotCouldNotReviewStartsTheCriticAtOnce() {
    let couldNotReview = unreviewedPullRequest {
      $0.copilotReviews = [CopilotReview(sha: "aaa", submittedAt: minute(5), didReview: false)]
    }

    #expect(
      plan(reviewing: couldNotReview, requests: [copilotRequest()], now: minute(10)) == [
        explanation(
          "Copilot's review of commit aaa does not count: it says that Copilot could not review, or it has no overview."
        ),
        critic,
      ]
    )
  }

  /// Only an answer about the head commit ends the wait.
  @Test func aReviewOfAnOlderCommitThatCouldNotRunStartsNoCritic() {
    let older = unreviewedPullRequest {
      $0.copilotReviews = [CopilotReview(sha: "old", submittedAt: minute(5), didReview: false)]
    }

    #expect(plan(reviewing: older, requests: [copilotRequest()], now: minute(10)) == [])
  }

  /// Copilot may have reviewed the commit, so the critic does not start, and the gate stays.
  @Test func reviewsThatPearCouldNotReadStartNoCritic() {
    let unread = unreviewedPullRequest { $0.copilotReviews = nil }

    #expect(plan(reviewing: unread, requests: [copilotRequest()], now: minute(31)) == [])
  }

  /// The read and the request are apart: a request that GitHub did not take goes out again
  /// until the wait ends.
  @Test func reviewsThatPearCouldNotReadStillTryTheRequestAgain() {
    let unread = unreviewedPullRequest { $0.copilotReviews = nil }
    let notTaken = copilotRequest { $0.isAccepted = false }

    #expect(
      plan(reviewing: unread, requests: [notTaken], now: minute(20)) == [
        .requestCopilotReview(pullRequest: 100, sha: "aaa")
      ]
    )
    #expect(plan(reviewing: unread, requests: [notTaken], now: minute(31)) == [])
  }

  /// A review that the threads of the snapshot do not show yet still ends the wait.
  @Test func aReviewJustBeforeTheEndOfTheWaitStartsNoCritic() {
    let reviewed = unreviewedPullRequest {
      $0.copilotReviews = [CopilotReview(sha: "aaa", submittedAt: minute(30))]
    }

    #expect(
      plan(reviewing: reviewed, requests: [copilotRequest()], threadsReadAt: minute(30), now: minute(31))
        == []
    )
  }

  /// A late review does not take the commit back from the critic, so two reviewers never set the gate.
  @Test func commentsTheReasonOnce() {
    let explained = copilotRequest { $0.isExplained = true }
    let late = unreviewedPullRequest {
      $0.copilotReviews = [CopilotReview(sha: "aaa", submittedAt: minute(40))]
    }

    #expect(plan(reviewing: unreviewedPullRequest(), requests: [explained], now: minute(45)) == [critic])
    #expect(plan(reviewing: late, requests: [explained], now: minute(45)) == [critic])
  }

  /// The comment comes with the start of the critic, so it says nothing while no critic can start.
  @Test func aBusyCriticDelaysTheComment() {
    let refused = copilotRequest { $0.refusal = "GitHub refused the request with HTTP 403" }
    let busy = run(request(.critic, "critic", ticket: 2), .live)

    #expect(plan(reviewing: unreviewedPullRequest(), requests: [refused], runs: [busy]) == [])
  }

  /// After the fallback, the commit is the critic's, as if Copilot had never been asked.
  @Test func theCriticReviewsAgainAfterTheShepherdAnswered() {
    let explained = copilotRequest { $0.isExplained = true }
    let answered = unreviewedPullRequest { $0.statuses = ["pear/pr-review": status(.failure)] }

    #expect(plan(reviewing: answered, requests: [explained]) == [critic])
  }
}
