/// One step for pear to take. A list of actions is in order: when one fails, skip
/// each later one for the same ticket or its PR. The next tick plans them again.
public enum Action: Equatable, Sendable {
  /// Write the outcome into the run's record.
  case finishRun(id: String, Run.Outcome)
  case start(WorkerRequest)
  /// The number is an issue or a PR.
  case addLabel(String, to: Int)
  case removeLabel(String, from: Int)
  case comment(String, on: Int)
  case setStatus(Ticket.Status, ticket: Int)
  /// Send SIGTERM to every process in the session of a live run.
  case stopRun(id: String, StopReason)
  /// Send SIGKILL to every process in the session of a run that did not stop.
  case killRun(id: String)
  /// Push all work of a stopped run to a new branch, then move its worktree to the quarantine.
  case salvageRun(id: String)
  /// Ask Copilot, as pear-robot, to review the head commit of a PR. Write the request down first.
  case requestCopilotReview(pullRequest: Int, sha: String)
  /// Set `pear/pr-review` on a commit that Copilot reviewed.
  case setPRReviewStatus(CheckState, pullRequest: Int, sha: String)
  /// Set `pear/pr-review` to success on the head commit of a spec or plan PR that the owner
  /// approved. His approval is the review of such a PR.
  case passOwnerApproval(pullRequest: Int, sha: String)
  /// Post the findings of a critic run on the commit that it reviewed, as one review, unless its
  /// record says that pear posted them already. Then set `pear/pr-review` on the commit.
  case publishVerdict(CriticVerdict, run: String, pullRequest: Int, sha: String)
  /// Say on the PR why the critic reviews a commit in place of Copilot, then write that down.
  case explainCopilotFallback(String, pullRequest: Int, sha: String)
  /// Turn on auto-merge for the head commit that the PR reviewer passed. GitHub merges only when
  /// the head is still this commit, the required checks passed and every conversation is resolved.
  case turnOnAutoMerge(pullRequest: Int, sha: String)
  /// Start the failed and cancelled jobs of a CI run of the head commit again, after GitHub
  /// cancelled these jobs before their first step. Write the restart down first.
  case restartCIJobs(pullRequest: Int, sha: String, run: Int, jobs: [String])
  /// Start the Xcode Cloud workflow PR Build for the head commit of a PR. Write the request down
  /// first, so that one commit never gets two builds.
  case startPRBuild(pullRequest: Int, sha: String)
  /// Say on the PR what became of the PR Build of a commit, then write that down with the commit
  /// that the build run built, when pear knows it.
  case commentOnPRBuild(String, pullRequest: Int, sha: String, builtSHA: String?)
  /// The number is an idea in the inbox repo.
  case addIdeaLabel(String, to: Int)
  case removeIdeaLabel(String, from: Int)
  case commentOnIdea(String, on: Int)
  /// Open a Remote Control session in the Claude app for the question of a run. Write the request
  /// down first, so that a question never gets two sessions. When none opens, @-mention Brian on
  /// the ticket.
  case openQuestionSession(QuestionSessionRequest)
  /// @-mention Brian on the ticket, because no session opened for the question of the run, or
  /// nobody knows if one did. Then write that down.
  case mentionBrian(run: String, ticket: Int)
  /// Write down that the question of the run was answered while its session was open, with the PR
  /// as it was then.
  case noteQuestionAnswered(run: String, ticket: Int, QuestionSession.PullRequestState?)
  /// Stop the question session of the run, unless it ended already, then write that down.
  case endQuestionSession(run: String, ticket: Int, QuestionSession.End)
}

