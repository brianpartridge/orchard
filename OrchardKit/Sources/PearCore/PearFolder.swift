import Foundation

/// The folders that pear uses in a home folder.
public struct PearFolder: Equatable, Sendable {
  public var home: URL

  public init(home: URL = URL.homeDirectory) {
    self.home = home
  }

  /// The main clone, where Brian works and where `pear` runs. pear changes no file, branch or
  /// worktree there, and no worker can write in it.
  public var mainClone: URL { home.appending(path: "Development/orchard") }
  public var root: URL { home.appending(path: "Development/pear") }
  /// The clone whose worktrees the workers use. A worker can write in its `.git`, so pear trusts
  /// nothing in it.
  public var workersClone: URL { root.appending(path: "clone") }
  /// A bare clone that only pear fetches into, from GitHub. No worker can write in `state`, so
  /// pear decides from its history, and the critic's `review-<pr>` is a worktree of it.
  public var mirror: URL { root.appending(path: "state/mirror.git") }
  public var worktrees: URL { root.appending(path: "worktrees") }
  /// The build products of each worktree. The sandbox of a worker allows no new git
  /// repository in the worktree, and Swift packages are git repositories.
  public var builds: URL { root.appending(path: "builds") }
  /// What `Scripts/pear-trash` and the salvage of a stopped worker moved aside.
  var quarantine: URL { root.appending(path: "quarantine") }
  /// Only one tick at a time has the lock on this file.
  public var tickLock: URL { root.appending(path: "state/tick.lock") }
  /// The owner's settings. No worker can write it, because the sandbox lets a worker write only
  /// in `worktrees`, `quarantine`, `builds` and the `.git` of `clone` in `root`.
  public var settings: URL { root.appending(path: "settings.json") }
  /// What pear asked of Copilot, one line for each step.
  var copilotRequests: URL { root.appending(path: "state/pr-reviews.jsonl") }
  /// The CI jobs that pear started again, one line for each restart.
  var ciRestarts: URL { root.appending(path: "state/ci-restarts.jsonl") }
  /// The PR Builds that pear started, one line for each step.
  var prBuilds: URL { root.appending(path: "state/pr-builds.jsonl") }
  /// The question sessions in the Claude app that pear opened, one line for each step.
  var questionSessions: URL { root.appending(path: "state/question-sessions.jsonl") }
  /// What pear knows about the builds of Xcode Cloud. Each check writes it again.
  var shipping: URL { root.appending(path: "state/shipping.json") }
  public var runs: URL { root.appending(path: "state/runs") }
  /// The worktrees of merged work that the last tick did not remove, and why.
  var keptWorktrees: URL { root.appending(path: "state/kept-worktrees.json") }
  /// The agent rules of each commit of `main` that a worker started with.
  var rules: URL { root.appending(path: "state/rules") }
  /// One file of finished runs for each day. pear only adds lines to them.
  var history: URL { root.appending(path: "state/history") }
  /// The tickets that pear follows for the metrics, from the claim to the merge. Each tick writes
  /// it again.
  var trackedTickets: URL { root.appending(path: "state/metrics/tickets.json") }
  /// The times of each finished CI run that pear read, one line for each run. pear only adds lines.
  var ciRuns: URL { root.appending(path: "state/metrics/ci-runs.jsonl") }
  /// What the status page shows. Every tick writes the files again.
  var www: URL { root.appending(path: "www") }
  public var statusFile: URL { www.appending(path: "status.json") }
  public var metricsFile: URL { www.appending(path: "metrics.json") }
  public var gitConfig: URL { root.appending(path: "state/gitconfig") }
  public var gitHubConfig: URL { root.appending(path: "state/gh") }

  public func log(of record: RunRecord) -> URL {
    root.appending(path: "logs/\(record.request.subjectName)/\(record.id).log")
  }

  /// The end of the log of a run, for the worker that starts after it. A worker can read it, and
  /// no worker can write in the logs folder.
  func retryLog(of record: RunRecord) -> URL {
    root.appending(path: "logs/\(record.request.subjectName)/\(record.id).tail.txt")
  }

  /// The end of the log of a run, for the status page. `StatusFile` names it with this path.
  static func tailPath(of run: String) -> String { "runs/\(run).txt" }

  /// The log of the failed CI jobs for one commit. The sandbox stops a worker that downloads it.
  func ciLog(ticket: Int, sha: String) -> URL {
    root.appending(path: "logs/\(ticket)/ci-\(sha).log")
  }

  /// Writes the `git` and `gh` config of pear-robot, only where they are missing.
  public func makeConfig() throws {
    try FileManager.default.createDirectory(at: gitHubConfig, withIntermediateDirectories: true)
    guard !FileManager.default.fileExists(atPath: gitConfig.path) else { return }
    let text = """
      [user]
      \tname = pear-robot
      \temail = 368086097+pear-robot@users.noreply.github.com
      [credential "https://github.com"]
      \thelper = !gh auth git-credential

      """
    // Two supervisors can get here together. Each one puts the same whole file in place.
    let data = Data(text.utf8)
    do {
      try data.write(to: gitConfig, options: .atomic)
    } catch {
      // macOS can refuse to put a file over one that arrived a moment ago.
      guard (try? Data(contentsOf: gitConfig)) == data else { throw error }
    }
  }
}
