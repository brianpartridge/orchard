import Foundation

public struct GitHubClient: Sendable {
  public var snapshot: @Sendable () async throws -> Snapshot

  public init(snapshot: @escaping @Sendable () async throws -> Snapshot) {
    self.snapshot = snapshot
  }
}

public struct GitHubError: Error, Equatable, CustomStringConvertible {
  public var exitCode: Int32
  public var message: String

  public init(exitCode: Int32, message: String) {
    self.exitCode = exitCode
    self.message = message
  }

  public var description: String { "gh failed with code \(exitCode): \(message)" }
}

extension GitHubClient {
  /// Uses the account that `gh` is signed in with, or the one in `GH_TOKEN`.
  public static func live(config: PearConfig = PearConfig(), runner: CommandRunner = .live) -> GitHubClient {
    GitHubClient(
      snapshot: {
        let result = try await runner.run(
          Command(
            "gh",
            [
              "api", "graphql",
              "-F", "query=@-",
              "-f", "owner=\(config.owner)",
              "-f", "repo=\(config.repo)",
            ],
            input: snapshotQuery
          )
        )
        // gh also fails when the reply has only a part of the data.
        guard result.exitCode == 0 else {
          throw GitHubError(
            exitCode: result.exitCode,
            message: String(decoding: result.errorOutput, as: UTF8.self)
              .trimmingCharacters(in: .whitespacesAndNewlines)
          )
        }
        return try Snapshot(graphQLResponse: result.output, projectNumber: config.projectNumber)
      }
    )
  }
}
