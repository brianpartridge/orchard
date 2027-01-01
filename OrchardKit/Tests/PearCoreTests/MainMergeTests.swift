import Foundation
import Synchronization
import Testing

@testable import PearCore

fileprivate extension HomeTemplate {
  /// The repos with `a.txt` on `main` and on the branch of ticket 1.
  private static func base(_ home: URL) async throws -> (repos: GitRepos, base: String) {
    let repos = try await GitRepos(home: home, clone: PearFolder(home: home).workersClone)
    let base = try await repos.commit(writing: ["a.txt": "base\n"], onto: "main")
    try repos.push(base, to: "pear/1-a-ticket")
    return (repos, base)
  }

  /// Fetches the branches, as an earlier tick did, so that the tick of the test has less to fetch.
  private static func fetch(_ home: URL) async throws {
    let clone = PearFolder(home: home).workersClone.path
    try await GitRepos.git(["-C", clone, "fetch", "--quiet", "origin"])
  }

  /// The worktree of ticket 1 at the pushed branch.
  private static func makeWorktree(_ home: URL) async throws {
    _ = try await WorktreeManager.local(PearFolder(home: home)).prepare(
      request(.shepherd, "shepherd", sha: "aaa"),
      branch: "pear/1-a-ticket"
    )
  }

  /// The branch adds `b.txt`, and `main` adds `c.txt`. There is no worktree.
  static let noConflict = HomeTemplate { home in
    let (repos, _) = try await base(home)
    let head = try await repos.commit(writing: ["b.txt": "branch\n"], onto: "pear/1-a-ticket")
    let main = try await repos.commit(writing: ["c.txt": "main\n"], onto: "main")
    try await fetch(home)
    return ["head": head, "main": main]
  }

  /// Like `noConflict`, and `main` moved on: it also adds `d.txt`. The local `origin/main` of the
  /// clone has that newer commit.
  static let newerMain = HomeTemplate { home in
    let commits = try await noConflict.copy(to: home)
    let remote = home.appending(path: "remote.git")
    let newer = try await GitRepos.commit(writing: ["d.txt": "newer\n"], onto: "main", in: remote)
    try await fetch(home)
    let clone = PearFolder(home: home).workersClone.path
    let local = try await GitRepos.git(["-C", clone, "rev-parse", "refs/remotes/origin/main"])
    try #require(local == newer)
    return commits
  }

  /// The branch and `main` both change `a.txt`. There is no worktree.
  static let conflict = HomeTemplate { home in
    let (repos, _) = try await base(home)
    let head = try await repos.commit(writing: ["a.txt": "branch\n"], onto: "pear/1-a-ticket")
    let main = try await repos.commit(writing: ["a.txt": "main\n"], onto: "main")
    try await fetch(home)
    return ["head": head, "main": main]
  }

  /// Like `conflict`, with the worktree of ticket 1.
  static let conflictWork = HomeTemplate { home in
    let commits = try await conflict.copy(to: home)
    try await makeWorktree(home)
    return commits
  }

  /// The branch adds `b.txt`, `main` has nothing new, and there is the worktree of ticket 1.
  static let work = HomeTemplate { home in
    let (repos, base) = try await base(home)
    let head = try await repos.commit(writing: ["b.txt": "branch\n"], onto: "pear/1-a-ticket")
    try await makeWorktree(home)
    return ["head": head, "main": base]
  }
}

/// pear moves the worktree of a ticket to the head of its PR before a worker starts, and merges
/// `main` into it when the PR has a conflict. These use real `git`, with a folder on this Mac as the remote, where the commits
/// of GitHub appear as if another clone pushed them. Every other command gets an empty reply.
@Suite(
  .gitTemplate,
  .prepared(
    .noConflict,
    .newerMain,
    .conflict,
    .conflictWork,
    .work
  )
)
struct MainMergeTests {
  private let home: TemporaryFolder
  private let folder: PearFolder
  private let branch = "pear/1-a-ticket"
  private let output = Output()

