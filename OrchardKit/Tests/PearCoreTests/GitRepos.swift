import Foundation
import Testing

@testable import PearCore

/// A remote on this Mac and a clone of it, for the tests that use real `git`.
///
/// Each process of `git` costs time, and on GitHub's runner several times more than on a Mac
/// mini. So the suite trait `.gitTemplate` makes the repos once, before the first test, and
/// each test copies them. git runs without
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

  /// Makes `remote.git` in `home`, a clone of it at `clone`, and pear's mirror of it in the
  /// state of `home`, as the first tick makes it. The remote has "First" on each of `branches`
  /// too.
  init(home: URL, clone: URL, branches: [String] = []) async throws {
    let template = try await Template.shared.repos()
    remote = home.appending(path: "remote.git")
    self.clone = clone
    first = template.first
    work = template.work
    let mirror = PearFolder(home: home).mirror
    try FileManager.default.copyItem(at: template.remote, to: remote)
    for (from, to) in [(template.clone, clone), (template.mirror, mirror)] {
      try FileManager.default.createDirectory(
        at: to.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try FileManager.default.copyItem(at: from, to: to)
    }
    // The copies still name the remote of the template.
    for config in [clone.appending(path: ".git/config"), mirror.appending(path: "config")] {
      let text = try String(contentsOf: config, encoding: .utf8)
      try Data(text.replacing(template.remote.path, with: remote.path).utf8).write(to: config)
    }
    for branch in branches { try push(first, to: branch) }
  }

  /// Makes an empty commit in the remote, as when another clone pushed it.
  func commit(_ message: String, after parent: String) async throws -> String {
    try await Self.commit(message, after: parent, in: remote.path)
  }

  /// Sets a branch of the remote to a commit that the remote has, as a push from another
  /// clone does. `git push` starts six processes.
  func push(_ commit: String, to branch: String) throws {
    let file = remote.appending(path: "refs/heads/\(branch)")
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try Data("\(commit)\n".utf8).write(to: file)
  }

  /// Makes a commit after the tip of `branch` in the remote that writes each file, and moves the
  /// branch to it, as a push from another clone does. It is one process of `git fast-import`,
  /// not a commit in a clone and `git push`.
  /// - Returns: The commit.
  @discardableResult
  func commit(writing files: [String: String], onto branch: String) async throws -> String {
    try await Self.commit(writing: files, onto: branch, in: remote)
  }

  @discardableResult
  static func commit(
    writing files: [String: String],
    onto branch: String,
    in remote: URL
  ) async throws -> String {
    func data(_ text: String) -> String { "data \(text.utf8.count)\n\(text)\n" }
    var stream = "commit refs/heads/\(branch)\nmark :1\ncommitter T <t@example.com> 0 +0000\n"
    stream += data("Change \(files.keys.sorted().joined(separator: ", ")) on \(branch)")
    // `^0`, because fast-import does not let a branch start from itself.
    stream += "from refs/heads/\(branch)^0\n"
    for (path, text) in files.sorted(by: { $0.key < $1.key }) {
      stream += "M 100644 inline \(path)\n" + data(text)
    }
    stream += "\nget-mark :1\n"
    let command = Command("git", ["-C", remote.path, "fast-import", "--quiet"], input: stream)
    let result = try await CommandRunner.local.run(command)
    try #require(result.exitCode == 0, "\(result.message)")
    return result.text
  }

  /// Runs `git` with the identity of the tests, and requires it to succeed.
  @discardableResult
  static func git(_ arguments: [String]) async throws -> String {
    let result = try await CommandRunner.local.run(Command("git", identity + arguments))
    try #require(result.exitCode == 0, "\(result.message)")
    return result.text
  }

  /// Writes an object with false content under the id `id` in a git folder, as a worker can in
  /// the workers' clone. git does not check the hash of an object when it reads it.
  static func plant(_ type: String, _ content: String, as id: String, in git: URL) async throws {
    let arguments = ["--git-dir=\(git.path)", "hash-object", "-w", "-t", type, "--stdin"]
    let result = try await CommandRunner.local.run(Command("git", arguments, input: content))
    try #require(result.exitCode == 0, "\(result.message)")
    func file(_ id: String) -> URL { git.appending(path: "objects/\(id.prefix(2))/\(id.dropFirst(2))") }
    let planted = file(id)
    try #require(!FileManager.default.fileExists(atPath: planted.path))
    try FileManager.default.createDirectory(
      at: planted.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try FileManager.default.copyItem(at: file(result.text), to: planted)
  }

  /// A commit object with these parents and the empty tree.
  static func commitObject(_ message: String, parents: [String]) -> String {
    "tree \(emptyTree)\n" + parents.map { "parent \($0)\n" }.joined()
      + "author T <t@example.com> 0 +0000\ncommitter T <t@example.com> 0 +0000\n\n\(message)\n"
  }

  /// git knows the empty tree without having it.
  private static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

  fileprivate static func commit(_ message: String, after parent: String?, in repo: String) async throws
    -> String
  {
    let parents = parent.map { ["-p", $0] } ?? []
    return try await git(["-C", repo, "commit-tree"] + parents + ["-m", message, emptyTree])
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

/// Makes the repos of `GitRepos` before the first test of the suite starts. The work happens
/// once for the test run, so it belongs to no one test: without this, the first test of the
/// run pays for it, and on a slow runner that goes over a test's budget of 1 second.
struct GitTemplateTrait: SuiteTrait, TestScoping {
  func provideScope(
    for test: Test,
    testCase: Test.Case?,
    performing function: @Sendable () async throws -> Void
  ) async throws {
    _ = try await Template.shared.repos()
    try await function()
  }
}

extension Trait where Self == GitTemplateTrait {
  /// For each suite that uses `GitRepos` or `CommandRunner.local`.
  static var gitTemplate: Self { Self() }
}

/// A home folder with repos and worktrees that many tests of a suite start from. The suite trait
/// `.prepared` makes it once, with real `git` and the real `WorktreeManager`, and each test gets
/// a copy of its own. So a test pays only for the commands that it is about.
actor HomeTemplate {
  /// The commits that the tests of the template name.
  typealias Commits = [String: String]

  private let make: @Sendable (_ home: URL) async throws -> Commits
  private var made: Task<(home: URL, commits: Commits), any Error>?

  init(_ make: @escaping @Sendable (_ home: URL) async throws -> Commits) { self.make = make }

  @discardableResult
  func prepare() async throws -> (home: URL, commits: Commits) {
    let task =
      made
      ?? Task { [make] in
        let home = try Template.folder()
        return (home, try await make(home))
      }
    made = task
    return try await task.value
  }

  /// Puts a copy of the remote, the clones, the worktrees and the quarantine of the template in
  /// `home`, in place of what is there, such as the repos of `GitRepos`. Everything else in
  /// `home` stays.
  func copy(to home: URL) async throws -> Commits {
    let template = try await prepare()
    let files = FileManager.default
    func folders(_ home: URL) -> [URL] {
      let folder = PearFolder(home: home)
      return [
        home.appending(path: "remote.git"), folder.mainClone, folder.workersClone, folder.mirror,
        folder.worktrees, folder.quarantine,
      ]
    }
    try files.createDirectory(
      at: PearFolder(home: home).mirror.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    for (from, to) in zip(folders(template.home), folders(home)) where files.fileExists(atPath: from.path) {
      if files.fileExists(atPath: to.path) { try files.removeItem(at: to) }
      try files.copyItem(at: from, to: to)
    }

    // git writes full paths in some files. The copies still name the template.
    @discardableResult
    func correct(_ file: URL) throws -> String {
      let text = try String(contentsOf: file, encoding: .utf8)
        .replacing(template.home.path, with: home.path)
      try Data(text.utf8).write(to: file)
      return text.trimmingCharacters(in: .newlines)
    }
    let target = PearFolder(home: home)
    for git in [
      target.mainClone.appending(path: ".git"), target.workersClone.appending(path: ".git"), target.mirror,
    ] {
      guard files.fileExists(atPath: git.path) else { continue }
      try correct(git.appending(path: "config"))
      let worktrees = git.appending(path: "worktrees")
      guard files.fileExists(atPath: worktrees.path) else { continue }
      for name in try files.contentsOfDirectory(atPath: worktrees.path) {
        // It holds the path of the `.git` file of the worktree, which names this folder.
        let link = try correct(worktrees.appending(path: "\(name)/gitdir"))
        try correct(URL(filePath: link))
      }
    }
    return template.commits
  }
}

/// Makes each home template before the first test of the suite starts, for the reason that
/// `GitTemplateTrait` gives.
struct HomeTemplateTrait: SuiteTrait, TestScoping {
  let templates: [HomeTemplate]

  func provideScope(
    for test: Test,
    testCase: Test.Case?,
    performing function: @Sendable () async throws -> Void
  ) async throws {
    for template in templates { try await template.prepare() }
    try await function()
  }
}

extension Trait where Self == HomeTemplateTrait {
  static func prepared(_ templates: HomeTemplate...) -> Self { Self(templates: templates) }
}

extension WorktreeManager {
  /// Makes worktrees with real `git`, and changes nothing in Time Machine.
  static func local(_ folder: PearFolder) -> WorktreeManager {
    WorktreeManager(
      folder: folder,
      runner: CommandRunner { command in
        command.executable == "tmutil" ? CommandResult() : try await CommandRunner.local.run(command)
      }
    )
  }
}

/// The repos that each test copies. They stay in the temporary folder after the tests, as
/// a few small folders for each test run, because nothing runs after the last test.
private actor Template {
  static let shared = Template()

  struct Repos {
    var remote: URL
    var clone: URL
    var mirror: URL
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

  /// A new folder for one template.
  static func folder() throws -> URL {
    // The path of the temporary folder has a link in it, and pear refuses links.
    guard let root = realpath(FileManager.default.temporaryDirectory.path, nil) else {
      throw POSIXError(.ENOENT)
    }
    defer { free(root) }
    let folder = URL(filePath: String(cString: root)).appending(
      path: "pear-tests-template-\(UUID().uuidString)"
    )
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// With as few processes as it can: the first suite with `.gitTemplate` waits for them.
  private static func make() async throws -> Repos {
    let folder = try folder()
    let remote = folder.appending(path: "remote.git")
    let clone = folder.appending(path: "clone")
    try await GitRepos.git(["init", "--quiet", "--bare", "--template=", "--initial-branch=main", remote.path])
    try append("[receive]\n\tautoGC = false\n", to: remote.appending(path: "config"))
    let first = try await GitRepos.commit("First", after: nil, in: remote.path)
    try Data("\(first)\n".utf8).write(to: remote.appending(path: "refs/heads/main"))
    try await GitRepos.git(["clone", "--quiet", "--template=", remote.path, clone.path])
    try append("[maintenance]\n\tauto = false\n[gc]\n\tauto = 0\n", to: clone.appending(path: ".git/config"))
    // Without git's own template, each copy has 16 sample files less. Tests write in `info`.
    try FileManager.default.createDirectory(
      at: clone.appending(path: ".git/info"),
      withIntermediateDirectories: true
    )
    let mirror = folder.appending(path: "mirror.git")
    try await GitRepos.git(["clone", "--quiet", "--bare", "--template=", remote.path, mirror.path])
    try append("[maintenance]\n\tauto = false\n[gc]\n\tauto = 0\n", to: mirror.appending(path: "config"))
    // After the clones, which copy every object of a remote on this Mac.
    let work = try await GitRepos.commit("The work", after: first, in: remote.path)
    return Repos(remote: remote, clone: clone, mirror: mirror, first: first, work: work)
  }

  private static func append(_ text: String, to file: URL) throws {
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(text.utf8))
    try handle.close()
  }
}
