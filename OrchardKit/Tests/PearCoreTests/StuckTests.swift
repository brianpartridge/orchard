import Foundation
import Testing

@testable import PearCore

/// The limits of "Stuck detection" in section 6 of the spec, each just below and just above.
@Suite struct StuckTests {
  private let newTicket = claimedTicket(1)
  private let ticket = claimedTicket(1) { $0.status = .inReview }
  private let implementer = request(.implementer, "1")
  private let shepherd = request(.shepherd, "shepherd", sha: "aaa")

  private func liveRun(lastActivity: Int?, stoppedAt: Int? = nil) -> Run {
    var run = run(implementer, .live, startedAt: minute(0))
    run.lastActivity = lastActivity.map(minute)
    run.stoppedAt = stoppedAt.map(minute)
    return run
  }

  private func stoppedRun(
    _ state: Run.State,
    id: String = "run",
    startedAt: Int = 1,
    salvage: Salvage? = nil
  ) -> Run {
    var run = run(implementer, state, id: id, startedAt: minute(startedAt))
    run.stoppedAt = minute(startedAt + 30)
    run.salvage = salvage
    return run
  }

  private func commit(ci: CheckState? = nil, review: CheckState? = nil, at time: Int)
    -> PullRequest.CommitResult
  {
    PullRequest.CommitResult(
      sha: "sha\(time)",
      ci: ci.map { status($0, at: minute(time)) },
      prReview: review.map { status($0, at: minute(time)) }
    )
  }

  private func comment(by author: String, at time: Int, _ body: String = "A comment.") -> Ticket.Comment {
    Ticket.Comment(author: author, createdAt: minute(time), body: body)
  }

  // MARK: A silent worker

  @Test func aSilentWorkerGoesOnJustBelowTheLimit() {
    #expect(plan([newTicket], runs: [liveRun(lastActivity: 1)], now: minute(30)) == [])
  }

