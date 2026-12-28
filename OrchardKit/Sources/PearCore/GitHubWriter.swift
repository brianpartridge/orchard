import Foundation

/// Every change, and the few reads, that a tick makes on GitHub. It acts as pear-robot, because
/// a comment from Brian's account counts as an answer from Brian.
struct GitHubWriter {
  struct Problem: Error, Equatable, CustomStringConvertible {
    var description: String
  }

  var config: PearConfig
  var runner: CommandRunner
  var token: String

  /// - Parameter repo: Nothing for the repo of the tickets.
  private func issues(_ repo: String?) -> String { "repos/\(config.owner)/\(repo ?? config.repo)/issues" }

  /// GitHub uses the same address for an issue and a PR.
  func addLabel(_ label: String, to number: Int, repo: String? = nil) async throws {
    try await gh(
      ["api", "--silent", "-X", "POST", "\(issues(repo))/\(number)/labels", "-f", "labels[]=\(label)"]
    )
  }

  func removeLabel(_ label: String, from number: Int, repo: String? = nil) async throws {
    try await gh(["api", "--silent", "-X", "DELETE", "\(issues(repo))/\(number)/labels/\(label)"])
  }

  func comment(_ text: String, on number: Int, repo: String? = nil) async throws {
    let arguments = ["api", "--silent", "-X", "POST", "\(issues(repo))/\(number)/comments", "-F", "body=@-"]
    try await gh(arguments, input: text)
  }

  /// Closes an issue as completed.
  func close(_ number: Int) async throws {
    try await gh(
      ["api", "--silent", "-X", "PATCH", "\(issues(nil))/\(number)", "-f", "state=closed"]
        + ["-f", "state_reason=completed"]
    )
  }

  func setStatus(_ status: Ticket.Status, ticket: Int) async throws {
    let reply = try await gh(
      ["api", "graphql", "-F", "query=@-", "-f", "owner=\(config.owner)", "-f", "repo=\(config.repo)"]
        + ["-F", "number=\(ticket)"],
      input: statusQuery
    )
    let items = try JSONDecoder().decode(StatusReply.self, from: reply).data.repository.issue.projectItems
      .nodes
    guard
      let item = items.first(where: { $0.project.number == config.projectNumber }),
      let field = item.project.field,
      let option = field.options.first(where: { $0.name == status.rawValue })
    else { throw Problem(description: "The Project has no Status \(status.rawValue) for #\(ticket).") }
    try await gh([
      "project", "item-edit", "--id", item.id, "--project-id", item.project.id,
      "--field-id", field.id, "--single-select-option-id", option.id,
    ])
  }

  /// The failed steps of each CI job that failed for a commit. Nothing when no log has text.
  ///
  /// It asks for each job. The log of a whole CI run is not there while another job runs.
  func failedLog(sha: String) async throws -> Data? {
    let repo = "\(config.owner)/\(config.repo)"
    let reply = try await gh(["api", "repos/\(repo)/commits/\(sha)/check-runs", "--jq", failedJobs])
    var log = Data()
    for id in String(decoding: reply, as: UTF8.self).split(separator: "\n") {
      log += try await gh(["run", "view", "-R", repo, "--job", String(id), "--log-failed"])
    }
    return log.isEmpty ? nil : log
  }

  enum CopilotAnswer: Equatable {
    /// 201, or 409 because a review is on its way already.
    case accepted
    /// 403 or 422, for example because pear-robot has no credits left. The reason is for the PR.
    case refused(String)
  }

  /// Asks Copilot to review the head commit of a PR. GitHub bills pear-robot, and the settings of
  /// pear-robot choose the effort. Any other answer throws, and the next tick tries again.
  func requestCopilotReview(pullRequest number: Int) async throws -> CopilotAnswer {
    let pull = "repos/\(config.owner)/\(config.repo)/pulls/\(number)/copilot-code-review"
    // With `--include`, the first line of the output has the code, also when `gh` fails.
    let result = try await runner.run(
      Command("gh", ["api", "--include", "-X", "POST", pull], environment: ["GH_TOKEN": token])
    )
    let reply = String(decoding: result.output, as: UTF8.self)
    let statusLine = reply.prefix { !$0.isNewline }
    let code = statusLine.split(whereSeparator: \.isWhitespace).dropFirst().first.flatMap { Int($0) }
    switch code {
    case 201, 409:
      return .accepted
    case let code? where [403, 422].contains(code):
      return .refused("GitHub refused the request with HTTP \(code)" + Self.reason(inReply: reply))
    default:
      throw GitHubError(exitCode: result.exitCode, message: result.message)
    }
  }

