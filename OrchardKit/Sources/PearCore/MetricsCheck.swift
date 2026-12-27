import Foundation

/// Keeps the files of the metrics up to date in each tick, before the status. It reads GitHub
/// only for what the snapshot does not have: the merge of a PR that left the list of open PRs,
/// with the `pear/pr-review` result and the CI runs of its last commit, and the jobs of each CI
/// run that ended since pear last read it.
struct MetricsCheck: Sendable {
  var folder: PearFolder
  var config: PearConfig
  var runner: CommandRunner
  var token: String
  var now: @Sendable () -> Date
  var print: @Sendable (String) -> Void

  /// - Parameters:
  ///   - records: The runs on this Mac, to know which commits the critic reviewed.
  ///   - reviewer: The `prReviewer` of the settings. Nothing when pear cannot use them.
  func run(snapshot: Snapshot, records: [RunRecord], reviewer: PearSettings.Reviewer?) async throws {
    let store = TrackedTicketStore(file: folder.trackedTickets)
    let requests = try CopilotRequestStore(file: folder.copilotRequests).requests()
    let reviewed = Self.reviewer(records: records, copilotRequests: requests, setting: reviewer)
    var tickets = TrackedTicket.update(
      try store.load(),
      snapshot: snapshot,
      reviewer: reviewed,
      now: now(),
      config: config
    )
    let ciRuns = CIRunStore(file: folder.ciRuns)
    switch Result(catching: { try ciRuns.runs() }) {
    case .success(var known):
      await readMerges(into: &tickets, snapshot: snapshot, reviewer: reviewed, known: &known, store: ciRuns)
      try store.save(tickets)
      await readCIRuns(snapshot: snapshot, known: &known, store: ciRuns)
    case .failure(let error):
      // A merge needs the CI runs of its last commit, so it waits until pear can read the file.
      try store.save(tickets)
      throw error
    }
  }

  /// The file of the workflow whose runs are pear's CI.
  static let ciWorkflow = "ci.yml"

  /// Who reviewed a commit: the critic when a critic run got it, Copilot when pear asked Copilot
  /// about it, and else the reviewer of the settings.
  static func reviewer(
    records: [RunRecord],
    copilotRequests: [CopilotRequest],
    setting: PearSettings.Reviewer?
  ) -> @Sendable (_ pullRequest: Int, _ sha: String) -> PearSettings.Reviewer? {
    let critic = Set(records.filter { $0.request.role == .critic }.compactMap(\.request.headSHA))
    let copilot = Set(copilotRequests.map { "\($0.pullRequest) \($0.sha)" })
    return { pullRequest, sha in
      if critic.contains(sha) { return .claude }
      if copilot.contains("\(pullRequest) \(sha)") { return .copilot }
      return setting
    }
  }

  /// Asks GitHub about each PR of a followed ticket that left the list of open PRs, once. Not when
  /// GitHub cut off that list, because then a PR can be missing and still be open.
  ///
  /// A PR can merge before the next tick sees the last result of `pear/pr-review` or the end of its
  /// last CI run, because the tick that sets the result also turns on auto-merge. So at the merge,
  /// pear reads them for the merged commit. When one read fails, the merge waits for the next tick,
  /// which asks again and reads only the CI runs that it still lacks.
  private func readMerges(
    into tickets: inout [TrackedTicket],
    snapshot: Snapshot,
    reviewer: (_ pullRequest: Int, _ sha: String) -> PearSettings.Reviewer?,
    known: inout [CIRunTimes],
    store: CIRunStore
  ) async {
    guard !snapshot.truncated.contains(where: { $0.list == .openPullRequests }) else { return }
    let open = Set(snapshot.pullRequests.map(\.number))
    for index in tickets.indices {
      guard tickets[index].mergedAt == nil, let number = tickets[index].pullRequest, !open.contains(number)
      else { continue }
      do {
        switch try await pullRequestState(number) {
        case .merged(let date, let sha):
          tickets[index].addRounds(of: number, [try await prReview(of: sha)], reviewer: reviewer)
          for run in try await finishedCIRuns(of: sha) {
            try await readJobs(
              of: run.id,
              start: run.start,
              pullRequest: number,
              sha: sha,
              known: &known,
              store: store
            )
          }
          tickets[index].merged(at: date)
        // A new PR of the ticket can come.
        case .closed: tickets[index].pullRequest = nil
        case .open: break
        }
      } catch {
        print("Failed: read the merge of PR #\(number): \(error)")
      }
    }
  }

  /// Reads the jobs of each CI run on the head commit of an open PR of pear-robot that ended, and
  /// that pear did not read with this start. One request for each run.
  private func readCIRuns(snapshot: Snapshot, known: inout [CIRunTimes], store: CIRunStore) async {
    for pullRequest in snapshot.pullRequests where pullRequest.isFromWorker(config) {
      for (run, start) in pullRequest.finishedCIRuns.sorted(by: { $0.key < $1.key }) {
        do {
          try await readJobs(
            of: run,
            start: start,
            pullRequest: pullRequest.number,
            sha: pullRequest.headSHA,
            known: &known,
            store: store
          )
        } catch {
          print("Failed: read the jobs of CI run \(run) of PR #\(pullRequest.number): \(error)")
        }
      }
    }
  }

