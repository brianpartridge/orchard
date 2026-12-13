import Testing

@testable import PearCore

@Suite struct RetryTests {
  private let ticket = claimedTicket(1)
  private let implementer = request(.implementer, "1")

  @Test func restartsADeadImplementerOnce() {
    #expect(
      plan([ticket], runs: [run(implementer, .ended)]) == [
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
      plan([ticket], runs: runs) == [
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

    #expect(plan([ticket], runs: runs) == [.start(implementer)])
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

    #expect(plan([ticket], [pullRequest()], runs: runs) == [.start(request(.implementer, "1", sha: "aaa"))])
  }

  @Test func restartsAShepherdThatDiedAfterItPushed() {
    let runs = [run(request(.shepherd, "shepherd", sha: "aaa"), .ended)]

    #expect(
      plan([ticket], [pullRequest { $0.headSHA = "bbb" }], runs: runs) == [
        .finishRun(id: "run", .unfinished),
        .start(request(.shepherd, "shepherd", sha: "bbb")),
      ]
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
      $0.comments = [Ticket.Comment(author: "brianpartridge", createdAt: minute(3), body: "Try again.")]
    }

    let actions = plan([ticket, claimedTicket(2)], [shared], runs: runs)

    #expect(actions.last == .addLabel("pear:stuck", to: 1))
    #expect(actions.count == 2)
    #expect(plan([ticket, freed], [shared], runs: runs) == [.start(critic)])
  }

  @Test func twoTicketsWithoutAPRHaveTheirOwnCounts() {
    let runs = [
      run(request(.implementer, "1", ticket: 2), .judged(.unfinished), startedAt: minute(1)),
      run(request(.implementer, "1", ticket: 2), .judged(.unfinished), startedAt: minute(2)),
    ]

    #expect(plan([ticket], runs: runs) == [.start(implementer)])
  }

  @Test func restartsTheNewestInterruptedWorker() {
    let runs = [
      run(request(.shepherd, "shepherd", sha: "aaa"), .judged(.unfinished), startedAt: minute(2)),
      run(implementer, .judged(.unfinished), startedAt: minute(1)),
    ]

    #expect(
      plan([ticket], [pullRequest { $0.headSHA = "bbb" }], runs: runs) == [
        .start(request(.shepherd, "shepherd", sha: "bbb"))
      ]
    )
  }

  @Test func restartsAReviewerOnlyForTheSameCommit() {
    let runs = [run(request(.reviewer, "review", sha: "aaa"), .judged(.unfinished))]
    let failed = pullRequest { $0.statuses = ["pear/self-review": status(.failure)] }

    #expect(plan([ticket], [failed], runs: runs) == [.start(request(.reviewer, "review", sha: "aaa"))])
    #expect(plan([ticket], [pullRequest { $0.headSHA = "bbb" }], runs: runs) == [])
  }
}
