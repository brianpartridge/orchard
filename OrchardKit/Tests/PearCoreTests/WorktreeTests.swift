import Foundation
import Synchronization
import Testing

@testable import PearCore

/// These use real `git`, with a folder on this Mac as the remote.
@Suite struct WorktreeTests {
  private let home: TemporaryFolder
  private let folder: PearFolder
  private let manager: WorktreeManager
  private let branch = "pear/1-a-ticket"

  init() async throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
    manager = WorktreeManager(
      folder: folder,
      runner: CommandRunner { command in
        // Work goes on when the Mac cannot leave a folder out of its backups.
        if command.executable == "tmutil" { throw CocoaError(.executableNotLoadable) }
        return try await CommandRunner.live.run(command)
      }
    )
    let remote = home.url.appending(path: "remote.git").path
    try await Self.git(["init", "--quiet", "--bare", "--initial-branch=main", remote])
    try await Self.git(["clone", "--quiet", remote, folder.clone.path])
    try await commit("First", in: folder.clone)
    try await git("push", "--quiet", "origin", "HEAD:main")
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

  @discardableResult
  private func commit(_ message: String, in directory: URL) async throws -> String {
    try await git("commit", "--quiet", "--allow-empty", "-m", message, in: directory)
    return try await git("rev-parse", "HEAD", in: directory)
  }

  private func review(_ sha: String) -> WorkerRequest { request(.critic, "critic", sha: sha) }

  @Test func createsABranchFromOriginMain() async throws {
    // A commit that is only in the clone must not get into the branch.
    let main = try await git("rev-parse", "origin/main")
    try await commit("Local", in: folder.clone)

    let worktree = try await manager.prepare(request(.implementer, "1"), branch: branch)

    #expect(worktree == folder.worktrees.appending(path: "1"))
    #expect(try await git("branch", "--show-current", in: worktree) == branch)
    #expect(try await git("rev-parse", "HEAD", in: worktree) == main)
    #expect(FileManager.default.fileExists(atPath: folder.builds.path))
  }

  /// They make their own branch, and a branch of an earlier run keeps its commits.
  @Test func theShaperAndThePlannerStartAtMain() async throws {
    let main = try await git("rev-parse", "origin/main")
    try await commit("Local", in: folder.clone)
    let shaper = WorkerRequest(role: .shaper, worker: "plan", ticket: 5)
    let planner = WorkerRequest(role: .planner, worker: "plan", ticket: 70, document: .spec)

    let worktree = try await manager.prepare(shaper, branch: "main")
    #expect(worktree == folder.worktrees.appending(path: "idea-5"))
    #expect(try await git("rev-parse", "HEAD", in: worktree) == main)
    try await git("switch", "--quiet", "-c", "pear/spec-coffee", in: worktree)
    let spec = try await commit("Spec", in: worktree)

    #expect(try await manager.prepare(shaper, branch: "main") == worktree)
    #expect(try await git("rev-parse", "HEAD", in: worktree) == main)
    #expect(try await git("rev-parse", "refs/heads/pear/spec-coffee") == spec)
    #expect(try await manager.prepare(planner, branch: "main") == folder.worktrees.appending(path: "plan-70"))
  }

  @Test func theDesignerGetsAFolderWithoutACheckout() async throws {
    let designer = WorkerRequest(role: .designer, worker: "design", ticket: 7)

    let place = try await manager.prepare(designer, branch: "main")

    #expect(place == folder.worktrees.appending(path: "design-7"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: place.path) == [])
    #expect(try await manager.prepare(designer, branch: "main") == place)
  }

  @Test func aWorkerCannotChangeWhereABranchStarts() async throws {
    let main = try await git("rev-parse", "refs/remotes/origin/main")
    let forged = try await commit("Forged", in: folder.clone)
    try await git("tag", "origin/main", forged)
    try await git("update-ref", "refs/remotes/origin/main", forged)
    try await git("update-ref", "refs/remotes/origin/\(branch)", forged)
    try await git("replace", main, forged)

    let worktree = try await manager.prepare(request(.implementer, "1"), branch: branch)

    #expect(try await git("rev-parse", "HEAD", in: worktree) == main)
    let subject = try await git("--no-replace-objects", "log", "-1", "--format=%s", in: worktree)
    #expect(subject == "First")
  }

