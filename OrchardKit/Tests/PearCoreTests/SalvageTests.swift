import Foundation
import Testing

@testable import PearCore

/// These use real `git`, with a folder on this Mac as the remote.
@Suite struct SalvageTests {
  private let home: TemporaryFolder
  private let folder: PearFolder
  private let manager: WorktreeManager
  private let remote: String
  private let branch = "pear/1-a-ticket"
  private let salvageBranch = "pear/salvage/1-19700101T000900Z"

  init() async throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
    manager = Self.manager(folder)
    remote = home.url.appending(path: "remote.git").path
    try await Self.git(["init", "--quiet", "--bare", "--initial-branch=main", remote])
    try await Self.git(["clone", "--quiet", remote, folder.clone.path])
    try await git("commit", "--quiet", "--allow-empty", "-m", "First", in: folder.clone)
    try await git("push", "--quiet", "origin", "HEAD:main", in: folder.clone)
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
        return try await CommandRunner.live.run(command)
      }
    )
  }

  @discardableResult
  private static func git(_ arguments: [String]) async throws -> String {
    let identity = ["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]
    let result = try await CommandRunner.live.run(Command("git", identity + arguments))
    try #require(result.exitCode == 0, "\(result.message)")
    return result.text
  }

  @discardableResult
  private func git(_ arguments: String..., in directory: URL) async throws -> String {
    try await Self.git(["-C", directory.path] + arguments)
  }

  private func write(_ text: String, to name: String, in directory: URL) throws {
    try Data(text.utf8).write(to: directory.appending(path: name))
  }

  private func read(_ name: String, in directory: URL) throws -> String {
    try String(contentsOf: directory.appending(path: name), encoding: .utf8)
  }

  /// A worktree with a commit that nobody pushed, a changed file and a new file.
  private func workOfAStoppedWorker() async throws -> (worktree: URL, commit: String) {
    let worktree = try await manager.prepare(request(.implementer, "1"), branch: branch)
    try write("first", to: "committed.txt", in: worktree)
    try await git("add", "committed.txt", in: worktree)
    try await git("commit", "--quiet", "-m", "Not pushed", in: worktree)
    let commit = try await git("rev-parse", "HEAD", in: worktree)
    try write("changed", to: "committed.txt", in: worktree)
    try write("new", to: "new.txt", in: worktree)
    return (worktree, commit)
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
    #expect(try await git("rev-parse", "refs/heads/\(branch)", in: folder.clone) == commit)
  }

  @Test func movesTheWorktreeAside() async throws {
    let (worktree, _) = try await workOfAStoppedWorker()
    // An ignored file is in no commit, so only the move keeps it.
    try write("notes.txt\n", to: ".git/info/exclude", in: folder.clone)
    try write("mine", to: "notes.txt", in: worktree)

    let salvage = try await salvage(worktree)

    let moved = folder.quarantine.appending(path: "salvage-1-19700101T000900Z")
    #expect(salvage.folder == moved.path)
    #expect(!FileManager.default.fileExists(atPath: worktree.path))
    #expect(try read("notes.txt", in: moved) == "mine")
    #expect(try read("new.txt", in: moved) == "new")
    #expect(try await git("branch", "--show-current", in: moved) == salvageBranch)
    #expect(
      try await git("worktree", "list", "--porcelain", in: folder.clone).contains("worktree \(moved.path)\n")
    )
  }

  @Test func stopsIfThePushFails() async throws {
    let (worktree, _) = try await workOfAStoppedWorker()

    await #expect(throws: WorktreeManager.Problem.git("Could not reach GitHub.")) {
      try await salvage(worktree, with: Self.manager(folder, failsPush: true))
    }

    #expect(try read("new.txt", in: worktree) == "new")
    #expect(!FileManager.default.fileExists(atPath: folder.quarantine.path))
    #expect(try await git("ls-remote", "origin", salvageBranch, in: folder.clone) == "")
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
    let (worktree, commit) = try await workOfAStoppedWorker()
    let main = try await git("rev-parse", "origin/main", in: folder.clone)
    let salvage = try await salvage(worktree)

    let again = try await manager.prepare(request(.implementer, "1"), branch: branch)

    #expect(again == worktree)
    #expect(try await git("branch", "--show-current", in: again) == branch)
    #expect(try await git("rev-parse", "HEAD", in: again) == main)
    let moved = URL(filePath: try #require(salvage.folder))
    #expect(try await git("rev-parse", "HEAD~1", in: moved) == commit)
  }

  @Test func aLocalBranchThatNoSalvageHasStaysAlone() async throws {
    let (worktree, _) = try await workOfAStoppedWorker()
    _ = try await salvage(worktree)
    // A commit after the salvage, which is only in the clone.
    try await git("commit", "--quiet", "--allow-empty", "-m", "Only here", in: folder.clone)
    try await git("branch", "--force", branch, "HEAD", in: folder.clone)

    await #expect(throws: WorktreeManager.Problem.unknownCommits(branch)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }
  }

  @Test func savesNothingWhenTheWorktreeIsGone() async throws {
    let salvage = try await salvage(folder.worktrees.appending(path: "1"))

    #expect(salvage == Salvage(at: minute(9)))
  }
}
