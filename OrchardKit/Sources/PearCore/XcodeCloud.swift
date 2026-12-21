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
