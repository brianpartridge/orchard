import ArgumentParser
import Foundation
import PearCore

@main
struct Pear: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "pear",
    abstract: "Runs the Pear Programming workers on this Mac.",
    subcommands: [TickCommand.self, Status.self, RunWorker.self]
  )
}

struct TickCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "tick",
    abstract: "Takes the next steps once. launchd runs it every 5 minutes."
  )

  @Flag(help: "Show the steps and change nothing.") var dryRun = false
  @Flag(help: "Start workers also at the usage limit of Claude, or when the reserve for the owner is used.")
  var ignoreUsageLimit = false
  @Option(
    help: "How many tickets pear works on at the same time. A ticket that waits for the owner does not count."
  )
  var workerCount = PearConfig().workingTickets

  func validate() throws {
    let open = PearConfig().openTickets
    guard (1...open).contains(workerCount) else {
      throw ValidationError("--worker-count must be from 1 to \(open), the limit of open tickets.")
    }
  }

  func run() async throws {
    guard let pear = Bundle.main.executableURL else { throw CocoaError(.fileNoSuchFile) }
    do {
      try await Tick.live(pear: pear, ignoresUsageLimit: ignoreUsageLimit, workerCount: workerCount)
        .run(isDryRun: dryRun)
    } catch {
      print("\(Date().formatted(.iso8601)) The tick failed: \(error)")
      throw ExitCode.failure
    }
  }
}

struct RunWorker: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "run-worker",
    abstract: "Runs the worker of one saved run. `pear tick` starts it.",
    shouldDisplay: false
  )

  @Argument(help: "The id of the run.") var id: String

  func run() async throws {
    // `pear tick` stops a stuck worker with SIGTERM to the whole session. The supervisor lives
    // on, to write down the end of `claude` and to keep the lock, which shows that the session
    // is still this one. `claude` gets the default action back when it starts.
    signal(SIGTERM, SIG_IGN)
    try await Supervisor().run(id: id)
  }
}

struct Status: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    abstract: "Shows the tickets and PRs on GitHub. It changes nothing."
  )

  @Flag(help: "Print the data of www/status.json, with the tickets and PRs of now.") var json = false

  func run() async throws {
    var snapshot = try await GitHubClient.live().snapshot()
    snapshot.prReviewer = PRReviewerSetting(file: PearFolder().settings)
    guard !json else {
      let status = StatusReport().current(snapshot: snapshot, now: Date())
      print(String(decoding: try StatusFile.encoder.encode(status), as: UTF8.self))
      return
    }
    print(snapshot.summary)
    for line in Retirement.statusLines(folder: PearFolder()) { print(line) }
  }
}
