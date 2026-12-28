import Foundation

public enum CheckState: String, Codable, Equatable, Sendable {
  case pending
  case success
  case failure
  /// GitHub stopped the job, for example because it had no Mac for it. No worker can repair that.
  case cancelled

  /// `lint` and `test` together: a failure when one failed, a success when both passed, a cancel
  /// when one was cancelled, else pending. Nothing when neither reported.
  static func ci(_ checks: [String: CheckState]) -> CheckState? {
    let states = ["lint", "test"].compactMap { checks[$0] }
    if states.isEmpty { return nil }
    if states.contains(.failure) { return .failure }
    if states.count == 2, states.allSatisfy({ $0 == .success }) { return .success }
    return states.contains(.cancelled) ? .cancelled : .pending
  }
}

public struct PullRequest: Equatable, Sendable {
  public enum Mergeability: Equatable, Sendable {
    case mergeable
    case conflicting
    /// GitHub is still working it out.
    case unknown
  }

  /// What an agent or pear said about `headSHA`.
  public struct CommitStatus: Equatable, Sendable {
    public var state: CheckState
    public var createdAt: Date
  }

  /// Someone added or removed a label.
  public struct LabelEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
      case added
      case removed
    }

    public var kind: Kind
    public var label: String
    public var actor: String?
    public var createdAt: Date
  }

  /// A review that its author submitted. A comment in a review thread is in one too.
  public struct Review: Equatable, Sendable {
    /// Nothing when the account no longer exists.
    public var author: String?
    public var submittedAt: Date
  }

  /// The newest review of one person that is not a plain comment, from GitHub's
  /// `latestOpinionatedReviews`.
  public struct LatestReview: Equatable, Sendable {
    public enum State: String, Equatable, Sendable {
      case approved = "APPROVED"
      case changesRequested = "CHANGES_REQUESTED"
      case commented = "COMMENTED"
      /// A push dismisses each approval, because the ruleset of `main` says so.
      case dismissed = "DISMISSED"
      case pending = "PENDING"
    }

    /// Nothing when the account no longer exists.
    public var author: String?
    /// Nothing for a state that pear does not know.
    public var state: State?
    /// The commit that it reviewed. Nothing when GitHub no longer has the commit.
    public var sha: String?
  }

  public var number: Int
  public var title: String
  /// Nothing when the account no longer exists.
  public var author: String?
  public var isDraft: Bool
  /// The branch is in someone's fork, not in this repo.
  public var isFromFork: Bool
  public var headBranch: String
  public var headSHA: String
  public var mergeability: Mergeability
  public var autoMergeIsOn: Bool
  public var labels: Set<String>
  /// The issues of this repo that close when this PR merges.
  public var closingIssues: [Int]
  /// The open threads that a trusted person or bot started. A shepherd answers these.
  public var openThreadCount: Int
  /// The other open threads. They stop the merge until the owner resolves them.
  public var untrustedThreadCount = 0
  /// The last 50, oldest first.
  public var labelEvents: [LabelEvent]
  /// The newest state of each CI job on `headSHA`, by name. A job that has not
  /// reported yet is not here.
  public var checks: [String: CheckState]
  /// The newest of each commit status on `headSHA`, such as `pear/pr-review`.
  /// They are apart from `checks`, because a PR can add a CI job with any name.
  public var statuses: [String: CommitStatus]
  /// The open threads of `openThreadCount` about a bug, data safety, security or concurrency.
  /// A thread without a tag counts too, because nobody knows that it is harmless.
  public var openBugThreadCount = 0
  /// The newest commits of the PR, oldest first, with what CI and the PR reviewer said.
  public var history: [CommitResult] = []
  /// The open threads of `openThreadCount` that Copilot started.
  public var openCopilotThreadCount = 0
  /// Copilot's reviews of the PR. A tick reads them only when Copilot reviews the PR.
  /// Nothing when the tick could not read them; then the PR waits for the next tick.
  public var copilotReviews: [CopilotReview]? = []
  /// The jobs `lint` and `test` of `checks` whose newest run GitHub cancelled before its first
  /// step, because it had no runner. By name, with the id of their CI run. A job that GitHub
  /// cancelled after it started, such as at the time limit, is not here.
  public var jobsWithoutRunner: [String: Int] = [:]
  /// The CI runs of GitHub Actions on `headSHA` whose every job ended, by id, with the newest
  /// start of their jobs. Nothing for a run whose jobs never started. Only the runs of the jobs
  /// named `lint` and `test`.
  public var finishedCIRuns: [Int: Date?] = [:]
  /// The comments on the PR that are not in a review thread. The last 50, oldest first.
  public var comments: [Ticket.Comment] = []
  /// The newest reviews of the owner, oldest first. The snapshot reads no other reviews.
  public var reviews: [Review] = []
  /// The newest review of each person that is not a plain comment, from everyone. In no order.
  public var latestReviews: [LatestReview] = []
  /// Each file that the PR changes, from GitHub. Nothing when GitHub cut off the list, so that
  /// nobody knows every file.
  public var changedFiles: [ChangedFile]? = nil

  /// A file that a PR changes.
  public struct ChangedFile: Equatable, Sendable {
    /// GitHub's `PatchStatus`.
    public enum Change: String, Equatable, Sendable {
      case added = "ADDED"
      case modified = "MODIFIED"
      case deleted = "DELETED"
      case renamed = "RENAMED"
      case copied = "COPIED"
      /// Its type changed, such as a file that became a link.
      case changed = "CHANGED"
    }

    public var path: String
    /// Nothing for a change that pear does not know.
    public var change: Change?
  }

  /// `lint` or `test` did not end yet, or did not report. GitHub refuses a restart until then.
  var ciRuns: Bool {
    ["lint", "test"].contains { ![.success, .failure, .cancelled].contains(checks[$0]) }
  }

  /// The newest review of this login is an approval of the head commit. An approval of an older
  /// commit does not count, so a push needs a new one.
  func isApproved(by login: String) -> Bool {
    latestReviews.contains { $0.author == login && $0.state == .approved && $0.sha == headSHA }
  }

  /// A spec PR or a plan PR, whose review is the owner's approval: a worker opened it from a branch
  /// of this repo named `pear/spec-` or `pear/plan-`, it closes no issue of this repo, and it only
  /// adds or changes Markdown files in `docs/specs/` or `docs/plans/`, not in a folder inside them.
  /// A deleted, renamed or copied file, or a list of files that GitHub cut off, makes it a PR like
  /// any other, which no review passes.
  func isSpecOrPlan(_ config: PearConfig) -> Bool {
    guard isFromWorker(config), MergedDocument.kind(branch: headBranch) != nil, closingIssues.isEmpty,
      let changedFiles, !changedFiles.isEmpty
    else { return false }
    return changedFiles.allSatisfy { file in
      guard file.change == .added || file.change == .modified else { return false }
      return ["docs/specs/", "docs/plans/"].contains { folder in
        let name = file.path.dropFirst(folder.count)
        return file.path.hasPrefix(folder) && name.hasSuffix(".md") && name.count > ".md".count
          && !name.contains("/")
      }
    }
  }

  /// GitHub waits for the approval of the owner, who did not approve the head commit.
  ///
  /// A spec or plan PR waits for it once it is out of draft, with no open thread and no
  /// `needs:brian` or `pear:stuck`, because the approval is its review.
  ///
  /// Any other PR waits for it when everything passed and auto-merge is on. Only a PR that changes
  /// a code-owned path needs it, and pear cannot tell which ones do. With the ruleset of `main`,
  /// GitHub gives no `reviewDecision`. GitHub merges the others at once, so they wait here only
  /// until then.
  func waitsForApproval(config: PearConfig) -> Bool {
    guard !isDraft, openThreadCount == 0, untrustedThreadCount == 0, !isApproved(by: config.gateLogin)
    else { return false }
    if isSpecOrPlan(config) { return labels.isDisjoint(with: [Label.needsBrian, Label.stuck]) }
    return autoMergeIsOn && CheckState.ci(checks) == .success && statuses[Status.prReview]?.state == .success
  }

  /// What CI and the PR reviewer said about one commit.
  public struct CommitResult: Equatable, Sendable {
    public var sha: String
    /// `lint` and `test` together: a failure when one failed, a success when both passed.
    /// The time is the newest start of the two. Nothing when neither reported.
    public var ci: CommitStatus?
    /// `pear/pr-review`. Nothing when no PR reviewer set it.
    public var prReview: CommitStatus?

    public init(sha: String, ci: CommitStatus? = nil, prReview: CommitStatus? = nil) {
      self.sha = sha
      self.ci = ci
      self.prReview = prReview
    }
  }
}
