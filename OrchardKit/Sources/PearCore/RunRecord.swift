import Foundation

/// What pear writes down about one run.
public struct RunRecord: Codable, Equatable, Sendable {
  /// It is also the name of the files of this run.
  public var id: String
  public var request: WorkerRequest
  /// The branch of the ticket. It stays the same when the title of the ticket changes.
  public var branch: String
  /// The folder that the worker works in.
  public var worktree: String
  public var prompt: String
  public var isHighRisk: Bool
  public var startedAt: Date
  /// Nothing while the worker runs, and when the supervisor died.
  public var endedAt: Date?
  /// Nothing when `claude` did not start. The log then says why.
  public var exitCode: Int32?
  /// Fable refused the run, so Opus did it.
  public var usedFallbackModel = false
  /// The model that the supervisor asked `claude` for in the last try, such as `opus`: its flag,
  /// or the one of the agent file. Nothing before the first try, and when neither names one.
  public var requestedModel: String?
  /// The effort level of the last try: its flag, the one of the agent file, or `default`.
  public var effort: String?
  /// When the usage limit of Claude ends. Nothing when the limit did not stop the run.
  public var usageLimitEndsAt: Date?
  /// The newest use of the Claude plan that the worker saw. Nothing when it saw none.
  public var usage: [UsageWindow]?
  /// What the run used, with every try of `claude`. Nothing when no try reported it.
  public var cost: RunCost?
  /// What pear decided about the run after it ended.
  public var outcome: Run.Outcome?
  /// The process id of the supervisor, which is also the id of its session. Nothing when the
  /// supervisor does not lead a session of its own, because then pear cannot stop it alone.
  public var session: Int32?
  /// What pear did with the work after it stopped the worker. pear writes this only after the
  /// supervisor ended.
  public var salvage: Salvage?
  /// The verdict that a critic ended with, before pear checked it. Nothing for the other roles,
  /// and when the critic ended without one that pear can read.
  public var verdict: CriticVerdict?
  /// When pear posted the findings of the verdict on the PR. It posts them once.
  public var reviewPostedAt: Date?

  public init(
    id: String,
    request: WorkerRequest,
    branch: String,
    worktree: String,
    prompt: String,
    isHighRisk: Bool,
    startedAt: Date
  ) {
    self.id = id
    self.request = request
    self.branch = branch
    self.worktree = worktree
    self.prompt = prompt
    self.isHighRisk = isHighRisk
    self.startedAt = startedAt
  }
}

/// The run records on this Mac, and the locks that show which runs live.
public struct RunStore: Sendable {
  public enum Problem: Error, Equatable, CustomStringConvertible {
    case badID(String)

    public var description: String {
      switch self {
      case .badID(let id): "\"\(id)\" is not the id of a run."
      }
    }
  }

  public var folder: URL

  public init(folder: URL) {
    self.folder = folder
  }

  public func save(_ record: RunRecord) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    // `.atomic` writes to a temporary name, then renames.
    try encoder.encode(record).write(to: try file(id: record.id, "json"), options: .atomic)
  }

  public func load(id: String) throws -> RunRecord {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let record = try decoder.decode(RunRecord.self, from: Data(contentsOf: try file(id: id, "json")))
    // The id in the file names the log, so it must be the one that was checked.
    guard record.id == id else { throw Problem.badID(record.id) }
    return record
  }

  /// The ids of every run, oldest first for one ticket and role.
  public func ids() throws -> [String] {
    guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(atPath: folder.path)
      .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
      .map { String($0.dropLast(".json".count)) }
      .sorted()
  }

  /// Every record, with whether its supervisor lives.
  ///
  /// The check takes the lock of each run for a moment, and a supervisor that starts in that
  /// moment fails. So `pear status` does not call it.
  func records() throws -> [(record: RunRecord, isLive: Bool)] {
    try ids().map { id in
      // Before the record: the supervisor writes the end, then lets the lock go.
      let isLive = try isLive(id: id)
      return (try load(id: id), isLive)
    }
  }

  /// When and why pear stopped a run. It has a file of its own, because the supervisor still
  /// writes the record after the stop, and would write over it.
  public struct Stop: Codable, Equatable, Sendable {
    public var at: Date
    public var reason: StopReason
  }

  public func saveStop(_ stop: Stop, id: String) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try encoder.encode(stop).write(to: try file(id: id, "stop"), options: .atomic)
  }

  /// Nothing when pear did not stop the run.
  public func loadStop(id: String) throws -> Stop? {
    let file = try file(id: id, "stop")
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(Stop.self, from: Data(contentsOf: file))
  }

  /// Nothing when another process has the lock.
  public func lock(id: String) throws -> RunLock? {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return try RunLock(file: try file(id: id, "lock"))
  }

  /// True while the supervisor of the run lives. This is also right after a restart
  /// of the Mac, and when another process got the same process id.
  public func isLive(id: String) throws -> Bool {
    let lock = try file(id: id, "lock")
    guard FileManager.default.fileExists(atPath: lock.path) else { return false }
    guard let free = try RunLock(file: lock) else { return true }
    free.unlock()
    return false
  }

  /// The id comes from the command line, so it may not lead out of the folder.
  func file(id: String, _ type: String) throws -> URL {
    guard !id.isEmpty, !id.hasPrefix("."), !id.contains("/") else { throw Problem.badID(id) }
    return folder.appending(path: "\(id).\(type)")
  }
}

/// Holds a lock on a file until `unlock`, or until each process that has it lets it go.
public final class RunLock: Sendable {
  /// Where a supervisor finds the lock that its starter took for it.
  static let inheritedDescriptor: Int32 = 3

  let descriptor: Int32

  init?(file: URL) throws {
    descriptor = open(file.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw POSIXError.last }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      // `deinit` runs after this too, so it closes the file. A second close here could
      // close a file that another thread opened in between.
      let error = POSIXError.last
      if error.code == .EWOULDBLOCK { return nil }
      throw error
    }
  }

  /// The lock that this process got from its starter. Nothing when it got none.
  init?(inheritedFor file: URL) {
    var inherited = stat()
    var expected = stat()
    guard
      fstat(Self.inheritedDescriptor, &inherited) == 0, stat(file.path, &expected) == 0,
      inherited.st_dev == expected.st_dev, inherited.st_ino == expected.st_ino,
      flock(Self.inheritedDescriptor, LOCK_EX | LOCK_NB) == 0
    else { return nil }
    descriptor = Self.inheritedDescriptor
  }

  /// Lets the lock go for every process that has it. A starter never calls this.
  ///
  /// A close is not enough. A program that starts at that moment can have a copy.
  func unlock() { flock(descriptor, LOCK_UN) }

  deinit { close(descriptor) }
}

extension POSIXError {
  static var last: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