  /// Nothing when pear read the run with this start already.
  private func readJobs(
    of run: Int,
    start: Date?,
    pullRequest: Int,
    sha: String,
    known: inout [CIRunTimes],
    store: CIRunStore
  ) async throws {
    guard !CIRunTimes.isRead(run: run, start: start, in: known) else { return }
    let times = try CIRunTimes.read(
      jobs: try await gitHub("repos/\(config.owner)/\(config.repo)/actions/runs/\(run)/jobs?per_page=100"),
      pullRequest: pullRequest,
      sha: sha,
      run: run,
      snapshotStart: start
    )
    try store.add(times)
    known.append(times)
  }

  /// The newest result of `pear/pr-review` on a commit, in the form of the snapshot.
  private func prReview(of sha: String) async throws -> PullRequest.CommitResult {
    PullRequest.CommitResult(
      sha: sha,
      prReview: try Self.prReview(
        in: try await gitHub("repos/\(config.owner)/\(config.repo)/commits/\(sha)/statuses?per_page=100")
      )
    )
  }

  /// The newest `pear/pr-review` in the answer of `GET /repos/{owner}/{repo}/commits/{ref}/statuses`.
  static func prReview(in data: Data) throws -> PullRequest.CommitStatus? {
    struct Answer: Decodable {
      var state: String
      var context: String
      var createdAt: Date

      private enum CodingKeys: String, CodingKey {
        case state, context
        case createdAt = "created_at"
      }
    }
    let newest = try RunHistory.decoder.decode([Answer].self, from: data)
      .filter { $0.context == Status.prReview }
      .max { $0.createdAt < $1.createdAt }
    return newest.map { status in
      let state: CheckState =
        switch status.state {
        case "success": .success
        case "pending": .pending
        default: .failure
        }
      return PullRequest.CommitStatus(state: state, createdAt: status.createdAt)
    }
  }

  /// Only the runs of pear's CI, not those of another workflow on the commit.
  private func finishedCIRuns(of sha: String) async throws -> [FinishedRun] {
    try Self.finishedRuns(
      in: try await gitHub(
        "repos/\(config.owner)/\(config.repo)/actions/workflows/\(Self.ciWorkflow)/runs?head_sha=\(sha)&per_page=100"
      )
    )
  }

  /// A CI run that ended, with the start of its newest attempt.
  struct FinishedRun: Equatable {
    var id: Int
    var start: Date?
  }

  /// The runs that ended in the answer of
  /// `GET /repos/{owner}/{repo}/actions/workflows/{workflow}/runs?head_sha=…`, oldest first.
  static func finishedRuns(in data: Data) throws -> [FinishedRun] {
    struct Answer: Decodable {
      struct Run: Decodable {
        var id: Int
        var status: String?
        var runStartedAt: Date?

        private enum CodingKeys: String, CodingKey {
          case id, status
          case runStartedAt = "run_started_at"
        }
      }

      var workflowRuns: [Run]

      private enum CodingKeys: String, CodingKey {
        case workflowRuns = "workflow_runs"
      }
    }
    return try RunHistory.decoder.decode(Answer.self, from: data).workflowRuns
      .filter { $0.status == "completed" }
      .map { FinishedRun(id: $0.id, start: $0.runStartedAt) }
      .sorted { $0.id < $1.id }
  }

  enum PullRequestState: Equatable {
    case open
    case closed
    case merged(Date, sha: String)
  }

  private func pullRequestState(_ number: Int) async throws -> PullRequestState {
    try Self.state(
      of: try await gitHub("repos/\(config.owner)/\(config.repo)/pulls/\(number)")
    )
  }

  /// The state in the answer of `GET /repos/{owner}/{repo}/pulls/{number}`.
  static func state(of data: Data) throws -> PullRequestState {
    struct Answer: Decodable {
      struct Head: Decodable { var sha: String }

      var state: String
      var mergedAt: Date?
      var head: Head

      private enum CodingKeys: String, CodingKey {
        case state, head
        case mergedAt = "merged_at"
      }
    }
    let answer = try RunHistory.decoder.decode(Answer.self, from: data)
    if let mergedAt = answer.mergedAt { return .merged(mergedAt, sha: answer.head.sha) }
    return answer.state == "open" ? .open : .closed
  }

  private func gitHub(_ path: String) async throws -> Data {
    let result = try await runner.run(Command("gh", ["api", path], environment: ["GH_TOKEN": token]))
    guard result.exitCode == 0 else { throw GitHubError(exitCode: result.exitCode, message: result.message) }
    return result.output
  }
}
