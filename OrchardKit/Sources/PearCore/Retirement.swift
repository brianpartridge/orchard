import Foundation

/// Gives back the disk space of merged work. It removes a worktree only when its PR merged,
/// every commit of it is in that PR, and git finds no change in it. When the worktree is gone,
/// it deletes the build products of the worktree. It never removes a branch, a log or a run
/// record.
public struct Retirement: Sendable {
  /// A worktree of merged work that pear did not remove.
  struct Kept: Codable, Equatable, Sendable, CustomStringConvertible {
    /// The name of the folder in `worktrees`.
    var name: String
    var reason: String

    var description: String { "Kept: the worktree \(name) of closed work. \(reason)" }
  }

  /// What a folder in `worktrees` is for. Any other folder stays.
  enum Owner: Equatable {
    case ticket(Int)
    case review(pullRequest: Int)

    init?(name: String) {
      if let number = Self.number(name) {
        self = .ticket(number)
      } else if name.hasPrefix("review-"), let number = Self.number(String(name.dropFirst("review-".count))) {
        self = .review(pullRequest: number)
      } else {
        return nil
      }
    }

    var number: Int {
      switch self {
      case .ticket(let number), .review(let number): number
      }
    }

    /// The name of the folder that pear makes for it.
    var name: String {
      switch self {
      case .ticket(let number): "\(number)"
      case .review(let number): "review-\(number)"
      }
    }

    private static func number(_ text: String) -> Int? {
      guard !text.isEmpty, text.allSatisfy(\.isASCII), text.allSatisfy(\.isNumber) else { return nil }
      return Int(text)
    }
  }

  var folder: PearFolder
  var config: PearConfig
  var runner: CommandRunner
  var token: String
  var print: @Sendable (String) -> Void

  /// Removes each worktree of merged work that is safe to remove, and writes down the others.
  /// Then deletes the build products of merged work whose worktree is gone.
  ///
  /// - Parameters:
  ///   - open: The open issues and PRs that pear knows of. pear does not ask GitHub about them,
  ///     only about the other worktrees.
  ///   - sessionRuns: The runs whose question session the plan saw open and did not see end, also
  ///     the sessions that this tick stopped, because `claude stop` may not wait for the exit.
  func run(open: Set<Int>, sessionRuns: Set<String> = []) async throws {
    let manager = WorktreeManager(folder: folder, runner: runner)
    let records = try RunStore(folder: folder.runs).records()
    // A question session works in the worktree of the run that asked, also one that this tick
    // opened. When pear cannot read the file, it retires nothing.
    let sessions = try QuestionSessionStore(file: folder.questionSessions).sessions()
    let busy = sessionRuns.union(sessions.filter(\.isOpen).map(\.run))
    // The worktrees of the runs that live now, also of the runs that this tick started.
    let live = Set(records.filter { $0.isLive || busy.contains($0.record.id) }.map(\.record.worktree))
    // An unreadable list only loses the names of a tick, and this tick writes them again.
    let keptBefore = (try? Self.load(folder)) ?? []
    var kept: [Kept] = []
    var retired: Set<String> = []
    for name in try names(in: folder.worktrees) {
      let worktree = folder.worktrees.appending(path: name)
      guard let owner = Owner(name: name), !open.contains(owner.number), !live.contains(worktree.path)
      else { continue }
      let mergedHead: String?
      do {
        mergedHead = try await self.mergedHead(of: owner) {
          try await manager.branch(of: worktree).map { [$0] } ?? []
        }
      } catch let problem as WorktreeManager.Problem {
        kept.append(Kept(name: name, reason: "\(problem)"))
        print("Kept: the worktree \(name): \(problem)")
        continue
      } catch {
        // GitHub can fail for a moment. The next tick asks again, and `pear status` still
        // names the worktree if the last tick kept it.
        kept += keptBefore.filter { $0.name == name }
        print("Failed: find the merged PR of the worktree \(name): \(error)")
        continue
      }
      guard let mergedHead else { continue }
      do {
        try await manager.retire(worktree, mergedHead: mergedHead)
        retired.insert(name)
        print("Done: Remove the worktree \(name), because its PR merged")
      } catch let problem as WorktreeManager.Problem where problem.isMirrorFailure {
        // pear decided nothing, as when GitHub fails.
        kept += keptBefore.filter { $0.name == name }
        print("Failed: retire the worktree \(name): \(problem)")
      } catch {
        kept.append(Kept(name: name, reason: "\(error)"))
        print("Kept: the worktree \(name): \(error)")
      }
    }
    try save(kept)
    try await deleteBuilds(open: open, live: live, retired: retired, records: records.map(\.record))
  }

