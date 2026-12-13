import Testing

@testable import PearCore

/// Each run started at minute 1. `status` gives a status from minute 5.
@Suite struct RunOutcomeTests {
  private func outcome(_ role: Role, _ pullRequest: PullRequest?, ticket: Ticket = claimedTicket(1)) -> Run
    .Outcome?
  {
    let ended = run(request(role, role.workers[0], sha: "aaa"), .ended)
    let outcomes = plan([ticket], pullRequest.map { [$0] } ?? [], runs: [ended]).compactMap { action in
      if case .finishRun("run", let outcome) = action { outcome } else { nil }
    }
    return outcomes.first
  }

  @Test func anImplementerAsksForSelfReview() {
    #expect(outcome(.implementer, nil) == .unfinished)
    #expect(outcome(.implementer, pullRequest()) == .unfinished)
    #expect(outcome(.implementer, pullRequest { $0.labels = ["pear:needs-self-review"] }) == .finished)
  }

  @Test func aReviewerSetsItsStatusAndTheLabels() {
    let passed = pullRequest { $0.statuses = ["pear/self-review": status(.success)] }
    var label = passed
    label.labels = ["pear:needs-self-review"]
    var failed = passed
    failed.statuses = ["pear/self-review": status(.failure)]
    var requested = failed
    requested.labels = ["pear:changes-requested"]
    var old = passed
    old.statuses = ["pear/self-review": status(.success, at: minute(0))]

    #expect(outcome(.reviewer, passed) == .finished)
    #expect(outcome(.reviewer, label) == .unfinished)
    #expect(outcome(.reviewer, failed) == .unfinished)
    #expect(outcome(.reviewer, requested) == .finished)
    #expect(outcome(.reviewer, old) == .unfinished)
    #expect(outcome(.reviewer, pullRequest()) == .unfinished)
    #expect(outcome(.reviewer, pullRequest { $0.headSHA = "bbb" }) == .finished)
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

  @Test func aShepherdPushesOrAnswersOrTurnsOnAutoMerge() {
    let failed = reviewedPullRequest {
      $0.statuses["pear/pr-review"] = status(.failure)
      $0.openThreadCount = 1
    }
    var answered = failed
    answered.openThreadCount = 0
    let pushed = pullRequest { $0.headSHA = "bbb" }
    var asked = pushed
    asked.labels = ["pear:needs-self-review"]

    #expect(outcome(.shepherd, failed) == .unfinished)
    #expect(outcome(.shepherd, answered) == .finished)
    #expect(outcome(.shepherd, pushed) == .unfinished)
    #expect(outcome(.shepherd, asked) == .finished)
    #expect(outcome(.shepherd, reviewedPullRequest()) == .unfinished)
    #expect(outcome(.shepherd, reviewedPullRequest { $0.autoMergeIsOn = true }) == .finished)
  }

  @Test func autoMergeFromAnEarlierRunDoesNotFinishAShepherd() {
    let merging = reviewedPullRequest { $0.autoMergeIsOn = true }
    var conflict = merging
    conflict.mergeability = .conflicting
    var thread = merging
    thread.openThreadCount = 1
    let pushed = pullRequest {
      $0.headSHA = "bbb"
      $0.autoMergeIsOn = true
    }

    #expect(outcome(.shepherd, conflict) == .unfinished)
    #expect(outcome(.shepherd, thread) == .unfinished)
    #expect(outcome(.shepherd, pushed) == .unfinished)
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