  @Test func leavesTheBuildsOutOfBackups() async throws {
    let calls = CallLog()
    let manager = WorktreeManager(
      folder: folder,
      runner: CommandRunner { command in
        guard command.executable == "tmutil" else { return try await CommandRunner.live.run(command) }
        calls.commands.withLock { $0.append(command) }
        return CommandResult()
      }
    )

    _ = try await manager.prepare(request(.implementer, "1"), branch: branch)

    #expect(calls.commands.withLock { $0 } == [Command("tmutil", ["addexclusion", folder.builds.path])])
  }

  @Test func reusesAnExistingWorktree() async throws {
    let worktree = try await manager.prepare(request(.implementer, "1"), branch: branch)
    let file = worktree.appending(path: "work.txt")
    try Data("not committed".utf8).write(to: file)
    let head = try await commit("Not pushed", in: worktree)

    let again = try await manager.prepare(request(.shepherd, "shepherd", sha: "aaa"), branch: branch)

    #expect(again == worktree)
    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
    #expect(try String(contentsOf: file, encoding: .utf8) == "not committed")
  }

  @Test func usesALocalBranchThatIsOnTheRemote() async throws {
    try await git("branch", branch)
    let pushed = try await commit("Pushed", in: folder.clone)
    try await git("push", "--quiet", "origin", "HEAD:refs/heads/\(branch)")

    let worktree = try await manager.prepare(request(.implementer, "1"), branch: branch)

    #expect(try await git("branch", "--show-current", in: worktree) == branch)
    #expect(try await git("rev-parse", "HEAD", in: worktree) == pushed)
  }

  @Test func leavesALocalBranchWithOtherCommitsAlone() async throws {
    let local = try await commit("Local", in: folder.clone)
    try await git("branch", branch)

    await #expect(throws: WorktreeManager.Problem.unknownCommits(branch)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }

    #expect(try await git("rev-parse", "refs/heads/\(branch)") == local)
    #expect(!FileManager.default.fileExists(atPath: folder.worktrees.appending(path: "1").path))
  }

  @Test func startsFromCommitsThatTheCloneDoesNotHave() async throws {
    let other = home.url.appending(path: "other")
    try await Self.git(["clone", "--quiet", home.url.appending(path: "remote.git").path, other.path])
    let main = try await commit("New on main", in: other)
    try await git("push", "--quiet", "origin", "HEAD:main", in: other)
    let pushed = try await commit("New on the branch", in: other)
    try await git("push", "--quiet", "origin", "HEAD:refs/heads/pear/2-pushed", in: other)

    let first = try await manager.prepare(request(.implementer, "1"), branch: branch)
    let second = try await manager.prepare(request(.implementer, "1", ticket: 2), branch: "pear/2-pushed")

    #expect(try await git("rev-parse", "HEAD", in: first) == main)
    #expect(try await git("rev-parse", "HEAD", in: second) == pushed)
  }

  @Test func reviewWorktreeIsDetachedAtTheHead() async throws {
    let first = try await git("rev-parse", "HEAD")
    let second = try await commit("Second", in: folder.clone)

    let worktree = try await manager.prepare(review(first), branch: branch)
    #expect(worktree == folder.worktrees.appending(path: "review-100"))
    #expect(try await git("rev-parse", "HEAD", in: worktree) == first)

    _ = try await manager.prepare(review(second), branch: branch)
    #expect(try await git("rev-parse", "HEAD", in: worktree) == second)
    #expect(try await git("branch", "--show-current", in: worktree) == "")
  }

  @Test func leavesADirtyReviewWorktreeAlone() async throws {
    let first = try await git("rev-parse", "HEAD")
    let second = try await commit("Second", in: folder.clone)
    let worktree = try await manager.prepare(review(first), branch: branch)
    let file = worktree.appending(path: "notes.txt")
    try Data("notes".utf8).write(to: file)

    await #expect(throws: WorktreeManager.Problem.hasChanges(worktree.path)) {
      try await manager.prepare(review(second), branch: branch)
    }