extension Action: CustomStringConvertible {
  /// One line of the output of `pear tick`.
  public var description: String {
    switch self {
    case .finishRun(let id, let outcome):
      switch outcome {
      case .finished: return "Run \(id) did its job"
      case .askedBrian: return "Run \(id) asked Brian"
      case .unfinished: return "Run \(id) ended before it did its job"
      case .hitUsageLimit: return "Run \(id) stopped at the usage limit"
      }
    case .start(let request) where request.role == .shaper:
      return "Start shaper \(request.worker) for idea #\(request.ticket)"
    case .start(let request) where request.role == .planner:
      let document = request.document?.rawValue ?? "spec"
      return "Start planner \(request.worker) for the merged \(document) PR #\(request.ticket)"
    case .start(let request) where request.role == .designer:
      return "Start designer \(request.worker) for epic #\(request.ticket)"
    case .start(let request):
      let place = request.pullRequest.map { " on PR #\($0)" } ?? ""
      return "Start \(request.role.rawValue) \(request.worker) for #\(request.ticket)\(place)"
    case .addLabel(let label, let number): return "Add \(label) to #\(number)"
    case .removeLabel(let label, let number): return "Remove \(label) from #\(number)"
    case .comment(_, let number): return "Comment on #\(number)"
    case .setStatus(let status, let ticket): return "Set the Status of #\(ticket) to \(status.rawValue)"
    case .stopRun(let id, .silent): return "Stop run \(id), because it was silent for too long"
    case .stopRun(let id, .tooLong): return "Stop run \(id), because it ran for too long"
    case .stopRun(let id, .stopMode): return "Stop run \(id), because pear is in mode stop"
    case .killRun(let id): return "Kill run \(id), because it did not stop"
    case .salvageRun(let id): return "Save the work of run \(id) and move its worktree to the quarantine"
    case .requestCopilotReview(let number, let sha):
      return "Ask Copilot to review commit \(sha.prefix(7)) of PR #\(number)"
    case .setPRReviewStatus(let state, let number, let sha):
      return "Set \(Status.prReview) of commit \(sha.prefix(7)) of PR #\(number) to \(state.rawValue)"
    case .passOwnerApproval(let number, let sha):
      return "Set \(Status.prReview) of commit \(sha.prefix(7)) of PR #\(number) to success, "
        + "because the owner approved it"
    case .publishVerdict(let verdict, let id, let number, let sha):
      let count = verdict.findings.count
      return "Post the \(count) finding\(count == 1 ? "" : "s") of run \(id) on commit \(sha.prefix(7)) "
        + "of PR #\(number), and set \(Status.prReview) to \(verdict.state.rawValue)"
    case .explainCopilotFallback(_, let number, let sha):
      return "Comment on PR #\(number) that the critic reviews commit \(sha.prefix(7))"
    case .turnOnAutoMerge(let number, let sha):
      return "Turn on auto-merge for commit \(sha.prefix(7)) of PR #\(number)"
    case .restartCIJobs(let number, let sha, let run, let jobs):
      let names = jobs.joined(separator: " and ")
      return "Start the CI job\(jobs.count == 1 ? "" : "s") \(names) of run \(run) again, "
        + "for commit \(sha.prefix(7)) of PR #\(number), because GitHub had no runner"
    case .startPRBuild(let number, let sha):
      return "Start PR Build for commit \(sha.prefix(7)) of PR #\(number)"
    case .commentOnPRBuild(_, let number, let sha, _):
      return "Comment on PR #\(number) about the PR Build of commit \(sha.prefix(7))"
    case .addIdeaLabel(let label, let number): return "Add \(label) to idea #\(number)"
    case .removeIdeaLabel(let label, let number): return "Remove \(label) from idea #\(number)"
    case .commentOnIdea(_, let number): return "Comment on idea #\(number)"
    case .openQuestionSession(let session):
      return
        "Open a question session for the \(session.request.role.rawValue) of #\(session.request.ticket), "
        + "which asked in run \(session.run)"
    case .mentionBrian(let run, let ticket):
      return "Ask Brian on #\(ticket), because no question session opened for run \(run)"
    case .noteQuestionAnswered(let run, let ticket, _):
      return "Note that the question of run \(run) on #\(ticket) has an answer"
    case .endQuestionSession(let run, let ticket, let end):
      let reason: String
      switch end {
      case .ended: return "Note that the question session of run \(run) on #\(ticket) ended"
      case .answeredOnGitHub: reason = "Brian answered on GitHub"
      case .didItsJob: reason = "it did its job"
      case .ranTooLong: reason = "it ran for too long after the answer"
      case .stopMode: reason = "pear is in mode stop"
      case .ticketClosed: reason = "the ticket closed"
      }
      return "Stop the question session of run \(run) on #\(ticket), because \(reason)"
    }
  }
}
