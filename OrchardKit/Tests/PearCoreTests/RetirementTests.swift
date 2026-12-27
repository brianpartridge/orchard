import Foundation
import Synchronization
import Testing

@testable import PearCore

fileprivate extension HomeTemplate {
  /// The worktree of ticket 1 with the pushed head of its merged PR.
  static let mergedTicket = HomeTemplate { home in
    let folder = PearFolder(home: home)
    let branch = "pear/1-a-ticket"
    let repos = try await GitRepos(home: home, clone: folder.workersClone)
    // The worker pushed "The work" to the branch of the ticket.
    try repos.push(repos.work, to: branch)
    _ = try await WorktreeManager.local(folder).prepare(request(.implementer, "1"), branch: branch)
    return ["head": repos.work]
  }

  /// Like `mergedTicket`, with the review worktree of PR 100.
  static let mergedWork = HomeTemplate { home in
    let commits = try await mergedTicket.copy(to: home)
    let head = try #require(commits["head"])
    let review = request(.critic, "critic", sha: head)
    _ = try await WorktreeManager.local(PearFolder(home: home)).prepare(review, branch: "pear/1-a-ticket")
    return commits
  }
}

/// These use real `git`, with a folder on this Mac as the remote. `gh` gets fixed replies.
@Suite(.gitTemplate, .prepared(.mergedTicket, .mergedWork)) struct RetirementTests {
  private let home: TemporaryFolder
  private let folder: PearFolder
  private let repos: GitRepos
  private let branch = "pear/1-a-ticket"
  private let printed = Locked<[String]>([])
  private let ghCalls = Locked<[String]>([])
  /// The head of PR #100 of ticket 1, which merged.
  private let mergedHead = Locked("")
  /// Each `gh` command that starts with this text fails.
  private let fails = Locked<String?>(nil)
  /// Each fetch into the mirror fails.
  private let mirrorFetchFails = Locked(false)

  init() async throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
    repos = try await GitRepos(home: home.url, clone: folder.workersClone, branches: [branch])
  }

  @discardableResult
  private func git(_ arguments: String..., in directory: URL? = nil) async throws -> String {
    try await GitRepos.git(["-C", (directory ?? folder.workersClone).path] + arguments)
  }

  private var runner: CommandRunner {
    CommandRunner { [ghCalls, mergedHead, fails, mirrorFetchFails, mirror = folder.mirror.path] command in
      switch command.executable {
      case "git"
      where mirrorFetchFails.withLock({ $0 }) && command.arguments.contains("--git-dir=\(mirror)")
        && command.arguments.contains("fetch"):
        return CommandResult(exitCode: 128, errorOutput: Data("Could not reach GitHub.".utf8))
      case "git": return try await CommandRunner.local.run(command)
      case "tmutil": return CommandResult()
      default:
        let line = command.arguments.joined(separator: " ")
        ghCalls.withLock { $0.append(line) }
        #expect(command.environment == ["GH_TOKEN": "token"])
        if let failing = fails.withLock({ $0 }), line.hasPrefix(failing) {
          return CommandResult(exitCode: 1, errorOutput: Data("no".utf8))
        }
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

  private func retire(open: Set<Int> = [], sessionRuns: Set<String> = []) async throws {
    try await Retirement(
      folder: folder,
      config: PearConfig(),
      runner: runner,
      token: "token",
      print: { [printed] line in printed.withLock { $0.append(line) } }
    )
    .run(open: open, sessionRuns: sessionRuns)
  }

  /// Puts the worktree of the merged ticket in the home of the test, in place of its repos.
  private func mergedTicket() async throws -> URL {
    let head = try #require(try await HomeTemplate.mergedTicket.copy(to: home.url)["head"])
    mergedHead.withLock { $0 = head }
    return folder.worktrees.appending(path: "1")
  }

  /// Like `mergedTicket`, with the review worktree of its PR.
  private func mergedWork() async throws -> (work: URL, review: URL) {
    let head = try #require(try await HomeTemplate.mergedWork.copy(to: home.url)["head"])
    mergedHead.withLock { $0 = head }
    return (folder.worktrees.appending(path: "1"), folder.worktrees.appending(path: "review-100"))
  }

  /// The worktree of ticket 1 at the merged head of its PR, which has `notes.txt`. The worker
  /// changed the file after that.
  private func mergedWorkWithAChangedFile() async throws -> (work: URL, file: URL) {
    let head = try await repos.commit(writing: ["notes.txt": "first"], onto: branch)
    mergedHead.withLock { $0 = head }
    let work = try await manager.prepare(request(.implementer, "1"), branch: branch)
    let file = work.appending(path: "notes.txt")
    try Data("changed".utf8).write(to: file)
    return (work, file)
  }

  private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

  private var kept: [String] { Retirement.statusLines(folder: folder) }

  /// Patterns that the clone and each of its worktrees ignore.
  private func ignore(_ patterns: String) throws {
    try Data(patterns.utf8).write(to: folder.workersClone.appending(path: ".git/info/exclude"))
  }

  @Test func removesACleanMergedWorktree() async throws {
    let work = try await mergedTicket()

    try await retire()

    #expect(!exists(work))
    #expect(try await git("worktree", "list", "--porcelain").contains(work.path) == false)
    // The branch stays.
    #expect(try await git("rev-parse", "refs/heads/\(branch)") == mergedHead.withLock { $0 })
    #expect(printed.withLock { $0 } == ["Done: Remove the worktree 1, because its PR merged"])
    #expect(kept == [])
  }

  @Test func removesTheReviewWorktreeOfAMergedPR() async throws {
    let (_, review) = try await mergedWork()

    try await retire(open: [1])

    #expect(!exists(review))
    #expect(printed.withLock { $0 } == ["Done: Remove the worktree review-100, because its PR merged"])
    #expect(kept == [])
  }

  @Test func keepsAWorktreeWithUntrackedFiles() async throws {
    let work = try await mergedTicket()
    let file = work.appending(path: "notes.txt")
    try Data("notes".utf8).write(to: file)

    try await retire()

    #expect(try String(contentsOf: file, encoding: .utf8) == "notes")
    #expect(
      kept == [
        "Kept: the worktree 1 of closed work. \(work.path) has work that is nowhere else, "
          + "so pear leaves it alone."
      ]
    )
  }

  @Test func keepsAWorktreeWithAChangedFile() async throws {
    let (_, file) = try await mergedWorkWithAChangedFile()

    try await retire()

    #expect(try String(contentsOf: file, encoding: .utf8) == "changed")
    #expect(kept.count == 1)
  }

  // A worker can set these bits in the index of its worktree. git status then hides the change.
  // Two tests, not one with two arguments: the results give one time for all the cases of a test.

  @Test func keepsAWorktreeWithAChangeThatSkipWorktreeHides() async throws {
    try await keepsAWorktreeWithAHiddenChange(bit: "--skip-worktree")
  }

  @Test func keepsAWorktreeWithAChangeThatAssumeUnchangedHides() async throws {
    try await keepsAWorktreeWithAHiddenChange(bit: "--assume-unchanged")
  }

  private func keepsAWorktreeWithAHiddenChange(bit: String) async throws {
    let (work, file) = try await mergedWorkWithAChangedFile()
    try await git("update-index", bit, "notes.txt", in: work)

    try await retire()

    #expect(try String(contentsOf: file, encoding: .utf8) == "changed")
    #expect(
      kept == [
        "Kept: the worktree 1 of closed work. \(work.path) has work that is nowhere else, "
          + "so pear leaves it alone."
      ]
    )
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
        "Kept: the worktree 1 of closed work. \(work.path) has commits that are not in the "
          + "merged PR, so pear leaves it alone."
      ]
    )
  }

  @Test func graftsDoNotHideUnpushedCommits() async throws {
    let work = try await mergedTicket()
    let merged = mergedHead.withLock { $0 }
    try await git("commit", "--quiet", "--allow-empty", "-m", "Not pushed", in: work)
    let unpushed = try await git("rev-parse", "HEAD", in: work)
    // A worker can write this file. It makes the unpushed commit a parent of the merged one.
    let grafts = folder.workersClone.appending(path: ".git/info/grafts")
    try Data("\(merged) \(unpushed)\n\(unpushed) \(repos.first)\n".utf8).write(to: grafts)

    try await retire()

    #expect(try await git("rev-parse", "HEAD", in: work) == unpushed)
    #expect(
      kept == [
        "Kept: the worktree 1 of closed work. \(work.path) has commits that are not in the "
          + "merged PR, so pear leaves it alone."
      ]
    )
  }

  /// A worker writes a commit object under the id of the merged head, with its unpushed commit as
  /// one more parent. The history comes from the mirror, so the worktree stays.
  @Test func aPlantedCommitDoesNotRetireAWorktree() async throws {
    let work = try await mergedTicket()
    let pushed = mergedHead.withLock { $0 }
    try await git("commit", "--quiet", "--allow-empty", "-m", "Not pushed", in: work)
    let unpushed = try await git("rev-parse", "HEAD", in: work)
    let merged = try await repos.commit("Merged", after: pushed)
    mergedHead.withLock { $0 = merged }
    let planted = GitRepos.commitObject("Merged", parents: [pushed, unpushed])
    try await GitRepos.plant("commit", planted, as: merged, in: folder.workersClone.appending(path: ".git"))

    try await retire()

    #expect(try await git("rev-parse", "HEAD", in: work) == unpushed)
    #expect(
      kept == [
        "Kept: the worktree 1 of closed work. \(work.path) has commits that are not in the "
          + "merged PR, so pear leaves it alone."
      ]
    )
  }

  @Test func aFailedFetchIntoTheMirrorKeepsTheWorktree() async throws {
    let work = try await mergedTicket()
    try Data("notes".utf8).write(to: work.appending(path: "notes.txt"))
    try await retire()
    let before = kept
    try FileManager.default.moveItem(
      at: work.appending(path: "notes.txt"),
      to: home.url.appending(path: "notes.txt")
    )
    printed.withLock { $0 = [] }
    mirrorFetchFails.withLock { $0 = true }

    try await retire()

    #expect(exists(work))
    let merged = mergedHead.withLock { $0 }
    #expect(
      printed.withLock { $0 } == [
        "Failed: retire the worktree 1: pear could not fetch \(merged) from GitHub into its mirror, "
          + "so it decides nothing: Could not reach GitHub."
      ]
    )
    // As when GitHub fails: the list keeps what the last tick said.
    #expect(kept == before)
  }

  @Test func aMissingMirrorKeepsTheReviewWorktree() async throws {
    let (_, review) = try await mergedWork()
    let notes = review.appending(path: "notes.txt")
    try Data("notes".utf8).write(to: notes)
    try await retire(open: [1])
    let before = kept
    #expect(before.count == 1)
    try FileManager.default.moveItem(at: notes, to: home.url.appending(path: "notes.txt"))
    try FileManager.default.moveItem(at: folder.mirror, to: home.url.appending(path: "moved-mirror"))
    printed.withLock { $0 = [] }

    try await retire(open: [1])

    #expect(exists(review))
    let lines = printed.withLock { $0 }
    #expect(lines.count == 1)
    #expect(
      lines.first?.hasPrefix(
        "Failed: retire the worktree review-100: pear cannot read its mirror, so it decides nothing: "
      ) == true
    )
    // As when GitHub fails: the list keeps what the last tick said.
    #expect(kept == before)
  }

  /// pear made it in the workers' clone before the mirror, and it never removes it.
  @Test func keepsAReviewWorktreeOfTheWorkersClone() async throws {
    try repos.push(repos.work, to: branch)
    mergedHead.withLock { $0 = repos.work }
    let old = folder.worktrees.appending(path: "review-100")
    try await git("worktree", "add", "--quiet", "--detach", old.path, repos.first)

    try await retire(open: [1])

    #expect(exists(old))
    #expect(try await git("worktree", "list", "--porcelain").contains(old.path))
    #expect(
      kept == [
        "Kept: the worktree review-100 of closed work. \(old.path) exists, but it is not a worktree "
          + "of pear's mirror, so pear leaves it alone."
      ]
    )
  }

  @Test func keepsAWorktreeWithIgnoredFilesThatNoBuildMakes() async throws {
    let work = try await mergedTicket()
    try ignore("CLAUDE.local.md\n.build/\n")
    let file = work.appending(path: "CLAUDE.local.md")
    try Data("notes".utf8).write(to: file)

    try await retire()

    #expect(try String(contentsOf: file, encoding: .utf8) == "notes")
    #expect(
      kept == [
        "Kept: the worktree 1 of closed work. \(work.path) has ignored files that no build makes, "
          + "such as CLAUDE.local.md, so pear leaves it alone."
      ]
    )
  }

  @Test func keepsAWorktreeWithIgnoredFilesInANewFolder() async throws {
    let work = try await mergedTicket()
    try ignore("CLAUDE.local.md\n.build/\n")
    let notes = work.appending(path: "Notes/More")
    try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      at: notes.appending(path: ".build"),
      withIntermediateDirectories: true
    )
    try Data("product".utf8).write(to: notes.appending(path: ".build/product"))
    try Data("notes".utf8).write(to: notes.appending(path: "CLAUDE.local.md"))

    try await retire()

    #expect(exists(work))
    #expect(
      kept == [
        "Kept: the worktree 1 of closed work. \(work.path) has ignored files that no build makes, "
          + "such as Notes/More/CLAUDE.local.md, so pear leaves it alone."
      ]
    )
  }

  /// The ignored files of a worktree where a worker ran `make verify`.
  @Test func removesAWorktreeWithBuildProducts() async throws {
    let work = try await mergedTicket()
    try ignore(
      "CLAUDE.local.md\n.build/\n.swiftpm/\n.DS_Store\n*.profraw\n*.xcresult\n**/.claude/.cc-writes/\n"
    )
    for folder in [
      ".build/debug", "OrchardKit/.build/debug", "OrchardKit/.swiftpm/configuration",
      ".claude/.cc-writes", "OrchardKit/Sources/PearCore/.claude/.cc-writes", "Test.xcresult",
    ] {
      try FileManager.default.createDirectory(
        at: work.appending(path: folder),
        withIntermediateDirectories: true
      )
    }
    try Data("product".utf8).write(to: work.appending(path: ".build/debug/product"))
    try Data("product".utf8).write(to: work.appending(path: "OrchardKit/.build/debug/product"))
    try Data("result".utf8).write(to: work.appending(path: "Test.xcresult/Info.plist"))
    try Data().write(to: work.appending(path: ".DS_Store"))
    try Data().write(to: work.appending(path: "default.profraw"))

    try await retire()

    #expect(!exists(work))
    #expect(kept == [])
  }

  @Test func keepsAWorktreeWhenGitHubNamesNoCommit() async throws {
    let (work, review) = try await mergedWork()
    mergedHead.withLock { $0 = "--upload-pack=touch" }

    try await retire()

    #expect(exists(work))
    #expect(exists(review))
    let reason = "GitHub named --upload-pack=touch as the merged commit, which is not a commit id."
    #expect(
      kept == [
        "Kept: the worktree 1 of closed work. \(reason)",
        "Kept: the worktree review-100 of closed work. \(reason)",
      ]
    )
  }

  @Test func keepsAFolderThatIsNotAWorktree() async throws {
    let other = folder.worktrees.appending(path: "1")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

    try await retire()

    #expect(exists(other))
    #expect(
      kept == [
        "Kept: the worktree 1 of closed work. \(other.path) exists, but it is not a worktree of the "
          + "workers' clone, so pear leaves it alone."
      ]
    )
  }

  /// pear made it in the main clone before the workers' clone, and it never removes it.
  @Test func keepsAWorktreeOfTheMainClone() async throws {
    try repos.push(repos.work, to: branch)
    mergedHead.withLock { $0 = repos.work }
    try await GitRepos.git(["clone", "--quiet", repos.remote.path, folder.mainClone.path])
    let old = folder.worktrees.appending(path: "1")
    try await git("worktree", "add", "--quiet", "--detach", old.path, repos.first, in: folder.mainClone)

    try await retire()

    #expect(exists(old))
    #expect(try await git("worktree", "list", "--porcelain", in: folder.mainClone).contains(old.path))
    #expect(
      kept == [
        "Kept: the worktree 1 of closed work. \(old.path) exists, but it is not a worktree of the "
          + "workers' clone, so pear leaves it alone."
      ]
    )
  }

  @Test func aGitHubFailureRemovesNothingAndGoesOn() async throws {
    let (work, review) = try await mergedWork()
    fails.withLock { $0 = "issue view 1" }

    try await retire()

    #expect(exists(work))
    #expect(!exists(review))
    #expect(
      printed.withLock { $0 } == [
        "Failed: find the merged PR of the worktree 1: gh failed with code 1: no",
        "Done: Remove the worktree review-100, because its PR merged",
      ]
    )
    #expect(kept == [])
  }

  @Test func aGitHubFailureKeepsTheNameFromTheLastTick() async throws {
    let work = try await mergedTicket()
    try Data("notes".utf8).write(to: work.appending(path: "notes.txt"))
    try await retire()
    let before = kept
    #expect(before.count == 1)

    fails.withLock { $0 = "issue view 1" }
    try await retire()

    #expect(kept == before)
  }

  @Test func anUnreadableListIsOneLineOfTheStatus() async throws {
    try FileManager.default.createDirectory(
      at: folder.keptWorktrees.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try Data("{".utf8).write(to: folder.keptWorktrees)

    #expect(kept.count == 1)
    #expect(kept.first?.hasPrefix("Failed: read state/kept-worktrees.json: ") == true)

    let work = try await mergedTicket()
    try await retire()

    #expect(!exists(work))
    #expect(kept == [])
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
      role: .critic,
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

  /// A question session works in the worktree of the run that asked, also after its ticket closed.
  @Test func keepsTheWorktreeOfAnOpenQuestionSession() async throws {
    let work = try await mergedTicket()
    try saveEndedRun()
    try QuestionSessionStore(file: folder.questionSessions).add(
      QuestionSessionEvent(run: "1-implementer", ticket: 1, at: minute(2), event: .opened, session: "s1")
    )

    try await retire()

    #expect(exists(work))
    #expect(ghCalls.withLock { $0 } == [])
  }

  /// `claude stop` may not wait for the session to exit, so the worktree waits a tick.
  @Test func keepsTheWorktreeOfASessionThatThisTickStopped() async throws {
    let work = try await mergedTicket()
    try saveEndedRun()
    let store = QuestionSessionStore(file: folder.questionSessions)
    try store.add(
      QuestionSessionEvent(run: "1-implementer", ticket: 1, at: minute(2), event: .opened, session: "s1")
    )
    try store.add(
      QuestionSessionEvent(run: "1-implementer", ticket: 1, at: minute(3), event: .ended, end: .ticketClosed)
    )

    try await retire(sessionRuns: ["1-implementer"])
    #expect(exists(work))

    try await retire()
    #expect(!exists(work))
  }

  @Test func retiresNothingWhenTheSessionsCannotBeRead() async throws {
    let work = try await mergedTicket()
    // A folder where the file should be.
    try FileManager.default.createDirectory(at: folder.questionSessions, withIntermediateDirectories: true)

    await #expect(throws: (any Error).self) { try await retire() }
    #expect(exists(work))
  }

  @Test func leavesOtherFoldersAlone() async throws {
    let other = folder.worktrees.appending(path: "notes")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

    try await retire()

    #expect(exists(other))
    #expect(ghCalls.withLock { $0 } == [])
  }

  @Test func aRemovedWorktreeLeavesTheKeptList() async throws {
    let work = try await mergedTicket()
    let file = work.appending(path: "notes.txt")
    try Data("notes".utf8).write(to: file)
    try await retire()
    #expect(kept.count == 1)

    try FileManager.default.moveItem(at: file, to: home.url.appending(path: "notes.txt"))
    try await retire()

    #expect(!exists(work))
    #expect(kept == [])
  }

  // MARK: Build products

  /// A folder in `builds` with a product of 100,000 bytes, which takes 102,400 on the disk.
  @discardableResult
  private func builds(_ name: String) throws -> URL {
    let url = folder.builds.appending(path: name)
    try FileManager.default.createDirectory(
      at: url.appending(path: "debug"),
      withIntermediateDirectories: true
    )
    try Data(count: 100_000).write(to: url.appending(path: "debug/product"))
    return url
  }

  /// The record of an ended run of ticket 1, whose worktree an earlier tick removed.
  private func saveEndedRun(ticket: Int = 1, branch: String = "pear/1-a-ticket") throws {
    try RunStore(folder: folder.runs).save(
      RunRecord(
        id: "\(ticket)-implementer",
        request: request(.implementer, "1", ticket: ticket),
        branch: branch,
        worktree: folder.worktrees.appending(path: "\(ticket)").path,
        prompt: "",
        isHighRisk: false,
        startedAt: minute(1)
      )
    )
  }

  @Test func deletesTheBuildsOfMergedWork() async throws {
    _ = try await mergedWork()
    let work = try builds("1")
    let review = try builds("review-100")

    try await retire()

    #expect(!exists(work))
    #expect(!exists(review))
    #expect(exists(folder.builds))
    #expect(
      printed.withLock { $0 } == [
        "Done: Remove the worktree 1, because its PR merged",
        "Done: Remove the worktree review-100, because its PR merged",
        "Done: Delete builds/1, because its PR merged. That gave back 102 kB.",
        "Done: Delete builds/review-100, because its PR merged. That gave back 102 kB.",
      ]
    )
  }

  @Test func deletesTheBuildsWhenAnEarlierTickRemovedTheWorktree() async throws {
    try saveEndedRun()
    let work = try builds("1")
    let review = try builds("review-100")

    try await retire()

    #expect(!exists(work))
    #expect(!exists(review))
    #expect(
      ghCalls.withLock { $0 } == [
        "issue view 1 -R brianpartridge/orchard --json state",
        "pr list -R brianpartridge/orchard --head pear/1-a-ticket --state merged "
          + "--json headRefOid,isCrossRepository",
        "pr view 100 -R brianpartridge/orchard --json state,headRefOid",
      ]
    )
    // Nothing is left in the folder where pear deletes.
    let deleting = folder.root.appending(path: "state/deleting")
    #expect(try FileManager.default.contentsOfDirectory(atPath: deleting.path) == [])
  }

  @Test func keepsTheBuildsOfAnOpenIssue() async throws {
    try saveEndedRun(ticket: 2, branch: "pear/2-other")
    let closedButOpenInTheSnapshot = try builds("1")
    let openIssue = try builds("2")
    let openPullRequest = try builds("review-101")

    try await retire(open: [1])

    #expect(exists(closedButOpenInTheSnapshot))
    #expect(exists(openIssue))
    #expect(exists(openPullRequest))
    #expect(
      ghCalls.withLock { $0 } == [
        "issue view 2 -R brianpartridge/orchard --json state",
        "pr view 101 -R brianpartridge/orchard --json state,headRefOid",
      ]
    )
    #expect(printed.withLock { $0 } == [])
  }

  @Test func keepsTheBuildsOfAClosedIssueWithNoMergedPR() async throws {
    let work = try builds("1")

    try await retire()

    #expect(exists(work))
    #expect(ghCalls.withLock { $0 } == ["issue view 1 -R brianpartridge/orchard --json state"])
  }

  @Test func keepsTheBuildsOfALiveRun() async throws {
    try saveEndedRun()
    let lock = try #require(try RunStore(folder: folder.runs).lock(id: "1-implementer"))
    defer { lock.unlock() }
    let work = try builds("1")

    try await retire()

    #expect(exists(work))
    #expect(ghCalls.withLock { $0 } == [])
  }

  @Test func keepsTheBuildsOfAKeptWorktree() async throws {
    // The records name the branch, so only the worktree keeps `builds/1`.
    try saveEndedRun()
    let (work, _) = try await mergedWork()
    try Data("notes".utf8).write(to: work.appending(path: "notes.txt"))
    let workBuilds = try builds("1")
    let reviewBuilds = try builds("review-100")

    try await retire()

    #expect(exists(work))
    #expect(exists(workBuilds))
    #expect(!exists(reviewBuilds))
    let lines = printed.withLock { $0 }
    #expect(lines.count == 3)
    #expect(lines.first?.hasPrefix("Kept: the worktree 1: ") == true)
    #expect(
      Array(lines.dropFirst()) == [
        "Done: Remove the worktree review-100, because its PR merged",
        "Done: Delete builds/review-100, because its PR merged. That gave back 102 kB.",
      ]
    )
  }

  @Test func keepsThePackageCache() async throws {
    try saveEndedRun()
    let others = try ["package-cache", "01", "review-0100", "review-", "1a", "notes"].map(builds)

    try await retire()

    for other in others { #expect(exists(other)) }
    #expect(ghCalls.withLock { $0 } == [])
    #expect(printed.withLock { $0 } == [])
  }

  @Test func neverFollowsALink() async throws {
    try saveEndedRun()
    let outside = home.url.appending(path: "outside")
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    let file = outside.appending(path: "notes.txt")
    try Data("notes".utf8).write(to: file)
    try FileManager.default.createDirectory(at: folder.builds, withIntermediateDirectories: true)
    let link = folder.builds.appending(path: "1")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    let review = try builds("review-100")
    try FileManager.default.createSymbolicLink(
      at: review.appending(path: "outside"),
      withDestinationURL: outside
    )

    try await retire()

    #expect(try String(contentsOf: file, encoding: .utf8) == "notes")
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == outside.path)
    #expect(!exists(review))
    #expect(
      printed.withLock { $0 } == [
        "Kept: builds/1 is not a folder, or a link is in its path, so pear leaves it alone.",
        "Done: Delete builds/review-100, because its PR merged. That gave back 102 kB.",
      ]
    )
  }

  @Test func namesWhatItCouldNotDelete() async throws {
    let review = try builds("review-100")
    let locked = review.appending(path: "debug")
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
    let deleting = folder.root.appending(path: "state/deleting")
    // So that the temporary folder can go, also when the test fails.
    defer {
      let moved = (try? FileManager.default.contentsOfDirectory(atPath: deleting.path)) ?? []
      for path in [locked.path] + moved.map({ deleting.appending(path: "\($0)/debug").path }) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
      }
    }

    try await retire()

    let left = try FileManager.default.contentsOfDirectory(atPath: deleting.path)
    let moved = deleting.appending(path: try #require(left.first))
    #expect(!exists(review))
    #expect(exists(moved.appending(path: "debug/product")))
    let lines = printed.withLock { $0 }
    #expect(lines.count == 1)
    #expect(
      lines.first?.hasPrefix(
        "Failed: delete builds/review-100: pear moved the folder to \(moved.path), "
          + "but could not delete all of it there: "
      ) == true
    )
  }

  @Test func neverFollowsALinkInPlaceOfTheBuildsFolder() async throws {
    try saveEndedRun()
    let outside = home.url.appending(path: "outside")
    try builds("1")
    try builds("review-100")
    try FileManager.default.moveItem(at: folder.builds, to: outside)
    try FileManager.default.createSymbolicLink(at: folder.builds, withDestinationURL: outside)

    try await retire()

    #expect(exists(outside.appending(path: "1/debug/product")))
    #expect(exists(outside.appending(path: "review-100/debug/product")))
    // pear does not list the folder that the link leads to, so it asks GitHub about none of it.
    #expect(ghCalls.withLock { $0 } == [])
    #expect(
      printed.withLock { $0 } == [
        "Kept: \(folder.builds.path) is not a folder, or a link is in its path, so pear leaves it alone."
      ]
    )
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
