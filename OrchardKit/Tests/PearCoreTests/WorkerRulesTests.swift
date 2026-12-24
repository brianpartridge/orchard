import Foundation
import Testing

@testable import PearCore

@Suite struct WorkerRulesTests {
  private let home: TemporaryFolder
  private let folder: PearFolder

  init() throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
  }

  private static let sha = String(repeating: "b", count: 40)
  private static let roles: [Role] = [.implementer, .critic, .shepherd, .shaper, .planner, .designer]

  /// The rules of `main`, unpacked as `onMain` leaves them, so it downloads nothing.
  private func rules() async throws -> WorkerRules {
    let place = folder.rules.appending(path: Self.sha)
    var files = [
      "rules.md": "the rules",
      "orchard/settings.json": #"{"permissions": {"allow": ["Read"]}}"#,
      "orchard/worker-settings.json":
        #"{"sandbox": {"enabled": true, "failIfUnavailable": true, "allowUnsandboxedCommands": false}}"#,
      "orchard/hooks/guard-bash.py": "a hook",
    ]
    for role in Self.roles { files["orchard/agents/\(role.rawValue).md"] = "an agent" }
    for (path, text) in files {
      let file = place.appending(path: path)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try Data(text.utf8).write(to: file)
    }
    let runner = CommandRunner { command in
      switch command.executable {
      case "gh": CommandResult(output: Data("\(Self.sha)\n".utf8))
      case "/usr/bin/python3": CommandResult(exitCode: 2)
      default: throw CocoaError(.executableNotLoadable)
      }
    }
    return try await WorkerRules.onMain(
      config: PearConfig(),
      folder: folder,
      token: "a token",
      runner: runner
    )
  }

  /// The check of 2026-12-24 in *The checks* of `docs/pear/README.md`: with no setting source,
  /// a worker loads no `AGENTS.md`, `CLAUDE.md` or `CLAUDE.local.md` of its worktree.
  @Test(arguments: roles)
  func loadsNoSettingsOrMemoryFileOfTheWorktree(role: Role) async throws {
    let arguments = try await rules().arguments(for: role)

    let index = try #require(arguments.firstIndex(of: "--setting-sources"))
    #expect(arguments.dropFirst(index + 1).first == "")
    #expect(arguments.filter { $0 == "--setting-sources" }.count == 1)
  }
}
