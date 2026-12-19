import Foundation
import Synchronization
import Testing

@testable import PearCore

/// pear merges `main` into the worktree of a ticket before a shepherd starts for a PR with a
/// conflict. These use real `git`, with a folder on this Mac as the remote, and a second clone
/// that pushes to it like GitHub. Every other command gets an empty reply.
@Suite struct MainMergeTests {
  private let home: TemporaryFolder
  private let folder: PearFolder
  /// Another clone of the remote, where the commits of GitHub come from.
  private let other: URL
  private let branch = "pear/1-a-ticket"
  private let output = Output()

  init() async throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
    other = home.url.appending(path: "other")
    let remote = home.url.appending(path: "remote.git").path
    try await Self.git(["init", "--quiet", "--bare", "--initial-branch=main", remote])
    try await Self.git(["clone", "--quiet", remote, other.path])
    try Data("base\n".utf8).write(to: other.appending(path: "a.txt"))
    try await git("add", "a.txt", in: other)
    try await git("commit", "--quiet", "-m", "First", in: other)
    try await git("push", "--quiet", "origin", "HEAD:refs/heads/main", "HEAD:refs/heads/\(branch)", in: other)
    try await Self.git(["clone", "--quiet", remote, folder.clone.path])
    // Without the file, each tick prints why the PR reviewer is the critic.
    try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
    try Data(#"{"prReviewer": "claude"}"#.utf8).write(to: folder.settings)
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

  /// Pushes a commit that writes `text` into `file` onto a branch of the remote.
  /// - Returns: The commit.
  @discardableResult
  private func push(_ file: String, _ text: String, onto branch: String) async throws -> String {
    try await git("fetch", "--quiet", "origin", in: other)
    try await git("switch", "--quiet", "--detach", "origin/\(branch)", in: other)
    let url = other.appending(path: file)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try Data(text.utf8).write(to: url)
    try await git("add", file, in: other)
    try await git("commit", "--quiet", "-m", "Change \(file) on \(branch)", in: other)
    try await git("push", "--quiet", "origin", "HEAD:refs/heads/\(branch)", in: other)
    return try await git("rev-parse", "HEAD", in: other)
  }

  private var worktree: URL { folder.worktrees.appending(path: "1") }

  private var manager: WorktreeManager {
    WorktreeManager(
      folder: folder,
      runner: CommandRunner { command in
        command.executable == "tmutil" ? CommandResult() : try await CommandRunner.live.run(command)
      }
    )
  }

  private var shepherd: WorkerRequest { request(.shepherd, "shepherd", sha: "aaa") }

  /// A tick that sees PR 100 of ticket 1 with a conflict, and GitHub's `main` at `main`.
  private func tick(main: String) -> Tick {
    Tick(
      folder: folder,
      config: .withoutWorkLimits,
      runner: CommandRunner { command in
        switch command.executable {
        case "git": try await CommandRunner.live.run(command)
        case "security": CommandResult(output: Data("token\n".utf8))
        default: CommandResult()
        }
      },
      snapshot: { _ in
        Snapshot(
          tickets: [claimedTicket(1) { $0.status = .inReview }],
          pullRequests: [reviewedPullRequest { $0.mergeability = .conflicting }],
          truncated: [],
          mainCommit: main
        )
      },
      startSupervisor: { [output] record in output.add("start \(record.id)") },
      freeSpace: { 50_000_000_000 },
      builtFrom: nil,
      now: { minute(9) },
      print: { [output] in output.add($0) }
    )
  }

  private var record: RunRecord {
    get throws { try RunStore(folder: folder.runs).load(id: "1-shepherd-19700101T000900Z") }
  }

  private func isMerging() async throws -> Bool {
    let result = try await CommandRunner.live.run(
      Command("git", ["-C", worktree.path, "rev-parse", "--quiet", "--verify", "MERGE_HEAD"])
    )
    return result.exitCode == 0
  }

  private func text(_ file: String) throws -> String {
    try String(contentsOf: worktree.appending(path: file), encoding: .utf8)
  }

  @Test func mergesTheCommitFromGitHub() async throws {
    let head = try await push("b.txt", "branch\n", onto: branch)
    let read = try await push("c.txt", "main\n", onto: "main")
    // `main` moves on after the snapshot, and the local `origin/main` has the newer commit.
    let newer = try await push("d.txt", "newer\n", onto: "main")
    try await git("fetch", "--quiet", "origin", in: folder.clone)
    #expect(try await git("rev-parse", "refs/remotes/origin/main", in: folder.clone) == newer)

    try await tick(main: read).run()

    #expect(try await git("rev-parse", "HEAD^1", in: worktree) == head)
    #expect(try await git("rev-parse", "HEAD^2", in: worktree) == read)
    #expect(!FileManager.default.fileExists(atPath: worktree.appending(path: "d.txt").path))
    #expect(
      try await git("log", "-1", "--format=%an <%ae>", in: worktree)
        == "pear-robot <368086097+pear-robot@users.noreply.github.com>"
    )
  }

