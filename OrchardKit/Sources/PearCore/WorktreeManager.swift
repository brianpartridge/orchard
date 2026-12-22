import Foundation

/// Makes the folder that a worker works in. It never resets one, and removes one only
/// when all of its work is in a merged PR.
public struct WorktreeManager: Sendable {
  public enum Problem: Error, Equatable, CustomStringConvertible {
    case git(String)
    case notAWorktree(String)
    case notAFolder(String)
    case otherBranch(String, expected: String)
    case hasChanges(String)
    case unknownCommits(String)
    case notInThePullRequest(String)
    case ignoredFiles(String, first: String)
    case notACommit(String)
    case notACommitOfMain(String)
    case liveRun(String)
    case mergeInProgress(String)
    case replacesIgnoredFile(String, ignored: String)
    case noPullRequest
    case noMain
    case notMoved(path: String, pushedTo: String, reason: String)

    public var description: String {
      switch self {
      case .git(let message): "git failed: \(message)"
      case .notAWorktree(let path):
        "\(path) exists, but it is not a worktree of the workers' clone, so pear leaves it alone."
      case .notAFolder(let path): "\(path) is not a folder, or a link is in its path."
      case .otherBranch(let path, let expected): "\(path) is not on the branch \(expected)."
      case .hasChanges(let path): "\(path) has work that is nowhere else, so pear leaves it alone."
      case .unknownCommits(let branch):
        "The local branch \(branch) has commits that are not on GitHub, so pear leaves it alone."
      case .notInThePullRequest(let path):
        "\(path) has commits that are not in the merged PR, so pear leaves it alone."
      case .ignoredFiles(let path, let first):
        "\(path) has ignored files that no build makes, such as \(first), so pear leaves it alone."
      case .notACommit(let text): "GitHub named \(text) as the merged commit, which is not a commit id."
      case .notACommitOfMain(let text):
        "GitHub named \(text) as the commit of main, which is not a commit id."
      case .liveRun(let path): "A run works in \(path), so pear merges nothing into it."
      case .mergeInProgress(let path): "\(path) has a merge in progress, so pear merges nothing into it."
      case .replacesIgnoredFile(let path, let ignored):
        "A merge of main would write over the ignored \(ignored) in \(path), so pear merges nothing into it."
      case .noPullRequest: "A review needs a PR."
      case .noMain: "The remote has no branch main."
      case .notMoved(let path, let branch, let message):
        "pear pushed the work of \(path) to \(branch), but could not move the worktree: \(message)"
      }
    }
  }

  var folder: PearFolder
  var runner: CommandRunner

  public init(folder: PearFolder = PearFolder(), runner: CommandRunner = .live) {
    self.folder = folder
    self.runner = runner
  }

  /// The branch for a ticket that has no PR yet.
  public static func branch(ticket: Int, title: String) -> String {
    let words = title.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
    var slug = ""
    for word in words {
      guard slug.count + word.count < 48 else { break }
      slug += "-\(word)"
    }
    return "pear/\(ticket)\(slug)"
  }

  /// Makes the workers' clone when nothing is at its path. It leaves anything that is there as it
  /// is, and it reads and writes nothing in the main clone.
  ///
  /// - Parameter remote: The URL of the repo on GitHub.
  /// - Returns: Whether it made the clone.
  @discardableResult
  public func makeWorkersClone(from remote: String) async throws -> Bool {
    guard try !isFolder(folder.workersClone) else { return false }
    if try !isFolder(folder.root) {
      try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
    }
    // No checkout: no one works in the clone itself. It still has `origin/main` for the workers.
    // git refuses a path that something took in the meantime, and removes a half-made clone.
    let arguments = ["clone", "--quiet", "--no-checkout", "--", remote, folder.workersClone.path]
    try await git(arguments, in: folder.root, environment: commitEnvironment)
    return true
  }

  /// The names of the folders in `worktrees` that are worktrees of the main clone, from before
  /// the workers' clone. pear starts no worker in them, and never removes or moves them. It
  /// reads only the `.git` file of each folder, and starts no `git` in the main clone.
  public func mainCloneWorktrees() throws -> [String] {
    guard try isFolder(folder.worktrees) else { return [] }
    let prefix = "gitdir: " + folder.mainClone.appending(path: ".git/worktrees").path + "/"
    return try FileManager.default.contentsOfDirectory(atPath: folder.worktrees.path).sorted().filter {
      name in
      let file = folder.worktrees.appending(path: "\(name)/.git")
      let values = try? file.resourceValues(forKeys: [.isRegularFileKey])
      guard values?.isRegularFile == true, let text = try? String(contentsOf: file, encoding: .utf8) else {
        return false
      }
      return text.hasPrefix(prefix)
    }
  }