    #expect(try await git("rev-parse", "HEAD", in: worktree) == first)
    #expect(try String(contentsOf: file, encoding: .utf8) == "notes")
  }

  @Test func leavesACommitInAReviewWorktreeAlone() async throws {
    let first = try await git("rev-parse", "HEAD")
    let worktree = try await manager.prepare(review(first), branch: branch)
    let head = try await commit("Only here", in: worktree)

    await #expect(throws: WorktreeManager.Problem.hasChanges(worktree.path)) {
      try await manager.prepare(review(first), branch: branch)
    }

    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
  }

  @Test func leavesAnIgnoredFileInAReviewWorktreeAlone() async throws {
    let first = try await git("rev-parse", "HEAD")
    try Data("theirs".utf8).write(to: folder.clone.appending(path: "notes.txt"))
    try await git("add", "notes.txt")
    let second = try await commit("Add notes", in: folder.clone)
    try Data("notes.txt\n".utf8).write(to: folder.clone.appending(path: ".git/info/exclude"))
    let worktree = try await manager.prepare(review(first), branch: branch)
    let file = worktree.appending(path: "notes.txt")
    try Data("mine".utf8).write(to: file)

    await #expect(throws: WorktreeManager.Problem.self) {
      try await manager.prepare(review(second), branch: branch)
    }

    #expect(try String(contentsOf: file, encoding: .utf8) == "mine")
  }

  @Test func leavesAWorktreeOnAnotherBranchAlone() async throws {
    let worktree = try await manager.prepare(request(.implementer, "1"), branch: branch)
    try await git("switch", "--quiet", "-c", "other", in: worktree)

    await #expect(throws: WorktreeManager.Problem.otherBranch(worktree.path, expected: branch)) {
      try await manager.prepare(request(.shepherd, "shepherd", sha: "aaa"), branch: branch)
    }

    #expect(try await git("branch", "--show-current", in: worktree) == "other")
  }

  @Test func doesNotFollowALinkInThePath() async throws {
    let elsewhere = home.url.appending(path: "elsewhere")
    try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: folder.worktrees, withDestinationURL: elsewhere)
    let path = folder.worktrees.appending(path: "1").path

    await #expect(throws: WorktreeManager.Problem.notAFolder(path)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }

    #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path) == [])
  }

  @Test func doesNotFollowALinkToTheBuildsFolder() async throws {
    try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: folder.builds, withDestinationURL: folder.clone)

    await #expect(throws: WorktreeManager.Problem.notAFolder(folder.builds.path)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }
  }

  @Test func doesNotFollowALinkToTheClone() async throws {
    let path = folder.worktrees.appending(path: "1")
    try FileManager.default.createDirectory(at: folder.worktrees, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: path, withDestinationURL: folder.clone)

    await #expect(throws: WorktreeManager.Problem.notAFolder(path.path)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }
  }

  @Test func leavesAFolderThatIsNotAWorktreeAlone() async throws {
    // git finds this one from each folder in it.
    try await Self.git(["init", "--quiet", home.url.path])
    let path = folder.worktrees.appending(path: "1")
    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)

    await #expect(throws: WorktreeManager.Problem.notAWorktree(path.path)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }
  }

  @Test func leavesAnotherRepoAlone() async throws {
    let path = folder.worktrees.appending(path: "review-100")
    try await Self.git(["init", "--quiet", path.path])

    await #expect(throws: WorktreeManager.Problem.notAWorktree(path.path)) {
      try await manager.prepare(review("aaa"), branch: branch)
    }
  }

  @Test(
    arguments: [
      ("pear: decide what runs next", "pear/1-pear-decide-what-runs-next"),
      ("Quotes: “Today” & más", "pear/1-quotes-today-m-s"),
      ("--force", "pear/1-force"),
      ("", "pear/1"),
      (
        "A title that is much longer than a branch name should ever be",
        "pear/1-a-title-that-is-much-longer-than-a-branch-name"
      ),
    ]
  )
  func namesTheBranchAfterTheTitle(title: String, branch: String) {
    #expect(WorktreeManager.branch(ticket: 1, title: title) == branch)
  }
}

private final class CallLog: Sendable {
  let commands = Mutex<[Command]>([])
}