  init() async throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
    // Without the file, the tick acts as in mode stop.
    try folder.save(.running)
  }

  /// Puts a copy of the template in the home of the test.
  /// - Returns: The head of the branch, and the commit of `main`.
  private func start(from template: HomeTemplate) async throws -> (head: String, main: String) {
    let commits = try await template.copy(to: home.url)
    return (try #require(commits["head"]), try #require(commits["main"]))
  }

  @discardableResult
  private func git(_ arguments: String..., in directory: URL) async throws -> String {
    try await GitRepos.git(["-C", directory.path] + arguments)
  }

  /// Makes a commit in the remote that writes `text` into `file`, on top of a branch, as if
  /// another clone pushed it.
  /// - Returns: The commit.
  @discardableResult
  private func push(_ file: String, _ text: String, onto branch: String) async throws -> String {
    try await GitRepos.commit(
      writing: [file: text],
      onto: branch,
      in: home.url.appending(path: "remote.git")
    )
  }

  private var worktree: URL { folder.worktrees.appending(path: "1") }

  private var manager: WorktreeManager {
    .local(folder)
  }

  private var shepherd: WorkerRequest { request(.shepherd, "shepherd", sha: "aaa") }

  /// A tick that sees PR 100 of ticket 1 with a conflict, and GitHub's `main` at `main`.
  private func tick(main: String) -> Tick {
    Tick(
      folder: folder,
      runner: CommandRunner { command in
        switch command.executable {
        case "git": try await CommandRunner.local.run(command)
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

  private let implementerRun = "1-implementer-19700101T000900Z"

  /// A tick that starts the implementer again for the draft PR 100 of ticket 1, whose last run
  /// ended too early.
  private func implementerTick(
    head: String,
    main: String,
    _ mergeability: PullRequest.Mergeability
  ) throws -> Tick {
    var earlier = RunRecord(
      id: "1-implementer-earlier",
      request: request(.implementer, "1", sha: head),
      branch: branch,
      worktree: worktree.path,
      prompt: "",
      isHighRisk: false,
      startedAt: minute(1)
    )
    earlier.endedAt = minute(2)
    earlier.exitCode = 0
    try RunStore(folder: folder.runs).save(earlier)
    var tick = tick(main: main)
    tick.snapshot = { _ in
      Snapshot(
        tickets: [claimedTicket(1)],
        pullRequests: [
          pullRequest {
            $0.headSHA = head
            $0.mergeability = mergeability
          }
        ],
        truncated: [],
        mainCommit: main
      )
    }
    return tick
  }

  private func isMerging() async throws -> Bool {
    let result = try await CommandRunner.local.run(
      Command("git", ["-C", worktree.path, "rev-parse", "--quiet", "--verify", "MERGE_HEAD"])
    )
    return result.exitCode == 0
  }

  private func text(_ file: String) throws -> String {
    try String(contentsOf: worktree.appending(path: file), encoding: .utf8)
  }

  @Test func mergesTheCommitFromGitHub() async throws {
    // `main` moved on after the snapshot, and the local `origin/main` has the newer commit.
    let (head, read) = try await start(from: .newerMain)

    try await tick(main: read).run()

    #expect(
      try await git("log", "-1", "--format=%P%n%an <%ae>", in: worktree)
        == "\(head) \(read)\npear-robot <368086097+pear-robot@users.noreply.github.com>"
    )
    #expect(!FileManager.default.fileExists(atPath: worktree.appending(path: "d.txt").path))
  }

  @Test func leavesConflictMarkersForTheShepherd() async throws {
    let (_, main) = try await start(from: .conflict)

    try await tick(main: main).run()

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
    let (head, main) = try await start(from: .noConflict)

    try await tick(main: main).run()

    #expect(try await !isMerging())
    #expect(try await git("status", "--porcelain", "--untracked-files=all", in: worktree) == "")
    #expect(try await git("log", "-1", "--format=%P", in: worktree) == "\(head) \(main)")
    #expect(output.lines.contains("start 1-shepherd-19700101T000900Z"))
    #expect(
      try record.prompt.hasSuffix(
        "pear merged main (\(main.prefix(7))) into the worktree and committed it. "
          + "Push it after make verify. Do not merge main again."
      )
    )
  }

  @Test func mergesMainForAnImplementerToo() async throws {
    let (head, main) = try await start(from: .conflictWork)

    try await implementerTick(head: head, main: main, .conflicting).run()

    #expect(try await git("rev-parse", "MERGE_HEAD", in: worktree) == main)
    #expect(try text("a.txt").contains("<<<<<<<"))
    let prompt = try RunStore(folder: folder.runs).load(id: implementerRun).prompt
    #expect(prompt.contains("pear merged main (\(main.prefix(7))) into the worktree, and left the conflicts"))
  }

  @Test func startsAnImplementerWithUnfinishedWorkAsItIs() async throws {
    let (head, main) = try await start(from: .conflictWork)
    try Data("notes\n".utf8).write(to: worktree.appending(path: "notes.txt"))

    try await implementerTick(head: head, main: main, .conflicting).run()

    let problem = WorktreeManager.Problem.hasChanges(worktree.path)
    #expect(output.lines.contains("Failed: merge main for PR #100: \(problem)"))
    #expect(output.lines.contains("start \(implementerRun)"))
    #expect(try await !isMerging())
    #expect(try text("notes.txt") == "notes\n")
  }

  @Test func movesTheWorktreeToAPushFromAnotherClone() async throws {
    let (_, main) = try await start(from: .work)
    let pushed = try await push("AGENTS.md", "rules\n", onto: branch)

    try await implementerTick(head: pushed, main: main, .mergeable).run()

    #expect(try await git("rev-parse", "HEAD", in: worktree) == pushed)
    #expect(try await git("branch", "--show-current", in: worktree) == branch)
    #expect(try await git("status", "--porcelain", "--untracked-files=all", in: worktree) == "")
    #expect(try text("AGENTS.md") == "rules\n")
    #expect(output.lines.contains("start \(implementerRun)"))
  }

  @Test func movesNoWorktreeWithChanges() async throws {
    let (head, _) = try await start(from: .work)
    let pushed = try await push("a.txt", "pushed\n", onto: branch)
    try Data("changed\n".utf8).write(to: worktree.appending(path: "a.txt"))

    await #expect(throws: WorktreeManager.Problem.hasChanges(worktree.path)) {
      try await manager.fastForward(worktree, to: pushed)
    }

    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
    #expect(try text("a.txt") == "changed\n")
  }

  @Test func movesNoWorktreeWithCommitsThatNobodyPushed() async throws {
    _ = try await start(from: .work)
    let pushed = try await push("c.txt", "pushed\n", onto: branch)
    try await git("commit", "--quiet", "--allow-empty", "--message", "Mine", in: worktree)
    let mine = try await git("rev-parse", "HEAD", in: worktree)

    #expect(try await !manager.fastForward(worktree, to: pushed))

    #expect(try await git("rev-parse", "HEAD", in: worktree) == mine)
  }

  @Test func keepsAnIgnoredFileThatAPushWouldReplace() async throws {
    let (head, _) = try await start(from: .work)
    let pushed = try await push("notes.txt", "theirs\n", onto: branch)
    try Data("notes.txt\n".utf8).write(to: folder.workersClone.appending(path: ".git/info/exclude"))
    try Data("mine\n".utf8).write(to: worktree.appending(path: "notes.txt"))

    await #expect(
      throws: WorktreeManager.Problem.replacesIgnoredFile(worktree.path, ignored: "notes.txt")
    ) {
      try await manager.fastForward(worktree, to: pushed)
    }

    #expect(try text("notes.txt") == "mine\n")
    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
  }

  @Test func refusesAWorktreeWithChanges() async throws {
    let (head, main) = try await start(from: .conflictWork)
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

  // A worker can set these bits in the index of its worktree. git status then hides the change.
  // Two tests, not one with two arguments: the results give one time for all the cases of a test.

  @Test func refusesAWorktreeWithAChangeThatSkipWorktreeHides() async throws {
    try await refusesAWorktreeThatHidesChanges(bit: "--skip-worktree")
  }

  @Test func refusesAWorktreeWithAChangeThatAssumeUnchangedHides() async throws {
    try await refusesAWorktreeThatHidesChanges(bit: "--assume-unchanged")
  }

  private func refusesAWorktreeThatHidesChanges(bit: String) async throws {
    let (head, _) = try await start(from: .work)
    let main = try await push("c.txt", "main\n", onto: "main")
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
    let (head, main) = try await start(from: .conflictWork)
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
    let (_, main) = try await start(from: .conflictWork)
    #expect(try await manager.mergeMain(main, into: worktree) == .conflicts)
    let conflict = try text("a.txt")

    await #expect(throws: WorktreeManager.Problem.mergeInProgress(worktree.path)) {
      try await manager.mergeMain(main, into: worktree)
    }

    #expect(try text("a.txt") == conflict)
    #expect(try await git("rev-parse", "MERGE_HEAD", in: worktree) == main)
  }

  // git writes over an ignored file in a merge, also with `--no-overwrite-ignore`. Three tests,
  // not one with three arguments: the results give one time for all the cases of a test, and
  // each case runs a merge.

  @Test func keepsAnIgnoredFileWhereMainAddsAFile() async throws {
    try await keepsAnIgnoredFileThatMainWouldReplace(
      added: "notes.txt",
      pattern: "notes.txt",
      mine: "notes.txt",
      ignored: "notes.txt"
    )
  }

  @Test func keepsAnIgnoredFolderWhereMainAddsAFileInIt() async throws {
    try await keepsAnIgnoredFileThatMainWouldReplace(
      added: "cache/theirs.txt",
      pattern: "cache/",
      mine: "cache/mine.txt",
      ignored: "cache/"
    )
  }

  @Test func keepsAnIgnoredFolderWhereMainAddsAFile() async throws {
    try await keepsAnIgnoredFileThatMainWouldReplace(
      added: "cache",
      pattern: "cache/",
      mine: "cache/mine.txt",
      ignored: "cache/"
    )
  }

  private func keepsAnIgnoredFileThatMainWouldReplace(
    added: String,
    pattern: String,
    mine: String,
    ignored: String
  ) async throws {
    let (head, _) = try await start(from: .work)
    let main = try await push(added, "theirs\n", onto: "main")
    try Data("\(pattern)\n".utf8).write(to: folder.workersClone.appending(path: ".git/info/exclude"))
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
    let (head, _) = try await start(from: .work)
    let main = try await push("c.txt", "main\n", onto: "main")
    try Data(".build/\n".utf8).write(to: folder.workersClone.appending(path: ".git/info/exclude"))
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
    let (head, main) = try await start(from: .work)

    #expect(try await manager.mergeMain(main, into: worktree) == .upToDate)
    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
  }

  @Test func refusesATextThatIsNotACommit() async throws {
    _ = try await start(from: .work)

    await #expect(throws: WorktreeManager.Problem.notACommitOfMain("--abort")) {
      try await manager.mergeMain("--abort", into: worktree)
    }
  }

  @Test func aDryRunMergesNothing() async throws {
    let (head, main) = try await start(from: .conflictWork)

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