  /// The lines of `pear status`: each worktree of the main clone in `worktrees`. One line says so
  /// when pear cannot read the folder, so that the rest of the status still shows.
  public static func statusLines(folder: PearFolder) -> [String] {
    do {
      return try WorktreeManager(folder: folder).mainCloneWorktrees().map { name in
        "Left alone: the worktree \(name) belongs to the main clone, from before the workers' clone. "
          + "pear starts no worker in it, and never removes or moves it."
      }
    } catch {
      return ["Failed: read the worktrees: \(error)"]
    }
  }

  /// - Parameter branch: The branch of the ticket. A review does not use it.
  public func prepare(_ request: WorkerRequest, branch: String) async throws -> URL {
    let worktree: URL
    switch request.role {
    case .implementer, .shepherd:
      worktree = folder.worktrees.appending(path: "\(request.ticket)")
      try await prepareWork(worktree, branch, ticket: request.ticket)
    case .reviewer, .critic:
      guard let number = request.pullRequest, let sha = request.headSHA else { throw Problem.noPullRequest }
      worktree = folder.worktrees.appending(path: "review-\(number)")
      try await prepareReview(worktree, sha)
    case .shaper, .planner:
      // They make their own branch. A branch of an earlier run keeps its commits.
      let name = request.role == .shaper ? "idea-\(request.ticket)" : "plan-\(request.ticket)"
      worktree = folder.worktrees.appending(path: name)
      try await prepareReview(worktree, try await fetchStart(of: "main"))
    case .designer:
      // Not a worktree: the designer works in Figma and on GitHub, and gets no checkout to commit.
      worktree = folder.worktrees.appending(path: "design-\(request.ticket)")
      if try !isFolder(worktree) {
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
      }
    }
    try await leaveBuildsOutOfBackups()
    return worktree
  }

  private func prepareWork(_ worktree: URL, _ branch: String, ticket: Int) async throws {
    // It can have work that nobody pushed, so it stays as it is.
    if try await exists(worktree) {
      let current = try await git(["branch", "--show-current"], in: worktree)
      guard current == branch else { throw Problem.otherBranch(worktree.path, expected: branch) }
      return
    }
    let start = try await fetchStart(of: branch)
    let local = "refs/heads/\(branch)"
    // The commits of a local branch can be work that nobody pushed, or come from another worker.
    // After a salvage, a branch of the salvage on GitHub has them.
    if try await succeeds(["show-ref", "--verify", "--quiet", local]) {
      let isOnRemote = try await succeeds(["merge-base", "--is-ancestor", local, start])
      let isSaved = try await isOnRemote ? true : isSalvaged(local, ticket: ticket)
      guard isSaved else { throw Problem.unknownCommits(branch) }
    }
    // `-B` also moves a branch that exists. `start` has all of its commits.
    try await git(["worktree", "add", "--no-track", "-B", branch, worktree.path, start])
  }

