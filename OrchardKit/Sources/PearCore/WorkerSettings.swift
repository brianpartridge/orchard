import Foundation

/// The settings of `claude` for a worker. They have the sandbox.
struct WorkerSettings {
  enum Problem: Error, Equatable, CustomStringConvertible {
    case unreadable(String)
    case noSandbox

    var description: String {
      switch self {
      case .unreadable(let reason): "The worker settings on origin/main are not readable: \(reason)"
      case .noSandbox: "The worker settings on origin/main do not keep every command in the sandbox."
      }
    }
  }

  let json: String

  /// `claude -p` ignores settings that are not valid, and then has no sandbox. So this
  /// checks them first.
  init(json: String) throws {
    struct Settings: Decodable {
      struct Sandbox: Decodable {
        var enabled: Bool?
        var failIfUnavailable: Bool?
        var allowUnsandboxedCommands: Bool?
      }
      var sandbox: Sandbox?
    }

    let settings: Settings
    do {
      settings = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    } catch {
      throw Problem.unreadable("\(error)")
    }
    // Without `allowUnsandboxedCommands`, `claude` lets a command run outside the sandbox.
    guard
      let sandbox = settings.sandbox, sandbox.enabled == true, sandbox.failIfUnavailable == true,
      sandbox.allowUnsandboxedCommands == false
    else { throw Problem.noSandbox }
    self.json = json
  }

  /// Reads them from `main`, because a PR can change the file in its own branch.
  static func onMain(clone: URL, runner: CommandRunner) async throws -> WorkerSettings {
    let file = "origin/main:.claude/worker-settings.json"
    let result = try await runner.run(Command("git", ["-C", clone.path, "show", file]))
    guard result.exitCode == 0 else { throw Problem.unreadable(result.message) }
    return try WorkerSettings(json: String(decoding: result.output, as: UTF8.self))
  }
}
