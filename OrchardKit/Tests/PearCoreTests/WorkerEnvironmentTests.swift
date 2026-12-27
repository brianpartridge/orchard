import Foundation
import Testing

@testable import PearCore

@Suite struct WorkerEnvironmentTests {
  @Test func hasOnlyTheListedVariables() {
    let environment = WorkerEnvironment(
      request: request(.critic, "critic", sha: "aaa"),
      folder: PearFolder(home: URL(filePath: "/Users/b")),
      token: "secret",
      current: [
        "USER": "b", "PATH": "/bin", "TMPDIR": "/tmp/b/", "GH_TOKEN": "Brian's", "SSH_AUTH_SOCK": "/s",
      ]
    )

    #expect(
      environment.values == [
        "HOME": "/Users/b",
        "USER": "b",
        "PATH": "/bin",
        "TMPDIR": "/tmp/b/",
        "LANG": "en_US.UTF-8",
        "GH_TOKEN": "secret",
        "GH_CONFIG_DIR": "/Users/b/Development/pear/state/gh",
        "GIT_CONFIG_GLOBAL": "/Users/b/Development/pear/state/gitconfig",
        "GIT_CONFIG_NOSYSTEM": "1",
        "PEAR_ROLE": "critic",
        "PEAR_WORKER": "critic",
        "PEAR_OUTER_SANDBOX": "1",
        "MISE_TRUSTED_CONFIG_PATHS": "/Users/b/Development/pear/worktrees",
        "FORCE_PROMPT_CACHING_5M": "1",
      ]
    )
  }

  @Test func workersThatStartTogetherAllGetTheConfig() async throws {
    let home = try TemporaryFolder()
    let folder = PearFolder(home: home.url)

    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 1...20 { group.addTask { try folder.makeConfig() } }
      try await group.waitForAll()
    }
  }

  @Test func writesTheConfigOnlyWhereItIsMissing() throws {
    let home = try TemporaryFolder()
    let folder = PearFolder(home: home.url)

    try folder.makeConfig()
    #expect(try String(contentsOf: folder.gitConfig, encoding: .utf8).contains("name = pear-robot"))

    try Data("mine".utf8).write(to: folder.gitConfig)
    try folder.makeConfig()
    #expect(try String(contentsOf: folder.gitConfig, encoding: .utf8) == "mine")
  }
}
