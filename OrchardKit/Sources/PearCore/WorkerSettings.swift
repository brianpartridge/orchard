import Foundation

/// The settings of `claude` for a worker. They have the sandbox.
struct WorkerSettings {
  enum Problem: Error, Equatable, CustomStringConvertible {
    case unreadable(String)
    case noSandbox

    var description: String {
      switch self {
      case .unreadable(let reason): "The worker settings on main are not readable: \(reason)"
      case .noSandbox: "The worker settings on main do not keep every command in the sandbox."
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
        var excludedCommands: [String]?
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
      sandbox.allowUnsandboxedCommands == false, (sandbox.excludedCommands ?? []).isEmpty
    else { throw Problem.noSandbox }
    self.json = json
  }

  /// The settings of the repo for every session, with the ones for workers on top. The only
  /// hook is the guard, from a place that no worker can change.
  init(project: Data, worker: Data, guardCommand: String) throws {
    var settings = try Self.merge(Self.object(project), Self.object(worker))
    settings["hooks"] = [
      "PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": guardCommand]]]]
    ]
    let data = try JSONSerialization.data(
      withJSONObject: settings,
      options: [.sortedKeys, .withoutEscapingSlashes]
    )
    try self.init(json: String(decoding: data, as: UTF8.self))
  }

  /// The same settings, with these allow rules in place of the others. Each deny rule stays.
  func allowingOnly(_ rules: [String]) throws -> WorkerSettings {
    var settings = try Self.object(Data(json.utf8))
    var permissions = settings["permissions"] as? [String: Any] ?? [:]
    permissions["allow"] = rules
    settings["permissions"] = permissions
    return try Self.encoded(settings)
  }

  /// The same settings, with more rules that deny a tool. A deny rule wins over each allow rule.
  func denying(_ rules: [String]) throws -> WorkerSettings {
    let settings = try Self.object(Data(json.utf8))
    return try Self.encoded(Self.merge(settings, ["permissions": ["deny": rules]]))
  }

  private static func encoded(_ settings: [String: Any]) throws -> WorkerSettings {
    let data = try JSONSerialization.data(
      withJSONObject: settings,
      options: [.sortedKeys, .withoutEscapingSlashes]
    )
    return try WorkerSettings(json: String(decoding: data, as: UTF8.self))
  }

  private static func object(_ data: Data) throws -> [String: Any] {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw Problem.unreadable("not a JSON object")
    }
    return object
  }

  /// As `claude` does it: lists get longer, and `top` wins for every other value.
  private static func merge(_ base: [String: Any], _ top: [String: Any]) -> [String: Any] {
    base.merging(top) { base, top in
      switch (base, top) {
      case (let base as [String: Any], let top as [String: Any]): merge(base, top)
      case (let base as [Any], let top as [Any]): base + top
      default: top
      }
    }
  }
}
