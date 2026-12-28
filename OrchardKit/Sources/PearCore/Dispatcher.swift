import Foundation

/// Decides what pear does next. It has no input or output.
///
/// The rules are in plan 0000, under "pear: what runs next".
public enum Dispatcher {
  /// - Parameters:
  ///   - runs: Every run on this Mac, also the ones that ended.
  ///   - copilotRequests: What pear asked of Copilot, from `state/pr-reviews.jsonl`.
  ///   - prBuilds: The PR Builds that pear started, from `state/pr-builds.jsonl`, with their
  ///     builds on TestFlight.
  ///   - questionSessions: The question sessions that pear opened, from
  ///     `state/question-sessions.jsonl`, with whether each open one still runs.
  ///   - now: The time of the tick, for the limits of a live worker and the wait for Copilot.
  ///   - canStart: When this is false, the plan starts no worker. Everything else goes on.
  ///   - settings: The owner's settings. Nothing when pear cannot use the file: then the plan is
  ///     the one of mode `stop`.
  public static func plan(
    snapshot: Snapshot,
    runs: [Run],
    copilotRequests: [CopilotRequest] = [],
    prBuilds: [PRBuild] = [],
    questionSessions: [QuestionSession] = [],
    now: Date,
    canStart: Bool = true,
    settings: PearSettings?,
    config: PearConfig = PearConfig()
  ) -> [Action] {
    var planner = Planner(
      snapshot: snapshot,
      runs: runs,
      copilotRequests: copilotRequests,
      prBuilds: prBuilds,
      questionSessions: questionSessions,
      now: now,
      canStart: canStart,
      settings: settings,
      config: config
    )
    planner.stopRuns()
    planner.judgeEndedRuns()
    // After the judgement, and before any start: a retry may start only when the work is safe.
    planner.salvageStoppedRuns()
    // In `pause` and `stop`, pear takes no ticket and starts no worker, and the work on GitHub
    // waits. It only looks after the runs on this Mac.
    guard let settings, settings.mode == .run else {
      // A session is a run too, so `stop` stops it. In `pause` it goes on, as a worker does.
      if settings?.mode != .pause { planner.endQuestionSessions() }
      return planner.actions
    }
    planner.restartJobsWithoutRunner()
    planner.continueRunningTickets(settings)
    planner.passApprovedSpecsAndPlans()
    planner.endSessionsOfClosedTickets()
    planner.startReadyTickets(settings)
    planner.freeDesignedTickets()
    planner.continueEarlyStages()
    planner.continuePRBuilds()
    return planner.actions
  }
}

private struct Planner {
  /// A verdict that this plan posts changes its PR here, so that the later steps see it.
  var snapshot: Snapshot
  let copilotRequests: [CopilotRequest]
  let prBuilds: [PRBuild]
  let questionSessions: [QuestionSession]
  let now: Date
  let canStart: Bool
  /// Nothing when pear cannot use the file of the settings.
  let settings: PearSettings?
  let config: PearConfig
  var runs: [Run]
  /// The tickets with work that pear could not save. Nothing starts for them.
  var blocked: Set<Int> = []
  /// The workers that live now, and the ones that this plan starts.
  var live: [WorkerRequest]
  var actions: [Action] = []
  /// The tickets that hold a place: a live worker, a worker that this plan starts, or a ready
  /// ticket that this plan claims, each by the number of its PR if it has one.
  var working: Set<Int>
  /// The ready tickets that this plan claims.
  var claimed: Set<Int> = []
  /// The PRs that this plan has looked at. One PR can close two tickets.
  var handled: Set<Int> = []
  /// The runs whose question this plan looked at, because each ticket of a PR sees the same run.
  var askedRuns: Set<String> = []
  /// Whether each session that this plan looked at is over, by the run that asked.
  var sessionEnds: [String: Bool] = [:]

  /// Highest priority first, then oldest.
  let tickets: [Ticket]
  /// The tickets and PRs with a cut-off list that the rules read. pear leaves them alone.
  let incomplete: Set<Int>
  /// When this is false, GitHub can have a running ticket or a PR that is not in
  /// the snapshot. Then only a ticket with a PR goes on.
  let showsEveryItem: Bool

  init(
    snapshot: Snapshot,
    runs: [Run],
    copilotRequests: [CopilotRequest],
    prBuilds: [PRBuild],
    questionSessions: [QuestionSession],
    now: Date,
    canStart: Bool,
    settings: PearSettings?,
    config: PearConfig
  ) {
    self.snapshot = snapshot
    self.copilotRequests = copilotRequests
    self.prBuilds = prBuilds
    self.questionSessions = questionSessions
    self.now = now
    self.canStart = canStart
    self.settings = settings
    self.runs = runs
    self.config = config
    live = runs.filter { $0.state == .live }.map(\.request)
    working = Set(live.filter(\.role.worksOnTickets).map { $0.pullRequest ?? $0.ticket })
    tickets = snapshot.tickets.sorted(by: Ticket.dispatchOrder)
    let known = Set(snapshot.tickets.map(\.number) + snapshot.pullRequests.map(\.number))
    incomplete = Set(
      snapshot.truncated
        // A cut-off list of reviews can hide only an approval. Then the PR waits for the owner.
        .filter { ![.epicLabels, .labelEvents, .comments, .latestReviews].contains($0.list) }
        .compactMap(\.number)
    )
    let workerPRs = Set(snapshot.pullRequests.filter { $0.isFromWorker(config) }.map(\.number))
    showsEveryItem = snapshot.truncated.allSatisfy { truncation in
      guard let number = truncation.number, known.contains(number) else { return false }
      return truncation.list != .closingIssues || !workerPRs.contains(number)
    }
  }

  // MARK: Runs

  /// Stops each live worker in mode `stop`, also when pear cannot use the settings. In the other
  /// modes, it stops a live worker that is silent or runs too long. One that did not stop by the
  /// next tick gets SIGKILL. The failed run then counts for the retry limit, so it starts once more.
  mutating func stopRuns() {
    for run in runs where run.state == .live {
      let lastSign = max(run.startedAt, run.lastActivity ?? .distantPast)
      if run.stoppedAt != nil {
        actions.append(.killRun(id: run.id))
      } else if let settings, settings.mode != .stop {
        if now.timeIntervalSince(run.startedAt) >= settings.runLimit {
          actions.append(.stopRun(id: run.id, .tooLong))
        } else if now.timeIntervalSince(lastSign) >= settings.silenceLimit {
          actions.append(.stopRun(id: run.id, .silent))
        }
      } else {
        actions.append(.stopRun(id: run.id, .stopMode))
      }
    }
  }

