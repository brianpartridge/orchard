import Foundation

/// Keeps the files of the metrics up to date in each tick, before the status. It reads GitHub
/// only for what the snapshot does not have: the merge of a PR that left the list of open PRs, and
/// the jobs of each CI run that ended since pear last read it.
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
    await readMerges(into: &tickets, snapshot: snapshot)
    try store.save(tickets)
    try await readCIRuns(snapshot: snapshot)
  }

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
  private func readMerges(into tickets: inout [TrackedTicket], snapshot: Snapshot) async {
    guard !snapshot.truncated.contains(where: { $0.list == .openPullRequests }) else { return }
    let open = Set(snapshot.pullRequests.map(\.number))
    for index in tickets.indices {
      guard tickets[index].mergedAt == nil, let number = tickets[index].pullRequest, !open.contains(number)
      else { continue }
      do {
        switch try await pullRequestState(number) {
        case .merged(let date): tickets[index].merged(at: date)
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
  private func readCIRuns(snapshot: Snapshot) async throws {
    let store = CIRunStore(file: folder.ciRuns)
    var known = try store.runs()
    for pullRequest in snapshot.pullRequests where pullRequest.isFromWorker(config) {
      for (run, start) in pullRequest.finishedCIRuns.sorted(by: { $0.key < $1.key }) {
        guard !CIRunTimes.isRead(run: run, start: start, in: known) else { continue }
        do {
          let times = try CIRunTimes.read(
            jobs: try await gitHub(
              "repos/\(config.owner)/\(config.repo)/actions/runs/\(run)/jobs?per_page=100"
            ),
            pullRequest: pullRequest.number,
            sha: pullRequest.headSHA,
            run: run,
            snapshotStart: start
          )
          try store.add(times)
          known.append(times)
        } catch {
          print("Failed: read the jobs of CI run \(run) of PR #\(pullRequest.number): \(error)")
        }
      }
    }
  }

  enum PullRequestState: Equatable {
    case open
    case closed
    case merged(Date)
  }

  private func pullRequestState(_ number: Int) async throws -> PullRequestState {
    try Self.state(
      of: try await gitHub("repos/\(config.owner)/\(config.repo)/pulls/\(number)")
    )
  }

  /// The state in the answer of `GET /repos/{owner}/{repo}/pulls/{number}`.
  static func state(of data: Data) throws -> PullRequestState {
    struct Answer: Decodable {
      var state: String
      var mergedAt: Date?

      private enum CodingKeys: String, CodingKey {
        case state
        case mergedAt = "merged_at"
      }
    }
    let answer = try RunHistory.decoder.decode(Answer.self, from: data)
    if let mergedAt = answer.mergedAt { return .merged(mergedAt) }
    return answer.state == "open" ? .open : .closed
  }

  private func gitHub(_ path: String) async throws -> Data {
    let result = try await runner.run(Command("gh", ["api", path], environment: ["GH_TOKEN": token]))
    guard result.exitCode == 0 else { throw GitHubError(exitCode: result.exitCode, message: result.message) }
    return result.output
  }
}
