import Testing

@testable import PearCore

/// The first tests are the rows of the table in plan 0000, in its order.
@Suite struct PullRequestStateTests {
  private let ticket = claimedTicket(1)

  @Test func waitsForALiveRun() {
    let pullRequest = pullRequest { $0.labels = ["pear:needs-self-review"] }

    #expect(plan([ticket], [pullRequest], runs: [run(request(.implementer, "1"), .live)]) == [])
  }

  @Test(arguments: ["needs:brian", "pear:stuck"])
  func waitsForBrian(label: String) {
    let labeledTicket = claimedTicket(1) { $0.labels.insert(label) }

    #expect(plan([labeledTicket], [pullRequest { $0.labels = ["pear:needs-self-review"] }]) == [])
    #expect(plan([ticket], [pullRequest { $0.labels = ["pear:needs-self-review", label] }]) == [])
  }

  @Test func startsTheReviewerAndRemovesALeftoverLabel() {
    let pullRequest = pullRequest { $0.labels = ["pear:needs-self-review", "pear:changes-requested"] }

    #expect(
      plan([ticket], [pullRequest]) == [
        .removeLabel("pear:changes-requested", from: 100),
        .start(request(.reviewer, "review", sha: "aaa")),
      ]
    )
  }

  @Test func startsTheImplementerWhenChangesAreRequested() {
    let pullRequest = pullRequest {
      $0.labels = ["pear:changes-requested"]
      $0.statuses = ["pear/self-review": status(.failure)]
    }

    #expect(plan([ticket], [pullRequest]) == [.start(request(.implementer, "1", sha: "aaa"))])
  }

  @Test func waitsWhenSelfReviewDidNotPass() {
    #expect(plan([ticket], [pullRequest { $0.openThreadCount = 1 }]) == [])
  }

  @Test(arguments: [nil, status(.pending)])
  func startsTheCriticAfterSelfReview(prReview: PullRequest.CommitStatus?) {
    let pullRequest = reviewedPullRequest {
      $0.statuses["pear/pr-review"] = prReview
      // The critic is before the shepherd in the table.
      $0.checks["lint"] = .failure
    }

    #expect(plan([ticket], [pullRequest]) == [.start(request(.critic, "critic", sha: "aaa"))])
  }

  @Test(
    arguments: [
      { $0.openThreadCount = 1 },
      { $0.checks["lint"] = .failure },
      { $0.checks["test"] = .failure },
      { $0.mergeability = .conflicting },
    ] as [@Sendable (inout PullRequest) -> Void]
  )
  func startsTheShepherdForAProblem(change: @Sendable (inout PullRequest) -> Void) {
    let pullRequest = reviewedPullRequest {
      $0.statuses["pear/pr-review"] = status(.failure)
      $0.autoMergeIsOn = true
      change(&$0)
    }

    #expect(plan([ticket], [pullRequest]) == [.start(request(.shepherd, "shepherd", sha: "aaa"))])
  }

  @Test func startsTheCriticAgainWhenEveryThreadIsAnswered() {
    let pullRequest = reviewedPullRequest { $0.statuses["pear/pr-review"] = status(.failure) }

    #expect(plan([ticket], [pullRequest]) == [.start(request(.critic, "critic", sha: "aaa"))])
  }

  @Test(arguments: ["lint", "test"])
  func waitsForCI(check: String) {
    #expect(plan([ticket], [reviewedPullRequest { $0.checks[check] = .pending }]) == [])
    #expect(plan([ticket], [reviewedPullRequest { $0.checks[check] = nil }]) == [])
  }

  @Test func startsTheShepherdWhenAllIsGreen() {
    #expect(
      plan([ticket], [reviewedPullRequest()]) == [.start(request(.shepherd, "shepherd", sha: "aaa"))]
    )
  }

  @Test func aCancelledJobStartsNoShepherd() {
    #expect(plan([ticket], [reviewedPullRequest { $0.checks["test"] = .cancelled }]) == [])
  }

  @Test func aThreadFromAStrangerStartsNoShepherd() {
    #expect(plan([ticket], [reviewedPullRequest { $0.untrustedThreadCount = 1 }]) == [])
  }

  @Test func aThreadFromAStrangerDoesNotStopAFix() {
    let pullRequest = reviewedPullRequest {
      $0.untrustedThreadCount = 1
      $0.checks["lint"] = .failure
    }

    #expect(plan([ticket], [pullRequest]) == [.start(request(.shepherd, "shepherd", sha: "aaa"))])
  }

  @Test func waitsWhenAutoMergeIsOn() {
    #expect(plan([ticket], [reviewedPullRequest { $0.autoMergeIsOn = true }]) == [])
  }

  @Test func movesTheTicketToInReviewWhenThePRLeavesDraft() {
    let pullRequest = reviewedPullRequest {
      $0.isDraft = false
      $0.autoMergeIsOn = true
    }

    #expect(plan([ticket], [pullRequest]) == [.setStatus(.inReview, ticket: 1)])
  }

  @Test(
    arguments: [
      { $0.author = "someone" },
      { $0.isFromFork = true },
      { $0.closingIssues = [2] },
    ] as [@Sendable (inout PullRequest) -> Void]
  )
  func ignoresAPRThatIsNotOfAWorker(change: @Sendable (inout PullRequest) -> Void) {
    let pullRequest = pullRequest {
      $0.labels = ["pear:needs-self-review"]
      change(&$0)
    }

    #expect(plan([ticket], [pullRequest]) == [.start(request(.implementer, "1"))])
  }

  @Test func usesTheNewestPR() {
    let older = pullRequest {
      $0.number = 99
      $0.labels = ["pear:needs-self-review"]
    }

    #expect(
      plan([ticket], [older, reviewedPullRequest()]) == [.start(request(.shepherd, "shepherd", sha: "aaa"))]
    )
  }

  @Test func startsOneWorkerForAPRThatClosesTwoTickets() {
    let pullRequest = pullRequest {
      $0.labels = ["pear:changes-requested"]
      $0.closingIssues = [1, 2]
    }

    #expect(
      plan([ticket, claimedTicket(2)], [pullRequest]) == [.start(request(.implementer, "1", sha: "aaa"))]
    )
  }

  @Test func startsOneReviewerAtATime() {
    let other = claimedTicket(2)
    let live = run(request(.reviewer, "review", ticket: 2), .live)

    #expect(
      plan([ticket, other], [pullRequest { $0.labels = ["pear:needs-self-review"] }], runs: [live]) == []
    )
  }
}
