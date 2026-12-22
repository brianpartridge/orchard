import Foundation
import Testing

@testable import PearCore

fileprivate extension HomeTemplate {
  /// A worktree with a commit that nobody pushed, a changed file and a new file.
  static let stoppedWork = HomeTemplate { home in
    let folder = PearFolder(home: home)
    let repos = try await GitRepos(home: home, clone: folder.workersClone)
    let worktree = try await WorktreeManager.local(folder).prepare(
      request(.implementer, "1"),
      branch: "pear/1-a-ticket"
    )
    let git = ["-C", worktree.path]
    let file = worktree.appending(path: "committed.txt")
    try Data("first".utf8).write(to: file)
    try await GitRepos.git(git + ["add", "committed.txt"])
    try await GitRepos.git(git + ["commit", "--quiet", "-m", "Not pushed"])
    let commit = try await GitRepos.git(git + ["rev-parse", "HEAD"])
    try Data("changed".utf8).write(to: file)
    try Data("new".utf8).write(to: worktree.appending(path: "new.txt"))
    return ["main": repos.first, "commit": commit]
  }

  /// Like `stoppedWork`, after pear saved the work and moved the worktree to the quarantine.
  static let savedWork = HomeTemplate { home in
    let commits = try await stoppedWork.copy(to: home)
    let folder = PearFolder(home: home)
    let worktree = folder.worktrees.appending(path: "1")
    let salvage = try await WorktreeManager.local(folder)
      .salvage(worktree, ticket: 1, run: "1-implementer", at: minute(9), token: "token")
    try #require(salvage.folder == folder.quarantine.appending(path: "salvage-1-19700101T000900Z").path)
    return commits
  }
}

