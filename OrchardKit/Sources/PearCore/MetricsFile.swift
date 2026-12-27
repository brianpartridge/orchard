import Foundation

/// `www/metrics.json`: how pear did in the last 30 days, which the status page shows. The tick
/// computes every number, so the page only shows them.
///
/// A new field that a reader can do without keeps `schemaVersion`. A change that an older
/// reader would get wrong needs a new version.
public struct MetricsFile: Codable, Equatable, Sendable {
  public static let currentSchemaVersion = 1
  /// The days of the metrics: today and the days before.
  public static let days = 30
  /// The name of a model or a reviewer that pear does not know.
  public static let unknown = "unknown"

  public var schemaVersion = Self.currentSchemaVersion
  /// When pear wrote this file.
  public var generatedAt: Date
  /// Midnight at the start of the first day, in the time zone of the Mac.
  public var since: Date
  /// The median and the slowest value of each metric, for every model together and for each model.
  public var summaries: [Summary]
  /// The tickets whose PR merged since `since`, newest first.
  public var tickets: [TicketRow]
  /// The CI runs that ended since `since`, newest first.
  public var ciRuns: [CIRunRow]
  /// The runs of workers that ended since `since`, newest first.
  public var runs: [RunRow]

  public enum Metric: String, Codable, Sendable, CaseIterable {
    /// Seconds from the claim of a ticket to the merge of its PR.
    case timeToMerge
    /// Seconds of `timeToMerge` that the ticket waited for the owner.
    case ownerWait
    /// The commits of a ticket's PRs that a PR reviewer finished.
    case reviewRounds
    /// Seconds from the time GitHub queued a CI job to the time a runner started it. The longest
    /// job of each run.
    case runnerWait
    /// Seconds of the build steps of a CI run.
    case buildTime
    /// Seconds of the test steps of a CI run.
    case testTime
    /// Seconds of a run of a worker.
    case runTime
  }

  public struct Summary: Codable, Equatable, Sendable {
    public var metric: Metric
    /// Nothing for every model together.
    public var model: String?
    /// The values that count.
    public var count: Int
    public var median: Double
    /// The highest value.
    public var slowest: Double
  }

  public struct TicketRow: Codable, Equatable, Sendable {
    public var ticket: Int
    public var title: String
    public var url: String
    public var pullRequest: Int?
    public var claimedAt: Date
    public var mergedAt: Date
    public var seconds: Int
    public var ownerWaitSeconds: Int
    public var reviewRounds: Int
    /// The rounds of each reviewer, by `claude`, `copilot` or `unknown`.
    public var reviewers: [String: Int]
    /// The model of the newest implementer run of the ticket.
    public var model: String
  }

  public struct CIRunRow: Codable, Equatable, Sendable {
    public var pullRequest: Int
    public var run: Int
    public var attempt: Int?
    public var url: String
    public var completedAt: Date?
    /// Nothing when no runner started a job.
    public var runnerWaitSeconds: Int?
    /// Nothing when the run has no build step.
    public var buildSeconds: Int?
    /// Nothing when the run has no test step.
    public var testSeconds: Int?
    /// The model of the newest implementer run of the PR's ticket.
    public var model: String
  }

  public struct RunRow: Codable, Equatable, Sendable {
    public var run: String
    public var role: Role
    public var ticket: Int
    public var pullRequest: Int?
    public var startedAt: Date
    public var endedAt: Date?
    public var durationSeconds: Int?
    /// The model and its version, as `claude` named it, or `unknown`.
    public var model: String
    /// What the supervisor asked for. Nothing in a line from before pear kept it.
    public var requestedModel: String?
    public var effort: String?
    public var usedFallbackModel: Bool?
  }

  public static var encoder: JSONEncoder { StatusFile.encoder }
  public static var decoder: JSONDecoder { StatusFile.decoder }
}

