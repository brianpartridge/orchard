import Foundation

/// Makes the folder that a worker works in. It never resets one, and removes one only
/// when all of its work is in a merged PR.
public struct WorktreeManager: Sendable {
  public enum Problem: Error, Equatable, CustomStringConvertible {
    case git(String)
    case notAWorktree(String)
    case notAReviewWorktree(String)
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
    case notInTheMirror(String, reason: String)
    case noMirror(String)

    public var description: String {
      switch self {
      case .git(let message): "git failed: \(message)"
      case .notAWorktree(let path):
        "\(path) exists, but it is not a worktree of the workers' clone, so pear leaves it alone."
      case .notAReviewWorktree(let path):
        "\(path) exists, but it is not a worktree of pear's mirror, so pear leaves it alone."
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
      case .notInTheMirror(let commit, let message):
        "pear could not fetch \(commit) from GitHub into its mirror, so it decides nothing: \(message)"
      case .noMirror(let message): "pear cannot read its mirror, so it decides nothing: \(message)"
      }
    }

    /// pear could not ask its mirror, so it decided nothing. The next tick asks again.
    var isMirrorFailure: Bool {
      switch self {
      case .notInTheMirror, .noMirror: true
      default: false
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

  /// Makes pear's mirror when nothing is at its path: a bare clone in `state`, where no worker can
  /// write. It leaves anything that is there as it is, and it reads and writes nothing in the
  /// main clone or in the workers' clone.
  ///
  /// - Parameter remote: The URL of the repo on GitHub.
  /// - Returns: Whether it made the mirror.
  @discardableResult
  public func makeMirror(from remote: String) async throws -> Bool {
    guard try !isFolder(folder.mirror) else { return false }
    let parent = folder.mirror.deletingLastPathComponent()
    if try !isFolder(parent) {
      try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    }
    // git refuses a path that something took in the meantime, and removes a half-made clone.
    let arguments = ["clone", "--quiet", "--bare", "--", remote, folder.mirror.path]
    try await git(arguments, in: parent, environment: commitEnvironment)
    return true
  }

  /// The names of the folders in `worktrees` that are worktrees of the main clone, from before
  /// the workers' clone. pear starts no worker in them, and never removes or moves them. It
  /// reads only the `.git` file of each folder, and starts no `git` in the main clone.
  public func mainCloneWorktrees() throws -> [String] {
    try worktreeNames(of: folder.mainClone.appending(path: ".git"))
  }

  /// The names of the review worktrees of the workers' clone, from before the mirror. pear starts
  /// no critic in them, and never removes or moves them. It reads only the `.git` file of each.
  public func oldReviewWorktrees() throws -> [String] {
    try worktreeNames(of: folder.workersClone.appending(path: ".git")).filter(Self.isReview)
  }

  /// The folders in `worktrees` whose `.git` file names a worktree of the git folder `git`.
  private func worktreeNames(of git: URL) throws -> [String] {
    guard try isFolder(folder.worktrees) else { return [] }
    let prefix = "gitdir: " + git.appending(path: "worktrees").path + "/"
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

  /// The lines of `pear status`: each worktree of the main clone in `worktrees`, and each review
  /// worktree of the workers' clone. One line says so when pear cannot read the folder, so that
  /// the rest of the status still shows.
  public static func statusLines(folder: PearFolder) -> [String] {
    do {
      let manager = WorktreeManager(folder: folder)
      let main = try manager.mainCloneWorktrees().map { name in
        "Left alone: the worktree \(name) belongs to the main clone, from before the workers' clone. "
          + "pear starts no worker in it, and never removes or moves it."
      }
      let reviews = try manager.oldReviewWorktrees().map { name in
        "Left alone: the worktree \(name) belongs to the workers' clone, from before pear's mirror. "
          + "pear starts no critic in it, and never removes or moves it."
      }
      return main + reviews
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
      try await prepareReview(worktree, sha, pullRequest: number)
    case .shaper, .planner:
      // They make their own branch. A branch of an earlier run keeps its commits.
      let name = request.role == .shaper ? "idea-\(request.ticket)" : "plan-\(request.ticket)"
      worktree = folder.worktrees.appending(path: name)
      try await prepareDetached(worktree, try await fetchStart(of: "main"))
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
    // After a salvage, a branch of the salvage on GitHub has them. Only the id of the branch comes
    // from the workers' clone: the mirror has the history.
    let ref = try await run(["show-ref", "--verify", local])
    if ref.exitCode == 0 {
      let tip = String(ref.text.prefix { $0 != " " })
      guard Self.isCommitID(tip) else { throw Problem.unknownCommits(branch) }
      try await fetchIntoMirror(start)
      let isOnRemote = try await mirrorHas(tip, in: start)
      let isSaved = try await isOnRemote ? true : isSalvaged(tip, ticket: ticket)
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

  /// Whether a salvage branch of the ticket on the remote has the commit `tip` of a local branch.
  private func isSalvaged(_ tip: String, ticket: Int) async throws -> Bool {
    let pattern = "refs/heads/\(Self.salvagePrefix)\(ticket)-*"
    for line in try await mirrorGit(["ls-remote", "origin", pattern]).split(separator: "\n") {
      let fields = line.split(separator: "\t").map(String.init)
      guard fields.count == 2, Self.isCommitID(fields[0]) else { continue }
      try await fetchIntoMirror(fields[0])
      if try await mirrorHas(tip, in: fields[0]) { return true }
    }
    return false
  }

  /// A worktree of the mirror, so that each file and each git object that the critic reads came
  /// from GitHub. The ref `refs/pear/reviews/<pr>` in the mirror holds the commit, so that pear
  /// can tell a commit that someone made in the worktree.
  private func prepareReview(_ worktree: URL, _ sha: String, pullRequest: Int) async throws {
    let ref = "refs/pear/reviews/\(pullRequest)"
    guard try await exists(worktree) else {
      try await fetchIntoMirror(sha, to: ref)
      try await mirrorGit(["worktree", "add", "--detach", worktree.path, sha])
      return
    }
    try await requireNoChangeOrLostCommit(worktree)
    try await fetchIntoMirror(sha, to: ref)
    try await git(["switch", "--no-overwrite-ignore", "--detach", sha], in: worktree)
  }

  /// A worktree of the workers' clone with no branch, at a commit from GitHub.
  private func prepareDetached(_ worktree: URL, _ sha: String) async throws {
    guard try await exists(worktree) else {
      try await git(["worktree", "add", "--detach", worktree.path, sha])
      return
    }
    try await requireNoChangeOrLostCommit(worktree)
    try await git(["switch", "--no-overwrite-ignore", "--detach", sha], in: worktree)
  }

  /// Throws `hasChanges` when a switch of a detached worktree would lose a change, or a commit
  /// that no branch has.
  private func requireNoChangeOrLostCommit(_ worktree: URL) async throws {
    let changes = try await git(["status", "--porcelain"], in: worktree)
    let branches = try await git(["for-each-ref", "--count=1", "--contains", "HEAD"], in: worktree)
    guard changes.isEmpty, !branches.isEmpty else { throw Problem.hasChanges(worktree.path) }
  }

  /// Fetches a commit from GitHub into the mirror. A failure throws `notInTheMirror`, so that pear
  /// decides nothing from the mirror.
  ///
  /// - Parameter ref: A ref of the mirror that gets the commit.
  private func fetchIntoMirror(_ commit: String, to ref: String? = nil) async throws {
    let refspec = ref.map { "+\(commit):\($0)" } ?? commit
    let arguments = ["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "origin", refspec]
    let result = try await runInMirror(arguments)
    guard result.exitCode == 0 else { throw Problem.notInTheMirror(commit, reason: result.message) }
  }

  /// Whether `head` has the commit `commit` in the history of the mirror. A commit that the
  /// mirror does not have is not on GitHub.
  private func mirrorHas(_ commit: String, in head: String) async throws -> Bool {
    try await runInMirror(["merge-base", "--is-ancestor", commit, head]).exitCode == 0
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
    // The history comes from the mirror, because a worker can change each object and ref in the
    // workers' clone. Only the id of `HEAD` comes from the worktree.
    try await fetchIntoMirror(mergedHead)
    let head = try await git(["rev-parse", "--verify", "HEAD"], in: worktree)
    guard Self.isCommitID(head), try await mirrorHas(head, in: mergedHead) else {
      throw Problem.notInThePullRequest(worktree.path)
    }
    if Self.isReview(worktree.lastPathComponent) {
      try await mirrorGit(["worktree", "remove", worktree.path])
    } else {
      try await git(["worktree", "remove", worktree.path])
    }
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

  /// Whether pear made the worktree: a review worktree in the mirror, any other one in the
  /// workers' clone. It throws when something else is at the path.
  func exists(_ worktree: URL) async throws -> Bool {
    guard try isFolder(worktree) else { return false }
    let isReview = Self.isReview(worktree.lastPathComponent)
    let commonFolder = ["rev-parse", "--path-format=absolute", "--git-common-dir"]
    let repository: String
    if isReview {
      let mirror = try await runInMirror(commonFolder)
      guard mirror.exitCode == 0 else { throw Problem.noMirror(mirror.message) }
      repository = mirror.text
    } else {
      repository = try await git(commonFolder)
    }
    // git looks in the parent folders too. `--show-cdup` is empty only at the top.
    let result = try await run(
      ["rev-parse", "--show-cdup", "--path-format=absolute", "--git-common-dir", "--absolute-git-dir"],
      in: worktree
    )
    let lines = result.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let isOwn =
      result.exitCode == 0 && lines.count == 2 && lines[0] == repository
      // The `.git` file is in the worktree, where a worker can write. HEAD and the index of a
      // review worktree are in the mirror.
      && (!isReview || lines[1].hasPrefix(repository + "/worktrees/"))
    guard isOwn else {
      throw isReview ? Problem.notAReviewWorktree(worktree.path) : Problem.notAWorktree(worktree.path)
    }
    return true
  }

  /// pear names each review worktree `review-<pr>`, and makes it in the mirror.
  static func isReview(_ name: String) -> Bool { name.hasPrefix("review-") }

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

  @discardableResult
  private func mirrorGit(_ arguments: [String]) async throws -> String {
    let result = try await runInMirror(arguments)
    guard result.exitCode == 0 else { throw Problem.git(result.message) }
    return result.text
  }

  /// A `git` command in the mirror. `--git-dir`, not `-C`: git then never looks for a repository
  /// in the parent folders when the mirror is missing.
  private func runInMirror(_ arguments: [String]) async throws -> CommandResult {
    try await run(arguments, options: ["--git-dir=\(folder.mirror.path)"])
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
    try await run(
      arguments,
      options: ["-C", (directory ?? folder.workersClone).path],
      environment: environment
    )
  }

  private func run(
    _ arguments: [String],
    options place: [String],
    environment: [String: String] = [:]
  ) async throws -> CommandResult {
    let options = ["--no-replace-objects", "-c", "core.commitGraph=false"] + place
    return try await runner.run(
      Command(
        "git",
        options + arguments,
        environment: environment.merging(["GIT_GRAFT_FILE": "/dev/null"]) { $1 }
      )
    )
  }
}
