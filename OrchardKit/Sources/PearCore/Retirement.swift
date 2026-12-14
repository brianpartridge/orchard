import Foundation

/// Gives back the disk space of merged work. It removes a worktree only when its PR merged,
/// every commit of it is in that PR, and git finds no change in it. It never removes a
/// branch, a log or a run record.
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
  ///
  /// - Parameter open: The open issues and PRs that pear knows of. pear does not ask GitHub
  ///   about them, only about the other worktrees.
  func run(open: Set<Int>) async throws {
    let manager = WorktreeManager(folder: folder, runner: runner)
    let live = try liveWorktrees()
    // An unreadable list only loses the names of a tick, and this tick writes them again.
    let keptBefore = (try? Self.load(folder)) ?? []
    var kept: [Kept] = []
    for name in try names() {
      let worktree = folder.worktrees.appending(path: name)
      guard let owner = Owner(name: name), !open.contains(owner.number), !live.contains(worktree.path)
      else { continue }
      let mergedHead: String?
      do {
        mergedHead = try await self.mergedHead(of: owner, worktree, manager)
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
        print("Done: Remove the worktree \(name), because its PR merged")
      } catch {
        kept.append(Kept(name: name, reason: "\(error)"))
        print("Kept: the worktree \(name): \(error)")
      }
    }
    try save(kept)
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

  /// The folders in `worktrees`, in order.
  private func names() throws -> [String] {
    guard FileManager.default.fileExists(atPath: folder.worktrees.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(atPath: folder.worktrees.path).sorted()
  }

  /// The worktrees of the runs that live now, also of the runs that this tick started.
  private func liveWorktrees() throws -> Set<String> {
    let store = RunStore(folder: folder.runs)
    var paths: Set<String> = []
    for id in try store.ids() where try store.isLive(id: id) {
      paths.insert(try store.load(id: id).worktree)
    }
    return paths
  }

  /// The head commit of the merged PR of the worktree. Nothing while its ticket or PR is open,
  /// or when no PR merged.
  private func mergedHead(of owner: Owner, _ worktree: URL, _ manager: WorktreeManager) async throws
    -> String?
  {
    let repo = "\(config.owner)/\(config.repo)"
    switch owner {
    case .ticket(let number):
      let issue = try decode(
        IssueReply.self,
        try await gh(["issue", "view", "\(number)", "-R", repo, "--json", "state"])
      )
      guard issue.state == "CLOSED", let branch = try await manager.branch(of: worktree) else { return nil }
      let arguments = ["pr", "list", "-R", repo, "--head", branch, "--state", "merged"]
      let merged = try decode(
        [PullRequestReply].self,
        try await gh(arguments + ["--json", "headRefOid,isCrossRepository"])
      )
      // The newest first. A PR from a fork can have a branch with the same name.
      return merged.first { $0.isCrossRepository == false }?.headRefOid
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
