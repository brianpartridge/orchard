/// The token of pear-robot, from Brian's login keychain.
enum RobotToken {
  struct Missing: Error, Equatable, CustomStringConvertible {
    var reason: String
    var description: String { "The token of pear-robot is not in the keychain: \(reason)" }
  }

  static func read(config: PearConfig, runner: CommandRunner) async throws -> String {
    let result = try await runner.run(
      Command(
        "security",
        ["find-generic-password", "-a", config.robotLogin, "-s", config.tokenService, "-w"]
      )
    )
    guard result.exitCode == 0, !result.text.isEmpty else { throw Missing(reason: result.message) }
    return result.text
  }
}