  /// The commit of the pushed branch, or of `main`. It comes from the remote, because a
  /// worker can change each ref in the clone.
  private func fetchStart(of branch: String) async throws -> String {
    let names = [branch, "main"].map { "refs/heads/\($0)" }
    var commits: [String: String] = [:]
    for line in try await git(["ls-remote", "origin"] + names).split(separator: "\n") {
      let fields = line.split(separator: "\t").map(String.init)
      if fields.count == 2 { commits[fields[1]] = fields[0] }
    }
    guard let start = names.lazy.compactMap({ commits[$0] }).first else { throw Problem.noMain }
    try await git(["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "origin", start])
    return start
  }

  /// Whether a salvage branch of the ticket on the remote has every commit of a local branch.
  private func isSalvaged(_ local: String, ticket: Int) async throws -> Bool {
    let pattern = "refs/heads/\(Self.salvagePrefix)\(ticket)-*"
    for line in try await git(["ls-remote", "origin", pattern]).split(separator: "\n") {
      let fields = line.split(separator: "\t").map(String.init)
      guard fields.count == 2 else { continue }
      try await git(["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "origin", fields[0]])
      if try await succeeds(["merge-base", "--is-ancestor", local, fields[0]]) { return true }
    }
    return false
  }

  private func prepareReview(_ worktree: URL, _ sha: String) async throws {
    guard try await exists(worktree) else {
      try await git(["worktree", "add", "--detach", worktree.path, sha])
      return
    }
    let changes = try await git(["status", "--porcelain"], in: worktree)
    // A commit that no branch has would be lost.
    let branches = try await git(["for-each-ref", "--count=1", "--contains", "HEAD"], in: worktree)
    guard changes.isEmpty, !branches.isEmpty else { throw Problem.hasChanges(worktree.path) }
    try await git(["switch", "--no-overwrite-ignore", "--detach", sha], in: worktree)
  }

  /// The branch of a worktree. Nothing when it has none, or is not there.
  func branch(of worktree: URL) async throws -> String? {
    guard try await exists(worktree) else { return nil }
    let branch = try await git(["branch", "--show-current"], in: worktree)
    return branch.isEmpty ? nil : branch
  }

  /// The time of the newest commit in a worktree, for the silence limit. Nothing when git
  /// cannot say.
  func lastCommit(in worktree: URL) async -> Date? {
    guard
      let result = try? await run(["log", "-1", "--no-show-signature", "--format=%ct"], in: worktree),
      result.exitCode == 0, let seconds = TimeInterval(result.text)
    else { return nil }
    return Date(timeIntervalSince1970: seconds)
  }

  /// Removes a worktree whose work is all in `mergedHead`, the head commit of a merged PR.
  /// Brian approved this in decision 5 of the plan. It never forces, and the branch stays.
  ///
  /// git itself refuses a worktree with a changed or untracked file. pear checks that first,
  /// to say why the worktree stays. git deletes ignored files, so pear keeps a worktree with
  /// an ignored file that a build does not make again, such as `CLAUDE.local.md`.
  func retire(_ worktree: URL, mergedHead: String) async throws {
    // It goes to `git` as an argument.
    guard Self.isCommitID(mergedHead) else { throw Problem.notACommit(mergedHead) }
    guard try await exists(worktree) else { return }
    try await requireNoChanges(worktree)
    let ignored = try await ignoredPaths(worktree)
    // git also lists each untracked folder above an ignored path, such as `Sources/X/.claude/`
    // above `Sources/X/.claude/.cc-writes/`. The paths below such a folder decide. A folder
    // with nothing below it in the list is ignored as a whole, and decides itself.
    let leaves = ignored.filter { path in
      !(path.hasSuffix("/") && ignored.contains { $0 != path && $0.hasPrefix(path) })
    }
    if let first = leaves.first(where: { !Self.isBuildProduct($0) }) {
      throw Problem.ignoredFiles(worktree.path, first: first)
    }
    // From GitHub, because a worker can change each object and ref in the clone.
    try await git(["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "origin", mergedHead])
    let head = try await git(["rev-parse", "--verify", "HEAD"], in: worktree)
    guard try await succeeds(["merge-base", "--is-ancestor", head, mergedHead]) else {
      throw Problem.notInThePullRequest(worktree.path)
    }
    try await git(["worktree", "remove", worktree.path])
  }

  /// Throws `hasChanges` when the worktree has a changed or untracked file, or one that the index
  /// hides from `git status`.
  func requireNoChanges(_ worktree: URL) async throws {
    guard try await !hidesChanges(worktree) else { throw Problem.hasChanges(worktree.path) }
    let changes = try await git(["status", "--porcelain", "--untracked-files=all"], in: worktree)
    guard changes.isEmpty else { throw Problem.hasChanges(worktree.path) }
  }

  /// The ignored files of a worktree. An ignored folder is one entry, which ends with `/`.
  func ignoredPaths(_ worktree: URL) async throws -> [String] {
    try await paths(
      ["ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory"],
      in: worktree
    )
  }

  /// The paths that a git command lists with `-z`.
  func paths(_ arguments: [String], in worktree: URL) async throws -> [String] {
    let listing = try await run(arguments, in: worktree)
    guard listing.exitCode == 0 else { throw Problem.git(listing.message) }
    // Not `text`, which trims the spaces at the ends of a name.
    return String(decoding: listing.output, as: UTF8.self).split(separator: "\0").map(String.init)
  }

  /// Whether a file in the index has the skip-worktree or the assume-unchanged bit. A worker
  /// can set them in the index of its worktree, and then neither `git status` nor
  /// `git worktree remove` sees a change to that file.
  private func hidesChanges(_ worktree: URL) async throws -> Bool {
    let listing = try await run(["ls-files", "-v", "-z"], in: worktree)
    guard listing.exitCode == 0 else { throw Problem.git(listing.message) }
    // Each entry is a tag, a space and the path. `S` is skip-worktree, a lowercase tag is
    // assume-unchanged.
    return listing.output.split(separator: 0).contains { entry in
      entry.first.map { $0 == UInt8(ascii: "S") || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) }
        ?? false
    }
  }

  /// A full commit id in lowercase, so that git cannot read it as an option or a ref.
  static func isCommitID(_ text: String) -> Bool {
    [40, 64].contains(text.count) && text.allSatisfy { "0123456789abcdef".contains($0) }
  }

  /// The ignored folders that a build, Xcode or Claude Code makes again. `.cc-writes` holds
  /// Claude Code's empty markers of the files that it wrote.
  private static let buildFolders: Set<Substring> = [
    ".build", ".swiftpm", "DerivedData", "xcuserdata", ".cc-writes",
  ]

  /// - Parameter path: A path that `git ls-files --directory` gives, relative to the worktree.
  ///   A folder ends with `/`.
  private static func isBuildProduct(_ path: String) -> Bool {
    let components = path.split(separator: "/")
    let isBuildFolder = components.contains { buildFolders.contains($0) || $0.hasSuffix(".xcresult") }
    // The host tests write `default.profraw`.
    let isBuildFile = components.last.map { $0 == ".DS_Store" || $0.hasSuffix(".profraw") } ?? false
    return isBuildFolder || isBuildFile
  }

  func exists(_ worktree: URL) async throws -> Bool {
    guard try isFolder(worktree) else { return false }
    let commonFolder = ["--path-format=absolute", "--git-common-dir"]
    let clone = try await git(["rev-parse"] + commonFolder)
    // git looks in the parent folders too. `--show-cdup` is empty only at the top.
    let result = try await run(["rev-parse", "--show-cdup"] + commonFolder, in: worktree)
    guard result.exitCode == 0, result.text == clone else { throw Problem.notAWorktree(worktree.path) }
    return true
  }

  /// False when nothing is there. A link anywhere in the path is an error, because it
  /// can lead to the main clone or out of pear's folder.
  private func isFolder(_ url: URL) throws -> Bool {
    let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
    guard descriptor < 0 else {
      close(descriptor)
      return true
    }
    let error = POSIXError.last
    switch error.code {
    case .ENOENT: return false
    case .ELOOP, .ENOTDIR: throw Problem.notAFolder(url.path)
    default: throw error
    }
  }

  private func succeeds(_ arguments: [String]) async throws -> Bool {
    try await run(arguments).exitCode == 0
  }

  /// Time Machine skips the build products. `tmutil` needs a folder that exists.
  private func leaveBuildsOutOfBackups() async throws {
    if try !isFolder(folder.builds) {
      try FileManager.default.createDirectory(at: folder.builds, withIntermediateDirectories: true)
    }
    // A failure only makes the backup larger, so the work goes on.
    _ = try? await runner.run(Command("tmutil", ["addexclusion", folder.builds.path]))
  }

  @discardableResult
  func git(
    _ arguments: [String],
    in directory: URL? = nil,
    environment: [String: String] = [:]
  ) async throws -> String {
    let result = try await run(arguments, in: directory, environment: environment)
    guard result.exitCode == 0 else { throw Problem.git(result.message) }
    return result.text
  }

  /// For a commit that pear makes: pear-robot's name on it, and no hook or signature.
  var commitEnvironment: [String: String] {
    [
      "GIT_CONFIG_GLOBAL": folder.gitConfig.path,
      // The system config has the keychain helper, which knows Brian's login.
      "GIT_CONFIG_NOSYSTEM": "1",
      // pear runs outside the sandbox. A hook of the worktree must not run there.
      "GIT_CONFIG_COUNT": "2",
      "GIT_CONFIG_KEY_0": "core.hooksPath",
      "GIT_CONFIG_VALUE_0": "/dev/null",
      "GIT_CONFIG_KEY_1": "commit.gpgSign",
      "GIT_CONFIG_VALUE_1": "false",
    ]
  }

  /// Every `git` command of the worktree manager goes through this, in the workers' clone unless
  /// it names another folder. A worker can write `refs/replace`, `info/grafts` and
  /// `objects/info/commit-graph` in that clone, and git then shows other content or other
  /// parents. git does not check the commit-graph's checksum when it reads it.
  func run(
    _ arguments: [String],
    in directory: URL? = nil,
    environment: [String: String] = [:]
  ) async throws -> CommandResult {
    let path = (directory ?? folder.workersClone).path
    let options = ["--no-replace-objects", "-c", "core.commitGraph=false", "-C", path]
    return try await runner.run(
      Command(
        "git",
        options + arguments,
        environment: environment.merging(["GIT_GRAFT_FILE": "/dev/null"]) { $1 }
      )
    )
  }
}