extension MetricsFile {
  /// Builds the file from values. It does no input or output.
  ///
  /// - Parameters:
  ///   - history: The runs of the days of the file, and maybe more.
  ///   - home: Text that has this path gets `~` for it.
  init(
    tickets: [TrackedTicket],
    ciRuns: [CIRunTimes],
    history: [HistoryEntry],
    since: Date,
    generatedAt: Date,
    config: PearConfig,
    home: URL
  ) {
    let history = history.filter { ($0.endedAt ?? $0.startedAt) >= since }
    func modelOfTicket(_ ticket: Int?) -> String {
      history.filter { $0.role == .implementer && $0.ticket == ticket }
        .max { $0.startedAt < $1.startedAt }?.model ?? Self.unknown
    }
    func ticketOfPullRequest(_ pullRequest: Int) -> Int? {
      tickets.first { $0.pullRequest == pullRequest }?.ticket
        ?? history.first { $0.pullRequest == pullRequest && $0.role.worksOnTickets }?.ticket
    }
    let repo = "https://github.com/\(config.owner)/\(config.repo)"

    self.generatedAt = generatedAt
    self.since = since
    self.tickets = tickets.compactMap { ticket -> TicketRow? in
      guard let mergedAt = ticket.mergedAt, mergedAt >= since else { return nil }
      return TicketRow(
        ticket: ticket.ticket,
        title: Redaction.clean(ticket.title, home: home),
        url: "\(repo)/issues/\(ticket.ticket)",
        pullRequest: ticket.pullRequest,
        claimedAt: ticket.claimedAt,
        mergedAt: mergedAt,
        seconds: max(0, Int(mergedAt.timeIntervalSince(ticket.claimedAt).rounded())),
        ownerWaitSeconds: ticket.ownerWaitSeconds,
        reviewRounds: ticket.reviewRounds.count,
        reviewers: Dictionary(grouping: ticket.reviewRounds) { $0.reviewer?.rawValue ?? Self.unknown }
          .mapValues(\.count),
        model: modelOfTicket(ticket.ticket)
      )
    }
    .sorted { $0.mergedAt > $1.mergedAt }
    self.ciRuns = ciRuns.compactMap { times -> CIRunRow? in
      guard let completedAt = times.completedAt, completedAt >= since else { return nil }
      return CIRunRow(
        pullRequest: times.pullRequest,
        run: times.run,
        attempt: times.attempt,
        url: "\(repo)/actions/runs/\(times.run)",
        completedAt: completedAt,
        runnerWaitSeconds: times.runnerWaitSeconds,
        buildSeconds: times.buildSeconds,
        testSeconds: times.testSeconds,
        model: modelOfTicket(ticketOfPullRequest(times.pullRequest))
      )
    }
    .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    runs = history.map { entry in
      RunRow(
        run: entry.run,
        role: entry.role,
        ticket: entry.ticket,
        pullRequest: entry.pullRequest,
        startedAt: entry.startedAt,
        endedAt: entry.endedAt,
        durationSeconds: entry.durationSeconds,
        model: entry.model ?? Self.unknown,
        requestedModel: entry.requestedModel,
        effort: entry.effort,
        usedFallbackModel: entry.usedFallbackModel
      )
    }

    let values: [(Metric, [(model: String, value: Int?)])] = [
      (.timeToMerge, self.tickets.map { ($0.model, $0.seconds) }),
      (.ownerWait, self.tickets.map { ($0.model, $0.ownerWaitSeconds) }),
      (.reviewRounds, self.tickets.map { ($0.model, $0.reviewRounds) }),
      (.runnerWait, self.ciRuns.map { ($0.model, $0.runnerWaitSeconds) }),
      (.buildTime, self.ciRuns.map { ($0.model, $0.buildSeconds) }),
      (.testTime, self.ciRuns.map { ($0.model, $0.testSeconds) }),
      (.runTime, runs.map { ($0.model, $0.durationSeconds) }),
    ]
    summaries = values.flatMap { metric, rows -> [Summary] in
      let known = rows.compactMap { row in row.value.map { (model: row.model, value: $0) } }
      let models = Set(known.map(\.model)).sorted()
      let groups =
        [(nil, known.map(\.value))]
        + models.map { model in
          (Optional(model), known.filter { $0.model == model }.map(\.value))
        }
      return groups.compactMap { model, values in Summary(metric: metric, model: model, values: values) }
    }
  }
}

extension MetricsFile.Summary {
  /// Nothing for no values. The median of an even count is the mean of the two in the middle.
  init?(metric: MetricsFile.Metric, model: String?, values: [Int]) {
    guard let slowest = values.max() else { return nil }
    let sorted = values.sorted()
    let middle = sorted.count / 2
    let median =
      sorted.count.isMultiple(of: 2)
      ? Double(sorted[middle - 1] + sorted[middle]) / 2 : Double(sorted[middle])
    self.init(metric: metric, model: model, count: values.count, median: median, slowest: Double(slowest))
  }
}
