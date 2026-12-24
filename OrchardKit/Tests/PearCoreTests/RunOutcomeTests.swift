import Foundation
import Testing

@testable import PearCore

/// Each run started at minute 1. `status` gives a status from minute 5.
@Suite struct RunOutcomeTests {
  private func outcome(
    _ role: Role,
    _ pullRequest: PullRequest?,
    ticket: Ticket = claimedTicket(1),
    hitUsageLimit: Bool = false,
    verdict: VerdictCheck? = nil
  ) -> Run.Outcome? {
    var ended = run(request(role, "1", sha: "aaa"), .ended)
    ended.hitUsageLimit = hitUsageLimit
    ended.verdict = verdict
    let outcomes = plan([ticket], pullRequest.map { [$0] } ?? [], runs: [ended]).compactMap { action in
      if case .finishRun("run", let outcome) = action { outcome } else { nil }
    }
    return outcomes.first
  }

  /// GitHub can show the last push or label of a worker some seconds late. A run that looks
  /// unfinished right after its end waits for a later tick, so that it does not count against a
  /// limit by mistake. Nothing starts for its ticket until then.
  @Test func anUnfinishedRunWaitsForGitHubRightAfterItsEnd() {
    func actions(endedAt: Date, _ pullRequest: PullRequest?) -> [Action] {
      var ended = run(request(.implementer, "1"), .ended)
      ended.endedAt = endedAt
      return plan([claimedTicket(1)], pullRequest.map { [$0] } ?? [], runs: [ended], now: minute(10))
    }

    for pullRequest in [nil, pullRequest()] {
      let waiting = actions(endedAt: minute(10).addingTimeInterval(-59), pullRequest)
      #expect(!waiting.contains { if case .finishRun = $0 { true } else { false } })
      #expect(!waiting.contains { if case .start = $0 { true } else { false } })
    }
    #expect(actions(endedAt: minute(9), nil).contains(.finishRun(id: "run", .unfinished)))
    #expect(
      actions(endedAt: minute(10).addingTimeInterval(-5), pullRequest { $0.isDraft = false })
        .contains(.finishRun(id: "run", .finished))
    )
  }

  @Test func anImplementerTakesItsPROutOfDraft() {
    #expect(outcome(.implementer, nil) == .unfinished)
    #expect(outcome(.implementer, pullRequest()) == .unfinished)
    #expect(outcome(.implementer, pullRequest { $0.isDraft = false }) == .finished)
  }

  /// pear starts no reviewer now, but an old record can wait for its outcome.
  @Test func anOldReviewerIsFinished() {
    #expect(outcome(.reviewer, pullRequest()) == .finished)
  }

  @Test func theUsageLimitExplainsAnUnfinishedRun() {
    #expect(outcome(.implementer, nil, hitUsageLimit: true) == .hitUsageLimit)
    #expect(outcome(.implementer, pullRequest(), hitUsageLimit: true) == .hitUsageLimit)
    #expect(outcome(.implementer, reviewedPullRequest(), hitUsageLimit: true) == .finished)
  }

  @Test func aCriticEndsWithAVerdictThatPearAccepts() {
    let unreviewed = unreviewedPullRequest()

    #expect(outcome(.critic, unreviewed, verdict: .accepted(passingVerdict())) == .finished)
    #expect(outcome(.critic, unreviewed, verdict: .accepted(failingVerdict())) == .finished)
    #expect(
      outcome(.critic, unreviewed, verdict: .rejected(problems: ["Line 9 is not in the diff."]))
        == .unfinished
    )
    #expect(outcome(.critic, unreviewed) == .unfinished)
    #expect(outcome(.critic, unreviewed, hitUsageLimit: true) == .hitUsageLimit)
  }

  /// pear sets `pear/pr-review`, so a status that a critic set itself proves nothing.
  @Test func aStatusFromTheCriticDoesNotCount() {
    #expect(outcome(.critic, reviewedPullRequest()) == .unfinished)
    #expect(
      outcome(.critic, reviewedPullRequest { $0.statuses["pear/pr-review"] = status(.failure) })
        == .unfinished
    )
  }

  /// The tick reads the diff again, so the run waits.
  @Test func aCriticWhoseDiffPearCouldNotReadWaits() {
    #expect(outcome(.critic, unreviewedPullRequest(), verdict: .unread) == nil)
    #expect(outcome(.critic, unreviewedPullRequest { $0.headSHA = "bbb" }, verdict: .unread) == .finished)
  }

  /// pear turns on auto-merge after a pass, so the critic need not.
  @Test func autoMergeDoesNotJudgeACritic() {
    let merging = reviewedPullRequest { $0.autoMergeIsOn = true }

    #expect(outcome(.critic, merging) == .unfinished)
    #expect(outcome(.critic, merging, verdict: .accepted(passingVerdict())) == .finished)
  }

  @Test func aPushFinishesACritic() {
    #expect(outcome(.critic, unreviewedPullRequest { $0.headSHA = "bbb" }) == .finished)
  }

  @Test func aShepherdPushesOrAnswers() {
    let failed = reviewedPullRequest {
      $0.statuses["pear/pr-review"] = status(.failure)
      $0.openThreadCount = 1
    }
    var answered = failed
    answered.openThreadCount = 0
    var pushed = failed
    pushed.headSHA = "bbb"

    #expect(outcome(.shepherd, failed) == .unfinished)
    #expect(outcome(.shepherd, answered) == .finished)
    #expect(outcome(.shepherd, pushed) == .finished)
    #expect(outcome(.shepherd, reviewedPullRequest()) == .finished)
    #expect(outcome(.shepherd, reviewedPullRequest { $0.autoMergeIsOn = true }) == .finished)
  }

  @Test func autoMergeFromAnEarlierRunDoesNotFinishAShepherd() {
    let merging = reviewedPullRequest { $0.autoMergeIsOn = true }
    var conflict = merging
    conflict.mergeability = .conflicting
    var thread = merging
    thread.openThreadCount = 1

    #expect(outcome(.shepherd, conflict) == .unfinished)
    #expect(outcome(.shepherd, thread) == .unfinished)
  }

  @Test func aShepherdThatAnsweredEveryThreadIsFinishedWhileCIRuns() {
    #expect(outcome(.shepherd, reviewedPullRequest { $0.checks["test"] = .pending }) == .finished)
  }

  @Test func aQuestionEndsEachRole() {
    let ticket = claimedTicket(1) { $0.labels.insert("needs:brian") }

    #expect(outcome(.implementer, nil, ticket: ticket) == .askedBrian)
    #expect(outcome(.shepherd, pullRequest { $0.labels = ["needs:brian"] }) == .askedBrian)
  }

  @Test func aMergedTicketNeedsNoMoreWork() {
    let ended = run(request(.shepherd, "shepherd", sha: "aaa"), .ended)

    #expect(plan([], runs: [ended]) == [.finishRun(id: "run", .finished)])
  }
}
