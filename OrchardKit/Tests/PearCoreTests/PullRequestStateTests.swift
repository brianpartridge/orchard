import Testing

@testable import PearCore

/// The first tests are the rows of the table in `docs/pear/README.md`, in its order.
@Suite struct PullRequestStateTests {
  private let ticket = claimedTicket(1) { $0.status = .inReview }

  @Test func waitsForALiveRun() {
    #expect(plan([ticket], [reviewedPullRequest()], runs: [run(request(.implementer, "1"), .live)]) == [])
  }

  @Test(arguments: ["needs:brian", "pear:stuck"])
  func waitsForBrian(label: String) {
    let labeledTicket = claimedTicket(1) {
      $0.labels.insert(label)
      $0.status = .inReview
    }

    #expect(plan([labeledTicket], [reviewedPullRequest()]) == [])
    #expect(plan([ticket], [reviewedPullRequest { $0.labels = [label] }]) == [])
  }

  @Test func leavesADraftAlone() {
    let draft = reviewedPullRequest {
      $0.isDraft = true
      $0.checks["lint"] = .failure
    }

    #expect(plan([claimedTicket(1)], [draft]) == [])
  }

  @Test(
    arguments: [
      { $0.checks["lint"] = .failure },
      { $0.mergeability = .conflicting },
    ] as [@Sendable (inout PullRequest) -> Void]
  )
  func repairsThePRBeforeTheCriticReadsIt(change: @Sendable (inout PullRequest) -> Void) {
    let pullRequest = reviewedPullRequest {
      $0.statuses = [:]
      change(&$0)
    }

    #expect(plan([ticket], [pullRequest]) == [.start(request(.shepherd, "shepherd", sha: "aaa"))])
  }

  @Test(arguments: [nil, status(.pending)])
  func startsTheCriticWhenThePRLeavesDraft(prReview: PullRequest.CommitStatus?) {
    let pullRequest = reviewedPullRequest {
      $0.statuses["pear/pr-review"] = prReview
      $0.checks["lint"] = .pending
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
  func waitsForCIWithAutoMergeOn(check: String) {
    func merging(_ state: CheckState?) -> PullRequest {
      reviewedPullRequest {
        $0.autoMergeIsOn = true
        $0.checks[check] = state
      }
    }

    #expect(plan([ticket], [merging(.pending)]) == [])
    #expect(plan([ticket], [merging(nil)]) == [])
  }

  @Test func turnsOnAutoMergeWhenAllIsGreen() {
    #expect(plan([ticket], [reviewedPullRequest()]) == [.turnOnAutoMerge(pullRequest: 100, sha: "aaa")])
  }

  @Test func aCancelledJobStartsNoShepherd() {
    #expect(
      plan([ticket], [reviewedPullRequest { $0.checks["test"] = .cancelled }]) == [
        .turnOnAutoMerge(pullRequest: 100, sha: "aaa")
      ]
    )
    #expect(
      plan(
        [ticket],
        [
          reviewedPullRequest {
            $0.checks["test"] = .cancelled
            $0.autoMergeIsOn = true
          }
        ]
      ) == []
    )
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
    let pullRequest = reviewedPullRequest { $0.autoMergeIsOn = true }

    #expect(plan([claimedTicket(1)], [pullRequest]) == [.setStatus(.inReview, ticket: 1)])
  }

  @Test(
    arguments: [
      { $0.author = "someone" },
      { $0.isFromFork = true },
      { $0.closingIssues = [2] },
    ] as [@Sendable (inout PullRequest) -> Void]
  )
  func ignoresAPRThatIsNotOfAWorker(change: @Sendable (inout PullRequest) -> Void) {
    let pullRequest = reviewedPullRequest(change)

    #expect(plan([claimedTicket(1)], [pullRequest]) == [.start(request(.implementer, "1"))])
  }

  @Test func usesTheNewestPR() {
    let older = reviewedPullRequest {
      $0.number = 99
      $0.statuses = [:]
    }

    #expect(
      plan([ticket], [older, reviewedPullRequest()]) == [.turnOnAutoMerge(pullRequest: 100, sha: "aaa")]
    )
  }

  @Test func startsOneWorkerForAPRThatClosesTwoTickets() {
    let pullRequest = reviewedPullRequest {
      $0.closingIssues = [1, 2]
      $0.checks["lint"] = .failure
    }
    let other = claimedTicket(2) { $0.status = .inReview }

    #expect(
      plan([ticket, other], [pullRequest]) == [.start(request(.shepherd, "shepherd", sha: "aaa"))]
    )
  }

  @Test func startsOneCriticAtATime() {
    let other = claimedTicket(2)
    let live = run(request(.critic, "critic", ticket: 2), .live)

    #expect(
      plan([ticket, other], [reviewedPullRequest { $0.statuses = [:] }], runs: [live]) == []
    )
  }
}
