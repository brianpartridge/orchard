import Foundation

/// What pear follows about one ticket, from its first claim to the merge of its PR. One entry of
/// `state/metrics/tickets.json`.
public struct TrackedTicket: Codable, Equatable, Sendable {
  public var ticket: Int
  public var title: String
  /// The oldest lease comment of pear-robot that a tick saw, or the tick that first saw the claim
  /// when GitHub showed no lease.
  public var claimedAt: Date
  /// The newest PR of pear-robot that closes the ticket. Nothing before it opens, and after it
  /// closed without a merge.
  public var pullRequest: Int?
  /// When the PR merged. Nothing while it is open.
  public var mergedAt: Date?
  /// The time that the ticket waited for the owner, as the ticks saw it: from each tick that saw
  /// it wait to the next tick, or to the merge.
  public var ownerWaitSeconds: Int
  /// The last tick that saw the ticket open.
  public var seenAt: Date
  /// The ticket waited for the owner at `seenAt`.
  public var waitsForOwner: Bool
  /// One for each commit of its PRs with a result of `pear/pr-review`, oldest first.
  public var reviewRounds: [ReviewRound]

  public init(
    ticket: Int,
    title: String,
    claimedAt: Date,
    pullRequest: Int? = nil,
    mergedAt: Date? = nil,
    ownerWaitSeconds: Int = 0,
    seenAt: Date,
    waitsForOwner: Bool = false,
    reviewRounds: [ReviewRound] = []
  ) {
    self.ticket = ticket
    self.title = title
    self.claimedAt = claimedAt
    self.pullRequest = pullRequest
    self.mergedAt = mergedAt
    self.ownerWaitSeconds = ownerWaitSeconds
    self.seenAt = seenAt
    self.waitsForOwner = waitsForOwner
    self.reviewRounds = reviewRounds
  }

  /// The PR merged at `date`. A wait for the owner that the last tick saw lasted until then.
  mutating func merged(at date: Date) {
    if waitsForOwner { ownerWaitSeconds += max(0, Int(date.timeIntervalSince(seenAt).rounded())) }
    waitsForOwner = false
    mergedAt = date
  }
}

/// A PR reviewer finished one commit: `pear/pr-review` has a result for it.
public struct ReviewRound: Codable, Equatable, Sendable {
  public var pullRequest: Int
  public var sha: String
  /// Who reviewed it. Nothing when pear does not know.
  public var reviewer: PearSettings.Reviewer?
  public var state: CheckState
  /// When the reviewer set the result.
  public var at: Date

  public init(pullRequest: Int, sha: String, reviewer: PearSettings.Reviewer?, state: CheckState, at: Date) {
    self.pullRequest = pullRequest
    self.sha = sha
    self.reviewer = reviewer
    self.state = state
    self.at = at
  }
}

extension TrackedTicket {
  /// The tickets that pear follows, with what one snapshot shows. pear starts to follow a ticket
  /// when it has `pear:claimed`, and stops at the merge of its PR.
  ///
  /// - Parameter reviewer: Who reviewed a commit of a PR. Nothing when pear does not know.
  static func update(
    _ tickets: [TrackedTicket],
    snapshot: Snapshot,
    reviewer: (_ pullRequest: Int, _ sha: String) -> PearSettings.Reviewer?,
    now: Date,
    config: PearConfig
  ) -> [TrackedTicket] {
    var tracked = Dictionary(tickets.map { ($0.ticket, $0) }) { first, _ in first }
    let pullRequests = snapshot.pullRequests.filter { $0.isFromWorker(config) }
    for ticket in snapshot.tickets where ticket.isRunning || tracked[ticket.number] != nil {
      let pullRequest = pullRequests.last { $0.closingIssues.contains(ticket.number) }
      let leases = ticket.comments.filter { $0.author == config.robotLogin && $0.body.contains(Lease.marker) }
      let firstLease = leases.map(\.createdAt).min()
      var entry =
        tracked[ticket.number]
        ?? TrackedTicket(
          ticket: ticket.number,
          title: ticket.title,
          claimedAt: firstLease ?? now,
          seenAt: now
        )
      // A merged ticket that someone opened again keeps the numbers of its merge.
      guard entry.mergedAt == nil else { continue }
      entry.title = ticket.title
      if let firstLease, firstLease < entry.claimedAt { entry.claimedAt = firstLease }
      if entry.waitsForOwner {
        entry.ownerWaitSeconds += max(0, Int(now.timeIntervalSince(entry.seenAt).rounded()))
      }
      entry.waitsForOwner = waitsForOwner(ticket, pullRequest, config: config)
      entry.seenAt = now
      if let pullRequest {
        entry.pullRequest = pullRequest.number
        entry.addRounds(of: pullRequest.number, pullRequest.history, reviewer: reviewer)
      }
      tracked[ticket.number] = entry
    }
    return tracked.values.sorted { $0.ticket < $1.ticket }
  }