  /// `failure_reason`, or else `message`, from the body after the headers. Nothing when it has neither.
  private static func reason(inReply reply: String) -> String {
    let body = reply.replacing("\r\n", with: "\n").split(separator: "\n\n", maxSplits: 1).dropFirst().first
    guard let body, let decoded = try? JSONDecoder().decode(RefusalBody.self, from: Data(body.utf8)),
      let reason = decoded.failureReason ?? decoded.message
    else { return "" }
    return ": \(reason)"
  }

  /// Posts the summary and every finding of a critic as one review that only comments, so that
  /// GitHub takes all of it or nothing.
  func postReview(_ verdict: CriticVerdict, pullRequest number: Int, sha: String) async throws {
    let reviews = "repos/\(config.owner)/\(config.repo)/pulls/\(number)/reviews"
    let body = String(decoding: try verdict.review(sha: sha), as: UTF8.self)
    try await gh(["api", "--silent", "-X", "POST", reviews, "--input", "-"], input: body)
  }

  /// The description of `pear/pr-review` for a commit that Copilot reviewed.
  static func copilotStatusDescription(_ state: CheckState) -> String {
    state == .success
      ? "Copilot reviewed this commit, and none of its threads is open" : "A thread of Copilot is open"
  }

  /// The description of `pear/pr-review` for the head commit of a spec or plan PR that the owner
  /// approved.
  static let ownerApprovalDescription = "The owner approved this spec or plan commit"

  /// Sets the gate, for a commit that Copilot or the critic reviewed, or that the owner approved.
  /// Only pear sets it.
  func setPRReviewStatus(_ state: CheckState, sha: String, description: String) async throws {
    try await gh(
      ["api", "--silent", "-X", "POST", "repos/\(config.owner)/\(config.repo)/statuses/\(sha)"]
        + [
          "-f", "state=\(state.rawValue)", "-f", "context=\(Status.prReview)", "-f",
          "description=\(description)",
        ]
    )
  }

  /// Turns on auto-merge with a squash, as the critic does. With `--match-head-commit`, GitHub
  /// refuses when a push came after the review.
  func turnOnAutoMerge(pullRequest number: Int, sha: String) async throws {
    try await gh(
      ["pr", "merge", "\(number)", "--repo", "\(config.owner)/\(config.repo)", "--auto", "--squash"]
        + ["--match-head-commit", sha]
    )
  }

  /// Starts the failed and cancelled jobs of a CI run again.
  func rerunFailedJobs(run: Int) async throws {
    try await gh(["run", "rerun", "\(run)", "--failed", "-R", "\(config.owner)/\(config.repo)"])
  }

  /// The bytes of a file on `main`.
  func file(_ path: String) async throws -> Data {
    let repo = "\(config.owner)/\(config.repo)"
    return try await gh(
      ["api", "-H", "Accept: application/vnd.github.raw+json", "repos/\(repo)/contents/\(path)?ref=main"]
    )
  }

  @discardableResult
  private func gh(_ arguments: [String], input: String = "") async throws -> Data {
    let result = try await runner.run(
      Command("gh", arguments, input: input, environment: ["GH_TOKEN": token])
    )
    guard result.exitCode == 0 else {
      throw GitHubError(exitCode: result.exitCode, message: result.message)
    }
    return result.output
  }
}

/// What GitHub says when it refuses a request for a Copilot review.
private struct RefusalBody: Decodable {
  var failureReason: String?
  var message: String?

  private enum CodingKeys: String, CodingKey {
    case failureReason = "failure_reason"
    case message
  }
}

private let failedJobs = """
  .check_runs[] | select(.name == "lint" or .name == "test") | select(.status == "completed") \
  | select(.conclusion | IN("success", "neutral", "skipped", "cancelled") | not) | .id
  """

private let statusQuery = """
  query($owner: String!, $repo: String!, $number: Int!) {
    repository(owner: $owner, name: $repo) {
      issue(number: $number) {
        projectItems(first: 20) {
          nodes {
            id
            project {
              id
              number
              field(name: "Status") { ... on ProjectV2SingleSelectField { id options { id name } } }
            }
          }
        }
      }
    }
  }
  """

private struct StatusReply: Decodable {
  struct Payload: Decodable { var repository: Repository }
  struct Repository: Decodable { var issue: Issue }
  struct Issue: Decodable { var projectItems: Items }
  struct Items: Decodable { var nodes: [Item] }

  struct Item: Decodable {
    var id: String
    var project: Project
  }

  struct Project: Decodable {
    var id: String
    var number: Int
    var field: Field?
  }

  struct Field: Decodable {
    var id: String
    var options: [Option]
  }

  struct Option: Decodable {
    var id: String
    var name: String
  }

  var data: Payload
}