  /// Saves the work of each stopped worker that ended. When that fails, the ticket is stuck,
  /// because a retry would start without the work.
  ///
  /// Only the implementer and the shepherd make work. A review worktree holds the PR head,
  /// which GitHub has already, and the next review prepares it again.
  mutating func salvageStoppedRuns() {
    for run in runs where run.state != .live && run.stoppedAt != nil && run.request.role.makesWork {
      guard let salvage = run.salvage else {
        actions.append(.salvageRun(id: run.id))
        continue
      }
      guard salvage.failed, let ticket = tickets.first(where: { $0.number == run.request.ticket }) else {
        continue
      }
      let pullRequest = pullRequest(for: ticket)
      // Brian can save the work by hand. Then his comment frees the ticket.
      guard lastWordOfBrian(ticket, pullRequest) < salvage.at,
        blocked.insert(ticket.number).inserted, !has(Label.stuck, ticket, pullRequest)
      else { continue }
      markStuck(ticket, salvageComment(run))
    }
  }

  mutating func judgeEndedRuns() {
    for index in runs.indices where runs[index].state == .ended {
      guard let outcome = outcome(of: runs[index]), !mayBeLate(outcome, runs[index]) else { continue }
      runs[index].state = .judged(outcome)
      // Before `finishRun`, as the label below.
      if outcome == .finished { publishVerdict(of: runs[index]) }
      // Before `finishRun`: if this fails, the next tick judges the run again.
      if runs[index].usedFallbackModel,
        let pullRequest = snapshot.pullRequests.first(where: { $0.number == runs[index].request.pullRequest }
        ),
        !pullRequest.labels.contains(Label.modelFallback)
      {
        actions.append(.addLabel(Label.modelFallback, to: pullRequest.number))
      }
      actions.append(.finishRun(id: runs[index].id, outcome))
    }
  }

  /// A tick can start seconds after a worker ends, and GitHub can show its last push or label
  /// later. Then a run that did its job looks unfinished, so a later tick judges it before it
  /// counts against a limit. The wait counts from the time the tick read GitHub, not from the
  /// plan, which can be much later.
  func mayBeLate(_ outcome: Run.Outcome, _ run: Run) -> Bool {
    guard outcome == .unfinished, let endedAt = run.endedAt else { return false }
    return (snapshot.readAt ?? now).timeIntervalSince(endedAt) < config.gitHubDelay
  }

  /// Nothing when the snapshot does not show enough to judge the run.
  func outcome(of run: Run) -> Run.Outcome? {
    guard run.request.role.worksOnTickets else { return earlyOutcome(of: run) }
    guard let ticket = tickets.first(where: { $0.number == run.request.ticket }) else {
      // The ticket closed, so nobody waits for this run.
      return showsEveryItem ? .finished : nil
    }
    let pullRequest = pullRequest(for: ticket)
    guard isComplete(ticket, pullRequest) else { return nil }
    if has(Label.needsBrian, ticket, pullRequest) { return .askedBrian }
    guard let pullRequest else {
      guard showsEveryItem else { return nil }
      // An implementer has to open a PR. For every other role, the PR closed.
      guard run.request.role == .implementer else { return .finished }
      return run.hitUsageLimit ? .hitUsageLimit : .unfinished
    }
    // The tick reads the diff again, and nothing starts for the PR until then.
    if run.request.role == .critic, run.verdict == .unread, run.request.headSHA == pullRequest.headSHA {
      return nil
    }
    if didItsJob(run, pullRequest) { return .finished }
    return run.hitUsageLimit ? .hitUsageLimit : .unfinished
  }

  /// Posts the findings of a critic that did its job, and sets `pear/pr-review` on the commit that
  /// it reviewed. The PR in the snapshot gets the status and the threads, so that this plan goes on
  /// from there: auto-merge after a pass, the shepherd after a failure, and no second critic.
  mutating func publishVerdict(of run: Run) {
    guard run.request.role == .critic, case .accepted(let verdict) = run.verdict,
      let sha = run.request.headSHA,
      let index = snapshot.pullRequests.firstIndex(where: {
        $0.number == run.request.pullRequest && $0.headSHA == sha
      })
    else { return }
    actions.append(
      .publishVerdict(verdict, run: run.id, pullRequest: snapshot.pullRequests[index].number, sha: sha)
    )
    let state: CheckState = verdict.state == .success ? .success : .failure
    let status = PullRequest.CommitStatus(state: state, createdAt: now)
    snapshot.pullRequests[index].statuses[Status.prReview] = status
    // The round counts at once, for the limit of review rounds in this plan.
    if let entry = snapshot.pullRequests[index].history.lastIndex(where: { $0.sha == sha }) {
      snapshot.pullRequests[index].history[entry].prReview = status
    } else {
      snapshot.pullRequests[index].history.append(PullRequest.CommitResult(sha: sha, prReview: status))
    }
    if !run.reviewIsPosted {
      snapshot.pullRequests[index].openThreadCount += verdict.findings.count
      snapshot.pullRequests[index].openBugThreadCount += verdict.findings.count { !$0.tag.isMinor }
    }
  }

  func didItsJob(_ run: Run, _ pullRequest: PullRequest) -> Bool {
    switch run.request.role {
    case .implementer:
      return !pullRequest.isDraft
    case .reviewer:
      return true
    case .critic:
      // A push came in, so nobody waits for a review of the older commit.
      guard run.request.headSHA == pullRequest.headSHA else { return true }
      // Only a verdict that pear checked counts. A status on the PR does not, because pear sets it.
      guard case .accepted = run.verdict else { return false }
      return true
    case .shepherd:
      // It pushed, so the PR needs a new review, or nothing is left for a shepherd.
      // Auto-merge proves nothing, because pear or the critic turns it on.
      return run.request.headSHA != pullRequest.headSHA || nextRole(for: pullRequest) != .shepherd
    case .shaper, .planner, .designer:
      return false
    }
  }

  // MARK: Running tickets

