import Dependencies
import Foundation

/// Moves an applet's data aside instead of deleting it.
///
/// Each move makes one entry, `Quarantine/<id>/<timestamp>/`, that holds the
/// moved data in `data/` and a `reason.json` beside it. `data/` has the same
/// layout as the sandbox. When Settings moves all the applet's data aside,
/// the entry also holds `settings.plist`, the values of its key-value suite.
/// Nothing here deletes or overwrites a file.
///
/// `reason.json` is written before the move, so every entry has a readable
/// record, and a move that throws has left the data where it was. An entry
/// whose `data/` is missing or holds no files is such a failed move: its data
/// is still in the sandbox.
public struct Quarantine: Sendable {
  public let paths: AppletPaths
  @Dependency(\.date.now) private var now
  @Dependency(\.uuid) private var uuid

  /// Reads the date and ids from the dependencies of the caller.
  public init(paths: AppletPaths) {
    self.paths = paths
  }

  /// Moves the whole sandbox directory aside. The applet starts empty after this.
  ///
  /// - Returns: The new entry.
  @discardableResult
  public func moveSandbox(reason: String) throws -> URL {
    try moveSandbox(reason: reason, settings: [:])
  }

  /// Moves the whole sandbox directory aside, with a copy of `settings`, the
  /// values of the applet's key-value suite, in `settings.plist` beside
  /// `data/`. With no settings, the entry has no `settings.plist`.
  ///
  /// The copy is written before the move, so a move that throws has left the
  /// sandbox where it was. The caller clears the suite only after this returns.
  func moveSandbox(reason: String, settings: [String: Any]) throws -> URL {
    guard FileManager.default.fileExists(atPath: paths.sandbox.path(percentEncoded: false)) else {
      throw QuarantineError.nothingToMove
    }
    let movedAt = now
    let entry = try makeEntry(movedAt: movedAt)
    try write(
      QuarantineRecord(applet: paths.id.rawValue, reason: reason, movedAt: movedAt, item: nil),
      in: entry
    )
    if !settings.isEmpty {
      let data = try PropertyListSerialization.data(fromPropertyList: settings, format: .xml, options: 0)
      try data.write(to: entry.appending(component: Self.settingsFile), options: .withoutOverwriting)
    }
    try FileManager.default.moveItem(at: paths.sandbox, to: entry.appending(component: Self.dataFolder))
    return entry
  }

  /// Moves one file or folder of the sandbox aside, to the same path inside `data/`.
  ///
  /// `relativePath` must already be checked to lie inside the sandbox.
  @discardableResult
  func moveItem(_ relativePath: [String], reason: String) throws -> URL {
    let source = relativePath.reduce(paths.sandbox) { $0.appending(component: $1) }
    do {
      _ = try FileManager.default.attributesOfItem(atPath: source.path(percentEncoded: false))
    } catch CocoaError.fileReadNoSuchFile {
      throw QuarantineError.nothingToMove
    }
    let movedAt = now
    let entry = try makeEntry(movedAt: movedAt)
    let item = relativePath.joined(separator: "/")
    try write(
      QuarantineRecord(applet: paths.id.rawValue, reason: reason, movedAt: movedAt, item: item),
      in: entry
    )
    let destination = relativePath.reduce(entry.appending(component: Self.dataFolder)) {
      $0.appending(component: $1)
    }
    try FileManager.default.createDirectory(
      at: destination.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try FileManager.default.moveItem(at: source, to: destination)
    return entry
  }

  static let dataFolder = "data"

  /// The copy of the applet's key-value suite in an entry, as a property list.
  static let settingsFile = "settings.plist"

  /// `20261212T081000Z`, in UTC.
  static let timestampStyle = Date.ISO8601FormatStyle(
    dateSeparator: .omitted,
    dateTimeSeparator: .standard,
    timeSeparator: .omitted,
    timeZone: .gmt
  )

  /// Up to this many names are tried for one move.
  private static let attempts = 16

  /// The names to try, in order, for something moved aside at `date`: the
  /// timestamp, then the timestamp with a short id from `uuid`. `uuid` runs
  /// only when the name before was taken, so a move with no clash never reads `\.uuid`.
  static func stamps(at date: Date, uuid: @escaping () -> UUID) -> some Sequence<String> {
    let stamp = date.formatted(timestampStyle)
    return (0..<attempts).lazy.map { attempt in
      attempt == 0 ? stamp : "\(stamp)-\(uuid().uuidString.suffix(8).lowercased())"
    }
  }

  /// Claims a new entry folder. Creating it without intermediate folders fails
  /// when the name is taken, so two moves can never share an entry. It throws
  /// ``QuarantineError/linked``, and creates nothing, when the quarantine
  /// folders are a symbolic link.
  private func makeEntry(movedAt: Date) throws -> URL {
    guard !paths.quarantineIsALink else { throw QuarantineError.linked }
    try FileManager.default.createDirectory(at: paths.quarantine, withIntermediateDirectories: true)
    for name in Self.stamps(at: movedAt, uuid: { uuid() }) {
      let entry = paths.quarantine.appending(component: name, directoryHint: .isDirectory)
      do {
        try FileManager.default.createDirectory(at: entry, withIntermediateDirectories: false)
        return entry
      } catch CocoaError.fileWriteFileExists {
        continue
      }
    }
    throw QuarantineError.noFreeEntryName
  }

  private func write(_ record: QuarantineRecord, in entry: URL) throws {
    let data = try QuarantineRecord.encoder.encode(record)
    try data.write(to: entry.appending(component: QuarantineRecord.fileName), options: .withoutOverwriting)
  }
}

public enum QuarantineError: Error, Equatable, Sendable {
  /// The sandbox directory, or the item to move, does not exist, so there is
  /// nothing to move aside.
  case nothingToMove
  /// Every name tried for the entry was taken.
  case noFreeEntryName
  /// The `Quarantine` folder, or the applet's folder in it, is a symbolic
  /// link, so the data would move out of the quarantine. Nothing moved.
  case linked
}

/// The `reason.json` of a quarantine entry.
public struct QuarantineRecord: Codable, Equatable, Sendable {
  /// The id of the applet whose data moved.
  public var applet: String
  /// Why the data moved, in words Brian can read in Settings.
  public var reason: String
  public var movedAt: Date
  /// The path of the moved item inside the sandbox, or `nil` when the whole sandbox moved.
  public var item: String?

  public init(applet: String, reason: String, movedAt: Date, item: String?) {
    self.applet = applet
    self.reason = reason
    self.movedAt = movedAt
    self.item = item
  }

  /// Reads the `reason.json` of the entry at `entry`.
  public init(entry: URL) throws {
    let data = try Data(contentsOf: entry.appending(component: Self.fileName))
    self = try Self.decoder.decode(Self.self, from: data)
  }

  public static let fileName = "reason.json"

  static var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return encoder
  }

  static var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }
}
