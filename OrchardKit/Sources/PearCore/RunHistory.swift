import Foundation

/// One finished run, as one line of `state/history/<date>.jsonl`.
public struct HistoryEntry: Codable, Equatable, Sendable {
  public var run: String
  public var role: Role
  public var worker: String
  public var ticket: Int
  public var pullRequest: Int?
  public var startedAt: Date
  /// Nothing when the supervisor died before it wrote the end.
  public var endedAt: Date?
  /// Nothing when `endedAt` is nothing.
  public var durationSeconds: Int?
  public var outcome: Run.Outcome
  /// The model that `claude` named when it started. Nothing when the log does not say.
  public var model: String?
  /// Why pear stopped the run. Nothing when pear did not stop it.
  public var stopped: StopReason?
  /// What the run used. Nothing when it is not known: `claude` reported nothing, or pear wrote
  /// the line before it kept the cost.
  public var cost: RunCost?
  /// The model that the supervisor asked `claude` for, such as `opus`. Nothing in a line from
  /// before pear kept it, and when nobody named one.
  public var requestedModel: String?
  /// The effort level that the supervisor asked for, or `default`. Nothing in a line from before
  /// pear kept it.
  public var effort: String?
  /// Fable refused the run, so Opus did it. Nothing in a line from before pear kept it.
  public var usedFallbackModel: Bool?

  public init(
    run: String,
    role: Role,
    worker: String,
    ticket: Int,
    pullRequest: Int?,
    startedAt: Date,
    endedAt: Date?,
    outcome: Run.Outcome,
    model: String?,
    stopped: StopReason?,
    cost: RunCost?,
    requestedModel: String? = nil,
    effort: String? = nil,
    usedFallbackModel: Bool? = nil
  ) {
    self.run = run
    self.role = role
    self.worker = worker
    self.ticket = ticket
    self.pullRequest = pullRequest
    self.startedAt = startedAt
    self.endedAt = endedAt
    durationSeconds = endedAt.map { Int($0.timeIntervalSince(startedAt).rounded()) }
    self.outcome = outcome
    self.model = model
    self.stopped = stopped
    self.cost = cost
    self.requestedModel = requestedModel
    self.effort = effort
    self.usedFallbackModel = usedFallbackModel
  }
}

/// The files of finished runs, one for each day. pear only adds lines, and never changes one.
struct RunHistory: Sendable {
  var folder: URL
  /// The days of the file names begin at midnight in this time zone.
  var timeZone: TimeZone

  /// Adds one line for each run that no file has yet. A run goes into the file of the day
  /// when it ended, or of `now` when its end is not known.
  /// - Parameter known: What `runs()` returned. Each file is read once in a tick.
  /// - Returns: The entries that it added.
  @discardableResult
  func append(_ entries: [HistoryEntry], known: Set<String>, now: Date) throws -> [HistoryEntry] {
    var known = known
    let added = entries.filter { known.insert($0.run).inserted }
    let days = Dictionary(grouping: added) { file(for: $0.endedAt ?? now) }
    guard !days.isEmpty else { return [] }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (file, entries) in days.sorted(by: { $0.key.path < $1.key.path }) {
      var data = Data()
      for entry in entries {
        data.append(try Self.encoder.encode(entry))
        data.append(UInt8(ascii: "\n"))
      }
      try appendLines(data, to: file)
    }
    return added
  }

  /// The runs of today and the six days before, newest first. A line that pear cannot read
  /// is left out.
  func lastSevenDays(now: Date) -> [HistoryEntry] { lastDays(7, now: now) }

  /// The runs of today and the `count - 1` days before, newest first. A line that pear cannot
  /// read is left out.
  func lastDays(_ count: Int, now: Date) -> [HistoryEntry] {
    let entries = (0..<count).flatMap { days -> [HistoryEntry] in
      guard let day = calendar.date(byAdding: .day, value: -days, to: now) else { return [] }
      return read(file(for: day))
    }
    return entries.sorted { ($0.endedAt ?? $0.startedAt) > ($1.endedAt ?? $1.startedAt) }
  }

  /// Midnight at the start of the first of the days of `lastSevenDays(now:)`.
  func startOfLastSevenDays(now: Date) -> Date { startOfLastDays(7, now: now) }

  /// Midnight at the start of the first of the days of `lastDays(_:now:)`.
  func startOfLastDays(_ count: Int, now: Date) -> Date {
    calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1 - count, to: now) ?? now)
  }

  /// The ids of every run in every file.
  func runs() throws -> Set<String> {
    guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
      .filter { $0.hasSuffix(".jsonl") && !$0.hasPrefix(".") }
    return Set(names.flatMap { read(folder.appending(path: $0)) }.map(\.run))
  }

  func file(for date: Date) -> URL {
    let day = calendar.dateComponents([.year, .month, .day], from: date)
    let name = String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    return folder.appending(path: "\(name).jsonl")
  }

  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
  }

  private func read(_ file: URL) -> [HistoryEntry] {
    guard let data = try? Data(contentsOf: file) else { return [] }
    return data.split(separator: UInt8(ascii: "\n")).compactMap {
      try? Self.decoder.decode(HistoryEntry.self, from: $0)
    }
  }

  static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return encoder
  }

  static var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}

/// One write at the end of a file of lines. If a crash left half a line, the new lines start on
/// a line of their own, and the half line stays as it is.
func appendLines(_ data: Data, to file: URL) throws {
  let descriptor = open(file.path, O_RDWR | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW_ANY, 0o644)
  guard descriptor >= 0 else { throw POSIXError.last }
  let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
  var info = stat()
  guard fstat(descriptor, &info) == 0 else { throw POSIXError.last }
  var lines = data
  if info.st_size > 0 {
    var last: UInt8 = 0
    guard pread(descriptor, &last, 1, info.st_size - 1) == 1 else { throw POSIXError.last }
    if last != UInt8(ascii: "\n") { lines.insert(UInt8(ascii: "\n"), at: 0) }
  }
  try handle.write(contentsOf: lines)
  try handle.close()
}
