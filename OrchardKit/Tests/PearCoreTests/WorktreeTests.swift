import Foundation
import Synchronization
import Testing

@testable import PearCore

/// These use real `git`, with a folder on this Mac as the remote.
@Suite(.gitTemplate) struct WorktreeTests {
  private let home: TemporaryFolder
  private let folder: PearFolder
  private let manager: WorktreeManager
  private let repos: GitRepos
  private let branch = "pear/1-a-ticket"

  init() async throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
    manager = WorktreeManager(
      folder: folder,
      runner: CommandRunner { command in
        // Work goes on when the Mac cannot leave a folder out of its backups.
        if command.executable == "tmutil" { throw CocoaError(.executableNotLoadable) }
        return try await CommandRunner.local.run(command)
      }
    )
    repos = try await GitRepos(home: home.url, clone: folder.workersClone)
  }

  @discardableResult
  private func git(_ arguments: String..., in directory: URL? = nil) async throws -> String {
    try await GitRepos.git(["-C", (directory ?? folder.workersClone).path] + arguments)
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
    try await commit("Local", in: folder.workersClone)

    let worktree = try await manager.prepare(request(.implementer, "1"), branch: branch)

    #expect(worktree == folder.worktrees.appending(path: "1"))
    #expect(try await git("branch", "--show-current", in: worktree) == branch)
    #expect(try await git("rev-parse", "HEAD", in: worktree) == main)
    #expect(FileManager.default.fileExists(atPath: folder.builds.path))
  }

  /// No worker can write in the main clone, so no worktree of a worker belongs to it.
  @Test func aWorkWorktreeBelongsToTheWorkersClone() async throws {
    try await GitRepos.git(["clone", "--quiet", repos.remote.path, folder.mainClone.path])

    let work = try await manager.prepare(request(.implementer, "1"), branch: branch)
    let plan = try await manager.prepare(
      WorkerRequest(role: .shaper, worker: "plan", ticket: 5),
      branch: "main"
    )

    let clone = folder.workersClone.appending(path: ".git").path
    for worktree in [work, plan] {
      #expect(try await git("rev-parse", "--path-format=absolute", "--git-common-dir", in: worktree) == clone)
    }
    let mainWorktrees = try await git("worktree", "list", "--porcelain", in: folder.mainClone)
    #expect(
      mainWorktrees.split(separator: "\n").filter { $0.hasPrefix("worktree ") } == [
        "worktree \(folder.mainClone.path)"
      ]
    )
  }

  /// The first tick makes the clone from GitHub. It makes it once, and never in the main clone.
  @Test func makesTheWorkersCloneWhenItIsMissing() async throws {
    let other = PearFolder(home: home.url.appending(path: "other"))
    let manager = WorktreeManager(folder: other, runner: .local)

    #expect(try await manager.makeWorkersClone(from: repos.remote.path))
    #expect(try await !manager.makeWorkersClone(from: "/nowhere"))

    let main = try await git("rev-parse", "refs/heads/main", in: repos.remote)
    #expect(try await git("rev-parse", "refs/remotes/origin/main", in: other.workersClone) == main)
    #expect(!FileManager.default.fileExists(atPath: other.mainClone.path))
    // No checkout: nobody works in the clone itself.
    #expect(try FileManager.default.contentsOfDirectory(atPath: other.workersClone.path) == [".git"])
  }

  /// A worktree that pear made in the main clone before the workers' clone. It can have work
  /// that nobody pushed.
  @Test func leavesAWorktreeOfTheMainCloneAlone() async throws {
    try await GitRepos.git(["clone", "--quiet", repos.remote.path, folder.mainClone.path])
    let old = folder.worktrees.appending(path: "1")
    try await git("worktree", "add", "--quiet", "-b", branch, old.path, in: folder.mainClone)
    let file = old.appending(path: "work.txt")
    try Data("not committed".utf8).write(to: file)

    await #expect(throws: WorktreeManager.Problem.notAWorktree(old.path)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }

    #expect(try String(contentsOf: file, encoding: .utf8) == "not committed")
    #expect(
      WorktreeManager.statusLines(folder: folder) == [
        "Left alone: the worktree 1 belongs to the main clone, from before the workers' clone. "
          + "pear starts no worker in it, and never removes or moves it."
      ]
    )
  }

  @Test func theStatusNamesNoWorktreeOfTheWorkersClone() async throws {
    _ = try await manager.prepare(request(.implementer, "1"), branch: branch)
    try FileManager.default.createDirectory(
      at: folder.worktrees.appending(path: "notes"),
      withIntermediateDirectories: true
    )

    #expect(WorktreeManager.statusLines(folder: folder) == [])
  }

  // They make their own branch, so a commit that is only in the clone must not get into it.

  @Test func theShaperStartsAtMain() async throws {
    try await commit("Local", in: folder.workersClone)

    let worktree = try await manager.prepare(shaper, branch: "main")

    #expect(worktree == folder.worktrees.appending(path: "idea-5"))
    #expect(try await git("rev-parse", "HEAD", in: worktree) == repos.first)
  }

  @Test func thePlannerStartsAtMain() async throws {
    try await commit("Local", in: folder.workersClone)
    let planner = WorkerRequest(role: .planner, worker: "plan", ticket: 70, document: .spec)

    let worktree = try await manager.prepare(planner, branch: "main")

    #expect(worktree == folder.worktrees.appending(path: "plan-70"))
    #expect(try await git("rev-parse", "HEAD", in: worktree) == repos.first)
  }

  @Test func theNextShaperStartsAtMainAndKeepsTheEarlierBranch() async throws {
    let worktree = try await manager.prepare(shaper, branch: "main")
    try await git("switch", "--quiet", "-c", "pear/spec-coffee", in: worktree)
    let spec = try await commit("Spec", in: worktree)

    #expect(try await manager.prepare(shaper, branch: "main") == worktree)

    #expect(try await git("rev-parse", "HEAD", in: worktree) == repos.first)
    #expect(try await git("rev-parse", "refs/heads/pear/spec-coffee") == spec)
  }

  private var shaper: WorkerRequest { WorkerRequest(role: .shaper, worker: "plan", ticket: 5) }

  @Test func theDesignerGetsAFolderWithoutACheckout() async throws {
    let designer = WorkerRequest(role: .designer, worker: "design", ticket: 7)

    let place = try await manager.prepare(designer, branch: "main")

    #expect(place == folder.worktrees.appending(path: "design-7"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: place.path) == [])
    #expect(try await manager.prepare(designer, branch: "main") == place)
  }

  @Test func aWorkerCannotChangeWhereABranchStarts() async throws {
    let main = try await git("rev-parse", "refs/remotes/origin/main")
    let forged = try await commit("Forged", in: folder.workersClone)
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
        guard command.executable == "tmutil" else { return try await CommandRunner.local.run(command) }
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
    let pushed = try await repos.commit("Pushed", after: repos.first)
    try repos.push(pushed, to: branch)

    let worktree = try await manager.prepare(request(.implementer, "1"), branch: branch)

    #expect(try await git("branch", "--show-current", in: worktree) == branch)
    #expect(try await git("rev-parse", "HEAD", in: worktree) == pushed)
  }

  @Test func leavesALocalBranchWithOtherCommitsAlone() async throws {
    let local = try await commit("Local", in: folder.workersClone)
    try await git("branch", branch)

    await #expect(throws: WorktreeManager.Problem.unknownCommits(branch)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }

    #expect(try await git("rev-parse", "refs/heads/\(branch)") == local)
    #expect(!FileManager.default.fileExists(atPath: folder.worktrees.appending(path: "1").path))
  }

  /// A worker writes a commit object under the id of the start commit, with its unpushed commit
  /// as one more parent. The workers' clone then has the start commit, so a fetch of it into the
  /// clone downloads nothing. The history comes from the mirror, so the branch stays.
  @Test func aPlantedCommitDoesNotHideUnpushedCommits() async throws {
    let local = try await commit("Local", in: folder.workersClone)
    try await git("branch", branch)
    let main = try await repos.commit("New on main", after: repos.first)
    try repos.push(main, to: "main")
    let planted = GitRepos.commitObject("New on main", parents: [repos.first, local])
    try await GitRepos.plant("commit", planted, as: main, in: folder.workersClone.appending(path: ".git"))

    await #expect(throws: WorktreeManager.Problem.unknownCommits(branch)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }

    #expect(try await git("rev-parse", "refs/heads/\(branch)") == local)
    #expect(!FileManager.default.fileExists(atPath: folder.worktrees.appending(path: "1").path))
  }

  /// pear decides nothing without the history of GitHub. The next tick tries again.
  @Test func aFailedFetchIntoTheMirrorLeavesTheBranchAlone() async throws {
    let local = try await commit("Local", in: folder.workersClone)
    try await git("branch", branch)
    let manager = WorktreeManager(
      folder: folder,
      runner: CommandRunner { [mirror = folder.mirror.path] command in
        if command.arguments.contains("--git-dir=\(mirror)"), command.arguments.contains("fetch") {
          return CommandResult(exitCode: 128, errorOutput: Data("Could not reach GitHub.".utf8))
        }
        return try await CommandRunner.local.run(command)
      }
    )

    await #expect(
      throws: WorktreeManager.Problem.notInTheMirror(repos.first, reason: "Could not reach GitHub.")
    ) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }

    #expect(try await git("rev-parse", "refs/heads/\(branch)") == local)
    #expect(!FileManager.default.fileExists(atPath: folder.worktrees.appending(path: "1").path))
  }

  @Test func startsFromACommitOfMainThatTheCloneDoesNotHave() async throws {
    let main = try await repos.commit("New on main", after: repos.first)
    try repos.push(main, to: "main")

    let worktree = try await manager.prepare(request(.implementer, "1"), branch: branch)

    #expect(try await git("rev-parse", "HEAD", in: worktree) == main)
  }

  @Test func startsFromACommitOfTheBranchThatTheCloneDoesNotHave() async throws {
    let main = try await repos.commit("New on main", after: repos.first)
    try repos.push(main, to: "main")
    let pushed = try await repos.commit("New on the branch", after: main)
    try repos.push(pushed, to: branch)

    let worktree = try await manager.prepare(request(.implementer, "1"), branch: branch)

    #expect(try await git("rev-parse", "HEAD", in: worktree) == pushed)
  }

  @Test func reviewWorktreeIsDetachedAtTheHead() async throws {
    let first = repos.first
    let second = repos.work

    let worktree = try await manager.prepare(review(first), branch: branch)
    #expect(worktree == folder.worktrees.appending(path: "review-100"))
    #expect(try await git("rev-parse", "HEAD", in: worktree) == first)

    _ = try await manager.prepare(review(second), branch: branch)
    #expect(try await git("rev-parse", "HEAD", in: worktree) == second)
    #expect(try await git("branch", "--show-current", in: worktree) == "")
  }

  /// No worker can write in the mirror, so each file and each object that the critic reads came
  /// from GitHub. Nothing of the review is in the workers' clone.
  @Test func aReviewWorktreeBelongsToTheMirror() async throws {
    let worktree = try await manager.prepare(review(repos.work), branch: branch)

    #expect(
      try await git("rev-parse", "--path-format=absolute", "--git-common-dir", in: worktree)
        == folder.mirror.path
    )
    #expect(try await git("worktree", "list", "--porcelain").contains(worktree.path) == false)
    #expect(try await git("cat-file", "-t", repos.work, in: folder.mirror) == "commit")
    let clone = try await CommandRunner.local.run(
      Command("git", ["-C", folder.workersClone.path, "cat-file", "-e", repos.work])
    )
    #expect(clone.exitCode != 0)
  }

  @Test func aPlantedObjectDoesNotReachTheReviewWorktree() async throws {
    let head = try await repos.commit(writing: ["notes.txt": "from GitHub"], onto: "main")
    let blob = try await git("rev-parse", "\(head):notes.txt", in: repos.remote)
    let clone = folder.workersClone.appending(path: ".git")
    try await GitRepos.plant("blob", "false content", as: blob, in: clone)

    let worktree = try await manager.prepare(review(head), branch: branch)

    let file = worktree.appending(path: "notes.txt")
    #expect(try String(contentsOf: file, encoding: .utf8) == "from GitHub")
  }

  /// pear made it in the workers' clone before the mirror. A worker can change its objects, so
  /// no critic reads it.
  @Test func leavesAReviewWorktreeOfTheWorkersCloneAlone() async throws {
    let old = folder.worktrees.appending(path: "review-100")
    try await git("worktree", "add", "--quiet", "--detach", old.path, repos.first)

    await #expect(throws: WorktreeManager.Problem.notAReviewWorktree(old.path)) {
      try await manager.prepare(review(repos.work), branch: branch)
    }

    #expect(try await git("rev-parse", "HEAD", in: old) == repos.first)
    #expect(
      WorktreeManager.statusLines(folder: folder) == [
        "Left alone: the worktree review-100 belongs to the workers' clone, from before pear's "
          + "mirror. pear starts no critic in it, and never removes or moves it."
      ]
    )
  }

  /// The first tick makes the mirror from GitHub. It makes it once, and changes nothing in the
  /// main clone or in the workers' clone.
  @Test func makesTheMirrorWhenItIsMissing() async throws {
    let other = PearFolder(home: home.url.appending(path: "other"))
    let manager = WorktreeManager(folder: other, runner: .local)

    #expect(try await manager.makeMirror(from: repos.remote.path))
    #expect(try await !manager.makeMirror(from: "/nowhere"))

    let main = try await git("rev-parse", "refs/heads/main", in: repos.remote)
    #expect(try await git("rev-parse", "refs/heads/main", in: other.mirror) == main)
    #expect(try await git("rev-parse", "--is-bare-repository", in: other.mirror) == "true")
    #expect(try FileManager.default.contentsOfDirectory(atPath: other.root.path) == ["state"])
  }

  @Test func leavesADirtyReviewWorktreeAlone() async throws {
    let first = repos.first
    let second = repos.work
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
    let first = repos.first
    let worktree = try await manager.prepare(review(first), branch: branch)
    let head = try await commit("Only here", in: worktree)

    await #expect(throws: WorktreeManager.Problem.hasChanges(worktree.path)) {
      try await manager.prepare(review(first), branch: branch)
    }

    #expect(try await git("rev-parse", "HEAD", in: worktree) == head)
  }

  @Test func leavesAnIgnoredFileInAReviewWorktreeAlone() async throws {
    let first = repos.first
    let second = try await repos.commit(writing: ["notes.txt": "theirs"], onto: "main")
    let info = folder.mirror.appending(path: "info")
    try FileManager.default.createDirectory(at: info, withIntermediateDirectories: true)
    try Data("notes.txt\n".utf8).write(to: info.appending(path: "exclude"))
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
    try FileManager.default.createSymbolicLink(at: folder.builds, withDestinationURL: folder.workersClone)

    await #expect(throws: WorktreeManager.Problem.notAFolder(folder.builds.path)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }
  }

  @Test func doesNotFollowALinkToTheClone() async throws {
    let path = folder.worktrees.appending(path: "1")
    try FileManager.default.createDirectory(at: folder.worktrees, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: path, withDestinationURL: folder.workersClone)

    await #expect(throws: WorktreeManager.Problem.notAFolder(path.path)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }
  }

  @Test func leavesAFolderThatIsNotAWorktreeAlone() async throws {
    // git finds this one from each folder in it.
    try await GitRepos.git(["init", "--quiet", home.url.path])
    let path = folder.worktrees.appending(path: "1")
    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)

    await #expect(throws: WorktreeManager.Problem.notAWorktree(path.path)) {
      try await manager.prepare(request(.implementer, "1"), branch: branch)
    }
  }

  @Test func leavesAnotherRepoAlone() async throws {
    let path = folder.worktrees.appending(path: "review-100")
    try await GitRepos.git(["init", "--quiet", path.path])

    await #expect(throws: WorktreeManager.Problem.notAReviewWorktree(path.path)) {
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