  /// The ticket waits for the owner: a question, `pear:stuck`, a thread of a stranger, or a PR
  /// that needs his approval.
  static func waitsForOwner(_ ticket: Ticket, _ pullRequest: PullRequest?, config: PearConfig) -> Bool {
    let labels = ticket.labels.union(pullRequest?.labels ?? [])
    if labels.contains(Label.needsBrian) || labels.contains(Label.stuck) { return true }
    guard let pullRequest else { return false }
    return pullRequest.untrustedThreadCount > 0 || pullRequest.waitsForApproval(of: config.gateLogin)
  }

  /// A round for each commit with a result of `pear/pr-review`, as `StatusFile` counts them. A
  /// later result of the same commit changes the state, and keeps the reviewer.
  mutating func addRounds(
    of pullRequest: Int,
    _ commits: [PullRequest.CommitResult],
    reviewer: (_ pullRequest: Int, _ sha: String) -> PearSettings.Reviewer?
  ) {
    for commit in commits {
      guard let review = commit.prReview, review.state != .pending else { continue }
      if let index = reviewRounds.firstIndex(where: { $0.sha == commit.sha }) {
        reviewRounds[index].state = review.state
      } else {
        reviewRounds.append(
          ReviewRound(
            pullRequest: pullRequest,
            sha: commit.sha,
            reviewer: reviewer(pullRequest, commit.sha),
            state: review.state,
            at: review.createdAt
          )
        )
      }
    }
  }
}

/// The tickets that pear follows. No worker can write the file, because it is in `state`.
struct TrackedTicketStore: Sendable {
  var file: URL

  private struct Contents: Codable {
    var tickets: [TrackedTicket]
  }

  /// Nothing when the file is missing. A file that pear cannot read throws, so that a tick does
  /// not write over it.
  func load() throws -> [TrackedTicket] {
    guard FileManager.default.fileExists(atPath: file.path) else { return [] }
    return try RunHistory.decoder.decode(Contents.self, from: Data(contentsOf: file)).tickets
  }

  /// To a temporary name first, then in place of the old file.
  func save(_ tickets: [TrackedTicket]) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    let encoder = RunHistory.encoder
    encoder.outputFormatting.insert(.prettyPrinted)
    try encoder.encode(Contents(tickets: tickets)).write(to: file, options: .atomic)
  }
}

/// The times of one CI run of a PR of pear-robot, from GitHub Actions. One line of
/// `state/metrics/ci-runs.jsonl`.
public struct CIRunTimes: Codable, Equatable, Sendable {
  public var pullRequest: Int
  /// The head commit of the PR.
  public var sha: String
  public var run: Int
  /// Nothing when GitHub did not say.
  public var attempt: Int?
  /// The newest start of a job of the run in the snapshot, when pear read it, or the start of the
  /// newest attempt of the run when pear read it at the merge. pear reads the run again only for a
  /// later start, such as a new attempt.
  public var snapshotStart: Date?
  public var jobs: [Job]

  public struct Job: Codable, Equatable, Sendable {
    public var name: String
    public var conclusion: String?
    /// When GitHub queued the job.
    public var createdAt: Date
    /// When GitHub says the job started. Nothing when it did not say.
    public var startedAt: Date?
    public var completedAt: Date?
    /// A runner ran at least one step. Without one, the start says nothing about a runner.
    public var hadRunner: Bool
    /// The time of the steps whose names start with "Build". Nothing when the job has none.
    public var buildSeconds: Int?
    /// The time of the steps whose names have the word "test". Nothing when the job has none.
    public var testSeconds: Int?

