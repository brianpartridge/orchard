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

  /// The status as the last tick saw it, with the runs of now. It changes no file.
  public func current(snapshot: Snapshot, now: Date) throws -> StatusFile {
    let runs = try readRuns()
    return StatusFile(
      snapshot: snapshot,
      workers: runs.live.map { worker($0, lines: LogTail.lines(of: folder.log(of: $0)) ?? []) },
      history: history.lastSevenDays(now: now),
      lastTick: lastTick(),
      generatedAt: now,
      config: config,
      home: folder.home
    )
  }

  /// Adds each run that ended to the history, then writes the end of each running log and
  /// `www/status.json`. Each of the last two goes to a temporary name first, then replaces the
  /// old file, so the page never reads half a file.
  func write(snapshot: Snapshot, now: Date) throws {
    let runs = try readRuns()
    // Only the new ones, because each entry reads the whole log for the model.
    let known = try history.runs()
    let entries = try runs.finished.filter { !known.contains($0.id) }.compactMap { try entry($0) }
    let added = Set(try history.append(entries, now: now).map(\.run))

    var workers: [StatusFile.Worker] = []
    // A run that ended in this tick gets the end of its log once more.
    for record in runs.live + runs.finished.filter({ added.contains($0.id) }) {
      let lines = LogTail.lines(of: folder.log(of: record))
      let page = lines.map { LogTail.page(of: $0, home: folder.home) } ?? LogTail.noLog + "\n"
      try save(Data(page.utf8), to: folder.www.appending(path: PearFolder.tailPath(of: record.id)))
      if runs.live.contains(where: { $0.id == record.id }) {
        workers.append(worker(record, lines: lines ?? []))
      }
    }

    let status = StatusFile(
      snapshot: snapshot,
      workers: workers,
      history: history.lastSevenDays(now: now),
      lastTick: now,
      generatedAt: now,
      config: config,
      home: folder.home
    )
    try save(try StatusFile.encoder.encode(status), to: folder.statusFile)
  }

  private func readRuns() throws -> (live: [RunRecord], finished: [RunRecord]) {
    var live: [RunRecord] = []
    var finished: [RunRecord] = []
    for id in try store.ids() {
      // Before the record: the supervisor writes the end, then lets the lock go.
      let isLive = try store.isLive(id: id)
      let record = try store.load(id: id)
      if isLive {
        live.append(record)
      } else if record.outcome != nil {
        finished.append(record)
      }
    }
    return (live, finished)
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
      stopped: try store.loadStop(id: record.id)?.reason
    )
  }

  /// The tick of the file on the disk. Nothing when there is none, or it cannot be read.
  private func lastTick() -> Date? {
    struct Saved: Decodable {
      struct Now: Decodable { var lastTick: Date? }
      var now: Now
    }
    guard let data = try? Data(contentsOf: folder.statusFile) else { return nil }
    return (try? StatusFile.decoder.decode(Saved.self, from: data))?.now.lastTick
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
