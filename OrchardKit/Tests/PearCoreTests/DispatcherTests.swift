import Foundation
import Testing

@testable import PearCore

/// pear turns on auto-merge as soon as the PR reviewer passed the head commit and no thread is
/// open. GitHub then waits for the required checks, the resolved conversations and the owner.
/// A PR that only waits, for CI, for Copilot or for the owner, holds no place. pear also counts
/// an answer of the owner on the PR.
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

  // MARK: The critic's verdict

  @Test func theCriticPostsNothingAndEndsWithItsVerdict() {
    let critic = request(.critic, "critic", sha: "aaa")

    #expect(critic.prompt.hasPrefix("Review PR #100 at commit aaa. "))
    #expect(
      critic.prompt.contains("Post nothing on GitHub: no comment, no review, no status and no auto-merge.")
    )
    #expect(critic.prompt.contains("End your last message with the block `pear-verdict`"))
    #expect(!critic.prompt.contains("gh "))
  }

  /// pear sets the status and turns on auto-merge in the same tick, and starts no second critic.
  @Test func pearPublishesAPassAndTurnsOnAutoMerge() {
    let critic = endedCritic(.accepted(passingVerdict()))

    #expect(
      plan([ticket], [unreviewedPullRequest()], runs: [critic]) == [
        .publishVerdict(passingVerdict(), run: "run", pullRequest: 100, sha: "aaa"),
        .finishRun(id: "run", .finished),
        .turnOnAutoMerge(pullRequest: 100, sha: "aaa"),
      ]
    )
  }

  /// The findings become open threads, so the shepherd answers them in the same tick.
  @Test func pearPublishesAFailureAndStartsTheShepherd() {
    let critic = endedCritic(.accepted(failingVerdict()))

    #expect(
      plan([ticket], [unreviewedPullRequest()], runs: [critic]) == [
        .publishVerdict(failingVerdict(), run: "run", pullRequest: 100, sha: "aaa"),
        .finishRun(id: "run", .finished),
        .start(request(.shepherd, "shepherd", sha: "aaa")),
      ]
    )
  }

  /// The round that pear publishes counts at once, so a fourth failure asks Brian, and starts no
  /// shepherd first.
  @Test func thePublishedRoundCountsForTheLimitOfRounds() {
    let threeRounds = unreviewedPullRequest {
      $0.history =
        (1...3).map { PullRequest.CommitResult(sha: "sha\($0)", prReview: status(.failure)) }
        + [PullRequest.CommitResult(sha: "aaa")]
    }

    #expect(
      plan([ticket], [threeRounds], runs: [endedCritic(.accepted(failingVerdict()))]) == [
        .publishVerdict(failingVerdict(), run: "run", pullRequest: 100, sha: "aaa"),
        .finishRun(id: "run", .finished),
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

  /// A pass with a [style] finding leaves a thread open, so no auto-merge yet.
  @Test func aPassWithAStyleFindingWaitsForTheShepherd() {
    var verdict = failingVerdict()
    verdict.state = .success
    verdict.findings.removeFirst()

    #expect(
      plan([ticket], [unreviewedPullRequest()], runs: [endedCritic(.accepted(verdict))]) == [
        .publishVerdict(verdict, run: "run", pullRequest: 100, sha: "aaa"),
        .finishRun(id: "run", .finished),
        .start(request(.shepherd, "shepherd", sha: "aaa")),
      ]
    )
  }

  /// A tick that posted the review, and then failed on the status, sets the status again. The
  /// snapshot already has the threads of the review.
  @Test func aPostedReviewIsNotCountedTwice() {
    let critic = endedCritic(.accepted(passingVerdict()), reviewIsPosted: true)

    #expect(
      plan([ticket], [unreviewedPullRequest()], runs: [critic]) == [
        .publishVerdict(passingVerdict(), run: "run", pullRequest: 100, sha: "aaa"),
        .finishRun(id: "run", .finished),
        .turnOnAutoMerge(pullRequest: 100, sha: "aaa"),
      ]
    )
  }

  /// A verdict that fails the check counts as no verdict, and sets no status.
  @Test(arguments: [
    VerdictCheck.rejected(problems: ["Line 9 of a.swift is not in the diff of commit aaa."]), nil,
  ])
  func withoutAGoodVerdictTheCriticRunsAgain(verdict: VerdictCheck?) {
    #expect(
      plan([ticket], [unreviewedPullRequest()], runs: [endedCritic(verdict)]) == [
        .finishRun(id: "run", .unfinished),
        .start(request(.critic, "critic", sha: "aaa")),
      ]
    )
  }

  @Test func aSecondCriticWithoutAGoodVerdictMakesTheTicketStuck() {
    var earlier = run(
      request(.critic, "critic", sha: "aaa"),
      .judged(.unfinished),
      id: "earlier",
      startedAt: minute(0)
    )
    earlier.logTail = "pear: The last message of the critic has no block `pear-verdict`."
    let actions = plan(
      [ticket],
      [unreviewedPullRequest()],
      runs: [earlier, endedCritic(.rejected(problems: ["The summary is empty."]))]
    )

    #expect(actions.first == .finishRun(id: "run", .unfinished))
    #expect(actions.contains(.addLabel("pear:stuck", to: 1)))
    #expect(!actions.contains { if case .publishVerdict = $0 { true } else { false } })
  }

  /// Until the tick can read the diff, nothing happens to the PR.
  @Test func aVerdictThatPearCouldNotCheckWaits() {
    #expect(plan([ticket], [unreviewedPullRequest()], runs: [endedCritic(.unread)]) == [])
  }

  /// A push came in, so the verdict is about an older commit, and pear posts nothing.
  @Test func aVerdictOnAnOlderCommitIsNotPublished() {
    let pushed = unreviewedPullRequest { $0.headSHA = "bbb" }

    #expect(
      plan([ticket], [pushed], runs: [endedCritic(.accepted(failingVerdict()))]) == [
        .finishRun(id: "run", .finished),
        .start(WorkerRequest(role: .critic, worker: "critic", ticket: 1, pullRequest: 100, headSHA: "bbb")),
      ]
    )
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
    // So the PR waits for CI. A wait holds no place, so ticket 2 starts.
    var settings = PearSettings.withoutWorkLimits
    settings.workerCount = 1
    #expect(plan([ticket, readyTicket(2)], [running], settings: settings) == claim(2, worker: "1"))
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

  /// While CI runs again, the PR only waits, so it holds no place and ticket 2 starts.
  @Test func aRestartedJobHoldsNoPlace() {
    var settings = PearSettings.withoutWorkLimits
    settings.workerCount = 1
    let restartable = noRunner { $0.autoMergeIsOn = false }

    #expect(
      plan([ticket, readyTicket(2)], [restartable], settings: settings)
        == [restart(["test"]), .turnOnAutoMerge(pullRequest: 100, sha: "aaa")] + claim(2, worker: "1")
    )
  }

  // MARK: The owner's approval

  /// Everything passed and auto-merge is on, so GitHub waits only for the owner's approval.
  private func green(_ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
    reviewedPullRequest {
      $0.autoMergeIsOn = true
      change(&$0)
    }
  }

  private func review(
    by author: String? = "brianpartridge",
    _ state: PullRequest.LatestReview.State? = .approved,
    of sha: String? = "aaa"
  ) -> PullRequest.LatestReview {
    PullRequest.LatestReview(author: author, state: state, sha: sha)
  }

  /// One place, and the Ready ticket 2, which takes it when the PR gives it away.
  private func planWithOnePlace(_ pullRequest: PullRequest) -> [Action] {
    var settings = PearSettings.withoutWorkLimits
    settings.workerCount = 1
    return plan([ticket, readyTicket(2)], [pullRequest], settings: settings)
  }

  @Test func waitsForTheOwnerBeforeTheApproval() {
    let snapshot = Snapshot(tickets: [ticket], pullRequests: [green()], truncated: [])

    #expect(planWithOnePlace(green()) == claim(2, worker: "1"))
    #expect(snapshot.summary().hasSuffix("PR #100 waits for your approval"))
  }

  /// GitHub merges it now, so `pear status` says nothing about it. It needs no worker, so it
  /// holds no place.
  @Test func holdsNoPlaceAfterTheApprovalOfTheOwner() {
    let approved = green { $0.latestReviews = [review(by: "copilot-pull-request-reviewer[bot]"), review()] }
    let snapshot = Snapshot(tickets: [ticket], pullRequests: [approved], truncated: [])

    #expect(planWithOnePlace(approved) == claim(2, worker: "1"))
    #expect(!snapshot.summary().contains("approval"))
  }

  /// pear turns on auto-merge with no worker, as it does before the approval.
  @Test func turnsOnAutoMergeAfterTheApprovalOfTheOwner() {
    let approved = reviewedPullRequest { $0.latestReviews = [review()] }

    #expect(plan([ticket], [approved]) == [.turnOnAutoMerge(pullRequest: 100, sha: "aaa")])
  }

  /// A push came after the approval. GitHub dismisses it too, because the ruleset says so.
  @Test func anApprovalOfAnOlderCommitDoesNotCount() {
    #expect(planWithOnePlace(green { $0.latestReviews = [review(of: "zzz")] }) == claim(2, worker: "1"))
    #expect(planWithOnePlace(green { $0.latestReviews = [review(of: nil)] }) == claim(2, worker: "1"))
  }

  @Test(arguments: ["someone", "pear-robot", "copilot-pull-request-reviewer[bot]", "brianpartridge[bot]"])
  func anApprovalByAnotherLoginDoesNotCount(login: String) {
    #expect(planWithOnePlace(green { $0.latestReviews = [review(by: login)] }) == claim(2, worker: "1"))
  }

  @Test(
    arguments: [.changesRequested, .commented, .dismissed, .pending, nil] as [PullRequest.LatestReview.State?]
  )
  func onlyAnApprovalCounts(state: PullRequest.LatestReview.State?) {
    #expect(planWithOnePlace(green { $0.latestReviews = [review(state)] }) == claim(2, worker: "1"))
  }

  // MARK: A PR that only waits

  /// One worker, three open tickets, and Copilot as the PR reviewer.
  private func planWithOneWorker(
    _ tickets: [Ticket],
    _ pullRequests: [PullRequest],
    runs: [Run] = [],
    requests: [CopilotRequest] = [],
    now: Date = minute(10)
  ) -> [Action] {
    var settings = PearSettings.running
    settings.prReviewer = .copilot
    return Dispatcher.plan(
      snapshot: Snapshot(tickets: tickets, pullRequests: pullRequests, truncated: []),
      runs: runs,
      copilotRequests: requests,
      now: now,
      settings: settings
    )
  }

  /// The PR reviewer passed it and auto-merge is on, so only CI is left.
  private func waitingForCI(_ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
    reviewedPullRequest {
      $0.autoMergeIsOn = true
      $0.checks["test"] = .pending
      change(&$0)
    }
  }

  /// pear asked Copilot to review `aaa` at minute 1, and Copilot did not review it yet.
  private func waitingForCopilot() -> PullRequest {
    unreviewedPullRequest { $0.copilotReviews = [] }
  }

  /// Ticket 2, started while PR 100 waited, has its own PR, which waits for CI too.
  private let secondTicket = claimedTicket(2) { $0.status = .inReview }
  private let secondPullRequest = reviewedPullRequest {
    $0.number = 102
    $0.closingIssues = [2]
    $0.headBranch = "pear/2-a-ticket"
    $0.autoMergeIsOn = true
    $0.checks["test"] = .pending
  }

  /// The implementer of ticket 2 runs.
  private let secondImplementer = run(request(.implementer, "1", ticket: 2), .live)

  @Test func aReadyTicketStartsWhileAPRWaitsForCI() {
    #expect(planWithOneWorker([ticket, readyTicket(2)], [waitingForCI()]) == claim(2, worker: "1"))
  }

  /// pear starts no critic while Copilot has the commit, so the PR needs no worker.
  @Test func aReadyTicketStartsWhileAPRWaitsForCopilot() {
    #expect(
      planWithOneWorker([ticket, readyTicket(2)], [waitingForCopilot()], requests: [copilotRequest()])
        == claim(2, worker: "1")
    )
  }

  /// Ticket 3 has the highest priority, but it is new. The PR of ticket 1 waited, and now needs a
  /// worker: first while the implementer of ticket 2 runs, then after it ended.
  @Test func aWaitingPRGetsTheNextFreePlaceBeforeANewTicket() {
    let urgent = readyTicket(3) { $0.priority = .p0 }
    let failed = waitingForCI { $0.checks["test"] = .failure }
    let copilotIsLate = minute(40)
    let critic = [
      Action.explainCopilotFallback(
        "Copilot did not review commit aaa within 30 minutes. The Claude critic reviews it instead.",
        pullRequest: 100,
        sha: "aaa"
      ),
      .start(request(.critic, "critic", sha: "aaa")),
    ]

    #expect(
      planWithOneWorker([ticket, claimedTicket(2), urgent], [failed], runs: [secondImplementer]) == []
    )
    #expect(
      planWithOneWorker([ticket, secondTicket, urgent], [failed, secondPullRequest]) == [
        .start(request(.shepherd, "shepherd", sha: "aaa"))
      ]
    )
    #expect(
      planWithOneWorker(
        [ticket, secondTicket, urgent],
        [waitingForCopilot(), secondPullRequest],
        requests: [copilotRequest()],
        now: copilotIsLate
      ) == critic
    )
  }

  @Test func noSecondWorkerStartsWhileOneRuns() {
    let tickets = [ticket, claimedTicket(2), readyTicket(3)]

    #expect(planWithOneWorker(tickets, [waitingForCI()], runs: [secondImplementer]) == [])
    #expect(
      planWithOneWorker(
        tickets,
        [waitingForCopilot()],
        runs: [secondImplementer],
        requests: [copilotRequest()]
      )
        == []
    )
    // Asking Copilot needs no worker, so it does not wait for a place.
    #expect(
      planWithOneWorker(tickets, [unreviewedPullRequest()], runs: [secondImplementer]) == [
        .requestCopilotReview(pullRequest: 100, sha: "aaa")
      ]
    )
    #expect(
      planWithOneWorker([ticket, readyTicket(2), readyTicket(3)], [waitingForCI()]) == claim(2, worker: "1")
    )
  }

  /// The waiting ticket 1 still uses its module, so only ticket 3 can start.
  @Test func aTicketWithASharedModuleStillWaits() {
    let waiting = claimedTicket(1) {
      $0.status = .inReview
      $0.body.sections[.modules] = "Shell"
    }
    let sameModule = readyTicket(2) { $0.body.sections[.modules] = "shell" }

    #expect(planWithOneWorker([waiting, sameModule], [waitingForCI()]) == [])
    #expect(
      planWithOneWorker([waiting, sameModule, readyTicket(3)], [waitingForCI()]) == claim(3, worker: "1")
    )
  }

  // MARK: An answer on the PR

  /// A PR with a question since minute 2: pear-robot commented, and added `needs:brian`.
  private func asking(_ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
    reviewedPullRequest {
      $0.labels = ["needs:brian"]
      $0.labelEvents = [
        PullRequest.LabelEvent(kind: .added, label: "needs:brian", actor: "pear-robot", createdAt: minute(2))
      ]
      $0.comments = [Ticket.Comment(author: "pear-robot", createdAt: minute(2), body: "Fix it?")]
      change(&$0)
    }
  }

  private func comment(by author: String, at minutes: Int) -> Ticket.Comment {
    Ticket.Comment(author: author, createdAt: minute(minutes), body: "Yes, fix it.")
  }

  /// The PR goes on in the tick that removes the label. It was reviewed, so it gets auto-merge.
  private let autoMerge = Action.turnOnAutoMerge(pullRequest: 100, sha: "aaa")

  @Test func anAnswerOnThePRRemovesTheLabel() {
    let answered = asking { $0.comments.append(comment(by: "brianpartridge", at: 3)) }
    var waiting = ticket
    waiting.labels.insert("needs:brian")

    #expect(plan([ticket], [answered]) == [.removeLabel("needs:brian", from: 100), autoMerge])
    #expect(
      plan([waiting], [answered]) == [
        .removeLabel("needs:brian", from: 1), .removeLabel("needs:brian", from: 100), autoMerge,
      ]
    )
  }

  @Test func anAnswerWaitsForAnotherTicketOfThePR() {
    let answered = asking {
      $0.comments.append(comment(by: "brianpartridge", at: 3))
      $0.closingIssues = [1, 2]
    }
    // pear-robot asked on ticket 2 after the answer.
    let other = claimedTicket(2) {
      $0.status = .inReview
      $0.labels.insert("needs:brian")
      $0.comments = [comment(by: "pear-robot", at: 4)]
    }

    #expect(plan([ticket, other], [answered]) == [.removeLabel("needs:brian", from: 100)])
  }

  /// One answer on the PR answers both of its tickets. The PR needs the shepherd, so it keeps
  /// the only place, and the Ready ticket 3 waits.
  @Test func oneAnswerFreesEachTicketOfThePR() {
    let answered = asking {
      $0.comments.append(comment(by: "brianpartridge", at: 3))
      $0.closingIssues = [1, 2]
      $0.checks["lint"] = .failure
    }
    var waiting = ticket
    waiting.labels.insert("needs:brian")
    let other = claimedTicket(2) {
      $0.status = .inReview
      $0.labels.insert("needs:brian")
    }
    var settings = PearSettings.running
    settings.workerCount = 1
    let shepherd = WorkerRequest(
      role: .shepherd,
      worker: "shepherd",
      ticket: 1,
      pullRequest: 100,
      headSHA: "aaa"
    )

    #expect(
      plan([waiting, other, readyTicket(3)], [answered], settings: settings) == [
        .removeLabel("needs:brian", from: 1), .removeLabel("needs:brian", from: 100),
        .removeLabel("needs:brian", from: 2), .start(shepherd),
      ]
    )
  }

  /// The PR gets auto-merge and starts no worker, so ticket 2 finds the same answer in its turn.
  @Test func eachLabelComesOffOnceInAPlan() {
    let answered = asking {
      $0.comments.append(comment(by: "brianpartridge", at: 3))
      $0.closingIssues = [1, 2]
    }
    var waiting = ticket
    waiting.labels.insert("needs:brian")
    let other = claimedTicket(2) {
      $0.status = .inReview
      $0.labels.insert("needs:brian")
    }

    #expect(
      plan([waiting, other], [answered]) == [
        .removeLabel("needs:brian", from: 1), .removeLabel("needs:brian", from: 100),
        .removeLabel("needs:brian", from: 2), autoMerge,
      ]
    )
  }

  @Test func anAnswerOnThePROlderThanTheQuestionDoesNotCount() {
    let beforeTheLabel = asking {
      $0.comments = [comment(by: "brianpartridge", at: 1)]
    }
    // pear-robot asked again on the PR at minute 4.
    let beforeTheComment = asking {
      $0.comments += [comment(by: "brianpartridge", at: 3), comment(by: "pear-robot", at: 4)]
    }
    var onTheTicket = ticket
    onTheTicket.comments = [comment(by: "pear-robot", at: 4)]
    let beforeTheTicket = asking { $0.comments.append(comment(by: "brianpartridge", at: 3)) }

    #expect(plan([ticket], [beforeTheLabel]) == [])
    #expect(plan([ticket], [beforeTheComment]) == [])
    #expect(plan([onTheTicket], [beforeTheTicket]) == [])
  }

  @Test func aReviewByTheOwnerOnThePRIsAnAnswer() {
    let reviewed = asking {
      $0.reviews = [PullRequest.Review(author: "brianpartridge", submittedAt: minute(3))]
    }
    let early = asking { $0.reviews = [PullRequest.Review(author: "brianpartridge", submittedAt: minute(1))] }

    #expect(plan([ticket], [reviewed]) == [.removeLabel("needs:brian", from: 100), autoMerge])
    #expect(plan([ticket], [early]) == [])
  }

  @Test func aCommentByAnotherLoginOnThePRIsNoAnswer() {
    let commented = asking { $0.comments.append(comment(by: "someone", at: 3)) }
    let reviewed = asking { $0.reviews = [PullRequest.Review(author: "someone", submittedAt: minute(3))] }

    #expect(plan([ticket], [commented]) == [])
    #expect(plan([ticket], [reviewed]) == [])
  }

  /// The question on the ticket is older than the 50 newest comments of the PR.
  @Test func anAnswerOnThePRCountsWhenItsCommentsAreCutOff() {
    var waiting = ticket
    waiting.labels.insert("needs:brian")
    let answered = reviewedPullRequest {
      $0.comments = [comment(by: "someone", at: 2), comment(by: "brianpartridge", at: 3)]
    }
    let cutOff = Snapshot.Truncation(list: .comments, number: 100)

    #expect(
      plan([waiting], [answered], truncated: [cutOff]) == [.removeLabel("needs:brian", from: 1), autoMerge]
    )
    #expect(plan([waiting], [answered]) == [])
  }

  /// The question on the ticket is older than its 50 newest comments, but it can be newer than
  /// a review of the owner on the PR.
  @Test func anOldReviewIsNoAnswerToACutOffQuestion() {
    var waiting = ticket
    waiting.labels.insert("needs:brian")
    waiting.comments = [comment(by: "someone", at: 2), comment(by: "someone", at: 3)]
    let reviewed = reviewedPullRequest {
      $0.reviews = [PullRequest.Review(author: "brianpartridge", submittedAt: minute(1))]
    }
    let cutOff = Snapshot.Truncation(list: .comments, number: 1)
    // An older comment of pear-robot on the PR does not make the review newer than the question.
    let remarked = reviewedPullRequest {
      $0.comments = [comment(by: "pear-robot", at: 0)]
      $0.reviews = [PullRequest.Review(author: "brianpartridge", submittedAt: minute(1))]
    }

    #expect(plan([waiting], [reviewed], truncated: [cutOff]) == [])
    #expect(plan([waiting], [remarked], truncated: [cutOff]) == [])
  }

  /// A question on the PR can hide behind its 50 newest comments. A review of the owner older
  /// than all of them is no answer, even when it is newer than the question on the ticket.
  @Test func anOldReviewIsNoAnswerToAQuestionCutOffFromThePR() {
    var waiting = ticket
    waiting.labels.insert("needs:brian")
    waiting.comments = [comment(by: "pear-robot", at: 0)]
    let reviewed = reviewedPullRequest {
      $0.comments = [comment(by: "someone", at: 2), comment(by: "someone", at: 3)]
      $0.reviews = [PullRequest.Review(author: "brianpartridge", submittedAt: minute(1))]
    }
    let cutOff = Snapshot.Truncation(list: .comments, number: 100)

    #expect(plan([waiting], [reviewed], truncated: [cutOff]) == [])
    #expect(plan([waiting], [reviewed]) == [.removeLabel("needs:brian", from: 1), autoMerge])
  }

  // MARK: The sign of the planner

  private let planner = WorkerRequest(role: .planner, worker: "plan", ticket: 70, document: .plan)

  /// The merged plan PR 70, with these comments.
  private func planMerge(_ comments: [Ticket.Comment] = []) -> Snapshot {
    var snapshot = Snapshot(tickets: [], pullRequests: [], truncated: [])
    snapshot.mergedDocuments = [MergedDocument(number: 70, kind: .plan, labels: [], comments: comments)]
    return snapshot
  }

  /// pear does not read the exit code of `claude`: an exit without an error can come after half
  /// of the work, and an error can come after the sign.
  private var endedPlanner: Run {
    var ended = run(planner, .ended)
    ended.endedAt = minute(5)
    return ended
  }

  private let sign = Ticket.Comment(
    author: "pear-robot",
    createdAt: minute(4),
    body: "Filed the epic #80 and the tickets #81 and #82.\n\npear:planned"
  )

  @Test func aPlannerRunWithoutItsSignIsUnfinished() {
    let robotWithoutSign = Ticket.Comment(author: "pear-robot", createdAt: minute(4), body: "Filed #81.")
    // Only pear-robot can leave the sign.
    let stranger = Ticket.Comment(author: "someone", createdAt: minute(4), body: "pear:planned")

    for comments in [[], [robotWithoutSign], [stranger]] {
      #expect(
        Dispatcher.plan(
          snapshot: planMerge(comments),
          runs: [endedPlanner],
          now: minute(10),
          settings: .withoutWorkLimits
        ) == [.finishRun(id: "run", .unfinished), .start(planner)]
      )
    }
  }

  @Test func aPlannerRunWithItsSignIsFinished() {
    #expect(
      Dispatcher.plan(
        snapshot: planMerge([sign]),
        runs: [endedPlanner],
        now: minute(10),
        settings: .withoutWorkLimits
      ) == [.finishRun(id: "run", .finished)]
    )
  }

  /// Also when this Mac has no finished run for the merge, such as after an unfinished run
  /// whose sign GitHub showed late.
  @Test func thePlannerDoesNotStartAgainAfterItsSign() {
    let unfinished = run(planner, .judged(.unfinished))

    for runs in [[], [unfinished]] {
      #expect(
        Dispatcher.plan(
          snapshot: planMerge([sign]),
          runs: runs,
          now: minute(10),
          settings: .withoutWorkLimits
        )
          == []
      )
    }
  }
}
