/// A token of pear-robot, from Brian's login keychain.
enum RobotToken {
  struct Missing: Error, Equatable, CustomStringConvertible {
    var service: String
    var reason: String
    var description: String {
      "The token of pear-robot is not in the keychain item \(service): \(reason)"
    }
  }

  /// The token that can write, which pear itself and every role that writes on GitHub use.
  static func read(config: PearConfig, runner: CommandRunner) async throws -> String {
    try await read(service: config.tokenService, config: config, runner: runner)
  }

  /// The token of a worker: one that only reads for a role that writes nothing on GitHub. When
  /// that token is missing, the worker does not start, so it never gets the token that can write.
  static func read(for role: Role, config: PearConfig, runner: CommandRunner) async throws -> String {
    let service = role == .critic ? config.readTokenService : config.tokenService
    return try await read(service: service, config: config, runner: runner)
  }

  private static func read(service: String, config: PearConfig, runner: CommandRunner) async throws
    -> String
  {
    let result = try await runner.run(
      Command("security", ["find-generic-password", "-a", config.robotLogin, "-s", service, "-w"])
    )
    guard result.exitCode == 0, !result.text.isEmpty else {
      throw Missing(service: service, reason: result.message)
    }
    return result.text
  }
}
