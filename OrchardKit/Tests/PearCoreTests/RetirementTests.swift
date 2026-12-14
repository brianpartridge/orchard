import Foundation
import Synchronization
import Testing

@testable import PearCore

/// These use real `git`, with a folder on this Mac as the remote. `gh` gets fixed replies.
@Suite struct RetirementTests {
  private let home: TemporaryFolder
  private let folder: PearFolder
  private let branch = "pear/1-a-ticket"
  private let printed = Locked<[String]>([])
  private let ghCalls = Locked<[String]>([])
  /// The head of PR #100 of ticket 1, which merged.
  private let mergedHead = Locked("")

  init() async throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
    let remote = home.url.appending(path: "remote.git").path
    try await Self.git(["init", "--quiet", "--bare", "--initial-branch=main", remote])
    try await Self.git(["clone", "--quiet", remote, folder.clone.path])
    try await git("commit", "--quiet", "--allow-empty", "-m", "First")
    try await git("push", "--quiet", "origin", "HEAD:main")
    try await git("push", "--quiet", "origin", "HEAD:refs/heads/\(branch)")
  }

  @discardableResult
  private static func git(_ arguments: [String]) async throws -> String {
    let identity = ["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]
    let result = try await CommandRunner.live.run(Command("git", identity + arguments))
    try #require(result.exitCode == 0, "\(result.message)")
    return result.text
  }

  @discardableResult
  private func git(_ arguments: String..., in directory: URL? = nil) async throws -> String {
    try await Self.git(["-C", (directory ?? folder.clone).path] + arguments)
  }

  private var runner: CommandRunner {
    CommandRunner { [ghCalls, mergedHead] command in
      switch command.executable {
      case "git": return try await CommandRunner.live.run(command)
      case "tmutil": return CommandResult()
      default:
        let line = command.arguments.joined(separator: " ")
        ghCalls.withLock { $0.append(line) }
        #expect(command.environment == ["GH_TOKEN": "token"])
        let head = mergedHead.withLock { $0 }
        let reply =
          switch line {
          case "issue view 1 -R brianpartridge/orchard --json state": #"{"state": "CLOSED"}"#
          case "issue view 2 -R brianpartridge/orchard --json state": #"{"state": "OPEN"}"#
          case "pr list -R brianpartridge/orchard --head pear/1-a-ticket --state merged "
            + "--json headRefOid,isCrossRepository":
            #"[{"headRefOid": "aaa", "isCrossRepository": true}, "#
              + #"{"headRefOid": "\#(head)", "isCrossRepository": false}]"#
          case "pr view 100 -R brianpartridge/orchard --json state,headRefOid":
            #"{"state": "MERGED", "headRefOid": "\#(head)"}"#
          case "pr view 101 -R brianpartridge/orchard --json state,headRefOid":
            #"{"state": "OPEN", "headRefOid": "\#(head)"}"#
          default: "unexpected"
          }
        return CommandResult(output: Data(reply.utf8))
      }
    }
  }

  private var manager: WorktreeManager { WorktreeManager(folder: folder, runner: runner) }

  private func retire(open: Set<Int> = []) async throws {
    try await Retirement(
      folder: folder,
      config: PearConfig(),
      runner: runner,
      token: "token",
      print: { [printed] line in printed.withLock { $0.append(line) } }
    )
    .run(open: open)
  }

  /// The worktree of ticket 1 with the pushed head of its PR, and the review worktree of PR 100.
  private func mergedWork() async throws -> (work: URL, review: URL) {
    let work = try await manager.prepare(request(.implementer, "1"), branch: branch)
    try await git("commit", "--quiet", "--allow-empty", "-m", "The work", in: work)
    try await git("push", "--quiet", "origin", "HEAD:refs/heads/\(branch)", in: work)
    let head = try await git("rev-parse", "HEAD", in: work)
    mergedHead.withLock { $0 = head }
    let review = try await manager.prepare(request(.reviewer, "review", sha: head), branch: branch)
    return (work, review)
  }

  private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

  private var kept: [String] { (try? Retirement.statusLines(folder: folder)) ?? ["unreadable"] }

  @Test func removesACleanMergedWorktree() async throws {
    let (work, review) = try await mergedWork()

    try await retire()

    #expect(!exists(work))
    #expect(!exists(review))
    #expect(try await git("worktree", "list", "--porcelain").contains(work.path) == false)
    // The branch stays.
    #expect(try await git("rev-parse", "refs/heads/\(branch)") == mergedHead.withLock { $0 })
    #expect(
      printed.withLock { $0 } == [
        "Done: Remove the worktree 1, because its PR merged",
        "Done: Remove the worktree review-100, because its PR merged",
      ]
    )
    #expect(kept == [])
  }

  @Test func keepsAWorktreeWithUntrackedFiles() async throws {
    let (work, _) = try await mergedWork()
    let file = work.appending(path: "notes.txt")
    try Data("notes".utf8).write(to: file)

    try await retire()

    #expect(try String(contentsOf: file, encoding: .utf8) == "notes")
    #expect(
      kept == [
        "Kept: the worktree 1 after its PR merged. \(work.path) has work that is nowhere else, "
          + "so pear leaves it alone."
      ]
    )
  }

  @Test func keepsAWorktreeWithAChangedFile() async throws {
    let work = try await manager.prepare(request(.implementer, "1"), branch: branch)
    let file = work.appending(path: "notes.txt")
    try Data("first".utf8).write(to: file)
    try await git("add", "notes.txt", in: work)
    try await git("commit", "--quiet", "-m", "Notes", in: work)
    try await git("push", "--quiet", "origin", "HEAD:refs/heads/\(branch)", in: work)
    let head = try await git("rev-parse", "HEAD", in: work)
    mergedHead.withLock { $0 = head }
    try Data("changed".utf8).write(to: file)

    try await retire()

    #expect(try String(contentsOf: file, encoding: .utf8) == "changed")
    #expect(kept.count == 1)
  }

  @Test func keepsAWorktreeWithUnpushedCommits() async throws {
    let (work, review) = try await mergedWork()
    try await git("commit", "--quiet", "--allow-empty", "-m", "Not pushed", in: work)
    let head = try await git("rev-parse", "HEAD", in: work)

    try await retire()

    #expect(try await git("rev-parse", "HEAD", in: work) == head)
    #expect(!exists(review))
    #expect(
      kept == [
        "Kept: the worktree 1 after its PR merged. \(work.path) has commits that are not in the "
          + "merged PR, so pear leaves it alone."
      ]
    )
  }

  @Test func keepsAnOpenTicketsWorktree() async throws {
    let (work, review) = try await mergedWork()

    try await retire(open: [1, 100])

    #expect(exists(work))
    #expect(exists(review))
    #expect(ghCalls.withLock { $0 } == [])
    #expect(kept == [])
  }

  @Test func keepsTheWorktreeOfAnOpenIssue() async throws {
    let work = try await manager.prepare(request(.implementer, "1", ticket: 2), branch: "pear/2-other")

    try await retire()

    #expect(exists(work))
    #expect(ghCalls.withLock { $0 } == ["issue view 2 -R brianpartridge/orchard --json state"])
    #expect(kept == [])
  }

  @Test func keepsTheReviewWorktreeOfAnOpenPR() async throws {
    let (_, _) = try await mergedWork()
    let open = WorkerRequest(
      role: .reviewer,
      worker: "review",
      ticket: 1,
      pullRequest: 101,
      headSHA: mergedHead.withLock { $0 }
    )
    let review = try await manager.prepare(open, branch: branch)

    try await retire(open: [1, 100])

    #expect(exists(review))
    #expect(ghCalls.withLock { $0 } == ["pr view 101 -R brianpartridge/orchard --json state,headRefOid"])
  }

  @Test func keepsTheWorktreeOfALiveRun() async throws {
    let (work, _) = try await mergedWork()
    let store = RunStore(folder: folder.runs)
    try store.save(
      RunRecord(
        id: "1-shepherd",
        request: request(.shepherd, "shepherd", sha: mergedHead.withLock { $0 }),
        branch: branch,
        worktree: work.path,
        prompt: "",
        isHighRisk: false,
        startedAt: minute(1)
      )
    )
    let lock = try #require(try store.lock(id: "1-shepherd"))
    defer { lock.unlock() }

    try await retire(open: [100])

    #expect(exists(work))
    #expect(ghCalls.withLock { $0 } == [])
  }

  @Test func leavesOtherFoldersAlone() async throws {
    let other = folder.worktrees.appending(path: "notes")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

    try await retire()

    #expect(exists(other))
    #expect(ghCalls.withLock { $0 } == [])
  }

  @Test func aRemovedWorktreeLeavesTheKeptList() async throws {
    let (work, _) = try await mergedWork()
    let file = work.appending(path: "notes.txt")
    try Data("notes".utf8).write(to: file)
    try await retire()
    #expect(kept.count == 1)

    try FileManager.default.moveItem(at: file, to: home.url.appending(path: "notes.txt"))
    try await retire()

    #expect(!exists(work))
    #expect(kept == [])
  }
}

/// A value that the test and the runner share.
private final class Locked<Value: Sendable>: Sendable {
  private let mutex: Mutex<Value>

  init(_ value: Value) { mutex = Mutex(value) }

  func withLock<Result: Sendable>(_ body: (inout Value) -> Result) -> Result {
    mutex.withLock { body(&$0) }
  }
}
