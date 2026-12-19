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
              "-f", "specs=\(mergedSearch(config, branch: "pear/spec-"))",
              "-f", "plans=\(mergedSearch(config, branch: "pear/plan-"))",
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

  /// The merged PRs of pear-robot whose branch starts with `branch`, the newest change first.
  /// `head:` finds a branch from the start of its name.
  static func mergedSearch(_ config: PearConfig, branch: String) -> String {
    "repo:\(config.owner)/\(config.repo) is:pr is:merged author:\(config.robotLogin) head:\(branch) "
      + "sort:updated-desc"
  }
}
