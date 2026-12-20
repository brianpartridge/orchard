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

  // MARK: CI jobs that got no runner

  /// Auto-merge is on, so the PR has no other action. GitHub cancelled `test` of run 7001
  /// before its first step.
  private func noRunner(_ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
    reviewedPullRequest {
      $0.autoMergeIsOn = true
      $0.checks["test"] = .cancelled
      $0.jobsWithoutRunner = ["test": 7001]
      change(&$0)
    }
  }

  private func restart(_ jobs: [String], run: Int = 7001, sha: String = "aaa") -> Action {
    .restartCIJobs(pullRequest: 100, sha: sha, run: run, jobs: jobs)
  }

  private func restarted(_ jobs: [String], sha: String = "aaa") -> CIRestart {
    CIRestart(pullRequest: 100, sha: sha, run: 7001, jobs: jobs, at: minute(5))
  }

  @Test func restartsAJobThatGotNoRunner() {
    #expect(plan([ticket], [noRunner()]) == [restart(["test"])])
  }

  @Test func restartsEachRunOnce() {
    let sameRun = noRunner {
      $0.checks["lint"] = .cancelled
      $0.jobsWithoutRunner = ["lint": 7001, "test": 7001]
    }
    let twoRuns = noRunner {
      $0.checks["lint"] = .cancelled
      $0.jobsWithoutRunner = ["lint": 7002, "test": 7001]
    }

    #expect(plan([ticket], [sameRun]) == [restart(["lint", "test"])])
    #expect(plan([ticket], [twoRuns]) == [restart(["test"]), restart(["lint"], run: 7002)])
  }

  @Test func restartsEachJobOnlyOncePerCommit() {
    let both = noRunner {
      $0.checks["lint"] = .cancelled
      $0.jobsWithoutRunner = ["lint": 7001, "test": 7001]
    }

    #expect(plan([ticket], [noRunner()], ciRestarts: [restarted(["test"])]) == [])
    // `--failed` would start `lint` a second time.
    #expect(plan([ticket], [both], ciRestarts: [restarted(["lint"])]) == [])
  }

  @Test func aJobCancelledAfterItStartedWaitsForTheOwner() {
    // `--failed` would also start `lint`, which GitHub cancelled at the time limit.
    let mixed = noRunner { $0.checks["lint"] = .cancelled }

    #expect(plan([ticket], [noRunner { $0.jobsWithoutRunner = [:] }]) == [])
    #expect(plan([ticket], [mixed]) == [])
  }

  /// GitHub refuses `--failed` while the run goes on.
  @Test func waitsUntilTheOtherJobEnded() {
    let running = noRunner { $0.checks["lint"] = .pending }
    let unreported = noRunner { $0.checks["lint"] = nil }

    #expect(plan([ticket], [running]) == [])
    #expect(plan([ticket], [unreported]) == [])
    // pear starts it again when the run ends, so nobody has to.
    let snapshot = Snapshot(tickets: [ticket], pullRequests: [running, unreported], truncated: [])
    #expect(snapshot.cancelledJobs(apartFrom: []) == [])
    // So the PR waits for CI and keeps its place, unless pear started the job again already.
    var settings = PearSettings.withoutWorkLimits
    settings.workerCount = 1
    #expect(plan([ticket, readyTicket(2)], [running], settings: settings) == [])
    #expect(
      plan([ticket, readyTicket(2)], [running], ciRestarts: [restarted(["test"])], settings: settings)
        == claim(2, worker: "1")
    )
  }

  @Test func aNewCommitCanRestartAgain() {
    #expect(
      plan([ticket], [noRunner()], ciRestarts: [restarted(["test"], sha: "zzz")]) == [restart(["test"])]
    )
  }

  /// The shepherd repairs `lint` and pushes, and the push starts CI again.
  @Test func aFailedJobStartsNoRestart() {
    #expect(
      plan([ticket], [noRunner { $0.checks["lint"] = .failure }]) == [
        .start(request(.shepherd, "shepherd", sha: "aaa"))
      ]
    )
  }

  /// CI does not need the worktree.
  @Test func restartsWhileAWorkerRuns() {
    let critic = run(request(.critic, "critic", sha: "aaa"), .live)

    #expect(plan([ticket], [noRunner()], runs: [critic], now: minute(2)) == [restart(["test"])])
  }

  @Test(arguments: ["needs:brian", "pear:stuck"])
  func restartsNothingWhileTheTicketWaits(label: String) {
    var waiting = ticket
    waiting.labels.insert(label)

    #expect(plan([waiting], [noRunner()]) == [])
  }

  /// Without auto-merge, the PR gives its place away to wait for a cancelled job. The restart
  /// keeps it, because CI runs again.
  @Test func aRestartedJobKeepsThePlace() {
    var settings = PearSettings.withoutWorkLimits
    settings.workerCount = 1
    let restartable = noRunner { $0.autoMergeIsOn = false }
    let waiting = noRunner {
      $0.autoMergeIsOn = false
      $0.jobsWithoutRunner = [:]
    }

    #expect(
      plan([ticket, readyTicket(2)], [restartable], settings: settings) == [
        restart(["test"]), .turnOnAutoMerge(pullRequest: 100, sha: "aaa"),
      ]
    )
    #expect(
      plan([ticket, readyTicket(2)], [waiting], settings: settings)
        == [.turnOnAutoMerge(pullRequest: 100, sha: "aaa")] + claim(2, worker: "1")
    )
  }
}
