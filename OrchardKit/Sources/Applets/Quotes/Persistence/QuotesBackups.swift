import Foundation
import Platform
import SQLiteData

/// Copies of Quotes' database, in `Backups/` in Quotes' sandbox directory.
///
/// Each copy is SQLite's online backup into `partial.sqlite` in the folder of
/// the backup, then a rename to its name in one step. So a copy that fails
/// leaves the older backup as it was. The online backup copies only the main
/// database: a sync engine's metadata file stays out, and nothing opens a
/// backup with a sync engine.
enum QuotesBackups {
  /// The backup before a pending migration. Each one replaces the one before.
  static let beforeMigration = "Backups/before-migration/quotes.sqlite"

  /// Copies `database` to `path` in the sandbox, through `partial.sqlite` in
  /// the folder of `path`. A backup that was at `path` is replaced. Each kind
  /// of backup that keeps one file, such as ``beforeMigration``, uses this.
  static func copy(_ database: any DatabaseReader, to path: String, files: AppletFiles) throws {
    let partial = partialPath(in: folder(of: path))
    try writePartial(of: database, at: partial, files: files)
    try files.move(partial, over: path)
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
