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

  private var issues: String { "repos/\(config.owner)/\(config.repo)/issues" }

  /// GitHub uses the same address for an issue and a PR.
  func addLabel(_ label: String, to number: Int) async throws {
    try await gh(["api", "--silent", "-X", "POST", "\(issues)/\(number)/labels", "-f", "labels[]=\(label)"])
  }

  func removeLabel(_ label: String, from number: Int) async throws {
    try await gh(["api", "--silent", "-X", "DELETE", "\(issues)/\(number)/labels/\(label)"])
  }

  func comment(_ text: String, on number: Int) async throws {
    let arguments = ["api", "--silent", "-X", "POST", "\(issues)/\(number)/comments", "-F", "body=@-"]
    try await gh(arguments, input: text)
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
