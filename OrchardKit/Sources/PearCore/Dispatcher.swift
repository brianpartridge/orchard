import Foundation

/// Decides what pear does next. It has no input or output.
///
/// The rules are in plan 0000, under "pear: what runs next".
public enum Dispatcher {
  /// - Parameters:
  ///   - runs: Every run on this Mac, also the ones that ended.
  ///   - canStart: When this is false, the plan starts no worker. Everything else goes on.
  public static func plan(
    snapshot: Snapshot,
    runs: [Run],
    canStart: Bool = true,
    config: PearConfig = PearConfig()
  ) -> [Action] {
    var planner = Planner(snapshot: snapshot, runs: runs, canStart: canStart, config: config)
    planner.judgeEndedRuns()
    planner.continueRunningTickets()
    planner.startReadyTickets()
    return planner.actions
  }
}

private struct Planner {
  let snapshot: Snapshot
  let canStart: Bool
  let config: PearConfig
  var runs: [Run]
  /// The workers that live now, and the ones that this plan starts.
  var live: [WorkerRequest]
  var actions: [Action] = []
  /// The tickets that pear works on now, each by the number of its PR if it has one.
  var working: Set<Int>
  /// The ready tickets that this plan claims.
  var claimed: Set<Int> = []
  /// The PRs that this plan has looked at. One PR can close two tickets.
  var handled: Set<Int> = []

  /// Highest priority first, then oldest.
  let tickets: [Ticket]
  /// The tickets and PRs with a cut-off list that the rules read. pear leaves them alone.
  let incomplete: Set<Int>
  /// When this is false, GitHub can have a running ticket or a PR that is not in
  /// the snapshot. Then only a ticket with a PR goes on.
  let showsEveryItem: Bool

  init(snapshot: Snapshot, runs: [Run], canStart: Bool, config: PearConfig) {
    self.snapshot = snapshot
    self.canStart = canStart
    self.runs = runs
    self.config = config
    live = runs.filter { $0.state == .live }.map(\.request)
    working = Set(live.map { $0.pullRequest ?? $0.ticket })
    tickets = snapshot.tickets.sorted {
      ($0.priority?.rawValue ?? "P9", $0.number) < ($1.priority?.rawValue ?? "P9", $1.number)
    }
    let known = Set(snapshot.tickets.map(\.number) + snapshot.pullRequests.map(\.number))
    incomplete = Set(
      snapshot.truncated
        .filter { ![.epicLabels, .labelEvents, .comments].contains($0.list) }
        .compactMap(\.number)
    )
    let workerPRs = Set(snapshot.pullRequests.filter { $0.isFromWorker(config) }.map(\.number))
    showsEveryItem = snapshot.truncated.allSatisfy { truncation in
      guard let number = truncation.number, known.contains(number) else { return false }
      return truncation.list != .closingIssues || !workerPRs.contains(number)
    }
  }

  // MARK: Runs