  @Test func leavesConflictMarkersForTheShepherd() async throws {
    try await push("a.txt", "branch\n", onto: branch)
    let main = try await push("a.txt", "main\n", onto: "main")

    try await tick(main: main).run()

    #expect(try await isMerging())
    #expect(try await git("rev-parse", "MERGE_HEAD", in: worktree) == main)
    #expect(try text("a.txt").contains("<<<<<<<"))
    #expect(output.lines.contains("start 1-shepherd-19700101T000900Z"))
    #expect(
      try record.prompt.hasSuffix(
        "pear merged main (\(main.prefix(7))) into the worktree, and left the conflicts in the files. "
          + "Resolve them and commit the merge, then push it after the early review. Do not merge main again."
      )
    )
  }

  @Test func commitsAMergeWithoutConflicts() async throws {
    let head = try await push("b.txt", "branch\n", onto: branch)
    let main = try await push("c.txt", "main\n", onto: "main")

    try await tick(main: main).run()

    #expect(try await !isMerging())
    #expect(try await git("status", "--porcelain", "--untracked-files=all", in: worktree) == "")
    #expect(try await git("rev-parse", "HEAD^1", in: worktree) == head)
    #expect(try await git("rev-parse", "HEAD^2", in: worktree) == main)
    #expect(output.lines.contains("start 1-shepherd-19700101T000900Z"))
    #expect(
      try record.prompt.hasSuffix(
        "pear merged main (\(main.prefix(7))) into the worktree and committed it. "
          + "Push it after make verify. Do not merge main again."
      )
    )
  }

  @Test func refusesAWorktreeWithChanges() async throws {
    try await push("a.txt", "branch\n", onto: branch)
    let main = try await push("a.txt", "main\n", onto: "main")
    _ = try await manager.prepare(shepherd, branch: branch)
    let head = try await git("rev-parse", "HEAD", in: worktree)
    try Data("notes\n".utf8).write(to: worktree.appending(path: "notes.txt"))

    try await tick(main: main).run()

    let problem = WorktreeManager.Problem.hasChanges(worktree.path)
    #expect(output.lines.contains("Failed: Start shepherd shepherd for #1 on PR #100: \(problem)"))
    #expect(!output.lines.contains { $0.hasPrefix("start ") })
    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
    #expect(try await !isMerging())
    #expect(try text("a.txt") == "branch\n")
    #expect(try text("notes.txt") == "notes\n")
  }

  /// A worker can set these bits in the index of its worktree. git status then hides the change.
  @Test(arguments: ["--skip-worktree", "--assume-unchanged"])
  func refusesAWorktreeThatHidesChanges(bit: String) async throws {
    let main = try await push("c.txt", "main\n", onto: "main")
    _ = try await manager.prepare(shepherd, branch: branch)
    let head = try await git("rev-parse", "HEAD", in: worktree)
    try Data("changed\n".utf8).write(to: worktree.appending(path: "a.txt"))
    try await git("update-index", bit, "a.txt", in: worktree)

    await #expect(throws: WorktreeManager.Problem.hasChanges(worktree.path)) {
      try await manager.mergeMain(main, into: worktree)
    }

    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
    #expect(try text("a.txt") == "changed\n")
  }

  /// The dispatcher starts no shepherd while a run of the ticket lives, so this asks the
  /// worktree manager itself.
  @Test func refusesAWorktreeWithALiveRun() async throws {
    try await push("a.txt", "branch\n", onto: branch)
    let main = try await push("a.txt", "main\n", onto: "main")
    _ = try await manager.prepare(shepherd, branch: branch)
    let head = try await git("rev-parse", "HEAD", in: worktree)
    let store = RunStore(folder: folder.runs)
    try store.save(
      RunRecord(
        id: "1-shepherd",
        request: shepherd,
        branch: branch,
        worktree: worktree.path,
        prompt: "",
        isHighRisk: false,
        startedAt: minute(1)
      )
    )
    let lock = try #require(try store.lock(id: "1-shepherd"))
    defer { lock.unlock() }

    await #expect(throws: WorktreeManager.Problem.liveRun(worktree.path)) {
      try await manager.mergeMain(main, into: worktree)
    }

    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
    #expect(try await !isMerging())
    #expect(try text("a.txt") == "branch\n")
  }

  @Test func refusesAWorktreeWithAMergeInProgress() async throws {
    try await push("a.txt", "branch\n", onto: branch)
    let main = try await push("a.txt", "main\n", onto: "main")
    _ = try await manager.prepare(shepherd, branch: branch)
    #expect(try await manager.mergeMain(main, into: worktree) == .conflicts)
    let conflict = try text("a.txt")

    await #expect(throws: WorktreeManager.Problem.mergeInProgress(worktree.path)) {
      try await manager.mergeMain(main, into: worktree)
    }

    #expect(try text("a.txt") == conflict)
    #expect(try await git("rev-parse", "MERGE_HEAD", in: worktree) == main)
  }

  /// git writes over an ignored file in a merge, also with `--no-overwrite-ignore`.
  @Test(
    arguments: [
      // `main` adds a file where the worktree has an ignored file.
      (added: "notes.txt", pattern: "notes.txt", mine: "notes.txt", ignored: "notes.txt"),
      // `main` adds a file in an ignored folder.
      (added: "cache/theirs.txt", pattern: "cache/", mine: "cache/mine.txt", ignored: "cache/"),
      // `main` adds a file where the worktree has an ignored folder.
      (added: "cache", pattern: "cache/", mine: "cache/mine.txt", ignored: "cache/"),
    ]
  )
  func keepsAnIgnoredFileThatMainWouldReplace(added: String, pattern: String, mine: String, ignored: String)
    async throws
  {
    let head = try await push("b.txt", "branch\n", onto: branch)
    let main = try await push(added, "theirs\n", onto: "main")
    try Data("\(pattern)\n".utf8).write(to: folder.clone.appending(path: ".git/info/exclude"))
    _ = try await manager.prepare(shepherd, branch: branch)
    let file = worktree.appending(path: mine)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try Data("mine\n".utf8).write(to: file)

    await #expect(throws: WorktreeManager.Problem.replacesIgnoredFile(worktree.path, ignored: ignored)) {
      try await manager.mergeMain(main, into: worktree)
    }

    #expect(try text(mine) == "mine\n")
    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
    #expect(try await !isMerging())
  }

  /// A build product that `main` does not touch does not stop the merge.
  @Test func mergesBesideAnIgnoredFile() async throws {
    let head = try await push("b.txt", "branch\n", onto: branch)
    let main = try await push("c.txt", "main\n", onto: "main")
    try Data(".build/\n".utf8).write(to: folder.clone.appending(path: ".git/info/exclude"))
    _ = try await manager.prepare(shepherd, branch: branch)
    try FileManager.default.createDirectory(
      at: worktree.appending(path: ".build"),
      withIntermediateDirectories: true
    )
    try Data("product\n".utf8).write(to: worktree.appending(path: ".build/product"))

    #expect(try await manager.mergeMain(main, into: worktree) == .merged)
    #expect(try await git("rev-parse", "HEAD^1", in: worktree) == head)
    #expect(try text(".build/product") == "product\n")
  }

  @Test func saysWhenTheBranchHasMainAlready() async throws {
    let main = try await git("rev-parse", "origin/main", in: folder.clone)
    _ = try await manager.prepare(shepherd, branch: branch)

    #expect(try await manager.mergeMain(main, into: worktree) == .upToDate)
    #expect(try await git("rev-parse", "HEAD", in: worktree) == main)
  }

  @Test func refusesATextThatIsNotACommit() async throws {
    _ = try await manager.prepare(shepherd, branch: branch)

    await #expect(throws: WorktreeManager.Problem.notACommitOfMain("--abort")) {
      try await manager.mergeMain("--abort", into: worktree)
    }
  }

  @Test func aDryRunMergesNothing() async throws {
    try await push("a.txt", "branch\n", onto: branch)
    let main = try await push("a.txt", "main\n", onto: "main")
    _ = try await manager.prepare(shepherd, branch: branch)
    let head = try await git("rev-parse", "HEAD", in: worktree)

    try await tick(main: main).run(isDryRun: true)

    #expect(output.lines.contains("Plan: Start shepherd shepherd for #1 on PR #100"))
    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
    #expect(try await !isMerging())
    #expect(try text("a.txt") == "branch\n")
  }
}

private final class Output: Sendable {
  private let storage = Mutex<[String]>([])

  var lines: [String] { storage.withLock { $0 } }

  func add(_ line: String) { storage.withLock { $0.append(line) } }
}
