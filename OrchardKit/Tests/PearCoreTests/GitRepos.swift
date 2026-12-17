import Foundation
import Testing

@testable import PearCore

/// A remote on this Mac and a clone of it, for the tests that use real `git`.
///
/// Each process of `git` costs time, and on GitHub's runner several times more than on a Mac
/// mini. So the first test makes the repos once, and each test copies them. git runs without
/// the `xcrun` shim in `/usr/bin`, and without its automatic upkeep after each push and fetch.
struct GitRepos {
  static let identity = [
    "-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false",
  ]

  let remote: URL
  let clone: URL
  /// The empty commit "First", on `main`.
  let first: String
  /// The empty commit "The work" after "First". Only the remote has it, on no branch.
  let work: String

  /// Makes `remote.git` in `home`, and a clone of it at `clone`. The remote has "First" on
  /// each of `branches` too.
  @discardableResult
  init(home: URL, clone: URL, branches: [String] = []) async throws {
    let template = try await Template.shared.repos()
    remote = home.appending(path: "remote.git")
    self.clone = clone
    first = template.first
    work = template.work
    try FileManager.default.copyItem(at: template.remote, to: remote)
    try FileManager.default.createDirectory(
      at: clone.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try FileManager.default.copyItem(at: template.clone, to: clone)
    // The copy of the clone still names the remote of the template.
    let config = clone.appending(path: ".git/config")
    let text = try String(contentsOf: config, encoding: .utf8)
    try Data(text.replacing(template.remote.path, with: remote.path).utf8).write(to: config)
    for branch in branches { try push(first, to: branch) }
  }

  /// Sets a branch of the remote to a commit that the remote has, as
  /// `git push origin <commit>:refs/heads/<branch>` does, without its six processes.
  func push(_ commit: String, to branch: String) throws {
    try Self.write(commit, to: remote.appending(path: "refs/heads/\(branch)"))
    try Self.write(commit, to: clone.appending(path: ".git/refs/remotes/origin/\(branch)"))
  }

  /// Runs `git` with the identity of the tests, and requires it to succeed.
  @discardableResult
  static func git(_ arguments: [String]) async throws -> String {
    let result = try await CommandRunner.local.run(Command("git", identity + arguments))
    try #require(result.exitCode == 0, "\(result.message)")
    return result.text
  }

  private static func write(_ commit: String, to file: URL) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try Data("\(commit)\n".utf8).write(to: file)
  }

  /// The program that `git` in `PATH` starts. `/usr/bin/git` is a shim that looks for it
  /// each time.
  fileprivate static func executable() async throws -> String {
    try await Template.shared.executable()
  }
}

extension CommandRunner {
  /// Like `live`, but starts the program of `git` at once, as `GitRepos` says.
  static let local = CommandRunner { command in
    var command = command
    if command.executable == "git" { command.executable = try await GitRepos.executable() }
    return try await CommandRunner.live.run(command)
  }
}

/// The repos that each test copies. They stay in the temporary folder after the tests, as
/// one small folder for each test run, because nothing runs after the last test.
private actor Template {
  static let shared = Template()

  struct Repos {
    var remote: URL
    var clone: URL
    var first: String
    var work: String
  }

  private var made: Task<Repos, any Error>?
  private var found: Task<String, any Error>?

  func executable() async throws -> String {
    let task =
      found
      ?? Task {
        let result = try await CommandRunner.live.run(Command("git", ["--exec-path"]))
        try #require(result.exitCode == 0, "\(result.message)")
        let program = "\(result.text)/git"
        return FileManager.default.isExecutableFile(atPath: program) ? program : "git"
      }
    found = task
    return try await task.value
  }

  func repos() async throws -> Repos {
    let task = made ?? Task { try await Self.make() }
    made = task
    return try await task.value
  }

  private static func make() async throws -> Repos {
    guard let root = realpath(FileManager.default.temporaryDirectory.path, nil) else {
      throw POSIXError(.ENOENT)
    }
    defer { free(root) }
    let name = "pear-tests-template-\(UUID().uuidString)"
    let folder = URL(filePath: String(cString: root)).appending(path: name)
    let remote = folder.appending(path: "remote.git").path
    let clone = folder.appending(path: "clone").path
    for arguments in [
      ["init", "--quiet", "--bare", "--initial-branch=main", remote],
      ["-C", remote, "config", "receive.autoGC", "false"],
      ["clone", "--quiet", remote, clone],
      ["-C", clone, "config", "maintenance.auto", "false"],
      ["-C", clone, "config", "gc.auto", "0"],
      ["-C", clone, "commit", "--quiet", "--allow-empty", "-m", "First"],
      ["-C", clone, "push", "--quiet", "origin", "HEAD:main"],
    ] {
      try await GitRepos.git(arguments)
    }
    let first = try await GitRepos.git(["-C", clone, "rev-parse", "HEAD"])
    let work = try await GitRepos.git(
      ["-C", remote, "commit-tree", "-p", first, "-m", "The work", "\(first)^{tree}"]
    )
    return Repos(remote: URL(filePath: remote), clone: URL(filePath: clone), first: first, work: work)
  }
}
