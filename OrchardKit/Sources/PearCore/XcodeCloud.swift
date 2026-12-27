import Foundation

/// `asc` failed.
public struct XcodeCloudError: Error, Equatable, CustomStringConvertible {
  public var description: String
}

/// Starts PR Build and reads its builds, with `asc` and the App Store Connect key of Brian's
/// keychain. Every call goes through the runner, so tests give fixed replies.
struct XcodeCloud: Sendable {
  var config: PearConfig
  var runner: CommandRunner

  /// Xcode Cloud's own id for a PR of the repo. Nothing when Xcode Cloud does not know the PR yet.
  func pullRequestID(number: Int) async throws -> String? {
    let output = try await asc([
      "xcode-cloud", "scm", "repositories", "pull-requests",
      "--repo-id", config.xcodeCloudRepositoryID, "--paginate", "--output", "json",
    ])
    return try Self.pullRequestID(number: number, in: output)
  }

  /// Starts PR Build for the head commit of a PR.
  /// - Returns: The id of the build run.
  func startBuild(pullRequestID: String) async throws -> String {
    let output = try await asc([
      "xcode-cloud", "run", "--workflow-id", config.prBuildWorkflowID,
      "--pull-request-id", pullRequestID, "--output", "json",
    ])
    return try Self.buildRunID(in: output)
  }

  /// The builds that TestFlight has from a build run. None while the archive still runs.
  func builds(run: String) async throws -> [TestFlightBuild] {
    let output = try await asc([
      "xcode-cloud", "build-runs", "builds", "--run-id", run, "--paginate", "--output", "json",
    ])
    return try Self.builds(in: output)
  }

  /// The commit that a build run builds. Nothing while Xcode Cloud has not picked it yet.
  func builtSHA(run: String) async throws -> String? {
    let output = try await asc(["xcode-cloud", "build-runs", "view", "--id", run, "--output", "json"])
    return try Self.builtSHA(in: output)
  }

  /// The ids of the workflows of the app, by name.
  func workflows() async throws -> [String: String] {
    let output = try await asc([
      "xcode-cloud", "workflows", "list", "--app", config.appBundleID, "--paginate", "--output", "json",
    ])
    return try Self.workflows(in: output)
  }

  /// The newest build runs of a workflow, one page of them.
  func buildRuns(workflow: String) async throws -> BuildRunPage {
    let output = try await asc([
      "xcode-cloud", "build-runs", "list", "--workflow-id", workflow, "--sort", "-number",
      "--limit", "\(BuildRunPage.limit)", "--output", "json",
    ])
    return try Self.buildRuns(in: output)
  }

  private func asc(_ arguments: [String]) async throws -> Data {
    let result = try await runner.run(Command("asc", arguments))
    guard result.exitCode == 0 else {
      throw XcodeCloudError(description: "asc failed with code \(result.exitCode): \(result.message)")
    }
    return result.output
  }

  // MARK: Decoding

  /// The PR in the list of `asc xcode-cloud scm repositories pull-requests`.
  static func pullRequestID(number: Int, in data: Data) throws -> String? {
    try JSONDecoder().decode(Resources<PullRequestAttributes>.self, from: data).data
      .first { $0.attributes.number == number }?.id
  }

  /// `asc xcode-cloud run` prints its own summary, not the API's JSON. The id is `buildRunId`.
  static func buildRunID(in data: Data) throws -> String {
    let result = try JSONDecoder().decode(RunResult.self, from: data)
    guard let id = result.buildRunId, !id.isEmpty else {
      throw XcodeCloudError(description: "asc named no build run")
    }
    return id
  }

  /// The builds in the API's JSON of `GET /v1/ciBuildRuns/{id}/builds`.
  static func builds(in data: Data) throws -> [TestFlightBuild] {
    try JSONDecoder().decode(Resources<BuildAttributes>.self, from: data).data.map {
      TestFlightBuild(
        version: $0.attributes.version,
        processingState: TestFlightBuild.ProcessingState($0.attributes.processingState)
      )
    }
  }

  /// `sourceCommit.commitSha` in the API's JSON of `GET /v1/ciBuildRuns/{id}`. JSON without it
  /// names no commit; only output that is not JSON throws.
  static func builtSHA(in data: Data) throws -> String? {
    let sha = try JSONDecoder().decode(BuildRunResource.self, from: data).data?.attributes?.sourceCommit?
      .commitSha
    return sha?.isEmpty == false ? sha : nil
  }

  /// The API's JSON of `GET /v1/ciProducts/{id}/workflows`. The first workflow of a name wins.
  static func workflows(in data: Data) throws -> [String: String] {
    try JSONDecoder().decode(Resources<WorkflowAttributes>.self, from: data).data.reduce(into: [:]) {
      if $0[$1.attributes.name] == nil { $0[$1.attributes.name] = $1.id }
    }
  }

  /// The API's JSON of `GET /v1/ciWorkflows/{id}/buildRuns`.
  static func buildRuns(in data: Data) throws -> BuildRunPage {
    let page = try JSONDecoder().decode(BuildRunList.self, from: data)
    return BuildRunPage(
      runs: page.data.map {
        BuildRun(
          id: $0.id,
          number: $0.attributes.number,
          createdAt: $0.attributes.createdDate.flatMap(ascDate),
          commit: $0.attributes.sourceCommit?.commitSha.flatMap { $0.isEmpty ? nil : $0 },
          isComplete: $0.attributes.executionProgress == "COMPLETE"
        )
      },
      isCutOff: page.links?.next != nil
    )
  }

  /// asc prints the dates of the API, with or without a part of a second.
  static func ascDate(_ text: String) -> Date? {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: text) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: text)
  }
}

/// One run of an Xcode Cloud workflow.
struct BuildRun: Equatable, Sendable {
  var id: String
  var number: Int
  var createdAt: Date?
  /// The commit that it builds. Nothing while Xcode Cloud has not picked it.
  var commit: String?
  /// It ended, with or without success.
  var isComplete: Bool
}

/// The newest runs of a workflow.
struct BuildRunPage: Equatable, Sendable {
  /// The most that the API gives in one page.
  static let limit = 200

  var runs: [BuildRun]
  /// The workflow has older runs than these.
  var isCutOff: Bool
}

private struct WorkflowAttributes: Decodable {
  var name: String
}

private struct BuildRunList: Decodable {
  struct Resource: Decodable {
    var id: String
    var attributes: Attributes
  }

  struct Attributes: Decodable {
    var number: Int
    var createdDate: String?
    var sourceCommit: Commit?
    var executionProgress: String?
  }

  struct Commit: Decodable {
    var commitSha: String?
  }

  struct Links: Decodable {
    var next: String?
  }

  var data: [Resource]
  var links: Links?
}

private struct BuildRunResource: Decodable {
  struct Resource: Decodable {
    var attributes: Attributes?
  }

  struct Attributes: Decodable {
    var sourceCommit: Commit?
  }

  struct Commit: Decodable {
    var commitSha: String?
  }

  var data: Resource?
}

private struct Resources<Attributes: Decodable>: Decodable {
  struct Resource: Decodable {
    var id: String
    var attributes: Attributes
  }

  var data: [Resource]
}

private struct PullRequestAttributes: Decodable {
  var number: Int
}

private struct BuildAttributes: Decodable {
  var version: String
  var processingState: String
}

private struct RunResult: Decodable {
  var buildRunId: String?
}