  mutating func continueRunningTickets(_ settings: PearSettings) {
    // A ticket with an assignee belongs to that person, also when it is claimed.
    for ticket in tickets where ticket.isRunning && ticket.assignees.isEmpty {
      let pullRequest = pullRequest(for: ticket)
      guard isComplete(ticket, pullRequest), pullRequest != nil || showsEveryItem else { continue }
      updateStatus(ticket, pullRequest)
      if isBusy(ticket, pullRequest) || blocked.contains(ticket.number) { continue }
      // A run that pear could not judge yet can still have done the work.
      if hasUnjudgedRun(ticket, pullRequest) { continue }
      // A question session counts as a run, but takes no place.
      if let session = openSession(ticket, pullRequest), !endsSession(session, ticket, pullRequest, settings)
      {
        continue
      }
      if has(Label.needsBrian, ticket, pullRequest) {
        guard hasAnswer(ticket, pullRequest) else {
          askInTheApp(ticket, pullRequest)
          continue
        }
        removeLabel(Label.needsBrian, ticket, pullRequest)
        // The answered ticket keeps its place, and its work goes on in this tick, unless another
        // ticket of the PR still has an unanswered question. When a removal fails, the tick skips
        // the start too.
        let others = sharing(ticket, pullRequest).filter {
          $0.number != ticket.number && $0.labels.contains(Label.needsBrian)
        }
        guard others.allSatisfy({ hasAnswer($0, pullRequest) }) else { continue }
        for other in others { removeLabel(Label.needsBrian, from: other.number) }
      }
      if has(Label.stuck, ticket, pullRequest) { continue }

      guard let pullRequest else {
        if takePlace(ticket.number, settings) { start(.implementer, ticket, nil) }
        continue
      }
      guard handled.insert(pullRequest.number).inserted else { continue }
      if askForHelp(ticket, pullRequest) { continue }
      // A PR without a role waits: for CI, for the owner, or for GitHub's merge. It needs no
      // worker, so it takes no place, and a ready ticket can start in the meantime. Auto-merge
      // needs no worker either.
      guard let role = nextRole(for: pullRequest) ?? interruptedRole(ticket, pullRequest) else {
        if canTurnOnAutoMerge(pullRequest) { actions.append(turnOnAutoMerge(pullRequest)) }
        continue
      }
      // The running tickets come before the ready ones, so a PR whose wait ended gets the next
      // free place before a new ticket.
      guard role == .critic else {
        if takePlace(pullRequest.number, settings) { start(role, ticket, pullRequest) }
        continue
      }
      switch prReview(of: pullRequest, reviewer: settings.prReviewer) {
      case .critic(let explanation):
        // The explanation waits for the place too, because it comes only with the critic.
        guard takePlace(pullRequest.number, settings) else { continue }
        start(.critic, ticket, pullRequest, first: explanation.map { [$0] } ?? [])
      case .copilot(let steps):
        // A PR that waits for Copilot needs no worker, so it takes no place.
        actions += steps
      }
    }
  }

  enum PRReview {
    /// Start the critic, after the comment that says why Copilot does not review the commit.
    case critic(explanation: Action?)
    /// Copilot reviews the commit. These are the next steps, and none while pear waits.
    case copilot([Action])
  }

  /// Who reviews the head commit, when the table asks for a review. The rules are in
  /// `docs/pear/README.md`, under "The PR reviewer".
  ///
  /// The reviewer of a commit does not change: a request to Copilot keeps the commit with Copilot,
  /// and a verdict of the critic keeps it with the critic. So a new setting applies from the next
  /// commit that has neither.
  func prReview(of pullRequest: PullRequest, reviewer: PearSettings.Reviewer) -> PRReview {
    let sha = pullRequest.headSHA
    guard let request = copilotRequests.last(where: { $0.pullRequest == pullRequest.number && $0.sha == sha })
    else {
      let verdict = pullRequest.statuses[Status.prReview].map { $0.state != .pending } ?? false
      guard reviewer == .copilot, !verdict else { return .critic(explanation: nil) }
      return .copilot([.requestCopilotReview(pullRequest: pullRequest.number, sha: sha)])
    }
    if request.isExplained { return .critic(explanation: nil) }
    if let refusal = request.refusal {
      return .critic(
        explanation: explanation("Copilot cannot review commit \(sha): \(refusal).", pullRequest)
      )
    }
    let isWaiting = now.timeIntervalSince(request.requestedAt) < config.copilotWait
    let retry: [Action] =
      request.isAccepted || !isWaiting
      ? [] : [.requestCopilotReview(pullRequest: pullRequest.number, sha: sha)]
    // Unread reviews prove nothing: neither a review nor the end of the wait without one.
    guard let copilotReviews = pullRequest.copilotReviews else { return .copilot(retry) }
    let reviews = copilotReviews.filter { $0.sha == sha && $0.didReview }
    if !reviews.isEmpty {
      // A review from after the threads came without them, so it would look like a success.
      // The next tick has its threads.
      let threadsReadAt = snapshot.threadsReadAt ?? .distantFuture
      guard reviews.allSatisfy({ $0.submittedAt < threadsReadAt }) else { return .copilot([]) }
      let state: CheckState = pullRequest.openCopilotThreadCount == 0 ? .success : .failure
      guard pullRequest.statuses[Status.prReview]?.state != state else { return .copilot([]) }
      // Auto-merge comes in the same tick as the verdict, with no worker.
      var judged = pullRequest
      judged.statuses[Status.prReview] = PullRequest.CommitStatus(state: state, createdAt: now)
      return .copilot(
        [.setPRReviewStatus(state, pullRequest: pullRequest.number, sha: sha)]
          + (canTurnOnAutoMerge(judged) ? [turnOnAutoMerge(pullRequest)] : [])
      )
    }
    // Copilot answered, so waiting longer brings no review.
    if copilotReviews.contains(where: { $0.sha == sha }) {
      return .critic(
        explanation: explanation(
          "Copilot's review of commit \(sha) does not count: "
            + "it says that Copilot could not review, or it has no overview.",
          pullRequest
        )
      )
    }
    if !isWaiting {
      let minutes = Int(config.copilotWait / 60)
      return .critic(
        explanation: explanation(
          "Copilot did not review commit \(sha) within \(minutes) minutes.",
          pullRequest
        )
      )
    }
    // GitHub did not take the last try, for example because Copilot was busy. Try again until the wait ends.
    return .copilot(retry)
  }

  func explanation(_ reason: String, _ pullRequest: PullRequest) -> Action {
    .explainCopilotFallback(
      "\(reason) The Claude critic reviews it instead.",
      pullRequest: pullRequest.number,
      sha: pullRequest.headSHA
    )
  }

  /// Asks Brian when more work on the PR does not help: CI failed on too many pushes in a row,
  /// or the PR reviewer still finds a bug after too many rounds. Only what came after Brian's
  /// newest comment counts, so that his answer lets the work go on.
  /// - Returns: True when it asked.
  mutating func askForHelp(_ ticket: Ticket, _ pullRequest: PullRequest) -> Bool {
    let since = lastWordOfBrian(ticket, pullRequest)
    let finishedCI = pullRequest.history.compactMap(\.ci).filter {
      $0.createdAt > since && [.success, .failure].contains($0.state)
    }
    let redPushes = finishedCI.reversed().prefix { $0.state == .failure }.count
    if redPushes >= config.redPushLimit {
      actions.append(.comment(redPushComment(), on: ticket.number))
      actions.append(.addLabel(Label.needsBrian, to: ticket.number))
      actions.append(.addLabel(Label.stuck, to: ticket.number))
      return true
    }
    let rounds = pullRequest.history.compactMap(\.prReview).count {
      $0.createdAt > since && $0.state != .pending
    }
    if rounds > config.reviewRoundLimit, pullRequest.openBugThreadCount > 0 {
      actions.append(.comment(reviewRoundsComment(pullRequest), on: ticket.number))
      actions.append(.addLabel(Label.needsBrian, to: ticket.number))
      return true
    }
    return false
  }

  /// False when enough workers run already. A place belongs to a worker that runs or starts in
  /// this plan, or to a ready ticket that this plan claims. A ticket that only waits holds none.
  mutating func takePlace(_ number: Int, _ settings: PearSettings) -> Bool {
    if working.contains(number) { return true }
    guard working.count < settings.workerCount else { return false }
    working.insert(number)
    return true
  }

