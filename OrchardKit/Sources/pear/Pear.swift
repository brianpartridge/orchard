import ArgumentParser
import PearCore

@main
struct Pear: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "pear",
    abstract: "Runs the Pear Programming workers on this Mac.",
    subcommands: [Status.self, RunWorker.self]
  )
}

struct RunWorker: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "run-worker",
    abstract: "Runs the worker of one saved run. `pear tick` starts it.",
    shouldDisplay: false
  )

  @Argument(help: "The id of the run.") var id: String

  func run() async throws {
    try await Supervisor().run(id: id)
  }
}

struct Status: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Shows the tickets and PRs on GitHub. It changes nothing."
  )

  func run() async throws {
    print(try await GitHubClient.live().snapshot().summary)
  }
}
