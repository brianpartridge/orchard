import Foundation

@testable import PearCore

// Values for the dispatcher tests. Each test changes only what it is about.

func minute(_ minutes: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(minutes * 60)) }

/// A ticket that pear can start, with a module that no other ticket has.
func readyTicket(_ number: Int, _ change: (inout Ticket) -> Void = { _ in }) -> Ticket {
  var ticket = Ticket(
    number: number,
    title: "A ticket",
    body: TicketBody(
      sections: [.acceptanceCriteria: "- [ ] It works.", .testPlan: "`Tests`", .modules: "Module\(number)"]
    ),
    labels: ["ticket"],
    assignees: [],
    blockers: [],
    comments: [],
    status: .ready,
    priority: .p1,
    size: .small
  )
  change(&ticket)
  return ticket
}

func claimedTicket(_ number: Int, _ change: (inout Ticket) -> Void = { _ in }) -> Ticket {
  readyTicket(number) {
    $0.labels.insert("pear:claimed")
    $0.status = .inProgress
    change(&$0)
  }
}

/// The PR of ticket 1. It is a draft, so the implementer still works on it.
func pullRequest(_ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
  var pullRequest = PullRequest(
    number: 100,
    title: "A ticket",
    author: "pear-robot",
    isDraft: true,
    isFromFork: false,
    headBranch: "pear/1-a-ticket",
    headSHA: "aaa",
    mergeability: .mergeable,
    autoMergeIsOn: false,
    labels: [],
    closingIssues: [1],
    openThreadCount: 0,
    labelEvents: [],
    checks: ["lint": .success, "test": .success],
    statuses: [:]
  )
  change(&pullRequest)
  return pullRequest
}

/// The critic passed it, and CI is green.
func reviewedPullRequest(_ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
  pullRequest {
    $0.isDraft = false
    $0.statuses = ["pear/pr-review": status(.success)]
    change(&$0)
  }
}

func status(_ state: CheckState, at date: Date = minute(5)) -> PullRequest.CommitStatus {
  PullRequest.CommitStatus(state: state, createdAt: date)
}

/// A worker for ticket 1. It has the PR when there is a SHA.
func request(_ role: Role, _ worker: String, ticket: Int = 1, sha: String? = nil) -> WorkerRequest {
  WorkerRequest(
    role: role,
    worker: worker,
    ticket: ticket,
    pullRequest: sha == nil ? nil : 100,
    headSHA: sha
  )
}

func run(_ request: WorkerRequest, _ state: Run.State, id: String = "run", startedAt: Date = minute(1)) -> Run
{
  Run(id: id, request: request, startedAt: startedAt, state: state, logTail: "The last line.")
}

/// A critic's verdict on `aaa`: a pass with no finding.
func passingVerdict() -> CriticVerdict {
  CriticVerdict(state: .success, summary: "Nothing to fix.", findings: [])
}

/// A critic's verdict on `aaa`: a failure with a bug and a style finding.
func failingVerdict() -> CriticVerdict {
  CriticVerdict(
    state: .failure,
    summary: "One bug.",
    findings: [
      CriticVerdict.Finding(path: "a.swift", line: 3, tag: .bug, text: "It crashes."),
      CriticVerdict.Finding(path: "a.swift", line: 4, tag: .style, text: "A long line."),
    ]
  )
}

/// A critic of `aaa` that ended, with pear's check of its verdict.
func endedCritic(_ verdict: VerdictCheck?, reviewIsPosted: Bool = false) -> Run {
  var critic = run(request(.critic, "critic", sha: "aaa"), .ended)
  critic.verdict = verdict
  critic.reviewIsPosted = reviewIsPosted
  return critic
}

func plan(
  _ tickets: [Ticket],
  _ pullRequests: [PullRequest] = [],
  runs: [Run] = [],
  truncated: [Snapshot.Truncation] = [],
  ciRestarts: [CIRestart] = [],
  now: Date = minute(10),
  settings: PearSettings? = .withoutWorkLimits
) -> [Action] {
  Dispatcher.plan(
    snapshot: Snapshot(tickets: tickets, pullRequests: pullRequests, truncated: truncated),
    runs: runs,
    ciRestarts: ciRestarts,
    now: now,
    settings: settings
  )
}

/// The plan for ticket 1, in review on this PR, with the setting `prReviewer`.
func plan(
  reviewing pullRequest: PullRequest,
  reviewer: PearSettings.Reviewer = .copilot,
  requests: [CopilotRequest] = [],
  runs: [Run] = [],
  threadsReadAt: Date? = nil,
  now: Date = minute(10)
) -> [Action] {
  var snapshot = Snapshot(
    tickets: [claimedTicket(1) { $0.status = .inReview }],
    pullRequests: [pullRequest],
    truncated: []
  )
  snapshot.threadsReadAt = threadsReadAt
  var settings = PearSettings.withoutWorkLimits
  settings.prReviewer = reviewer
  return Dispatcher.plan(
    snapshot: snapshot,
    runs: runs,
    copilotRequests: requests,
    now: now,
    settings: settings
  )
}

/// A PR out of draft with green CI, and no review of its head commit `aaa`.
func unreviewedPullRequest(_ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
  pullRequest {
    $0.isDraft = false
    change(&$0)
  }
}

/// pear asked Copilot to review `aaa` of PR 100 at minute 1, and GitHub took the request.
func copilotRequest(_ change: (inout CopilotRequest) -> Void = { _ in }) -> CopilotRequest {
  var request = CopilotRequest(pullRequest: 100, sha: "aaa", requestedAt: minute(1), isAccepted: true)
  change(&request)
  return request
}

extension PearSettings {
  /// The values of `pear settings --create`, with mode `run`.
  static var running: PearSettings {
    PearSettings(
      mode: .run,
      workerCount: 1,
      openTickets: 3,
      usageReservePercent: 10,
      neededSpaceGB: 20,
      silenceMinutes: 30,
      runMinutes: 120,
      prReviewer: .claude
    )
  }

  /// `WorkLimitTests` has the tests of the limits. The file allows at most 5, but the
  /// dispatcher does not check.
  static var withoutWorkLimits: PearSettings {
    var settings = running
    settings.workerCount = 9
    settings.openTickets = 9
    return settings
  }
}

extension PearFolder {
  /// Writes the file of the settings, as the owner does.
  func save(_ settings: PearSettings) throws {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try JSONEncoder().encode(settings).write(to: self.settings)
  }
}

/// What pear does to take a ready ticket.
func claim(_ ticket: Int, worker: String) -> [Action] {
  [
    .addLabel("pear:claimed", to: ticket),
    .setStatus(.inProgress, ticket: ticket),
    .start(request(.implementer, worker, ticket: ticket)),
  ]
}
