import Testing

@testable import PearCore

/// Each run started at minute 1. `status` gives a status from minute 5.
@Suite struct RunOutcomeTests {
  private func outcome(
    _ role: Role,
    _ pullRequest: PullRequest?,
    ticket: Ticket = claimedTicket(1),
    hitUsageLimit: Bool = false
  ) -> Run.Outcome? {
    var ended = run(request(role, "1", sha: "aaa"), .ended)
    ended.hitUsageLimit = hitUsageLimit
    let outcomes = plan([ticket], pullRequest.map { [$0] } ?? [], runs: [ended]).compactMap { action in
      if case .finishRun("run", let outcome) = action { outcome } else { nil }
    }
    return outcomes.first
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

  @Test func aCriticSetsItsStatus() {
    func reviewed(_ status: PullRequest.CommitStatus?) -> PullRequest {
      reviewedPullRequest { $0.statuses["pear/pr-review"] = status }
    }

    #expect(outcome(.critic, reviewed(status(.failure))) == .finished)
    #expect(outcome(.critic, reviewed(status(.pending))) == .unfinished)
    #expect(outcome(.critic, reviewed(status(.failure, at: minute(0)))) == .unfinished)
    #expect(outcome(.critic, reviewed(nil)) == .unfinished)
  }

  @Test func aCriticThatPassedAndTurnedOnAutoMergeIsFinished() {
    let merging = reviewedPullRequest { $0.autoMergeIsOn = true }
    var running = merging
    running.checks["test"] = .pending

    #expect(outcome(.critic, merging) == .finished)
    #expect(outcome(.critic, running) == .finished)
  }

  /// pear turns on auto-merge in the next tick, so a new critic would not help.
  @Test func aCriticThatPassedWithoutAutoMergeIsFinished() {
    #expect(outcome(.critic, reviewedPullRequest()) == .finished)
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
