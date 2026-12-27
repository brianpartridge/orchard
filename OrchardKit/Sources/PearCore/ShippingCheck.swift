import Foundation

/// Marks the tickets of the newest Release build on TestFlight as shipped, closes each epic whose
/// tickets all shipped, and keeps the runs of each workflow for the status file. A tick in mode
/// `run` starts it. It asks at most once in `PearConfig.shippingInterval`, and asks Xcode Cloud
/// only when a merged ticket did not ship.
struct ShippingCheck: Sendable {
  var folder: PearFolder
  var config: PearConfig
  var runner: CommandRunner
  var token: String
  var now: @Sendable () -> Date
  var print: @Sendable (String) -> Void

  private var store: ShippingStore { ShippingStore(file: folder.shipping) }
  private var github: GitHubWriter { GitHubWriter(config: config, runner: runner, token: token) }

  func run() async throws {
    var record = try store.load()
    guard Shipping.isDue(checkedAt: record.checkedAt, now: now(), interval: config.shippingInterval) else {
      return
    }
    // Before the questions, so that a check that fails also waits for the next interval.
    record.checkedAt = now()
    try store.save(record)

    let snapshot = try await ShippingSnapshot.read(config: config, runner: runner, token: token)
    if snapshot.unshippedIsTruncated {
      print(
        "GitHub cut off the closed tickets that are not Shipped at 100. The rest wait for a later "
          + "check. A ticket closed as not planned stays in that list: set its Status to Shipped."
      )
    }
    var shippedNow: Set<Int> = []
    if snapshot.hasMergedWork {
      shippedNow = try await ship(snapshot, record: &record)
    }
    for epic in Shipping.epicsToClose(snapshot, shippedNow: shippedNow) {
      _ = await perform(.closeEpic(epic))
    }
  }

  /// Reads the runs of each workflow, then marks each ticket that the newest Release build on
  /// TestFlight has. The runs are saved before the steps on GitHub, the build and its tickets after.
  /// - Returns: The tickets whose Status is Shipped now.
  private func ship(_ snapshot: ShippingSnapshot, record: inout ShippingRecord) async throws -> Set<Int> {
    let xcodeCloud = XcodeCloud(config: config, runner: runner)
    let workflows = try await xcodeCloud.workflows()
    let named: [(name: String, id: String?)] = [
      (config.releaseWorkflowName, workflows[config.releaseWorkflowName]),
      (config.releaseMacWorkflowName, workflows[config.releaseMacWorkflowName]),
      (config.prBuildWorkflowName, config.prBuildWorkflowID),
    ]
    var releaseRuns: [BuildRun] = []
    var readAll = true
    for workflow in named {
      guard let id = workflow.id else {
        print("Failed: Xcode Cloud has no workflow named \(workflow.name).")
        readAll = false
        continue
      }
      do {
        let page = try await xcodeCloud.buildRuns(workflow: id)
        let runs = ShippingRecord.WorkflowRuns(
          workflow: workflow.name,
          startedAt: page.runs.compactMap(\.createdAt),
          isCutOff: page.isCutOff
        )
        // A workflow that pear could not read keeps the runs of the last check.
        record.runs.removeAll { $0.workflow == workflow.name }
        record.runs.append(runs)
        if workflow.name == config.releaseWorkflowName { releaseRuns = page.runs }
      } catch {
        print("Failed: read the runs of the Xcode Cloud workflow \(workflow.name): \(error)")
        readAll = false
      }
    }
    // Only when every count is new, so that the page never shows an old count as new.
    if readAll { record.runsReadAt = now() }
    record.runs.sort { order(of: $0.workflow) < order(of: $1.workflow) }
    try store.save(record)

    guard let build = try await Shipping.newestShippedBuild(of: releaseRuns, builds: xcodeCloud.builds(run:))
    else { return [] }
    var commits: Set<String> = []
    for ticket in snapshot.unshipped {
      guard let commit = ticket.mergeCommit else { continue }
      do {
        if try await buildContains(commit, build: build.commit, config: config, runner: runner, token: token)
        {
          commits.insert(commit)
        }
      } catch {
        print("Failed: find out if build \(build.number) has #\(ticket.number): \(error)")
      }
    }
    var failed: Set<Int> = []
    var shippedNow: Set<Int> = []
    for action in Shipping.actions(shipping: snapshot.unshipped, in: build, commits: commits) {
      let ticket: Int
      switch action {
      case .comment(_, let number), .markShipped(let number), .closeEpic(let number): ticket = number
      }
      // The Status waits for the comment, so that the ticket comes back in the next check.
      guard !failed.contains(ticket) else {
        print("Skipped: \(action)")
        continue
      }
      if await perform(action) {
        if case .markShipped = action { shippedNow.insert(ticket) }
      } else {
        failed.insert(ticket)
      }
    }
    // Only the tickets that GitHub marked. A ticket whose step failed comes back in the next check.
    let marked = snapshot.unshipped.filter { shippedNow.contains($0.number) }
    record.record(build, tickets: marked.map { ShippingRecord.Ticket(number: $0.number, title: $0.title) })
    try store.save(record)
    return shippedNow
  }

  private func order(of workflow: String) -> Int {
    [config.releaseWorkflowName, config.releaseMacWorkflowName, config.prBuildWorkflowName]
      .firstIndex(of: workflow) ?? .max
  }

  /// - Returns: GitHub took the step.
  private func perform(_ action: ShippingAction) async -> Bool {
    do {
      switch action {
      case .comment(let text, let ticket): try await github.comment(text, on: ticket)
      case .markShipped(let ticket): try await github.setStatus(.shipped, ticket: ticket)
      case .closeEpic(let number): try await github.close(number)
      }
      print("Done: \(action)")
      return true
    } catch {
      print("Failed: \(action): \(error)")
      return false
    }
  }
}
