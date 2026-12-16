import Foundation
import PearCore
import Synchronization
import Testing

@Suite struct GitHubClientTests {
  @Test func readsEverythingWithOneCommand() async throws {
    let recorder = Recorder()
    let reply = try recordedReply()
    let client = GitHubClient.live(
      runner: CommandRunner { command in
        recorder.commands.withLock { $0.append(command) }
        return CommandResult(output: reply)
      }
    )

    let snapshot = try await client.snapshot()

    #expect(snapshot.tickets.count == 2)
    #expect(snapshot.pullRequests.count == 2)
    let commands = recorder.commands.withLock { $0 }
    #expect(commands.count == 1)
    let command = try #require(commands.first)
    #expect(command.executable == "gh")
    #expect(
      command.arguments == [
        "api", "graphql", "-F", "query=@-", "-f", "owner=brianpartridge", "-f", "repo=orchard",
        "-f", "inbox=orchard-inbox", "-f", "gate=brianpartridge", "-f", "robot=pear-robot",
        "-f",
        "specs=repo:brianpartridge/orchard is:pr is:merged author:pear-robot head:pear/spec- sort:updated-desc",
        "-f",
        "plans=repo:brianpartridge/orchard is:pr is:merged author:pear-robot head:pear/plan- sort:updated-desc",
      ]
    )
    #expect(command.input.hasPrefix("query("))
  }

  @Test func reportsAFailureOfGH() async {
    let client = GitHubClient.live(
      runner: CommandRunner { _ in
        CommandResult(exitCode: 4, errorOutput: Data("gh: please sign in\n".utf8))
      }
    )

    await #expect(throws: GitHubError(exitCode: 4, message: "gh: please sign in")) {
      try await client.snapshot()
    }
  }
}

private final class Recorder: Sendable {
  let commands = Mutex<[Command]>([])
}