  /// Starts the CI jobs again that GitHub cancelled before their first step, because it had no
  /// runner. That is a problem of GitHub and says nothing about the change. So pear does it each
  /// time, for every open PR of a trusted author, also when it does not work on the ticket.
  ///
  /// `--failed` starts every failed and cancelled job of the run, and GitHub refuses it while the
  /// run goes on. So pear waits until `lint` and `test` both ended, and restarts only when none
  /// failed and each cancelled one is a job without a runner. After a failure, the shepherd pushes
  /// a repair, and the push starts CI again.
  mutating func restartJobsWithoutRunner() {
    for pullRequest in snapshot.pullRequests {
      let cancelled = ["lint", "test"].filter { pullRequest.checks[$0] == .cancelled }
      guard let author = pullRequest.author, config.trustedLogins.contains(author),
        !incomplete.contains(pullRequest.number), !pullRequest.ciRuns, !cancelled.isEmpty,
        !["lint", "test"].contains(where: { pullRequest.checks[$0] == .failure }),
        cancelled.allSatisfy({ pullRequest.jobsWithoutRunner[$0] != nil })
      else { continue }
      let jobs = pullRequest.jobsWithoutRunner.filter { name, _ in cancelled.contains(name) }
      for (run, jobs) in Dictionary(grouping: jobs, by: \.value).sorted(by: { $0.key < $1.key }) {
        actions.append(
          .restartCIJobs(
            pullRequest: pullRequest.number,
            sha: pullRequest.headSHA,
            run: run,
            jobs: jobs.map(\.key).sorted()
          )
        )
      }
    }
  }

  mutating func updateStatus(_ ticket: Ticket, _ pullRequest: PullRequest?) {
    let isInReview = pullRequest.map { !$0.isDraft } ?? false
    switch ticket.status {
    case .ready, .inProgress:
      let status = isInReview ? Ticket.Status.inReview : .inProgress
      if ticket.status != status { actions.append(.setStatus(status, ticket: ticket.number)) }
    default:
      break
    }
  }

  /// The rows of the table in `docs/pear/README.md`, after the ones that wait for a run or for Brian.
  func nextRole(for pullRequest: PullRequest) -> Role? {
    let ci = [pullRequest.checks["lint"], pullRequest.checks["test"]]
    let prReview = pullRequest.statuses[Status.prReview]?.state

    // The implementer takes the PR out of draft when its work is ready.
    if pullRequest.isDraft { return nil }
    // Before the critic, because the repair is a push, and each push needs a new review.
    if ci.contains(.failure) || pullRequest.mergeability == .conflicting { return .shepherd }
    // A critic that died can leave `pending`.
    if prReview == nil || prReview == .pending { return .critic }
    if pullRequest.openThreadCount > 0 { return .shepherd }
    if prReview == .failure { return .critic }
    // pear turns on auto-merge itself, so no role has work: see `canTurnOnAutoMerge`.
    return nil
  }

  /// Sets `pear/pr-review` to success on the head commit of each spec or plan PR that the owner
  /// approved, and turns on auto-merge, with no worker. His approval is the review of such a PR, so
  /// no critic and no Copilot reviews it, and it takes no place. A draft, an open thread,
  /// `needs:brian`, `pear:stuck` or a cut-off list that the rules read stops it. A PR that closes a
  /// ticket is never one, so it keeps its review.
  mutating func passApprovedSpecsAndPlans() {
    for pullRequest in snapshot.pullRequests where pullRequest.isSpecOrPlan(config) {
      guard !incomplete.contains(pullRequest.number), !pullRequest.isDraft,
        pullRequest.isApproved(by: config.gateLogin), pullRequest.openThreadCount == 0,
        pullRequest.untrustedThreadCount == 0,
        pullRequest.labels.isDisjoint(with: [Label.needsBrian, Label.stuck])
      else { continue }
      var passed = pullRequest
      if pullRequest.statuses[Status.prReview]?.state != .success {
        actions.append(.passOwnerApproval(pullRequest: pullRequest.number, sha: pullRequest.headSHA))
        passed.statuses[Status.prReview] = PullRequest.CommitStatus(state: .success, createdAt: now)
      }
      if canTurnOnAutoMerge(passed) { actions.append(turnOnAutoMerge(pullRequest)) }
    }
  }

  /// The PR reviewer passed the head commit, no thread is open, and auto-merge is off. CI can
  /// still run: GitHub waits for the required checks, and for the owner's approval.
  func canTurnOnAutoMerge(_ pullRequest: PullRequest) -> Bool {
    !pullRequest.isDraft && !pullRequest.autoMergeIsOn
      && pullRequest.statuses[Status.prReview]?.state == .success
      && pullRequest.openThreadCount == 0 && pullRequest.untrustedThreadCount == 0
  }

  func turnOnAutoMerge(_ pullRequest: PullRequest) -> Action {
    .turnOnAutoMerge(pullRequest: pullRequest.number, sha: pullRequest.headSHA)
  }

  /// An implementer can stop with a question, or die, before it takes the PR out of
  /// draft. No row of the table matches then, so it starts again.
  func interruptedRole(_ ticket: Ticket, _ pullRequest: PullRequest) -> Role? {
    let numbers = sharing(ticket, pullRequest).map(\.number)
    let runs = runs.filter { $0.request.role.worksOnTickets && numbers.contains($0.request.ticket) }
    guard
      pullRequest.isDraft, let last = runs.max(by: { $0.startedAt < $1.startedAt }),
      last.request.role == .implementer, case .judged(let outcome) = last.state, outcome != .finished
    else { return nil }
    return .implementer
  }

  // MARK: Ready tickets

  mutating func startReadyTickets(_ settings: PearSettings) {
    guard showsEveryItem else { return }
    var open = Set(
      tickets.filter { $0.isRunning && $0.assignees.isEmpty }.map {
        pullRequest(for: $0)?.number ?? $0.number
      }
    )
    for ticket in tickets where ticket.isReady {
      let pullRequest = pullRequest(for: ticket)
      guard isComplete(ticket, pullRequest), !isBusy(ticket, pullRequest), !blocked.contains(ticket.number)
      else { continue }
      // Each claim has one lease comment. A ticket that is ready again after two of them came
      // back to Ready two times.
      let since = lastWordOfBrian(ticket, pullRequest)
      let leases = ticket.comments.filter {
        $0.author == config.robotLogin && $0.body.contains(Lease.marker) && $0.createdAt > since
      }
      let unusedClaim = pullRequest.map { unusedClaimLease(ticket, $0, in: leases) } ?? false
      // The claim of an unused lease did not finish, so the ticket did not come back.
      let claims = leases.count - (unusedClaim ? 1 : 0)
      if claims >= config.readyReturnLimit {
        markStuck(ticket, readyReturnComment())
        continue
      }
      let modules = modulesInUse(apartFrom: ticket)
      guard modules.isDisjoint(with: ticket.body.modules.map { $0.lowercased() }) else { continue }
      let number = pullRequest?.number ?? ticket.number
      guard open.contains(number) || open.count < settings.openTickets, takePlace(number, settings) else {
        return
      }
      open.insert(number)
      let claim: [Action] = [
        .addLabel(Label.claimed, to: ticket.number), .setStatus(.inProgress, ticket: ticket.number),
      ]
      if let pullRequest {
        // The state of the PR decides the role, in the next tick. The lease comes now, because
        // the start in the next tick adds none, and each claim needs one for the count above.
        // It comes first, and a claim whose labels failed uses it again in the next tick.
        claimed.insert(ticket.number)
        if !unusedClaim {
          actions.append(.comment(Lease.claimComment(pullRequest: pullRequest.number), on: ticket.number))
        }
        actions += claim
      } else {
        start(.implementer, ticket, nil, first: claim)
      }
    }
  }

