import Foundation

/// The owner's settings of pear, from `~/Development/pear/settings.json`. Only the owner writes
/// the file, and nothing else sets these values, so the code has no default for any of them.
/// Each tick reads the file again, so a change applies from the next tick.
public struct PearSettings: Codable, Equatable, Sendable, CustomStringConvertible {
  public enum Mode: String, Codable, Sendable, CaseIterable {
    /// pear works.
    case run
    /// pear starts no worker and takes no ticket. Running workers finish.
    case pause
    /// As `pause`, and pear also stops each running worker and saves its work.
    case stop
  }

  /// Who reviews a PR after it leaves draft. The early review before each push does not depend on it.
  public enum Reviewer: String, Codable, Sendable, CaseIterable {
    /// The Claude critic, a worker that pear starts.
    case claude
    /// GitHub Copilot. pear asks for its review as pear-robot.
    case copilot
  }

  public var mode: Mode
  /// Tickets that pear works on at the same time. One that waits for the owner does not count.
  public var workerCount: Int
  /// pear takes no new ticket while this many are open, also when each one waits for the owner.
  public var openTickets: Int
  /// The part of each usage window of the Claude plan that pear keeps for the owner.
  public var usageReservePercent: Int
  /// pear starts no worker with less free disk space. One worktree needs about 5 GB.
  public var neededSpaceGB: Int
  /// pear stops a worker with no log output and no commit for this long.
  public var silenceMinutes: Int
  /// pear stops a worker that runs this long.
  public var runMinutes: Int
  public var prReviewer: Reviewer

  public init(
    mode: Mode,
    workerCount: Int,
    openTickets: Int,
    usageReservePercent: Int,
    neededSpaceGB: Int,
    silenceMinutes: Int,
    runMinutes: Int,
    prReviewer: Reviewer
  ) {
    self.mode = mode
    self.workerCount = workerCount
    self.openTickets = openTickets
    self.usageReservePercent = usageReservePercent
    self.neededSpaceGB = neededSpaceGB
    self.silenceMinutes = silenceMinutes
    self.runMinutes = runMinutes
    self.prReviewer = prReviewer
  }

  var neededSpace: Int { neededSpaceGB * 1_000_000_000 }
  var usageReserve: Double { Double(usageReservePercent) / 100 }
  var silenceLimit: TimeInterval { TimeInterval(silenceMinutes * 60) }
  var runLimit: TimeInterval { TimeInterval(runMinutes * 60) }

  /// Every value, for `pear status` and `pear tick --dry-run`.
  public var description: String {
    "Settings: mode \(mode.rawValue), workerCount \(workerCount), openTickets \(openTickets), "
      + "usageReservePercent \(usageReservePercent), neededSpaceGB \(neededSpaceGB), "
      + "silenceMinutes \(silenceMinutes), runMinutes \(runMinutes), prReviewer \(prReviewer.rawValue)"
  }

  /// Every value, or the problem, as one line.
  public static func line(_ settings: Result<PearSettings, Problem>) -> String {
    switch settings {
    case .success(let values): "\(values)"
    case .failure(let problem): "Error: \(problem). pear acts as in mode stop."
    }
  }

  /// Why pear cannot use the file. pear then acts as in mode `stop`.
  public struct Problem: Error, Equatable, Sendable, CustomStringConvertible {
    public var description: String

    public init(_ description: String) {
      self.description = description
    }
  }

  /// Reads and checks the file. Every key is required, and each value must be in its range.
  /// `workerCount` must also be at most `openTickets`.
  public static func read(file: URL) -> Result<PearSettings, Problem> {
    let data: Data
    do {
      data = try Data(contentsOf: file)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return .failure(Problem("\(file.path) does not exist. Run pear settings --create."))
    } catch {
      return .failure(Problem("pear cannot read \(file.path)"))
    }
    guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      return .failure(Problem("\(file.path) is not a JSON object"))
    }
    let reader = Reader(file: file, object: object)
    do throws(Problem) {
      let settings = PearSettings(
        mode: try reader.choice("mode"),
        workerCount: try reader.number("workerCount", 1...5),
        openTickets: try reader.number("openTickets", 1...5),
        usageReservePercent: try reader.number("usageReservePercent", 0...50),
        neededSpaceGB: try reader.number("neededSpaceGB", 10...200),
        silenceMinutes: try reader.number("silenceMinutes", 10...120),
        runMinutes: try reader.number("runMinutes", 30...480),
        prReviewer: try reader.choice("prReviewer")
      )
      guard settings.workerCount <= settings.openTickets else {
        return .failure(
          Problem(
            "workerCount is \(settings.workerCount), and it must be at most openTickets, which is "
              + "\(settings.openTickets)"
          )
        )
      }
      return .success(settings)
    } catch {
      return .failure(error)
    }
  }

  /// What `pear settings --create` writes: the values of the spec, with mode `pause`, so that pear
  /// starts nothing until the owner sets `run`.
  public static let template = """
    {
      "mode": "pause",
      "workerCount": 1,
      "openTickets": 3,
      "usageReservePercent": 10,
      "neededSpaceGB": 20,
      "silenceMinutes": 30,
      "runMinutes": 120,
      "prReviewer": "claude"
    }

    """

  /// Writes `template` to the file, only when no file exists. It never writes over a file.
  /// - Returns: False when a file exists. Then nothing changed.
  public static func create(file: URL) throws -> Bool {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    do {
      try Data(template.utf8).write(to: file, options: .withoutOverwriting)
      return true
    } catch let error as CocoaError where error.code == .fileWriteFileExists {
      return false
    }
  }

  private struct Reader {
    let file: URL
    let object: [String: Any]

    func value(_ key: String) throws(Problem) -> Any {
      guard let value = object[key] else { throw Problem("\(file.path) has no \(key)") }
      return value
    }

    func choice<Value: RawRepresentable & CaseIterable>(_ key: String) throws(Problem) -> Value
    where Value.RawValue == String {
      let value = try value(key)
      if let name = value as? String, let choice = Value(rawValue: name) { return choice }
      let names = Value.allCases.map(\.rawValue)
      let allowed = names.dropLast().joined(separator: ", ") + " or " + (names.last ?? "")
      throw Problem("\(key) is \(Self.text(of: value)), and it must be \(allowed)")
    }

    func number(_ key: String, _ range: ClosedRange<Int>) throws(Problem) -> Int {
      let value = try value(key)
      // JSON has no type for whole numbers, and `true` reads as the number 1.
      if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
        let whole = Int(exactly: number.doubleValue), range.contains(whole)
      {
        return whole
      }
      throw Problem(
        "\(key) is \(Self.text(of: value)), and it must be a whole number from "
          + "\(range.lowerBound) to \(range.upperBound)"
      )
    }

    /// The value as JSON, so that a number and a string with the same text look different.
    static func text(of value: Any) -> String {
      guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else {
        return "not JSON"
      }
      return String(decoding: data, as: UTF8.self)
    }
  }
}
