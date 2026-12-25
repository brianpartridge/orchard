import Foundation
import Testing

@testable import PearCore

/// `.claude/worker-settings.json` has to match the folders of `PearFolder`: a worker commits in
/// the workers' clone, and writes nothing in the main clone or in pear's state.
@Suite struct WorkerSandboxTests {
  private let folder = PearFolder(home: URL(filePath: "/Users/someone"))
  private let settings: [String: Any]

  init() throws {
    let file = URL(filePath: #filePath)
      .deletingLastPathComponent()
      .appending(path: "../../../.claude/worker-settings.json")
      .standardized
    settings = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
  }

  private var filesystem: [String: Any] {
    let sandbox = settings["sandbox"] as? [String: Any]
    return sandbox?["filesystem"] as? [String: Any] ?? [:]
  }

  /// The paths of a list of the sandbox, with the home folder of `folder`.
  private func paths(_ key: String) throws -> [String] {
    let list = try #require(filesystem[key] as? [String])
    return list.map { $0.hasPrefix("~/") ? folder.home.path + $0.dropFirst() : $0 }
  }

  private var editRules: [String] {
    let permissions = settings["permissions"] as? [String: Any]
    return permissions?["deny"] as? [String] ?? []
  }

  private func isAt(_ path: String, orBelow parent: URL) -> Bool {
    path == parent.path || path.hasPrefix(parent.path + "/")
  }

  /// Brian works in the main clone, and builds `pear` there. The mirror of #152 is in `state`.
  @Test func noWorkerCanWriteTheMainCloneOrTheState() throws {
    let writable = try paths("allowWrite")

    #expect(writable.filter { isAt($0, orBelow: folder.mainClone) } == [])
    #expect(writable.filter { isAt($0, orBelow: folder.root.appending(path: "state")) } == [])
    // The rules of the clone that the worktrees belonged to before.
    #expect(!editRules.contains("Edit(~/Development/orchard/.git/config)"))
    #expect(!editRules.contains("Edit(~/Development/orchard/.git/hooks/**)"))
  }

  /// pear decides from the mirror, and the critic reads its worktree of it. A rule for a folder
  /// above the mirror would allow a write in it too.
  @Test func noWorkerCanWriteTheMirror() throws {
    let writable = try paths("allowWrite")

    #expect(
      writable.filter {
        isAt($0, orBelow: folder.mirror) || isAt(folder.mirror.path, orBelow: URL(filePath: $0))
      } == []
    )
    #expect(editRules.contains("Edit(~/Development/pear/state/**)"))
  }

  /// A worker commits in its worktree, so it writes in the `.git` of the workers' clone. It must
  /// not write the config or the hooks there, because pear runs `git` in the clone outside the
  /// sandbox.
  @Test func aWorkerWritesTheGitFolderOfTheWorkersCloneWithoutItsConfigAndHooks() throws {
    let git = folder.workersClone.appending(path: ".git")
    let writable = try paths("allowWrite")
    let denied = try paths("denyWrite")

    #expect(writable.filter { isAt($0, orBelow: folder.workersClone) } == [git.path])
    #expect(denied.contains(git.appending(path: "config").path))
    #expect(denied.contains(git.appending(path: "hooks").path))
    #expect(editRules.contains("Edit(~/Development/pear/clone/.git/config)"))
    #expect(editRules.contains("Edit(~/Development/pear/clone/.git/hooks/**)"))
  }
}