  /// Whether the newest lease is a claim of this PR that no run of the ticket or the PR followed.
  /// Then the claim stopped before its labels, and the ticket never left Ready. A PR of two
  /// tickets runs under one of them, so a run of the PR counts for both.
  func unusedClaimLease(_ ticket: Ticket, _ pullRequest: PullRequest, in leases: [Ticket.Comment]) -> Bool {
    guard let newest = leases.max(by: { $0.createdAt < $1.createdAt }),
      newest.body.contains(Lease.claimMarker(pullRequest: pullRequest.number))
    else { return false }
    return !runs.contains {
      $0.request.role.worksOnTickets
        && ($0.request.ticket == ticket.number || $0.request.pullRequest == pullRequest.number)
        && $0.startedAt >= newest.createdAt
    }
  }

  func modulesInUse(apartFrom ticket: Ticket) -> Set<String> {
    let others = tickets.filter { other in
      // The label of an incomplete ticket can be one that GitHub cut off.
      other.number != ticket.number
        && (other.isRunning || isBusy(other, nil) || claimed.contains(other.number)
          || incomplete.contains(other.number))
    }
    return Set(others.flatMap(\.body.modules).map { $0.lowercased() })
  }

  // MARK: The design gate

  /// Moves each ticket in Design to Ready when Brian approved its design: he added
  /// `approved:design` to the ticket, or to its epic. A label from anyone else does not count.
  mutating func freeDesignedTickets() {
    for ticket in tickets where ticket.status == .design && !incomplete.contains(ticket.number) {
      let epic = ticket.epic.flatMap { epic in snapshot.epics.first { $0.number == epic.number } }
      let isApproved =
        isApprovedByBrian(ticket.labels, ticket.labelEvents)
        || epic.map { !incomplete.contains($0.number) && isApprovedByBrian($0.labels, $0.labelEvents) }
          ?? false
      if isApproved { actions.append(.setStatus(.ready, ticket: ticket.number)) }
    }
  }

  /// The issue has `approved:design`, and Brian added it the last time that someone did.
  func isApprovedByBrian(_ labels: Set<String>, _ events: [PullRequest.LabelEvent]) -> Bool {
    hasLabelFromBrian(Label.approvedDesign, labels, events)
  }

  /// The issue or PR has the label, and Brian added it the last time that someone did.
  func hasLabelFromBrian(_ label: String, _ labels: Set<String>, _ events: [PullRequest.LabelEvent]) -> Bool {
    let added = events.filter { $0.kind == .added && $0.label == label }
    return labels.contains(label)
      && added.max(by: { $0.createdAt < $1.createdAt })?.actor == config.gateLogin
  }

  // MARK: PR Build

  /// Starts PR Build for the head commit of each PR that has `testflight` from Brian, once for
  /// each commit, also when the start failed. A commit that an earlier run built counts as built,
  /// also when pear asked for another one; while pear cannot read which commit a run built, the
  /// PR gets no new build. A run that Xcode Cloud answers for without a commit does not hold the
  /// PR: a run that fails before TestFlight never gets a comment, so it would hold the PR for
  /// good. Then says once on the PR what became of each build: its number when TestFlight is
  /// done with it, or that it did not start.
  mutating func continuePRBuilds() {
    for pullRequest in snapshot.pullRequests {
      for build in prBuilds where build.pullRequest == pullRequest.number && !build.isCommented {
        guard let text = prBuildComment(build) else { continue }
        actions.append(
          .commentOnPRBuild(text, pullRequest: pullRequest.number, sha: build.sha, builtSHA: build.builtSHA)
        )
      }
      let isBuilt = prBuilds.contains {
        $0.pullRequest == pullRequest.number
          && ($0.covers(pullRequest.headSHA) || ($0.builtSHAIsUnread && !$0.isCommented))
      }
      if !isBuilt, hasLabelFromBrian(Label.testFlight, pullRequest.labels, pullRequest.labelEvents) {
        actions.append(.startPRBuild(pullRequest: pullRequest.number, sha: pullRequest.headSHA))
      }
    }
  }

  /// Nothing while TestFlight still works on the build, or pear could not read its builds.
  /// The reason of a failed start stays in `tick.log`, because the PR is public and the text
  /// comes from `asc`. The comment names the commit that the run built, or the run when pear
  /// could not read the commit.
  func prBuildComment(_ build: PRBuild) -> String? {
    if build.startFailure != nil {
      return "Xcode Cloud did not start PR Build for commit \(build.sha), or pear does not know if it did. "
        + "pear does not try this commit again: push a new commit, or start the build in App Store Connect. "
        + "The reason is in `tick.log`."
    }
    guard let run = build.run, !build.builtSHAIsUnread, let builds = build.testFlightBuilds, !builds.isEmpty,
      builds.allSatisfy(\.processingState.isFinal)
    else { return nil }
    let source = build.builtSHA.map { "commit \($0)" } ?? "PR Build run \(run)"
    let note =
      if let builtSHA = build.builtSHA, builtSHA != build.sha {
        " pear asked for commit \(build.sha), but Xcode Cloud built the head of the PR that it knew."
      } else { "" }
    let processed = numbers(builds.filter { $0.processingState == .valid })
    if !processed.isEmpty {
      return "TestFlight processed \(processed) of \(source).\(note)"
    }
    return "TestFlight could not process \(numbers(builds)) of \(source).\(note)"
  }

  /// "build 7", or "builds 7 and 8" when the builds of one run have more than one number.
  func numbers(_ builds: [TestFlightBuild]) -> String {
    var versions: [String] = []
    for build in builds where !versions.contains(build.version) { versions.append(build.version) }
    guard !versions.isEmpty else { return "" }
    return versions.count == 1 ? "build \(versions[0])" : "builds \(versions.joined(separator: " and "))"
  }

  // MARK: Question sessions

