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
  /// - Parameter token: Without one, `gh` uses the account that it is signed in with.
  public static func live(
    config: PearConfig = PearConfig(),
    runner: CommandRunner = .live,
    token: String? = nil
  ) -> GitHubClient {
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
              "-f", "inbox=\(config.inboxRepo)",
              "-f", "gate=\(config.gateLogin)",
              "-f", "robot=\(config.robotLogin)",
            ],
            input: snapshotQuery,
            environment: token.map { ["GH_TOKEN": $0] } ?? [:]
          )
        )
        // gh also fails when the reply has only a part of the data.
        guard result.exitCode == 0 else {
          throw GitHubError(exitCode: result.exitCode, message: result.message)
        }
        return try Snapshot(graphQLResponse: result.output, config: config)
      }
    )
  }
}
