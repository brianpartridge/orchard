import Foundation

extension WorktreeManager {
  /// What a merge of `main` into the worktree of a ticket did.
  enum MainMerge: Equatable {
    /// git committed the merge, or moved the branch forward to `main`.
    case merged
    /// The conflict markers are in the files, and the merge is in progress for the worker.
    case conflicts
    /// The branch has `main` already, so nothing changed.
    case upToDate
  }

  /// Merges `main` into the worktree of a ticket, before a worker starts for a PR with a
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
    try await requireNoWork(in: worktree)

    // From GitHub, because a worker can change each ref in the clone.
    try await git(["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "origin", main])
    try await requireNoIgnoredFile(replacedBy: main, in: worktree)
    try folder.makeConfig()
    let before = try await git(["rev-parse", "--verify", "HEAD"], in: worktree)
    let message = """
      Merge main at \(main.prefix(7))

      pear merged main outside the sandbox, before it started the worker.
      """
    // `--no-overwrite-ignore` keeps the ignored files in a fast-forward. A merge does not read it,
    // so `requireNoIgnoredFile` checks first.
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

  /// Moves the worktree of a ticket forward to the head commit of its PR, before a worker starts.
  /// Somebody can push to the branch from another clone, such as Brian with a merge of `main`. The
  /// sandbox stops a worker halfway when that push changed a protected file, as in `mergeMain`.
  ///
  /// It moves only a worktree with no live run, no changed or untracked file and no merge in
  /// progress. Otherwise it throws, and changes nothing.
  ///
  /// - Parameter head: The head commit of the PR that pear read from GitHub.
  /// - Returns: Whether the worktree moved. It does not when it has `head` already, or has
  ///   commits that `head` does not have: these can be work that nobody pushed.
  @discardableResult
  func fastForward(_ worktree: URL, to head: String) async throws -> Bool {
    // It goes to `git` as an argument.
    guard Self.isCommitID(head), try await exists(worktree) else { return false }
    guard try await git(["rev-parse", "--verify", "HEAD"], in: worktree) != head else { return false }
    // From GitHub, because a worker can change each ref in the clone.
    try await git(["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "origin", head])
    let isBehind = try await run(["merge-base", "--is-ancestor", "HEAD", head], in: worktree)
    guard isBehind.exitCode == 0 else { return false }

    try await requireNoWork(in: worktree)
    try await requireNoIgnoredFile(replacedBy: head, in: worktree)
    try await git(
      ["merge", "--quiet", "--ff-only", "--no-verify", "--no-overwrite-ignore", head],
      in: worktree,
      environment: commitEnvironment
    )
    return true
  }

  /// Throws when a run works in the worktree, or when it has a merge in progress or a change that
  /// no commit has.
  private func requireNoWork(in worktree: URL) async throws {
    let runs = try RunStore(folder: folder.runs).records()
    guard !runs.contains(where: { $0.isLive && $0.record.worktree == worktree.path }) else {
      throw Problem.liveRun(worktree.path)
    }
    guard try await !isMerging(worktree) else { throw Problem.mergeInProgress(worktree.path) }
    try await requireNoChanges(worktree)
  }

  /// Throws when the worktree has an ignored file or folder that the merge of `commit` can write
  /// over or remove, such as `CLAUDE.local.md` when `commit` adds a file with that name.
  private func requireNoIgnoredFile(replacedBy commit: String, in worktree: URL) async throws {
    let ignored = try await ignoredPaths(worktree)
    guard !ignored.isEmpty else { return }
    // Every path where the tree of `commit` is not the tree of the branch. The merge writes no other.
    let changed = try await paths(
      ["diff-tree", "-r", "-z", "--name-only", "--no-renames", "HEAD", commit],
      in: worktree
    )
    for path in changed {
      // A folder from `ls-files --directory` ends with `/`.
      let hit = ignored.first { entry in
        let entryFolder = entry.hasSuffix("/") ? entry : entry + "/"
        return entry == path || path.hasPrefix(entryFolder) || entry.hasPrefix(path + "/")
      }
      if let hit { throw Problem.replacesIgnoredFile(worktree.path, ignored: hit) }
    }
  }

  private func isMerging(_ worktree: URL) async throws -> Bool {
    try await run(["rev-parse", "--quiet", "--verify", "MERGE_HEAD"], in: worktree).exitCode == 0
  }
}