  /// Opens a session in the Claude app for the question of the newest run of the ticket, once.
  /// Only a worker that asked has a question for the session: the implementer or the shepherd,
  /// whose worktree the session goes on in. When no session opened, or nobody knows if one did,
  /// Brian gets the question on GitHub, once.
  mutating func askInTheApp(_ ticket: Ticket, _ pullRequest: PullRequest?) {
    let numbers = sharing(ticket, pullRequest).map(\.number)
    let asked = runs.filter {
      $0.request.role.worksOnTickets
        && (numbers.contains($0.request.ticket)
          || (pullRequest != nil && $0.request.pullRequest == pullRequest?.number))
    }
    guard let asking = asked.max(by: { $0.startedAt < $1.startedAt }), asking.state == .judged(.askedBrian),
      asking.request.role.makesWork, askedRuns.insert(asking.id).inserted
    else { return }
    if let session = questionSessions.last(where: { $0.run == asking.id }) {
      if session.needsMention { actions.append(.mentionBrian(run: asking.id, ticket: session.ticket)) }
      return
    }
    guard canStart, let asker = tickets.first(where: { $0.number == asking.request.ticket }) else { return }
    actions.append(
      .openQuestionSession(
        QuestionSessionRequest(run: asking.id, request: asking.request, title: asker.title)
      )
    )
  }

  /// The session of the ticket or of another ticket of the PR that pear has not seen end.
  func openSession(_ ticket: Ticket, _ pullRequest: PullRequest?) -> QuestionSession? {
    let numbers = sharing(ticket, pullRequest).map(\.number)
    return questionSessions.last { $0.isOpen && numbers.contains($0.ticket) }
  }

  /// Ends the session when nobody needs it. While Brian has not answered, the session waits for
  /// him. After his answer in the app, it goes on with the work, in the worktree of the ticket.
  /// - Returns: True when the session is over, so that the work goes on in this plan. After pear
  ///   stops a session, its ticket waits a tick, as after a stopped worker, because nobody knows
  ///   whether `claude stop` waits for the session to exit.
  mutating func endsSession(
    _ session: QuestionSession,
    _ ticket: Ticket,
    _ pullRequest: PullRequest?,
    _ settings: PearSettings
  ) -> Bool {
    // Each ticket of a PR sees the session. It ends once.
    if let ends = sessionEnds[session.run] { return ends }
    let ends = judgeSession(session, ticket, pullRequest, settings)
    sessionEnds[session.run] = ends
    return ends
  }

  private mutating func judgeSession(
    _ session: QuestionSession,
    _ ticket: Ticket,
    _ pullRequest: PullRequest?,
    _ settings: PearSettings
  ) -> Bool {
    if session.isLive == false { return end(session, .ended) }
    if has(Label.needsBrian, ticket, pullRequest) {
      guard hasAnswer(ticket, pullRequest) else { return false }
      // Also when nobody knows if it runs, because nobody needs it now.
      return end(session, .answeredOnGitHub)
    }
    // Brian answered in the app. The time limit counts from the first tick that saw it, also when
    // nobody knows if the session still runs, so that its ticket does not wait forever.
    guard let answeredAt = session.answeredAt else {
      let state = pullRequest.map {
        QuestionSession.PullRequestState(headSHA: $0.headSHA, isDraft: $0.isDraft)
      }
      actions.append(.noteQuestionAnswered(run: session.run, ticket: session.ticket, state))
      return false
    }
    // A session waits for more after its work, so pear ends it once it did the job of its role.
    if let pullRequest, let asking = runs.first(where: { $0.id == session.run }),
      didItsJobAfterTheAnswer(asking.request.role, session.answeredPullRequest, pullRequest)
    {
      return end(session, .didItsJob)
    }
    guard now.timeIntervalSince(answeredAt) >= settings.runLimit else { return false }
    return end(session, .ranTooLong)
  }

  /// Only work after Brian's answer counts, not what the run that asked did before it asked: the
  /// implementer takes the PR out of draft, or the shepherd pushes. Anything else, such as CI that
  /// still runs, says nothing, and the time limit ends the session.
  /// - Parameter answered: The PR when a tick first saw the answer, or nothing when it had none.
  func didItsJobAfterTheAnswer(
    _ role: Role,
    _ answered: QuestionSession.PullRequestState?,
    _ pullRequest: PullRequest
  ) -> Bool {
    switch role {
    case .implementer:
      return !pullRequest.isDraft && answered?.isDraft != false
    case .shepherd:
      return pullRequest.headSHA != answered?.headSHA
    case .reviewer, .critic, .shaper, .planner, .designer:
      // No session has these roles.
      return false
    }
  }

  /// Each session that can still run stops, in mode `stop`.
  mutating func endQuestionSessions() {
    for session in questionSessions where session.isOpen {
      _ = end(session, session.isLive == false ? .ended : .stopMode)
    }
  }

  /// The ticket of a session can close while the session runs, and then no other step sees it.
  mutating func endSessionsOfClosedTickets() {
    guard showsEveryItem else { return }
    let open = Set(snapshot.tickets.map(\.number))
    for session in questionSessions where session.isOpen && !open.contains(session.ticket) {
      _ = end(session, session.isLive == false ? .ended : .ticketClosed)
    }
  }

  /// - Returns: For `endsSession`: true only when the session ended by itself, and pear stops
  ///   nothing.
  mutating func end(_ session: QuestionSession, _ reason: QuestionSession.End) -> Bool {
    actions.append(.endQuestionSession(run: session.run, ticket: session.ticket, reason))
    return reason == .ended
  }

  // MARK: Ideas, specs, plans and epics

  /// An idea, a merged spec or plan, or an epic, for the worker that works on it.
  struct EarlySubject {
    /// It has no worker yet.
    var request: WorkerRequest
    var labels: Set<String>
    var comments: [Ticket.Comment]

    /// The actions on its issue. An idea is in the inbox repo.
    func addLabel(_ label: String) -> Action {
      request.role == .shaper
        ? .addIdeaLabel(label, to: request.ticket) : .addLabel(label, to: request.ticket)
    }

    func removeLabel(_ label: String) -> Action {
      request.role == .shaper
        ? .removeIdeaLabel(label, from: request.ticket) : .removeLabel(label, from: request.ticket)
    }

    func comment(_ text: String) -> Action {
      request.role == .shaper ? .commentOnIdea(text, on: request.ticket) : .comment(text, on: request.ticket)
    }
  }

  /// Starts the shaper for each idea in Shaping, the planner for each merged spec or plan, and
  /// the designer for each epic in Design. They do not take the place of a ticket.
  mutating func continueEarlyStages() {
    for idea in snapshot.ideas where idea.status == .shaping && !idea.isCutOff {
      continueEarlyStage(
        EarlySubject(
          request: WorkerRequest(role: .shaper, worker: "", ticket: idea.number),
          labels: idea.labels,
          comments: idea.comments
        )
      )
    }
    for document in snapshot.mergedDocuments where !document.isCutOff {
      continueEarlyStage(
        EarlySubject(
          request: WorkerRequest(
            role: .planner,
            worker: "",
            ticket: document.number,
            document: document.kind
          ),
          labels: document.labels,
          comments: document.comments
        )
      )
    }
    for epic in snapshot.epics where epic.status == .design && !incomplete.contains(epic.number) {
      continueEarlyStage(
        EarlySubject(
          request: WorkerRequest(role: .designer, worker: "", ticket: epic.number),
          labels: epic.labels,
          comments: epic.comments
        )
      )
    }
  }