  /// Deletes the build products of each worktree of merged work that is gone: the worktree
  /// that this tick removed, and the one that an earlier tick removed.
  ///
  /// - Parameter retired: The worktrees that this tick removed, because their PR merged.
  private func deleteBuilds(open: Set<Int>, live: Set<String>, retired: Set<String>, records: [RunRecord])
    async throws
  {
    let products = BuildProducts(folder: folder)
    let names: [String]
    do {
      names = try products.names()
    } catch let problem as BuildProducts.Problem {
      // A link in place of `builds`: pear neither lists nor asks GitHub about what it leads to.
      print("Kept: \(problem)")
      return
    }
    for name in names {
      let worktree = folder.worktrees.appending(path: name)
      // Only the exact names that pear gives, so not `package-cache` or `0042`.
      guard let owner = Owner(name: name), owner.name == name, !open.contains(owner.number),
        !live.contains(worktree.path), !hasEntry(worktree)
      else { continue }
      if !retired.contains(name) {
        do {
          // The run records name the branches of a ticket whose worktree is gone.
          // The number of a shaper, planner or designer is not a ticket.
          let branches = Set(
            records.filter { $0.request.role.worksOnTickets && $0.request.ticket == owner.number }.map(
              \.branch
            )
          ).sorted()
          guard try await mergedHead(of: owner, branches: { branches }) != nil else { continue }
        } catch {
          // The next tick asks again.
          print("Failed: find the merged PR of \(BuildProducts.path(name)): \(error)")
          continue
        }
      }
      do {
        guard let size = try products.delete(name) else { continue }
        // One locale, so that the log reads the same on every Mac.
        let space = size.formatted(.byteCount(style: .file).locale(Locale(identifier: "en_US_POSIX")))
        print("Done: Delete \(BuildProducts.path(name)), because its PR merged. That gave back \(space).")
      } catch let problem as BuildProducts.Problem {
        // It names the path. After a partial deletion, nothing is kept in `builds`.
        if case .notDeleted = problem {
          print("Failed: delete \(BuildProducts.path(name)): \(problem)")
        } else {
          print("Kept: \(problem)")
        }
      } catch {
        print("Kept: \(BuildProducts.path(name)): \(error)")
      }
    }
  }

  /// Whether anything has this path: a folder, a file or a link, also a link that leads nowhere.
  private func hasEntry(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0 || POSIXError.last.code != .ENOENT
  }

  /// The lines of `pear status`: each worktree that the last tick kept. One line says so
  /// when the list cannot be read, so that the rest of the status still shows.
  public static func statusLines(folder: PearFolder) -> [String] {
    do {
      return try load(folder).map(\.description)
    } catch {
      return ["Failed: read state/kept-worktrees.json: \(error)"]
    }
  }

  private static func load(_ folder: PearFolder) throws -> [Kept] {
    guard FileManager.default.fileExists(atPath: folder.keptWorktrees.path) else { return [] }
    return try JSONDecoder().decode([Kept].self, from: Data(contentsOf: folder.keptWorktrees))
  }

  /// The entries of a folder of pear, in order.
  private func names(in url: URL) throws -> [String] {
    guard FileManager.default.fileExists(atPath: url.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
  }

  /// The head commit of the merged PR of a worktree. Nothing while its ticket or PR is open,
  /// or when no PR merged.
  ///
  /// - Parameter branches: The branches of the ticket. Only a closed ticket asks for them.
  private func mergedHead(of owner: Owner, branches: () async throws -> [String]) async throws -> String? {
    let repo = "\(config.owner)/\(config.repo)"
    switch owner {
    case .ticket(let number):
      let issue = try decode(
        IssueReply.self,
        try await gh(["issue", "view", "\(number)", "-R", repo, "--json", "state"])
      )
      guard issue.state == "CLOSED" else { return nil }
      for branch in try await branches() {
        let arguments = ["pr", "list", "-R", repo, "--head", branch, "--state", "merged"]
        let merged = try decode(
          [PullRequestReply].self,
          try await gh(arguments + ["--json", "headRefOid,isCrossRepository"])
        )
        // The newest first. A PR from a fork can have a branch with the same name.
        if let head = merged.first(where: { $0.isCrossRepository == false })?.headRefOid { return head }
      }
      return nil
    case .review(let number):
      let arguments = ["pr", "view", "\(number)", "-R", repo, "--json", "state,headRefOid"]
      let pullRequest = try decode(PullRequestReply.self, try await gh(arguments))
      return pullRequest.state == "MERGED" ? pullRequest.headRefOid : nil
    }
  }

  private func gh(_ arguments: [String]) async throws -> Data {
    let result = try await runner.run(Command("gh", arguments, environment: ["GH_TOKEN": token]))
    guard result.exitCode == 0 else { throw GitHubError(exitCode: result.exitCode, message: result.message) }
    return result.output
  }

  private func decode<Value: Decodable>(_ type: Value.Type, _ data: Data) throws -> Value {
    try JSONDecoder().decode(type, from: data)
  }

  private func save(_ kept: [Kept]) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try FileManager.default.createDirectory(
      at: folder.keptWorktrees.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    // `.atomic` writes to a temporary name, then renames.
    try encoder.encode(kept).write(to: folder.keptWorktrees, options: .atomic)
  }
}

private struct IssueReply: Decodable {
  var state: String
}

/// `gh pr list` and `gh pr view` give the fields that they were asked for.
private struct PullRequestReply: Decodable {
  var state: String?
  var headRefOid: String
  var isCrossRepository: Bool?
}