    /// From the queue to the start, when a runner started the job.
    var runnerWaitSeconds: Int? {
      guard hadRunner, let startedAt else { return nil }
      return max(0, Int(startedAt.timeIntervalSince(createdAt).rounded()))
    }
  }

  /// The longest wait of a job for a runner. Nothing when no runner started a job.
  var runnerWaitSeconds: Int? { jobs.compactMap(\.runnerWaitSeconds).max() }
  /// Nothing when no job has a build step.
  var buildSeconds: Int? { Self.sum(jobs.compactMap(\.buildSeconds)) }
  /// Nothing when no job has a test step.
  var testSeconds: Int? { Self.sum(jobs.compactMap(\.testSeconds)) }
  /// The end of the last job.
  var completedAt: Date? { jobs.compactMap(\.completedAt).max() }

  private static func sum(_ values: [Int]) -> Int? { values.isEmpty ? nil : values.reduce(0, +) }

  /// pear read this run already, with no start after `start`. A run whose jobs never started
  /// counts as read once pear has any line of it.
  static func isRead(run: Int, start: Date?, in known: [CIRunTimes]) -> Bool {
    known.contains { times in
      guard times.run == run else { return false }
      guard let start else { return true }
      if times.snapshotStart.map({ $0 >= start }) ?? false { return true }
      return times.jobs.compactMap(\.startedAt).contains { $0 >= start }
    }
  }

  /// The times in the answer of `GET /repos/{owner}/{repo}/actions/runs/{run}/jobs`.
  static func read(jobs data: Data, pullRequest: Int, sha: String, run: Int, snapshotStart: Date?) throws
    -> CIRunTimes
  {
    let page = try RunHistory.decoder.decode(RESTJobs.self, from: data)
    func seconds(of steps: [RESTJobs.Step], where matches: (String) -> Bool) -> Int? {
      let times = steps.filter { matches($0.name) }.compactMap { step -> Int? in
        guard let start = step.startedAt, let end = step.completedAt else { return nil }
        return max(0, Int(end.timeIntervalSince(start).rounded()))
      }
      return sum(times)
    }
    return CIRunTimes(
      pullRequest: pullRequest,
      sha: sha,
      run: run,
      attempt: page.jobs.compactMap(\.runAttempt).max(),
      snapshotStart: snapshotStart,
      jobs: page.jobs.map { job in
        let steps = job.steps ?? []
        return Job(
          name: job.name,
          conclusion: job.conclusion,
          createdAt: job.createdAt,
          startedAt: job.startedAt,
          completedAt: job.completedAt,
          hadRunner: steps.contains { $0.startedAt != nil },
          buildSeconds: seconds(of: steps) { $0.hasPrefix("Build") },
          testSeconds: seconds(of: steps) { name in
            name.lowercased().split { !$0.isLetter }.contains { $0 == "test" || $0 == "tests" }
          }
        )
      }
    )
  }

  private struct RESTJobs: Decodable {
    struct Job: Decodable {
      var name: String
      var runAttempt: Int?
      var conclusion: String?
      var createdAt: Date
      var startedAt: Date?
      var completedAt: Date?
      var steps: [Step]?

      private enum CodingKeys: String, CodingKey {
        case name, conclusion, steps
        case runAttempt = "run_attempt"
        case createdAt = "created_at"
        case startedAt = "started_at"
        case completedAt = "completed_at"
      }
    }

    struct Step: Decodable {
      var name: String
      var startedAt: Date?
      var completedAt: Date?

      private enum CodingKeys: String, CodingKey {
        case name
        case startedAt = "started_at"
        case completedAt = "completed_at"
      }
    }

    var jobs: [Job]
  }
}

/// The times of the CI runs that pear read. No worker can write the file, because it is in
/// `state`. pear only adds lines.
struct CIRunStore: Sendable {
  var file: URL

  func add(_ times: CIRunTimes) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    var line = try RunHistory.encoder.encode(times)
    line.append(UInt8(ascii: "\n"))
    try appendLines(line, to: file)
  }

  /// Every run, oldest first. A line that pear cannot read is left out.
  func runs() throws -> [CIRunTimes] {
    guard FileManager.default.fileExists(atPath: file.path) else { return [] }
    return try Data(contentsOf: file).split(separator: UInt8(ascii: "\n")).compactMap {
      try? RunHistory.decoder.decode(CIRunTimes.self, from: $0)
    }
  }
}
