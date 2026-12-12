import ArgumentParser
import PearCore

@main
struct Pear: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "pear",
    abstract: "Runs the Pear Programming workers on this Mac.",
    subcommands: [Status.self]
  )
}

struct Status: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Shows the tickets and PRs on GitHub. It changes nothing."
  )

  func run() async throws {
    print(try await GitHubClient.live().snapshot().summary)
  }
}
