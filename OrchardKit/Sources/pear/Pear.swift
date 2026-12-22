import ArgumentParser
import Foundation
import PearCore

@main
struct Pear: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "pear",
    abstract: "Runs the Pear Programming workers on this Mac.",
    subcommands: [TickCommand.self, Status.self, SettingsCommand.self, RunWorker.self]
  )
}

struct TickCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "tick",
    abstract: "Takes the next steps once. launchd runs it every 5 minutes."
  )

  @Flag(help: "Show the settings and the steps, and change nothing.") var dryRun = false
  @Flag(help: "Start workers also at the usage limit of Claude, or when the reserve for the owner is used.")
  var ignoreUsageLimit = false

  func run() async throws {
    guard let pear = Bundle.main.executableURL else { throw CocoaError(.fileNoSuchFile) }
    do {
      try await Tick.live(pear: pear, ignoresUsageLimit: ignoreUsageLimit).run(isDryRun: dryRun)
    } catch is PearSettings.Problem {
      // The tick printed the problem first, before it acted as in mode stop.
      throw ExitCode.failure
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
    let settings = PearSettings.read(file: PearFolder().settings)
    let snapshot = try await GitHubClient.live().snapshot()
    guard !json else {
      let status = StatusReport().current(snapshot: snapshot, settings: settings, now: Date())
      print(String(decoding: try StatusFile.encoder.encode(status), as: UTF8.self))
      return
    }
    print(PearSettings.line(settings))
    print(snapshot.summary())
    for line in Retirement.statusLines(folder: PearFolder()) { print(line) }
    for line in WorktreeManager.statusLines(folder: PearFolder()) { print(line) }
  }
}

struct SettingsCommand: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "settings",
    abstract: "Shows the owner's settings in ~/Development/pear/settings.json, or why pear cannot use them."
  )

  @Flag(help: "Write the file with mode pause, only when no file exists. It never writes over a file.")
  var create = false

  func run() async throws {
    let file = PearFolder().settings
    guard create else {
      let settings = PearSettings.read(file: file)
      print(PearSettings.line(settings))
      if case .failure = settings { throw ExitCode.failure }
      return
    }
    guard try PearSettings.create(file: file) else {
      print("\(file.path) exists, so pear did not change it.")
      throw ExitCode.failure
    }
    print("pear wrote \(file.path) with mode pause. Set mode to run to start pear.")
  }
}