/// These use real `git`, with a folder on this Mac as the remote.
@Suite(.gitTemplate, .prepared(.stoppedWork, .savedWork)) struct SalvageTests {
  private let home: TemporaryFolder
  private let folder: PearFolder
  private let manager: WorktreeManager
  private let remote: String
  private let branch = "pear/1-a-ticket"
  private let salvageBranch = "pear/salvage/1-19700101T000900Z"

  init() throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
    manager = Self.manager(folder)
    remote = home.url.appending(path: "remote.git").path
  }

  /// - Parameter failsPush: Each `git push` fails, as when GitHub cannot be reached.
  private static func manager(_ folder: PearFolder, failsPush: Bool = false) -> WorktreeManager {
    WorktreeManager(
      folder: folder,
      runner: CommandRunner { command in
        if command.executable == "tmutil" { return CommandResult() }
        if failsPush, command.arguments.contains("push") {
          return CommandResult(exitCode: 1, errorOutput: Data("Could not reach GitHub.".utf8))
        }
        return try await CommandRunner.local.run(command)
      }
    )
  }

  @discardableResult
  private func git(_ arguments: String..., in directory: URL) async throws -> String {
    try await GitRepos.git(["-C", directory.path] + arguments)
  }

  private func write(_ text: String, to name: String, in directory: URL) throws {
    try Data(text.utf8).write(to: directory.appending(path: name))
  }

  private func read(_ name: String, in directory: URL) throws -> String {
    try String(contentsOf: directory.appending(path: name), encoding: .utf8)
  }

  /// Puts a copy of the stopped work, with its repos, in the home of the test.
  private func workOfAStoppedWorker() async throws -> (worktree: URL, commit: String) {
    let commits = try await HomeTemplate.stoppedWork.copy(to: home.url)
    let worktree = folder.worktrees.appending(path: "1")
    return (worktree, try #require(commits["commit"]))
  }

  private func salvage(_ worktree: URL, with manager: WorktreeManager? = nil) async throws -> Salvage {
    try await (manager ?? self.manager).salvage(
      worktree,
      ticket: 1,
      run: "run",
      at: minute(9),
      token: "token"
    )
  }

  @Test func pushesUncommittedWorkToTheSalvageBranch() async throws {
    let (worktree, commit) = try await workOfAStoppedWorker()

    let salvage = try await salvage(worktree)

    #expect(salvage.branch == salvageBranch)
    #expect(!salvage.failed)
    let pushed = URL(filePath: remote)
    #expect(try await git("show", "\(salvageBranch):committed.txt", in: pushed) == "changed")
    #expect(try await git("show", "\(salvageBranch):new.txt", in: pushed) == "new")
    #expect(try await git("rev-parse", "\(salvageBranch)~1", in: pushed) == commit)
    #expect(try await git("log", "-1", "--format=%an", salvageBranch, in: pushed) == "pear-robot")
    // Only the salvage branch has the uncommitted work.
    #expect(try await git("rev-parse", "refs/heads/\(branch)", in: folder.workersClone) == commit)
  }

  @Test func movesTheWorktreeAside() async throws {
    let (worktree, _) = try await workOfAStoppedWorker()
    // An ignored file is in no commit, so only the move keeps it.
    try write("notes.txt\n", to: ".git/info/exclude", in: folder.workersClone)
    try write("mine", to: "notes.txt", in: worktree)

    let salvage = try await salvage(worktree)

    let moved = folder.quarantine.appending(path: "salvage-1-19700101T000900Z")
    #expect(salvage.folder == moved.path)
    #expect(!FileManager.default.fileExists(atPath: worktree.path))
    #expect(try read("notes.txt", in: moved) == "mine")
    #expect(try read("new.txt", in: moved) == "new")
    #expect(try await git("branch", "--show-current", in: moved) == salvageBranch)
    #expect(
      try await git("worktree", "list", "--porcelain", in: folder.workersClone).contains(
        "worktree \(moved.path)\n"
      )
    )
  }

  @Test func stopsIfThePushFails() async throws {
    let (worktree, _) = try await workOfAStoppedWorker()

    await #expect(throws: WorktreeManager.Problem.git("Could not reach GitHub.")) {
      try await salvage(worktree, with: Self.manager(folder, failsPush: true))
    }

    #expect(try read("new.txt", in: worktree) == "new")
    #expect(!FileManager.default.fileExists(atPath: folder.quarantine.path))
    #expect(try await git("ls-remote", "origin", salvageBranch, in: folder.workersClone) == "")
  }

  @Test func namesThePushedBranchWhenTheMoveFails() async throws {
    let (worktree, _) = try await workOfAStoppedWorker()
    // A file where the quarantine folder should be.
    try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
    try Data().write(to: folder.quarantine)

    let error = await #expect(throws: WorktreeManager.Problem.self) { try await salvage(worktree) }

    guard case .notMoved(let path, let branch, _) = error else {
      Issue.record("Another error: \(String(describing: error))")
      return
    }
    #expect(path == worktree.path)
    #expect(branch == salvageBranch)
    #expect(try read("new.txt", in: worktree) == "new")
  }

  @Test func aRetryStartsAfterTheSalvage() async throws {
    let commits = try await HomeTemplate.savedWork.copy(to: home.url)

    let again = try await manager.prepare(request(.implementer, "1"), branch: branch)

    #expect(again == folder.worktrees.appending(path: "1"))
    let main = try #require(commits["main"])
    #expect(try await git("rev-parse", "HEAD", "--abbrev-ref", "HEAD", in: again) == "\(main)\n\(branch)")
    let moved = folder.quarantine.appending(path: "salvage-1-19700101T000900Z")
    #expect(try await git("rev-parse", "HEAD~1", in: moved) == commits["commit"])
  }

  @Test func aLocalBranchThatNoSalvageHasStaysAlone() async throws {
    let commit = try #require(try await HomeTemplate.savedWork.copy(to: home.url)["commit"])
    // A commit after the salvage, which is only in the clone.
    let tree = "\(commit)^{tree}"
    let local = try await git("commit-tree", "-p", commit, "-m", "Only here", tree, in: folder.workersClone)
    try await git("update-ref", "refs/heads/\(branch)", local, in: folder.workersClone)

    await #expect(throws: WorktreeManager.Problem.unknownCommits(branch)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }
  }

  @Test func savesNothingWhenTheWorktreeIsGone() async throws {
    let salvage = try await salvage(folder.worktrees.appending(path: "1"))

    #expect(salvage == Salvage(at: minute(9)))
  }
}