  @Test func aSilentWorkerStopsJustAboveTheLimit() {
    #expect(
      plan([newTicket], runs: [liveRun(lastActivity: 1)], now: minute(32)) == [.stopRun(id: "run", .silent)]
    )
  }

  @Test func aWorkerWithNoOutputIsSilentFromItsStart() {
    #expect(
      plan([newTicket], runs: [liveRun(lastActivity: nil)], now: minute(31)) == [.stopRun(id: "run", .silent)]
    )
  }

  // MARK: A long run

  @Test func aWorkerGoesOnJustBelowTwoHours() {
    #expect(plan([newTicket], runs: [liveRun(lastActivity: 118)], now: minute(119)) == [])
  }

  @Test func aWorkerStopsJustAboveTwoHours() {
    #expect(
      plan([newTicket], runs: [liveRun(lastActivity: 120)], now: minute(121)) == [
        .stopRun(id: "run", .tooLong)
      ]
    )
  }

  @Test func aWorkerThatDidNotStopIsKilledOnTheNextTick() {
    #expect(
      plan([newTicket], runs: [liveRun(lastActivity: 1, stoppedAt: 32)], now: minute(37)) == [
        .killRun(id: "run")
      ]
    )
  }

  // MARK: Salvage and retry

  @Test func savesTheWorkBeforeTheRetry() {
    #expect(
      plan([newTicket], runs: [stoppedRun(.ended)], now: minute(40)) == [
        .finishRun(id: "run", .unfinished),
        .salvageRun(id: "run"),
        .start(implementer),
      ]
    )
  }

  @Test func savesTheWorkOnce() {
    let saved = Salvage(at: minute(35), branch: "pear/salvage/1-x", folder: "/quarantine/x")

    #expect(
      plan([newTicket], runs: [stoppedRun(.judged(.unfinished), salvage: saved)], now: minute(40)) == [
        .start(implementer)
      ]
    )
  }

  @Test func retriesOnlyOnce() {
    let saved = Salvage(at: minute(35), branch: "pear/salvage/1-x", folder: "/quarantine/x")
    let runs = [
      stoppedRun(.judged(.unfinished), id: "first", startedAt: 1, salvage: saved),
      stoppedRun(.ended, id: "second", startedAt: 40),
    ]

    let actions = plan([newTicket], runs: runs, now: minute(80))

    #expect(actions.prefix(2) == [.finishRun(id: "second", .unfinished), .salvageRun(id: "second")])
    #expect(actions.last == .addLabel("pear:stuck", to: 1))
    #expect(!actions.contains(.start(implementer)))
  }

  @Test func aFailedSalvageMarksTheTicketStuck() {
    let failed = Salvage(at: minute(35), failed: true)

    #expect(
      plan([newTicket], runs: [stoppedRun(.judged(.unfinished), salvage: failed)], now: minute(40)) == [
        .comment(
          """
          pear stopped run `run`, but it could not save the work on GitHub and move the worktree \
          to the quarantine, so pear does not start the implementer again. `logs/tick.log` \
          on the Mac says why. Push the work and move the worktree aside by hand, with \
          `git worktree move`. Then write a comment here, and remove the label `pear:stuck`.
          """,
          on: 1
        ),
        .addLabel("pear:stuck", to: 1),
      ]
    )
  }

  @Test func aFailedMoveNamesThePushedBranch() {
    let failed = Salvage(at: minute(35), branch: "pear/salvage/1-x", failed: true)

    let actions = plan(
      [newTicket],
      runs: [stoppedRun(.judged(.unfinished), salvage: failed)],
      now: minute(40)
    )

    #expect(
      actions.first
        == .comment(
          """
          pear stopped run `run` and pushed its work to the branch `pear/salvage/1-x`, but it could not \
          move the worktree to the quarantine, so pear does not start the implementer again. \
          `logs/tick.log` on the Mac says why. Move the worktree aside by hand, with \
          `git worktree move`. Then write a comment here, and remove the label `pear:stuck`.
          """,
          on: 1
        )
    )
  }

  @Test func aCommentFromBrianFreesTheTicketAfterAFailedSalvage() {
    let failed = Salvage(at: minute(35), failed: true)
    let freed = claimedTicket(1) { $0.comments = [comment(by: "brianpartridge", at: 36)] }

    #expect(
      plan([freed], runs: [stoppedRun(.judged(.unfinished), salvage: failed)], now: minute(40)) == [
        .start(implementer)
      ]
    )
  }

  /// A review worktree holds only the PR head, which GitHub has already.
  @Test func doesNotSaveTheWorktreeOfAStoppedCritic() {
    var critic = run(request(.critic, "critic", sha: "aaa"), .ended, startedAt: minute(1))
    critic.stoppedAt = minute(31)

    let actions = plan([ticket], [pullRequest()], runs: [critic], now: minute(40))

    #expect(!actions.contains(.salvageRun(id: "run")))
    #expect(actions.contains(.finishRun(id: "run", .unfinished)))
  }

  // MARK: Red CI

  @Test func twoRedPushesStartTheShepherd() {
    let pullRequest = reviewedPullRequest {
      $0.checks["test"] = .failure
      $0.history = [commit(ci: .failure, at: 1), commit(ci: .success, at: 2), commit(ci: .failure, at: 3)]
      $0.history += [commit(at: 4), commit(ci: .failure, at: 5)]
    }

    #expect(plan([ticket], [pullRequest]) == [.start(shepherd)])
  }

  @Test func threeRedPushesInARowAskBrian() {
    let pullRequest = reviewedPullRequest {
      $0.checks["test"] = .failure
      $0.history = [commit(ci: .failure, at: 1), commit(ci: .pending, at: 2), commit(ci: .failure, at: 3)]
      $0.history += [commit(ci: .failure, at: 5)]
    }

    #expect(
      plan([ticket], [pullRequest]) == [
        .comment(
          """
          CI failed on the last 3 pushes in a row, so pear stops the work on this \
          ticket. Write a comment here with what to do, then remove the label `pear:stuck`.
          """,
          on: 1
        ),
        .addLabel("needs:brian", to: 1),
        .addLabel("pear:stuck", to: 1),
      ]
    )
  }

  @Test func aCommentFromBrianStartsTheRedCountAgain() {
    let answered = claimedTicket(1) {
      $0.status = .inReview
      $0.comments = [comment(by: "brianpartridge", at: 2)]
    }
    let pullRequest = reviewedPullRequest {
      $0.checks["test"] = .failure
      $0.history = [commit(ci: .failure, at: 1), commit(ci: .failure, at: 3), commit(ci: .failure, at: 5)]
    }

    #expect(plan([answered], [pullRequest]) == [.start(shepherd)])
  }

  // MARK: Review rounds

  private func reviewed(rounds: Int, bugThreads: Int) -> PullRequest {
    reviewedPullRequest {
      $0.statuses["pear/pr-review"] = status(.failure)
      $0.openThreadCount = 1
      $0.openBugThreadCount = bugThreads
      $0.history = (1...rounds).map { commit(ci: .success, review: .failure, at: $0) }
    }
  }

  @Test func threeRoundsWithABugThreadStartTheShepherd() {
    #expect(plan([ticket], [reviewed(rounds: 3, bugThreads: 1)]) == [.start(shepherd)])
  }

  @Test func fourRoundsWithABugThreadAskBrian() {
    #expect(
      plan([ticket], [reviewed(rounds: 4, bugThreads: 1)]) == [
        .comment(
          """
          PR #100 had more than 3 review rounds, and a thread \
          about a bug is still open. Write a comment here with what to do.
          """,
          on: 1
        ),
        .addLabel("needs:brian", to: 1),
      ]
    )
  }

  @Test func fourRoundsWithoutABugThreadStartTheShepherd() {
    #expect(plan([ticket], [reviewed(rounds: 4, bugThreads: 0)]) == [.start(shepherd)])
  }

  // MARK: Back to Ready

  private func lease(at time: Int) -> Ticket.Comment {
    comment(
      by: "pear-robot",
      at: time,
      "pear gave this ticket to the implementer 1.\n\n<!-- pear:lease {} -->"
    )
  }

  @Test func aTicketThatCameBackToReadyOnceStartsAgain() {
    let ready = readyTicket(1) { $0.comments = [lease(at: 1)] }

    #expect(plan([ready]) == claim(1, worker: "1"))
  }

  @Test func aTicketThatCameBackToReadyTwiceIsStuck() {
    let ready = readyTicket(1) { $0.comments = [lease(at: 1), lease(at: 2)] }

    #expect(
      plan([ready]) == [
        .comment(
          """
          This ticket came back to Ready 2 times, so pear does not start it \
          again. It can need a split or a new plan. To try again, write a comment here, then remove \
          the label `pear:stuck`.
          """,
          on: 1
        ),
        .addLabel("pear:stuck", to: 1),
      ]
    )
  }

  /// The start in the next tick adds no lease, so the claim adds one, before the label.
  @Test func aClaimOfATicketWithAPullRequestAddsALease() {
    let ready = readyTicket(1) { $0.comments = [lease(at: 1)] }

    #expect(
      plan([ready], [pullRequest()]) == [
        .comment(
          """
          pear claimed this ticket again. The state of PR #100 decides the next worker.

          <!-- pear:lease {"pullRequest":100} -->
          """,
          on: 1
        ),
        .addLabel("pear:claimed", to: 1),
        .setStatus(.inProgress, ticket: 1),
      ]
    )
  }

  @Test func aTicketWithAPullRequestThatCameBackToReadyTwiceIsStuck() {
    let ready = readyTicket(1) { $0.comments = [lease(at: 1), lease(at: 2)] }

    #expect(plan([ready], [pullRequest()]).last == .addLabel("pear:stuck", to: 1))
  }

  private func claimLease(at time: Int) -> Ticket.Comment {
    comment(by: "pear-robot", at: time, Lease.claimComment(pullRequest: 100))
  }

  /// The labels of the claim failed after its lease, so the ticket is still in Ready.
  @Test func aClaimWhoseLabelsFailedUsesItsLeaseAgain() {
    let ready = readyTicket(1) { $0.comments = [lease(at: 1), claimLease(at: 5)] }
    let runs = [run(implementer, .judged(.unfinished), startedAt: minute(1))]

    #expect(
      plan([ready], [pullRequest()], runs: runs, now: minute(6)) == [
        .addLabel("pear:claimed", to: 1),
        .setStatus(.inProgress, ticket: 1),
      ]
    )
  }

  @Test func aClaimLeaseThatARunFollowedCountsAsAReturn() {
    let ready = readyTicket(1) { $0.comments = [lease(at: 1), claimLease(at: 5)] }
    let runs = [
      run(implementer, .judged(.unfinished), id: "first", startedAt: minute(1)),
      run(shepherd, .judged(.finished), id: "second", startedAt: minute(6)),
    ]

    #expect(plan([ready], [pullRequest()], runs: runs, now: minute(9)).last == .addLabel("pear:stuck", to: 1))
  }

  /// A PR of two tickets runs under the first of them.
  @Test func aRunOfTheSharedPullRequestUsesTheClaimLease() {
    let ready = readyTicket(2) { $0.comments = [lease(at: 1), claimLease(at: 5)] }
    let shared = pullRequest { $0.closingIssues = [1, 2] }
    let runs = [run(shepherd, .judged(.finished), startedAt: minute(6))]

    #expect(plan([ready], [shared], runs: runs, now: minute(9)).last == .addLabel("pear:stuck", to: 2))
  }

  @Test func aCommentFromBrianStartsTheReadyCountAgain() {
    let ready = readyTicket(1) {
      $0.comments = [lease(at: 1), lease(at: 2), comment(by: "brianpartridge", at: 3)]
    }

    #expect(plan([ready]) == claim(1, worker: "1"))
  }
}