  mutating func continueEarlyStage(_ subject: EarlySubject) {
    let earlier = runs.filter { $0.request.isSameSubject(as: subject.request) }
    // A run that pear could not judge yet can still have done the work.
    if live.contains(where: { $0.isSameSubject(as: subject.request) })
      || earlier.contains(where: { $0.state == .ended })
    {
      return
    }
    if subject.labels.contains(Label.needsBrian) {
      // The work goes on in the next tick, when the label is really gone.
      if isAnswered(subject.comments) { actions.append(subject.removeLabel(Label.needsBrian)) }
      return
    }
    if subject.labels.contains(Label.stuck) { return }
    // The planner works on each merge once: its sign is on GitHub, or this Mac judged a run
    // finished. A question to Brian does not count, so his answer lets the planner go on.
    if subject.request.role == .planner,
      earlier.contains(where: { $0.state == .judged(.finished) })
        || PlannerSign.isLeft(in: subject.comments, by: config.robotLogin)
    {
      return
    }

    // A comment from Brian starts the count again, so that he can free a stuck subject.
    let since = Ticket.Comment.newest(in: subject.comments, by: config.gateLogin) ?? .distantPast
    // pear does not save the work of a stopped shaper or planner, and the next start would fail
    // on the changes in its worktree, with no sign on GitHub.
    if subject.request.role != .designer,
      // Only Brian's comment after the stop says that he looked at the worktree.
      let newest = earlier.max(by: { $0.startedAt < $1.startedAt }), let stoppedAt = newest.stoppedAt,
      stoppedAt > since
    {
      actions.append(subject.comment(stoppedComment(newest)))
      actions.append(subject.addLabel(Label.stuck))
      return
    }
    let failed = earlier.filter { $0.state == .judged(.unfinished) && $0.startedAt > since }
    if failed.count >= 2, let last = failed.max(by: { $0.startedAt < $1.startedAt }) {
      actions.append(subject.comment(stuckComment(last)))
      actions.append(subject.addLabel(Label.stuck))
      return
    }
    guard let worker = freeWorker(for: subject.request.role) else { return }
    var request = subject.request
    request.worker = worker
    live.append(request)
    actions.append(.start(request))
  }

  /// Brian wrote after pear-robot's newest comment, which has the question. A question that
  /// GitHub cut off is older than each comment that pear sees.
  func isAnswered(_ comments: [Ticket.Comment]) -> Bool {
    guard let answer = Ticket.Comment.newest(in: comments, by: config.gateLogin) else { return false }
    return answer > Ticket.Comment.newest(in: comments, by: config.robotLogin) ?? .distantPast
  }

  /// Nothing when the snapshot does not show enough to judge the run.
  ///
  /// The shaper and the designer did their job when their idea or epic left its stage. The
  /// planner did its job when pear-robot's comment on the merged PR has the line of
  /// `PlannerSign`, whatever the exit code of `claude`. Without the sign, the run is unfinished.
  func earlyOutcome(of run: Run) -> Run.Outcome? {
    let number = run.request.ticket
    switch run.request.role {
    case .shaper:
      guard let idea = snapshot.ideas.first(where: { $0.number == number }) else {
        // The idea closed, so nobody waits for this run.
        return snapshot.hasMoreIdeas ? nil : .finished
      }
      if idea.isCutOff { return nil }
      if idea.labels.contains(Label.needsBrian) { return .askedBrian }
      if idea.status != .shaping { return .finished }
    case .designer:
      guard let epic = snapshot.epics.first(where: { $0.number == number }) else {
        return showsEveryItem ? .finished : nil
      }
      if incomplete.contains(number) { return nil }
      if epic.labels.contains(Label.needsBrian) { return .askedBrian }
      if epic.status != .design { return .finished }
    case .planner:
      let document = snapshot.mergedDocuments.first { $0.number == number }
      if document?.isCutOff ?? false { return nil }
      if document?.labels.contains(Label.needsBrian) ?? false { return .askedBrian }
      if let document, PlannerSign.isLeft(in: document.comments, by: config.robotLogin) { return .finished }
    case .implementer, .reviewer, .critic, .shepherd:
      return nil
    }
    return run.hitUsageLimit ? .hitUsageLimit : .unfinished
  }

  // MARK: Parts

  /// Starts one worker if its role has a free place, or marks the ticket stuck.
  mutating func start(_ role: Role, _ ticket: Ticket, _ pullRequest: PullRequest?, first: [Action] = []) {
    var request = WorkerRequest(
      role: role,
      worker: "",
      ticket: ticket.number,
      pullRequest: pullRequest?.number,
      headSHA: pullRequest?.headSHA
    )
    // A comment from Brian starts the count again, so that he can free a stuck ticket.
    let start = lastWordOfBrian(ticket, pullRequest)
    let earlier = runs.filter { $0.request.isSameJob(as: request) && $0.startedAt > start }
    let failed = earlier.filter { $0.state == .judged(.unfinished) }
    if failed.count >= 2, let last = failed.max(by: { $0.startedAt < $1.startedAt }) {
      markStuck(ticket, stuckComment(last))
      return
    }
    // Each run did its job, but the PR needs the same job again. More runs do not help.
    if earlier.count(where: { $0.state == .judged(.finished) }) >= 3 {
      markStuck(ticket, loopComment(role))
      return
    }

    guard let worker = freeWorker(for: role) else { return }
    request.worker = worker
    live.append(request)
    actions += first + [.start(request)]
  }

  /// The name of a worker of this role that is free, when pear can start one.
  func freeWorker(for role: Role) -> String? {
    guard canStart else { return nil }
    let taken = Set(live.map(\.worker))
    return role.workers.first { !taken.contains($0) }
  }

  mutating func markStuck(_ ticket: Ticket, _ comment: String) {
    // The comment is first. pear skips a ticket with the label, so it would never try a
    // comment that failed again.
    actions.append(.comment(comment, on: ticket.number))
    actions.append(.addLabel(Label.stuck, to: ticket.number))
  }

  func loopComment(_ role: Role) -> String {
    """
    The \(role.rawValue) ran three times for the same commit, and the PR still needs it, so pear does not \
    start it again. To try again, write a comment here, then remove the label `\(Label.stuck)`.
    """
  }

  func stuckComment(_ run: Run) -> String {
    """
    The \(run.request.role.rawValue) ended two times before it did its job, so pear does not start it again. \
    To try again, write a comment here, then remove the label `\(Label.stuck)`.

    The end of the log of run `\(run.id)`:

    ~~~~~~
    \(run.logTail)
    ~~~~~~
    """
  }

