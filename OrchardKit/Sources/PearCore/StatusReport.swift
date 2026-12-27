import Foundation

/// Writes the files of the status page, and makes what `pear status --json` prints.
public struct StatusReport: Sendable {
  var folder: PearFolder
  var config: PearConfig
  /// The day of each history file begins at midnight in this time zone.
  var timeZone: TimeZone

  public init(
    folder: PearFolder = PearFolder(),
    config: PearConfig = PearConfig(),
    timeZone: TimeZone = .current
  ) {
    self.folder = folder
    self.config = config
    self.timeZone = timeZone
  }

  private var store: RunStore { RunStore(folder: folder.runs) }
  private var history: RunHistory { RunHistory(folder: folder.history, timeZone: timeZone) }

  /// The tickets and PRs of `snapshot`, with the workers of the last tick and the history on the
  /// disk. It changes no file and takes no lock, so it can run during a tick.
  public func current(
    snapshot: Snapshot,
    settings: Result<PearSettings, PearSettings.Problem>,
    now: Date
  ) -> StatusFile {
    let last = lastNow()
    return StatusFile(
      snapshot: snapshot,
      settings: settings,
      workers: last?.workers ?? [],
      history: history.lastSevenDays(now: now),
      ciRestarts: ciRestarts(now: now),
      shipping: shipping(),
      lastTick: last?.lastTick,
      generatedAt: now,
      timeZone: timeZone,
      config: config,
      home: folder.home
    )
  }

  /// Adds each run that ended to the history, then writes the end of each running log and
  /// `www/status.json`. Each of the last two goes to a temporary name first, then replaces the
  /// old file, so the page never reads half a file. Only the tick calls this.
  func write(snapshot: Snapshot, settings: Result<PearSettings, PearSettings.Problem>, now: Date) throws {
    let records = try store.records()
    let live = records.filter(\.isLive).map(\.record)
    let finished = records.filter { !$0.isLive && $0.record.outcome != nil }.map(\.record)
    // Only the new ones, because each entry reads the whole log for the model.
    let known = try history.runs()
    let entries = try finished.filter { !known.contains($0.id) }.compactMap { try entry($0) }
    let added = Set(try history.append(entries, known: known, now: now).map(\.run))

    // A run that ended since the last tick gets the end of its log once more, when the page showed
    // it. An older run gets no tail: the page shows only running workers.
    let shown = Set(lastNow()?.workers.map(\.run) ?? [])
    func wasShown(_ record: RunRecord) -> Bool {
      shown.contains(record.id) || FileManager.default.fileExists(atPath: tail(of: record).path)
    }

    var workers: [StatusFile.Worker] = []
    for record in live + finished.filter({ added.contains($0.id) && wasShown($0) }) {
      let lines = LogTail.lines(of: folder.log(of: record))
      let page = lines.map { LogTail.page(of: $0, home: folder.home) } ?? LogTail.noLog + "\n"
      try save(Data(page.utf8), to: tail(of: record))
      if !added.contains(record.id) { workers.append(worker(record, lines: lines ?? [])) }
    }

    let status = StatusFile(
      snapshot: snapshot,
      settings: settings,
      workers: workers,
      history: history.lastSevenDays(now: now),
      ciRestarts: ciRestarts(now: now),
      shipping: shipping(),
      lastTick: now,
      generatedAt: now,
      timeZone: timeZone,
      config: config,
      home: folder.home
    )
    try save(try StatusFile.encoder.encode(status), to: folder.statusFile)
    try save(try MetricsFile.encoder.encode(metrics(now: now)), to: folder.metricsFile)
  }

  /// The metrics of the last 30 days, from the history and the files of the metrics. A file that
  /// pear cannot read counts as empty, so that the page still shows the rest.
  func metrics(now: Date) -> MetricsFile {
    MetricsFile(
      tickets: (try? TrackedTicketStore(file: folder.trackedTickets).load()) ?? [],
      ciRuns: (try? CIRunStore(file: folder.ciRuns).runs()) ?? [],
      history: history.lastDays(MetricsFile.days, now: now),
      since: history.startOfLastDays(MetricsFile.days, now: now),
      generatedAt: now,
      config: config,
      home: folder.home
    )
  }

  /// The restarts of CI jobs on the days of the history, newest first.
  private func ciRestarts(now: Date) -> [CIRestart] {
    CIRestartStore(file: folder.ciRestarts).restarts(since: history.startOfLastSevenDays(now: now))
  }

  /// What the last check of the shipped builds found. Empty when pear cannot read it.
  private func shipping() -> ShippingRecord {
    (try? ShippingStore(file: folder.shipping).load()) ?? ShippingRecord()
  }

  private func tail(of record: RunRecord) -> URL {
    folder.www.appending(path: PearFolder.tailPath(of: record.id))
  }

  private func worker(_ record: RunRecord, lines: [Data]) -> StatusFile.Worker {
    StatusFile.Worker(
      run: record.id,
      role: record.request.role,
      worker: record.request.worker,
      ticket: record.request.ticket,
      pullRequest: record.request.pullRequest,
      model: LogTail.model(in: folder.log(of: record)),
      startedAt: record.startedAt,
      lastLine: LogTail.readableLines(of: lines, home: folder.home).last,
      tail: PearFolder.tailPath(of: record.id)
    )
  }

  /// Nothing while pear has not judged the run.
  private func entry(_ record: RunRecord) throws -> HistoryEntry? {
    guard let outcome = record.outcome else { return nil }
    return HistoryEntry(
      run: record.id,
      role: record.request.role,
      worker: record.request.worker,
      ticket: record.request.ticket,
      pullRequest: record.request.pullRequest,
      startedAt: record.startedAt,
      endedAt: record.endedAt,
      outcome: outcome,
      model: LogTail.model(in: folder.log(of: record)),
      stopped: try store.loadStop(id: record.id)?.reason,
      cost: record.cost,
      requestedModel: record.requestedModel,
      effort: record.effort,
      usedFallbackModel: record.usedFallbackModel
    )
  }

  /// The part `now` of the file on the disk. Nothing when there is none, or it cannot be read.
  private func lastNow() -> StatusFile.Now? {
    struct Saved: Decodable { var now: StatusFile.Now }
    guard let data = try? Data(contentsOf: folder.statusFile) else { return nil }
    return (try? StatusFile.decoder.decode(Saved.self, from: data))?.now
  }

  private func save(_ data: Data, to file: URL) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    // `.atomic` writes to a temporary name, then renames.
    try data.write(to: file, options: .atomic)
  }
}