  mutating func judgeEndedRuns() {
    for index in runs.indices where runs[index].state == .ended {
      guard let outcome = outcome(of: runs[index]) else { continue }
      runs[index].state = .judged(outcome)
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

  /// Nothing when the snapshot does not show enough to judge the run.
  func outcome(of run: Run) -> Run.Outcome? {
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
    if didItsJob(run, pullRequest) { return .finished }
    return run.hitUsageLimit ? .hitUsageLimit : .unfinished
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
      guard let verdict = pullRequest.statuses[Status.prReview] else { return false }
      return verdict.createdAt >= run.startedAt && verdict.state != .pending
    case .shepherd:
      // It pushed, so the PR needs a new review, or nothing is left for a shepherd.
      // Auto-merge alone proves nothing, because it can be on from an earlier run.
      return run.request.headSHA != pullRequest.headSHA || nextRole(for: pullRequest) != .shepherd
    }
  }

  // MARK: Running tickets

  mutating func continueRunningTickets() {
    // A ticket with an assignee belongs to that person, also when it is claimed.
    for ticket in tickets where ticket.isRunning && ticket.assignees.isEmpty {
      let pullRequest = pullRequest(for: ticket)
      guard isComplete(ticket, pullRequest), pullRequest != nil || showsEveryItem else { continue }
      updateStatus(ticket, pullRequest)

      if isBusy(ticket, pullRequest) { continue }
      if has(Label.needsBrian, ticket, pullRequest) {
        if hasAnswer(ticket, pullRequest) { removeLabel(Label.needsBrian, ticket, pullRequest) }
        // The work goes on in the next tick, when the label is really gone.
        continue
      }
      if has(Label.stuck, ticket, pullRequest) { continue }

      guard let pullRequest else {
        if takePlace(ticket.number) { start(.implementer, ticket, nil) }
        continue
      }
      guard handled.insert(pullRequest.number).inserted else { continue }
      let role = nextRole(for: pullRequest) ?? interruptedRole(ticket, pullRequest)
      if role == nil, waitsForOwner(pullRequest) { continue }
      // A PR that waits for CI keeps its place, so that pear brings it to its merge first.
      guard takePlace(pullRequest.number), let role else { continue }
      start(role, ticket, pullRequest)
    }
  }

  /// False when pear works on enough tickets already.
  mutating func takePlace(_ number: Int) -> Bool {
    if working.contains(number) { return true }
    guard working.count < config.workingTickets else { return false }
    working.insert(number)
    return true
  }

  /// Only the owner can bring this PR forward. Ask this when no role has work.
  func waitsForOwner(_ pullRequest: PullRequest) -> Bool {
    let ci = [pullRequest.checks["lint"], pullRequest.checks["test"]]
    return pullRequest.isDraft || pullRequest.untrustedThreadCount > 0 || ci.contains(.cancelled)
      // GitHub merges such a PR at once, unless it needs an approval.
      || pullRequest.autoMergeIsOn && ci.allSatisfy { $0 == .success }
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
    // With a thread that no worker may answer, a shepherd could not finish.
    if ci.allSatisfy({ $0 == .success }), prReview == .success, !pullRequest.autoMergeIsOn,
      pullRequest.untrustedThreadCount == 0
    {
      return .shepherd
    }
    return nil
  }

  /// An implementer can stop with a question, or die, before it takes the PR out of
  /// draft. No row of the table matches then, so it starts again.
  func interruptedRole(_ ticket: Ticket, _ pullRequest: PullRequest) -> Role? {
    let numbers = sharing(ticket, pullRequest).map(\.number)
    let runs = runs.filter { numbers.contains($0.request.ticket) }
    guard
      pullRequest.isDraft, let last = runs.max(by: { $0.startedAt < $1.startedAt }),
      last.request.role == .implementer, case .judged(let outcome) = last.state, outcome != .finished
    else { return nil }
    return .implementer
  }

  // MARK: Ready tickets

  mutating func startReadyTickets() {
    guard showsEveryItem else { return }
    var open = Set(
      tickets.filter { $0.isRunning && $0.assignees.isEmpty }.map {
        pullRequest(for: $0)?.number ?? $0.number
      }
    )
    for ticket in tickets where ticket.isReady {
      let pullRequest = pullRequest(for: ticket)
      guard isComplete(ticket, pullRequest), !isBusy(ticket, pullRequest) else { continue }
      let modules = modulesInUse(apartFrom: ticket)
      guard modules.isDisjoint(with: ticket.body.modules.map { $0.lowercased() }) else { continue }
      let number = pullRequest?.number ?? ticket.number
      guard open.contains(number) || open.count < config.openTickets, takePlace(number) else { return }
      open.insert(number)
      let claim: [Action] = [
        .addLabel(Label.claimed, to: ticket.number), .setStatus(.inProgress, ticket: ticket.number),
      ]
      if pullRequest == nil {
        start(.implementer, ticket, nil, first: claim)
      } else {
        // The state of the PR decides the role, in the next tick.
        claimed.insert(ticket.number)
        actions += claim
      }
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
    let start =
      sharing(ticket, pullRequest).compactMap { newestComment(on: $0, by: config.gateLogin) }.max()
      ?? .distantPast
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

    guard canStart else { return }
    let taken = live.filter { $0.role == role }.map(\.worker)
    guard let worker = role.workers.first(where: { !taken.contains($0) }) else { return }
    request.worker = worker
    live.append(request)
    actions += first + [.start(request)]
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

  mutating func removeLabel(_ label: String, _ ticket: Ticket, _ pullRequest: PullRequest?) {
    if ticket.labels.contains(label) { actions.append(.removeLabel(label, from: ticket.number)) }
    if let pullRequest, pullRequest.labels.contains(label) {
      actions.append(.removeLabel(label, from: pullRequest.number))
    }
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
      $0.ticket == ticket.number || (pullRequest != nil && $0.pullRequest == pullRequest?.number)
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

  /// Brian wrote on the ticket after the question. The question is pear-robot's
  /// newest comment, or it is on the PR and only the label shows its time.
  func hasAnswer(_ ticket: Ticket, _ pullRequest: PullRequest?) -> Bool {
    guard let answer = newestComment(on: ticket, by: config.gateLogin) else { return false }
    let label = pullRequest?.labelEvents.filter { $0.kind == .added && $0.label == Label.needsBrian }
      .map(\.createdAt).max()
    if label == nil, pullRequest?.labels.contains(Label.needsBrian) ?? false {
      // GitHub cut off the time of the question, so nobody knows which is newer.
      return false
    }
    let questions = [newestComment(on: ticket, by: config.robotLogin), label].compactMap(\.self)
    if questions.isEmpty {
      // A question that GitHub cut off is older than every comment that we see.
      return snapshot.truncated.contains(Snapshot.Truncation(list: .comments, number: ticket.number))
    }
    return questions.allSatisfy { answer > $0 }
  }

  func newestComment(on ticket: Ticket, by login: String) -> Date? {
    ticket.comments.filter { $0.author == login }.map(\.createdAt).max()
  }
}

extension PullRequest {
  /// pear acts only on a PR that a worker opened in this repo.
  func isFromWorker(_ config: PearConfig) -> Bool {
    author == config.robotLogin && !isFromFork
  }
}

/// The commit status that the critic posts.
private enum Status {
  static let prReview = "pear/pr-review"
}