  func salvageComment(_ run: Run) -> String {
    let role = run.request.role.rawValue
    guard let branch = run.salvage?.branch else {
      return """
        pear stopped run `\(run.id)`, but it could not save the work on GitHub and move the worktree \
        to the quarantine, so pear does not start the \(role) again. `logs/tick.log` \
        on the Mac says why. Push the work and move the worktree aside by hand, with \
        `git worktree move`. Then write a comment here, and remove the label `\(Label.stuck)`.
        """
    }
    return """
      pear stopped run `\(run.id)` and pushed its work to the branch `\(branch)`, but it could not \
      move the worktree to the quarantine, so pear does not start the \(role) again. \
      `logs/tick.log` on the Mac says why. Move the worktree aside by hand, with \
      `git worktree move`. Then write a comment here, and remove the label `\(Label.stuck)`.
      """
  }

  func stoppedComment(_ run: Run) -> String {
    """
    pear stopped run `\(run.id)`: it was silent or ran too long, or pear was in mode stop. Its \
    worktree can have work that is nowhere else, so pear does not start the \
    \(run.request.role.rawValue) again. Look at the \
    worktree on the Mac, and move it aside by hand, with `git worktree move`. Then write a comment \
    here, and remove the label `\(Label.stuck)`.
    """
  }

  func redPushComment() -> String {
    """
    CI failed on the last \(config.redPushLimit) pushes in a row, so pear stops the work on this \
    ticket. Write a comment here with what to do, then remove the label `\(Label.stuck)`.
    """
  }

  func reviewRoundsComment(_ pullRequest: PullRequest) -> String {
    """
    PR #\(pullRequest.number) had more than \(config.reviewRoundLimit) review rounds, and a thread \
    about a bug is still open. Write a comment here with what to do.
    """
  }

  func readyReturnComment() -> String {
    """
    This ticket came back to Ready \(config.readyReturnLimit) times, so pear does not start it \
    again. It can need a split or a new plan. To try again, write a comment here, then remove \
    the label `\(Label.stuck)`.
    """
  }

  /// The time of Brian's newest comment on the ticket, or on another ticket of the PR. Each
  /// count of a limit starts again there.
  func lastWordOfBrian(_ ticket: Ticket, _ pullRequest: PullRequest?) -> Date {
    sharing(ticket, pullRequest).compactMap { newestComment(on: $0, by: config.gateLogin) }.max()
      ?? .distantPast
  }

  mutating func removeLabel(_ label: String, _ ticket: Ticket, _ pullRequest: PullRequest?) {
    if ticket.labels.contains(label) { removeLabel(label, from: ticket.number) }
    if let pullRequest, pullRequest.labels.contains(label) { removeLabel(label, from: pullRequest.number) }
  }

  /// Once in a plan: each ticket of a PR can find the same answer.
  mutating func removeLabel(_ label: String, from number: Int) {
    let action = Action.removeLabel(label, from: number)
    if !actions.contains(action) { actions.append(action) }
  }

  /// The newest one, if a worker opened more than one.
  func pullRequest(for ticket: Ticket) -> PullRequest? {
    snapshot.pullRequests.last {
      $0.isFromWorker(config) && $0.closingIssues.contains(ticket.number)
    }
  }

  func isComplete(_ ticket: Ticket, _ pullRequest: PullRequest?) -> Bool {
    !incomplete.contains(ticket.number) && !(pullRequest.map { incomplete.contains($0.number) } ?? false)
  }

  /// One PR can close two tickets. Only one worker at a time may use it.
  func isBusy(_ ticket: Ticket, _ pullRequest: PullRequest?) -> Bool {
    live.contains {
      $0.role.worksOnTickets
        && ($0.ticket == ticket.number || (pullRequest != nil && $0.pullRequest == pullRequest?.number))
    }
  }

  /// A run of the ticket or its PR ended, and this plan did not judge it.
  func hasUnjudgedRun(_ ticket: Ticket, _ pullRequest: PullRequest?) -> Bool {
    runs.contains {
      $0.state == .ended && $0.request.role.worksOnTickets
        && ($0.request.ticket == ticket.number
          || (pullRequest != nil && $0.request.pullRequest == pullRequest?.number))
    }
  }

  /// The ticket, and each other one that the PR closes.
  func sharing(_ ticket: Ticket, _ pullRequest: PullRequest?) -> [Ticket] {
    tickets.filter {
      $0.number == ticket.number || pullRequest?.closingIssues.contains($0.number) ?? false
    }
  }

  func has(_ label: String, _ ticket: Ticket, _ pullRequest: PullRequest?) -> Bool {
    sharing(ticket, pullRequest).contains { $0.labels.contains(label) }
      || pullRequest?.labels.contains(label) ?? false
  }

  /// Brian wrote on the ticket or on the PR after the question. The question is pear-robot's
  /// newest comment on either, or the time that `needs:brian` came on the PR.
  func hasAnswer(_ ticket: Ticket, _ pullRequest: PullRequest?) -> Bool {
    let answers = [
      newestComment(on: ticket, by: config.gateLogin),
      pullRequest.flatMap { newestComment(on: $0, by: config.gateLogin) },
      pullRequest?.reviews.filter { $0.author == config.gateLogin }.map(\.submittedAt).max(),
    ]
    guard let answer = answers.compactMap(\.self).max() else { return false }
    let label = pullRequest?.labelEvents.filter { $0.kind == .added && $0.label == Label.needsBrian }
      .map(\.createdAt).max()
    if label == nil, pullRequest?.labels.contains(Label.needsBrian) ?? false {
      // GitHub cut off the time of the question, so nobody knows which is newer.
      return false
    }
    let questions = [
      newestComment(on: ticket, by: config.robotLogin),
      pullRequest.flatMap { newestComment(on: $0, by: config.robotLogin) },
      label,
    ].compactMap(\.self)
    // A newer question can hide in each list of comments that GitHub cut off. It is older than
    // every comment that we see in its list, so the answer must be as new as the oldest of them.
    let lists = [(ticket.number, ticket.comments)] + (pullRequest.map { [($0.number, $0.comments)] } ?? [])
    let cutOff = lists.filter { number, _ in
      snapshot.truncated.contains(Snapshot.Truncation(list: .comments, number: number))
    }
    let isNewerThanHiddenQuestions = cutOff.allSatisfy { _, comments in
      comments.map(\.createdAt).min().map { answer >= $0 } ?? false
    }
    guard isNewerThanHiddenQuestions else { return false }
    // Without a question that we see, the question is one that GitHub cut off.
    if questions.isEmpty { return !cutOff.isEmpty }
    return questions.allSatisfy { answer > $0 }
  }

  func newestComment(on ticket: Ticket, by login: String) -> Date? {
    Ticket.Comment.newest(in: ticket.comments, by: login)
  }

  func newestComment(on pullRequest: PullRequest, by login: String) -> Date? {
    Ticket.Comment.newest(in: pullRequest.comments, by: login)
  }
}

extension PullRequest {
  /// pear acts only on a PR that a worker opened in this repo.
  func isFromWorker(_ config: PearConfig) -> Bool {
    author == config.robotLogin && !isFromFork
  }
}

/// The commit status that the critic posts.
enum Status {
  static let prReview = "pear/pr-review"
}
