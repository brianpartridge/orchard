import Foundation

extension WorktreeManager {
  /// The salvage branches are `pear/salvage/<issue>-<time>`.
  static let salvagePrefix = "pear/salvage/"

  /// Saves the work of a stopped worker, before a retry starts. Every commit, change and new
  /// file goes to a new branch on GitHub. Then the worktree moves to the quarantine with
  /// `git worktree move`, so git still knows it, and nothing in it is lost, also the ignored
  /// files. The branch of the ticket stays as it is.
  ///
  /// It stops at the first failure, and never tries a push again. The worktree then stays
  /// where it is.
  ///
  /// - Parameter token: pear-robot's token. The push uses it, never Brian's login.
  func salvage(_ worktree: URL, ticket: Int, run: String, at date: Date, token: String) async throws
    -> Salvage
  {
    guard try await exists(worktree) else { return Salvage(at: date) }
    try folder.makeConfig()
    let time = date.formatted(Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted))
    let branch = "\(Self.salvagePrefix)\(ticket)-\(time)"
    // pear-robot's token for the push.
    let environment = commitEnvironment.merging(
      ["GH_TOKEN": token, "GH_CONFIG_DIR": folder.gitHubConfig.path]
    ) { $1 }
    func git(_ arguments: [String], in directory: URL? = worktree) async throws {
      try await self.git(arguments, in: directory, environment: environment)
    }

    // The uncommitted work goes only to the new branch, which keeps the index and the files.
    try await git(["switch", "--quiet", "--create", branch])
    try await git(["add", "--all"])
    let staged = try await self.run(["diff", "--cached", "--quiet"], in: worktree, environment: environment)
    switch staged.exitCode {
    case 0: break
    case 1:
      let message =
        "Save the work of run \(run)\n\npear stopped the worker, and saved its work before a retry."
      try await git(["commit", "--quiet", "--no-verify", "--message", message])
    default: throw Problem.git(staged.message)
    }
    try await git(["push", "--quiet", "--no-verify", "origin", "HEAD:refs/heads/\(branch)"])

    let destination = folder.quarantine.appending(path: "salvage-\(worktree.lastPathComponent)-\(time)")
    do {
      try FileManager.default.createDirectory(at: folder.quarantine, withIntermediateDirectories: true)
      try await git(["worktree", "move", worktree.path, destination.path], in: nil)
    } catch {
      // The work is on GitHub. Brian needs to know that, and where.
      throw Problem.notMoved(path: worktree.path, pushedTo: branch, reason: "\(error)")
    }
    return Salvage(at: date, branch: branch, folder: destination.path)
  }
}
