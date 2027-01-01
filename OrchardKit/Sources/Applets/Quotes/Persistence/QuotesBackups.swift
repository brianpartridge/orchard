import Dependencies
import Foundation
import Platform
import SQLiteData

/// Copies of Quotes' database, in `Backups/` in Quotes' sandbox directory.
///
/// Each copy is SQLite's online backup into `partial.sqlite` in the folder of
/// the backup, then a rename to its name in one step. So a copy that fails
/// leaves every older backup as it was. The online backup copies only the
/// main database: a sync engine's metadata file stays out, and nothing opens
/// a backup with a sync engine.
enum QuotesBackups {
  /// The backup before a pending migration. Each one replaces the one before.
  static let beforeMigration = "Backups/before-migration/quotes.sqlite"

  /// The folder of the automatic backups, one a day.
  static let automaticFolder = "Backups/automatic"

  /// How many automatic backups Quotes keeps.
  static let automaticKept = 7

  /// The backup that the sync delegate writes when the iCloud account changes,
  /// before it asks the user. A new one replaces it.
  static let whenAskedPath = "Backups/account-change/when-asked.sqlite"

  /// The backup that Quotes writes after the user chose to remove the
  /// favorites from this device, before it removes them. A new one replaces it.
  static let beforeRemovalPath = "Backups/account-change/before-removal.sqlite"

  /// Copies `database` to `path` in the sandbox, through `partial.sqlite` in
  /// the folder of `path`. A backup that was at `path` is replaced. Each kind
  /// of backup that keeps one file, such as ``beforeMigration``, uses this.
  static func copy(_ database: any DatabaseReader, to path: String, files: AppletFiles) throws {
    let partial = partialPath(in: folder(of: path))
    try writePartial(of: database, at: partial, files: files)
    try files.move(partial, over: path)
  }

  /// Writes the automatic backup of `day`, when there is none yet.
  ///
  /// With fewer than ``automaticKept`` backups, the new one gets a new name.
  /// Otherwise it moves over the oldest file, then to its own name. A backup
  /// of a database with no row in `favorites` is `-empty`, and replaces only
  /// an `-empty` one: when there is none, Quotes skips the day's backup.
  /// Deleted favorites count. Only `favorites` counts, because only it syncs:
  /// `deliveries` has a row for every day. Files with other names are never
  /// replaced and never counted.
  ///
  /// - Parameter day: The day, such as `2026-12-27`, from ``day(of:timeZone:)``.
  /// - Returns: The path of the new backup, or `nil` when Quotes wrote none.
  @discardableResult
  static func writeAutomatic(
    of database: any DatabaseReader,
    day: String,
    files: AppletFiles
  ) throws -> String? {
    let partial = partialPath(in: automaticFolder)
    // Makes the folder, so that it lists. It is new only when there is no
    // backup yet, and then this writes one.
    _ = try files.url(for: partial)
    let backups = try files.list(automaticFolder).compactMap(AutomaticBackup.init(path:))
    guard !backups.contains(where: { $0.day == day }) else { return nil }
    let isEmpty = try database.read { try Favorite.all.fetchCount($0) == 0 }
    let path = "\(automaticFolder)/\(AutomaticBackup(day: day, isEmpty: isEmpty).fileName)"
    guard backups.count >= automaticKept else {
      try copy(database, to: path, files: files)
      return path
    }
    guard let oldest = backups.filter({ !isEmpty || $0.isEmpty }).min() else { return nil }
    let replaced = "\(automaticFolder)/\(oldest.fileName)"
    try writePartial(of: database, at: partial, files: files)
    try files.move(partial, over: replaced)
    try files.move(replaced, over: path)
    return path
  }

  /// The name of the day of `date` in `timeZone`, such as `2026-12-27`.
  ///
  /// A day starts at midnight in every calendar, so only the time zone
  /// decides which day it is. The name is in ISO 8601 whatever the device's
  /// calendar, so names sort by day, also across the eras of the Japanese one.
  static func day(of date: Date, timeZone: TimeZone) -> String {
    date.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
  }

  private static func folder(of path: String) -> String {
    path.split(separator: "/").dropLast().joined(separator: "/")
  }

  private static func partialPath(in folder: String) -> String {
    folder.isEmpty ? "partial.sqlite" : "\(folder)/partial.sqlite"
  }

  /// SQLite's online backup of `database` into the file at `partial`. A
  /// partial file from an earlier copy that failed is written over.
  private static func writePartial(of database: any DatabaseReader, at partial: String, files: AppletFiles)
    throws
  {
    let url = try files.url(for: partial)
    let copy = try DatabaseQueue(path: url.path(percentEncoded: false))
    defer { try? copy.close() }
    try database.backup(to: copy)
  }
}

/// A file in ``QuotesBackups/automaticFolder`` whose name is a day, such as
/// `2026-12-27.sqlite` or `2026-12-27-empty.sqlite`.
struct AutomaticBackup: Comparable {
  let day: String
  let isEmpty: Bool

  init(day: String, isEmpty: Bool) {
    self.day = day
    self.isEmpty = isEmpty
  }

  /// The backup at `path`, or `nil` when the file's name is not one of a backup.
  init?(path: String) {
    let name = path.split(separator: "/").last.map(String.init) ?? ""
    guard let match = name.wholeMatch(of: #/([0-9]{4}-[0-9]{2}-[0-9]{2})(-empty)?\.sqlite/#) else {
      return nil
    }
    self.init(day: String(match.1), isEmpty: match.2 != nil)
  }

  var fileName: String {
    "\(day)\(isEmpty ? "-empty" : "").sqlite"
  }

  /// The older day first. Two files of one day sort by name.
  static func < (lhs: Self, rhs: Self) -> Bool {
    (lhs.day, lhs.fileName) < (rhs.day, rhs.fileName)
  }
}

extension DependencyValues {
  /// Writes the day's automatic backup of Quotes' database, from `\.date`
  /// and `\.timeZone`. A database that did not open gets none. A backup that
  /// fails is logged, and Quotes still opens.
  func writeQuotesAutomaticBackup() {
    guard quotesDatabaseStatus == .open else { return }
    do {
      let day = QuotesBackups.day(of: date.now, timeZone: timeZone)
      if let path = try QuotesBackups.writeAutomatic(of: defaultDatabase, day: day, files: appletFiles) {
        appletLogger.info("Wrote the backup \(path, privacy: .public)")
      }
    } catch {
      appletLogger.error("Could not write the day's backup: \(String(describing: error), privacy: .public)")
    }
  }
}
