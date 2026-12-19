import Foundation

/// pear started CI jobs again that GitHub cancelled before their first step. One line of
/// `state/ci-restarts.jsonl`.
public struct CIRestart: Codable, Equatable, Sendable {
  public var pullRequest: Int
  /// The head commit of the PR.
  public var sha: String
  /// The id of the CI run.
  public var run: Int
  /// The names of the jobs, in order.
  public var jobs: [String]
  public var at: Date

  public init(pullRequest: Int, sha: String, run: Int, jobs: [String], at: Date) {
    self.pullRequest = pullRequest
    self.sha = sha
    self.run = run
    self.jobs = jobs
    self.at = at
  }
}

/// The file of the restarts of CI jobs. No worker can write it, because it is in `state`.
/// pear only adds lines.
struct CIRestartStore: Sendable {
  var file: URL

  func add(_ restart: CIRestart) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    var line = try RunHistory.encoder.encode(restart)
    line.append(UInt8(ascii: "\n"))
    try appendLines(line, to: file)
  }

  /// Every restart, oldest first. A line that pear cannot read is left out.
  func restarts() throws -> [CIRestart] {
    guard FileManager.default.fileExists(atPath: file.path) else { return [] }
    return try Data(contentsOf: file).split(separator: UInt8(ascii: "\n")).compactMap {
      try? RunHistory.decoder.decode(CIRestart.self, from: $0)
    }
  }

  /// The restarts since `date`, newest first. Nothing when pear cannot read the file.
  func restarts(since date: Date) -> [CIRestart] {
    ((try? restarts()) ?? []).filter { $0.at >= date }.sorted { $0.at > $1.at }
  }
}
