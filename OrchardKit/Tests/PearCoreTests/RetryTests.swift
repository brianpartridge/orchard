import Testing

@testable import PearCore

@Suite struct RetryTests {
  private let ticket = claimedTicket(1) { $0.status = .inReview }
  private let newTicket = claimedTicket(1)
  private let implementer = request(.implementer, "1")

  @Test func restartsADeadImplementerOnce() {
    #expect(
      plan([newTicket], runs: [run(implementer, .ended)]) == [
        .finishRun(id: "run", .unfinished),
        .start(implementer),
      ]
    )
  }

  @Test func marksStuckAfterTwoUnfinishedRuns() {
    let runs = [
      run(implementer, .judged(.unfinished), id: "first", startedAt: minute(1)),
      run(request(.implementer, "2"), .ended, id: "second", startedAt: minute(2)),
    ]

    #expect(
      plan([newTicket], runs: runs) == [
        .finishRun(id: "second", .unfinished),
        .comment(
          """
          The implementer ended two times before it did its job, so pear does not start it again. \
          To try again, write a comment here, then remove the label `pear:stuck`.

          The end of the log of run `second`:

          ~~~~~~
          The last line.
          ~~~~~~
          """,
          on: 1
        ),
        .addLabel("pear:stuck", to: 1),
      ]
    )
  }

  @Test func aNewCommitStartsTheCountAgain() {
    let critic = request(.critic, "critic", sha: "aaa")
    let runs = [
      run(critic, .judged(.unfinished), startedAt: minute(1)),
      run(critic, .judged(.unfinished), startedAt: minute(2)),
    ]
    let pullRequest = reviewedPullRequest {
      $0.statuses["pear/pr-review"] = nil
      $0.headSHA = "bbb"
    }

    #expect(plan([ticket], [pullRequest], runs: runs) == [.start(request(.critic, "critic", sha: "bbb"))])
  }

  @Test func aCommentFromBrianStartsTheCountAgain() {
    let runs = [
      run(implementer, .judged(.unfinished), startedAt: minute(1)),
      run(implementer, .judged(.unfinished), startedAt: minute(2)),
    ]
    let freed = claimedTicket(1) {
      $0.comments = [Ticket.Comment(author: "brianpartridge", createdAt: minute(3), body: "Try again.")]
    }

    #expect(plan([freed], runs: runs) == [.start(implementer)])
  }

  @Test func finishedRunsDoNotCount() {
    let runs = [
      run(implementer, .judged(.finished), startedAt: minute(1)),
      run(implementer, .judged(.askedBrian), startedAt: minute(2)),
    ]

    #expect(plan([newTicket], runs: runs) == [.start(implementer)])
  }

  @Test func marksStuckAfterThreeFinishedRunsOnOneCommit() {
    let critic = request(.critic, "critic", sha: "aaa")
    let failed = reviewedPullRequest { $0.statuses["pear/pr-review"] = status(.failure) }
    let runs = [
      run(critic, .judged(.finished), startedAt: minute(1)),
      run(critic, .judged(.askedBrian), startedAt: minute(2)),
      run(critic, .judged(.finished), startedAt: minute(3)),
    ]
    let third = run(critic, .judged(.finished), startedAt: minute(4))

    #expect(plan([ticket], [failed], runs: runs) == [.start(critic)])
    #expect(
      plan([ticket], [failed], runs: runs + [third]) == [
        .comment(
          """
          The critic ran three times for the same commit, and the PR still needs it, so pear does not \
          start it again. To try again, write a comment here, then remove the label `pear:stuck`.
          """,
          on: 1
        ),
        .addLabel("pear:stuck", to: 1),
      ]
    )

    let freed = claimedTicket(1) {
      $0.status = .inReview
      $0.comments = [Ticket.Comment(author: "brianpartridge", createdAt: minute(5), body: "Try again.")]
    }
    #expect(plan([freed], [failed], runs: runs + [third]) == [.start(critic)])
    #expect(
      plan(
        [ticket],
        [failed].map {
          var new = $0; new.headSHA = "bbb"; return new
        },
        runs: runs + [third]
      )
        == [.start(request(.critic, "critic", sha: "bbb"))]
    )
  }

  @Test func restartsAnImplementerThatDiedAfterItOpenedThePR() {
    let runs = [run(implementer, .judged(.unfinished))]

    #expect(
      plan([newTicket], [pullRequest()], runs: runs) == [.start(request(.implementer, "1", sha: "aaa"))]
    )
  }

  @Test func aRunThatHitTheUsageLimitDoesNotCount() {
    var ended = run(implementer, .ended, startedAt: minute(3))
    ended.hitUsageLimit = true
    let runs = [
      run(implementer, .judged(.unfinished), id: "first", startedAt: minute(1)),
      run(implementer, .judged(.hitUsageLimit), id: "second", startedAt: minute(2)),
    ]

    #expect(
      plan([newTicket], runs: runs + [ended]) == [
        .finishRun(id: "run", .hitUsageLimit), .start(implementer),
      ]
    )
    #expect(
      plan([newTicket], [pullRequest()], runs: runs) == [.start(request(.implementer, "1", sha: "aaa"))]
    )
  }

  @Test func marksStuckWhenTwoShepherdsLeaveAConflictWithAutoMergeOn() {
    let shepherd = request(.shepherd, "shepherd", sha: "aaa")
    let runs = [
      run(shepherd, .judged(.unfinished), id: "first", startedAt: minute(1)),
      run(shepherd, .ended, id: "second", startedAt: minute(2)),
    ]
    let conflict = reviewedPullRequest {
      $0.autoMergeIsOn = true
      $0.mergeability = .conflicting
    }

    let actions = plan([ticket], [conflict], runs: runs)

    #expect(
      [actions.first, actions.last] == [
        .finishRun(id: "second", .unfinished), .addLabel("pear:stuck", to: 1),
      ]
    )
    #expect(actions.count == 3)
  }

  @Test func twoTicketsWithOnePRHaveOneCount() {
    let critic = request(.critic, "critic", sha: "aaa")
    let runs = [
      run(critic, .judged(.unfinished), startedAt: minute(1)),
      run(request(.critic, "critic", ticket: 2, sha: "aaa"), .judged(.unfinished), startedAt: minute(2)),
    ]
    let shared = reviewedPullRequest {
      $0.closingIssues = [1, 2]
      $0.statuses["pear/pr-review"] = nil
    }
    let freed = claimedTicket(2) {
      $0.status = .inReview
      $0.comments = [Ticket.Comment(author: "brianpartridge", createdAt: minute(3), body: "Try again.")]
    }

    let actions = plan([ticket, claimedTicket(2) { $0.status = .inReview }], [shared], runs: runs)

    #expect(actions.last == .addLabel("pear:stuck", to: 1))
    #expect(actions.count == 2)
    #expect(plan([ticket, freed], [shared], runs: runs) == [.start(critic)])
  }

  @Test func twoTicketsWithoutAPRHaveTheirOwnCounts() {
    let runs = [
      run(request(.implementer, "1", ticket: 2), .judged(.unfinished), startedAt: minute(1)),
      run(request(.implementer, "1", ticket: 2), .judged(.unfinished), startedAt: minute(2)),
    ]

    #expect(plan([newTicket], runs: runs) == [.start(implementer)])
  }
}
