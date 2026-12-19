import Foundation

extension WorktreeManager {
  /// What a merge of `main` into the worktree of a ticket did.
  enum MainMerge: Equatable {
    /// git committed the merge, or moved the branch forward to `main`.
    case merged
    /// The conflict markers are in the files, and the merge is in progress for the shepherd.
    case conflicts
    /// The branch has `main` already, so nothing changed.
    case upToDate
  }

  /// Merges `main` into the worktree of a ticket, before a shepherd starts for a PR with a
  /// conflict. pear does it outside the sandbox, because a merge in the sandbox stops halfway
  /// when `main` changed a protected file, such as one in `.claude/`.
  ///
  /// It merges only into a worktree with no live run, no changed or untracked file and no merge
  /// in progress. Otherwise it throws, and changes nothing.
  ///
  /// - Parameter main: The commit of `main` that pear read from GitHub. Never the local
  ///   `origin/main`, because a worker can change that ref.
  func mergeMain(_ main: String, into worktree: URL) async throws -> MainMerge {
    // It goes to `git` as an argument.
    guard Self.isCommitID(main) else { throw Problem.notACommitOfMain(main) }
    guard try await exists(worktree) else { throw Problem.notAWorktree(worktree.path) }
    let runs = try RunStore(folder: folder.runs).records()
    guard !runs.contains(where: { $0.isLive && $0.record.worktree == worktree.path }) else {
      throw Problem.liveRun(worktree.path)
    }
    guard try await !isMerging(worktree) else { throw Problem.mergeInProgress(worktree.path) }
    guard try await !hidesChanges(worktree) else { throw Problem.hasChanges(worktree.path) }
    let changes = try await git(["status", "--porcelain", "--untracked-files=all"], in: worktree)
    guard changes.isEmpty else { throw Problem.hasChanges(worktree.path) }

    // From GitHub, because a worker can change each ref in the clone.
    try await git(["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "origin", main])
    if let ignored = try await ignoredPath(replacedBy: main, in: worktree) {
      throw Problem.replacesIgnoredFile(worktree.path, ignored: ignored)
    }
    try folder.makeConfig()
    let before = try await git(["rev-parse", "--verify", "HEAD"], in: worktree)
    let message = """
      Merge main at \(main.prefix(7))

      pear merged main outside the sandbox, before it started the shepherd.
      """
    // `--no-overwrite-ignore` keeps the ignored files in a fast-forward. A merge does not read it,
    // so `ignoredPath` checks first.
    let arguments = [
      "merge", "--quiet", "--no-edit", "--no-verify", "--no-overwrite-ignore", "--message", message,
    ]
    let result = try await run(arguments + [main], in: worktree, environment: commitEnvironment)
    guard result.exitCode == 0 else {
      // A conflict leaves the merge in progress. For other errors, git stops before it changes a file.
      guard try await isMerging(worktree) else { throw Problem.git(result.message) }
      return .conflicts
    }
    let after = try await git(["rev-parse", "--verify", "HEAD"], in: worktree)
    return after == before ? .upToDate : .merged
  }

  /// The first ignored file or folder of the worktree that the merge of `main` can write over or
  /// remove, such as `CLAUDE.local.md` when `main` adds a file with that name. Nothing when there
  /// is none.
  private func ignoredPath(replacedBy main: String, in worktree: URL) async throws -> String? {
    let ignoredArguments = ["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"]
    let ignored = try await paths(ignoredArguments, in: worktree)
    guard !ignored.isEmpty else { return nil }
    // Every path where the tree of `main` is not the tree of the branch. The merge writes no other.
    let changed = try await paths(
      ["diff-tree", "-r", "-z", "--name-only", "--no-renames", "HEAD", main],
      in: worktree
    )
    for path in changed {
      // A folder from `ls-files --directory` ends with `/`.
      let hit = ignored.first { entry in
        let entryFolder = entry.hasSuffix("/") ? entry : entry + "/"
        return entry == path || path.hasPrefix(entryFolder) || entry.hasPrefix(path + "/")
      }
      if let hit { return hit }
    }
    return nil
  }

  /// The paths that a git command lists with `-z`. Not `text`, which trims the spaces at the ends.
  private func paths(_ arguments: [String], in worktree: URL) async throws -> [String] {
    let listing = try await run(arguments, in: worktree)
    guard listing.exitCode == 0 else { throw Problem.git(listing.message) }
    return String(decoding: listing.output, as: UTF8.self).split(separator: "\0").map(String.init)
  }

  private func isMerging(_ worktree: URL) async throws -> Bool {
    try await run(["rev-parse", "--quiet", "--verify", "MERGE_HEAD"], in: worktree).exitCode == 0
  }
}
