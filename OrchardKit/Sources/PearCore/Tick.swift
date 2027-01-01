import Foundation

/// One pass of pear: read the runs and GitHub, plan, then act. launchd starts it every
/// 5 minutes, and when a supervisor asks after its worker ended. It stops between two steps
/// without harm, because the next tick plans again.
public struct Tick: Sendable {
  var folder: PearFolder
  var config: PearConfig
  var runner: CommandRunner
  /// Gets pear-robot's token, or nothing in a dry run.
  var snapshot: @Sendable (_ token: String?) async throws -> Snapshot
  var startSupervisor: @Sendable (RunRecord) throws -> Void
  var freeSpace: @Sendable () throws -> Int
  /// The newest commit of pear's code when Brian built this program.
  var builtFrom: String?
  /// Brian can know that a usage limit ended early.
  var ignoresUsageLimit: Bool
  var now: @Sendable () -> Date
  /// The day of each history file begins at midnight in this time zone.
  var timeZone: TimeZone
  var print: @Sendable (String) -> Void

  public init(
    folder: PearFolder = PearFolder(),
    config: PearConfig = PearConfig(),
    runner: CommandRunner = .live,
    snapshot: @escaping @Sendable (_ token: String?) async throws -> Snapshot,
    startSupervisor: @escaping @Sendable (RunRecord) throws -> Void,
    freeSpace: @escaping @Sendable () throws -> Int,
    builtFrom: String?,
    ignoresUsageLimit: Bool = false,
    now: @escaping @Sendable () -> Date = { Date() },
    timeZone: TimeZone = .current,
    print: @escaping @Sendable (String) -> Void
  ) {
    self.folder = folder
    self.config = config
    self.runner = runner
    self.snapshot = snapshot
    self.startSupervisor = startSupervisor
    self.freeSpace = freeSpace
    self.builtFrom = builtFrom
    self.ignoresUsageLimit = ignoresUsageLimit
    self.now = now
    self.timeZone = timeZone
    self.print = print
  }

  /// - Parameter pear: The full path of this program, to start the supervisors with.
  public static func live(pear: URL, ignoresUsageLimit: Bool) -> Tick {
    let folder = PearFolder()
    // `make install-pear` writes this file next to the program.
    let stamp = pear.deletingLastPathComponent().appending(path: "pear.commit")
    let builtFrom = try? String(contentsOf: stamp, encoding: .utf8)
    return Tick(
      folder: folder,
      snapshot: { try await GitHubClient.live(token: $0).snapshot() },
      startSupervisor: { try Supervisor(folder: folder).start($0, pear: pear.path) },
      freeSpace: {
        // With the space that macOS frees when a program needs it, such as old snapshots.
        let values = try folder.home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let space = values.volumeAvailableCapacityForImportantUsage else {
          throw CocoaError(.fileReadUnknown)
        }
        return Int(space)
      },
      builtFrom: builtFrom?.trimmingCharacters(in: .whitespacesAndNewlines),
      ignoresUsageLimit: ignoresUsageLimit,
      // `print` keeps text in memory when the output is a file.
      print: { try? FileHandle.standardOutput.write(contentsOf: Data("\($0)\n".utf8)) }
    )
  }

  /// When pear cannot use the settings, the tick acts as in mode `stop`, then throws
  /// `PearSettings.Problem`, so that `pear tick` exits with an error.
  public func run(isDryRun: Bool = false) async throws {
    guard !isDryRun else {
      let settings = readSettings(showsEveryValue: true)
      for action in try await plan(token: nil, settings: settings).actions { print("Plan: \(action)") }
      _ = try settings.get()
      return
    }
    try FileManager.default.createDirectory(
      at: folder.tickLock.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    guard let lock = try RunLock(file: folder.tickLock) else {
      print("\(now().formatted(.iso8601)) Another tick runs, so this one stops.")
      return
    }
    defer { lock.unlock() }

    let settings = readSettings(showsEveryValue: false)
    let token = try await RobotToken.read(config: config, runner: runner)
    let plan = try await plan(token: token, settings: settings)
    var executor = Executor(tick: self, plan: plan, token: token)
    await executor.runAll()
    await retire(plan, token: token)
    await recordMetrics(plan, settings: settings, token: token)
    if (try? settings.get())?.mode == .run { await recordShippedBuilds(token: token) }
    writeStatus(plan.snapshot, settings: settings)
    await installPage(token: token)
    // Last, so that the stop and the salvage ran first.
    _ = try settings.get()
  }

  /// Reads the settings before anything else. When pear cannot use them, it prints the one line
  /// that names the problem.
  private func readSettings(showsEveryValue: Bool) -> Result<PearSettings, PearSettings.Problem> {
    let settings = PearSettings.read(file: folder.settings)
    switch settings {
    case .success:
      if showsEveryValue { print(PearSettings.line(settings)) }
    case .failure:
      print("\(now().formatted(.iso8601)) \(PearSettings.line(settings))")
    }
    return settings
  }

  /// Last, so that it shows the runs that this tick started and judged. The tickets and PRs are
  /// the ones that the plan read.
  private func writeStatus(_ snapshot: Snapshot, settings: Result<PearSettings, PearSettings.Problem>) {
    do {
      try StatusReport(folder: folder, config: config, timeZone: timeZone).write(
        snapshot: snapshot,
        settings: settings,
        now: now()
      )
    } catch {
      print("Failed: write the status: \(error)")
    }
  }

  private func installPage(token: String) async {
    let github = GitHubWriter(config: config, runner: runner, token: token)
    do {
      try await StatusPage(folder: folder, github: github).install()
    } catch {
      print("Failed: install the status page: \(error)")
    }
  }

  /// In every mode, because a ticket also waits and merges while pear pauses. Before the status
  /// file, so that the metrics show what this tick saw.
  private func recordMetrics(
    _ plan: Plan,
    settings: Result<PearSettings, PearSettings.Problem>,
    token: String
  ) async {
    do {
      try await MetricsCheck(
        folder: folder,
        config: config,
        runner: runner,
        token: token,
        now: now,
        print: print
      )
      .run(snapshot: plan.snapshot, records: plan.records, reviewer: (try? settings.get())?.prReviewer)
    } catch {
      print("Failed: record the metrics: \(error)")
    }
  }

  /// Before the status file, so that it shows what this check found.
  private func recordShippedBuilds(token: String) async {
    do {
      try await ShippingCheck(
        folder: folder,
        config: config,
        runner: runner,
        token: token,
        now: now,
        print: print
      )
      .run()
    } catch {
      print("Failed: record the shipped builds: \(error)")
    }
  }

  /// After the actions, so that it sees the runs that this tick started.
  private func retire(_ plan: Plan, token: String) async {
    let snapshot = plan.snapshot
    let open = Set(
      snapshot.tickets.map(\.number) + snapshot.untrustedTickets + snapshot.pullRequests.map(\.number)
    )
    // A session that nobody saw end can still work in its worktree, also in mode `pause`.
    let sessionRuns = Set(plan.questionSessions.filter { $0.isOpen && $0.isLive != false }.map(\.run))
    do {
      try await Retirement(folder: folder, config: config, runner: runner, token: token, print: print)
        .run(open: open, sessionRuns: sessionRuns)
    } catch {
      print("Failed: retire the merged worktrees: \(error)")
    }
  }

  // MARK: Plan

  struct Plan {
    var snapshot: Snapshot
    var records: [RunRecord]
    var actions: [Action]
    /// With whether each open one runs now.
    var questionSessions: [QuestionSession]
  }

  private func plan(token: String?, settings: Result<PearSettings, PearSettings.Problem>) async throws -> Plan
  {
    let settings = try? settings.get()
    let mode = settings?.mode ?? .stop
    // Only `run` starts workers, so only then do their limits count.
    let running = mode == .run ? settings : nil
    // Before the snapshot: a worker that ends between the two would look like a failure.
    let (records, savedRuns) = try await readRuns()
    var runs = savedRuns
    // Before the snapshot, and with the time that the clock of this Mac can be ahead of GitHub's.
    let readAt = now()
    let threadsReadAt = readAt.addingTimeInterval(-config.clockSkew)
    var snapshot = try await snapshot(token)
    snapshot.threadsReadAt = threadsReadAt
    snapshot.readAt = readAt
    // Only `run` reads the requests and the disk. In the other modes a failure there must not
    // keep the tick from stopping the workers and writing the status.
    var copilotRequests: [CopilotRequest] = []
    var prBuilds: [PRBuild] = []
    var space: Int?
    let questionSessions = try await readQuestionSessions(mode: mode, token: token)
    if let running {
      copilotRequests = try CopilotRequestStore(file: folder.copilotRequests).requests()
      prBuilds = try PRBuildStore(file: folder.prBuilds).builds()
      await readTestFlightBuilds(into: &prBuilds, open: Set(snapshot.pullRequests.map(\.number)))
      await readCopilotReviews(
        into: &snapshot,
        requests: copilotRequests,
        reviewer: running.prReviewer,
        token: token
      )
      await checkVerdicts(of: &runs, records: records, snapshot: snapshot, token: token)
      space = try freeSpace()
    }
    // The space that pear needs, when the disk has less.
    let neededSpace: Int? =
      if let running, let space, space < running.neededSpace { running.neededSpace } else { nil }
    let limitEnd = running == nil ? nil : usageLimitEnd(records)
    let reserve = running.flatMap { limitEnd == nil ? usedReserve(records, $0) : nil }
    let canStart = running != nil && neededSpace == nil && limitEnd == nil && reserve == nil
    let actions = Dispatcher.plan(
      snapshot: snapshot,
      runs: runs,
      copilotRequests: copilotRequests,
      prBuilds: prBuilds,
      questionSessions: questionSessions,
      now: now(),
      canStart: canStart,
      settings: settings,
      config: config
    )

    let counts = [
      "\(snapshot.tickets.count(where: \.isReady)) ready",
      "\(snapshot.tickets.count(where: \.isRunning)) running",
      "\(snapshot.pullRequests.count) PRs",
      "\(runs.count { $0.state == .live }) workers",
      "\(actions.count) actions",
    ]
    print("\(now().formatted(.iso8601)) Mode \(mode.rawValue): \(counts.joined(separator: ", "))")
    if let neededSpace, let space {
      let gigabyte = 1_000_000_000
      print(
        "pear starts nothing: the disk has \(space / gigabyte) GB free, and pear needs "
          + "\(neededSpace / gigabyte) GB."
      )
    }
    if let limitEnd {
      print(
        "pear starts nothing until \(limitEnd.formatted(.iso8601)), because the usage limit of Claude "
          + "stopped the last run. To start now, use --ignore-usage-limit."
      )
    }
    if let reserve, let running {
      let percent = Int((reserve.utilization * 100).rounded())
      print(
        "pear starts nothing until \(reserve.resetsAt.formatted(.iso8601)), because the \(reserve.name) "
          + "usage of Claude is at \(percent)%, and pear keeps \(running.usageReservePercent)% for you. "
          + "To start now, use --ignore-usage-limit."
      )
    }
    for line in snapshot.cancelledJobs(apartFrom: actions) { print(line) }
    if let newest = snapshot.newestPearCommit, newest != builtFrom {
      print("This pear is older than commit \(newest.prefix(7)) on main. Run `make install-pear`.")
    }
    return Plan(snapshot: snapshot, records: records, actions: actions, questionSessions: questionSessions)
  }

  /// The question sessions, with whether each open one runs now. In mode `run`, a file that pear
  /// cannot read stops the tick, because without it a question could get a second session. In the
  /// other modes the tick only stops sessions, so a failure there must not keep it from stopping
  /// the workers. A failed list of the sessions leaves each open one unknown, and its ticket waits.
  private func readQuestionSessions(mode: PearSettings.Mode, token: String?) async throws -> [QuestionSession]
  {
    var sessions: [QuestionSession]
    do {
      sessions = try QuestionSessionStore(file: folder.questionSessions).sessions()
    } catch {
      guard mode != .run else { throw error }
      print("Failed: read the question sessions: \(error)")
      return []
    }
    // A dry run asks `claude` nothing either.
    guard let token, sessions.contains(where: \.isOpen) else { return sessions }
    do {
      let ids = Set(sessions.filter(\.isOpen).compactMap(\.id))
      let liveness = try await QuestionSessionClient(
        folder: folder,
        config: config,
        runner: runner,
        token: token
      )
      .liveness(of: ids)
      for index in sessions.indices where sessions[index].isOpen {
        sessions[index].isLive = sessions[index].id.flatMap { liveness[$0] }
      }
    } catch {
      print("Failed: list the question sessions: \(error)")
    }
    return sessions
  }

  /// Adds Copilot's reviews to each PR out of draft that Copilot can review now: with the setting
  /// `copilot`, or after a request for its head commit. Other PRs cost no call.
  /// A PR whose reviews pear cannot read waits for the next tick. The tick goes on for the rest.
  private func readCopilotReviews(
    into snapshot: inout Snapshot,
    requests: [CopilotRequest],
    reviewer: PearSettings.Reviewer,
    token: String?
  ) async {
    for index in snapshot.pullRequests.indices {
      let pullRequest = snapshot.pullRequests[index]
      let isRequested = requests.contains {
        $0.pullRequest == pullRequest.number && $0.sha == pullRequest.headSHA
      }
      guard !pullRequest.isDraft, pullRequest.isFromWorker(config),
        reviewer == .copilot || isRequested
      else { continue }
      do {
        snapshot.pullRequests[index].copilotReviews = try await CopilotReview.read(
          pullRequest: pullRequest.number,
          config: config,
          runner: runner,
          token: token
        )
      } catch {
        snapshot.pullRequests[index].copilotReviews = nil
        print("Failed: read the Copilot reviews of PR #\(pullRequest.number): \(error)")
      }
    }
  }

  /// Checks the verdict of each critic run that ended and waits for its judgement, against the
  /// diff of the commit that the run got, while that commit is still the head of the PR. Other runs
  /// cost no call. A verdict whose diff pear cannot read stays unread, and its PR waits for the
  /// next tick.
  private func checkVerdicts(of runs: inout [Run], records: [RunRecord], snapshot: Snapshot, token: String?)
    async
  {
    for index in runs.indices where runs[index].state == .ended && runs[index].verdict != nil {
      let run = runs[index]
      guard let verdict = records.first(where: { $0.id == run.id })?.verdict, let sha = run.request.headSHA,
        snapshot.pullRequests.contains(where: { $0.number == run.request.pullRequest && $0.headSHA == sha })
      else { continue }
      do {
        let diff = try await CommitDiff.read(sha: sha, config: config, runner: runner, token: token)
        let problems = verdict.problems(in: diff)
        if problems.isEmpty {
          runs[index].verdict = .accepted(verdict)
        } else {
          runs[index].verdict = .rejected(problems: problems)
          print("The verdict of run \(run.id) does not count: \(problems.joined(separator: " "))")
        }
      } catch {
        print("Failed: read the diff of commit \(sha) for run \(run.id): \(error)")
      }
    }
  }

  /// Adds the built commit and the builds on TestFlight to each PR Build that pear has not
  /// commented on, of an open PR. Other builds cost no call. A build that pear cannot read waits
  /// for the next tick: without its commit, the tick does not read its builds either.
  private func readTestFlightBuilds(into builds: inout [PRBuild], open: Set<Int>) async {
    let xcodeCloud = XcodeCloud(config: config, runner: runner)
    for index in builds.indices {
      let build = builds[index]
      guard let run = build.run, !build.isCommented, open.contains(build.pullRequest) else { continue }
      do {
        builds[index].builtSHA = try await xcodeCloud.builtSHA(run: run)
      } catch {
        builds[index].builtSHAIsUnread = true
        print("Failed: read the commit of PR Build \(run) of PR #\(build.pullRequest): \(error)")
        continue
      }
      do {
        builds[index].testFlightBuilds = try await xcodeCloud.builds(run: run)
      } catch {
        print("Failed: read the TestFlight builds of PR Build \(run) of PR #\(build.pullRequest): \(error)")
      }
    }
  }

  /// Only the newest run counts. If it went on, an earlier limit is over.
  private func usageLimitEnd(_ records: [RunRecord]) -> Date? {
    guard
      !ignoresUsageLimit, let end = records.max(by: { $0.startedAt < $1.startedAt })?.usageLimitEndsAt,
      end > now()
    else { return nil }
    return end
  }

  /// The window that is too full for a new run, from the newest run that saw the use of the
  /// plan. When more than one is too full, the one that resets last.
  private func usedReserve(_ records: [RunRecord], _ settings: PearSettings) -> UsageWindow? {
    guard !ignoresUsageLimit else { return nil }
    let newest = records.filter { $0.usage != nil }
      .max { ($0.endedAt ?? $0.startedAt) < ($1.endedAt ?? $1.startedAt) }
    return newest?.usage?
      .filter { $0.utilization >= 1 - settings.usageReserve && $0.resetsAt > now() }
      .max { $0.resetsAt < $1.resetsAt }
  }

  private func readRuns() async throws -> ([RunRecord], [Run]) {
    let store = RunStore(folder: folder.runs)
    var records: [RunRecord] = []
    var runs: [Run] = []
    for (record, isLive) in try store.records() {
      let id = record.id
      let state: Run.State = isLive ? .live : record.outcome.map { .judged($0) } ?? .ended
      let showsLog = state == .ended || state == .judged(.unfinished)
      records.append(record)
      runs.append(
        Run(
          id: id,
          request: record.request,
          startedAt: record.startedAt,
          state: state,
          endedAt: record.endedAt,
          logTail: showsLog ? LogTail.text(of: folder.log(of: record), home: folder.home) : "",
          usedFallbackModel: record.usedFallbackModel,
          hitUsageLimit: record.usageLimitEndsAt != nil,
          lastActivity: isLive ? await lastActivity(of: record) : nil,
          stoppedAt: try store.loadStop(id: id)?.at,
          salvage: record.salvage,
          // `checkVerdicts` checks it in mode `run`.
          verdict: record.verdict == nil ? nil : .unread,
          reviewIsPosted: record.reviewPostedAt != nil
        )
      )
    }
    return (records, runs)
  }

  /// The newest log output or commit of a worker.
  private func lastActivity(of record: RunRecord) async -> Date? {
    let log = try? FileManager.default.attributesOfItem(atPath: folder.log(of: record).path)
    let output = log?[.modificationDate] as? Date
    let commit = await WorktreeManager(folder: folder, runner: runner)
      .lastCommit(in: URL(filePath: record.worktree))
    return [output, commit].compactMap(\.self).max()
  }
}

/// Does the actions of one plan.
private struct Executor {
  struct Problem: Error, CustomStringConvertible {
    var description: String
  }

  let tick: Tick
  let plan: Tick.Plan
  let github: GitHubWriter
  let token: String
  /// The issues and PRs with an action that failed, by `key(of:)`. Their later actions wait for
  /// the next tick.
  var failed: Set<String> = []
  /// The tickets that this plan claims.
  var claimed: Set<Int> = []

  init(tick: Tick, plan: Tick.Plan, token: String) {
    self.tick = tick
    self.plan = plan
    self.token = token
    github = GitHubWriter(config: tick.config, runner: tick.runner, token: token)
  }

  private var store: RunStore { RunStore(folder: tick.folder.runs) }

  mutating func runAll() async {
    await makeClones()
    if plan.actions.contains(where: { if case .start = $0 { true } else { false } }) {
      await fetch()
    }
    for action in plan.actions {
      let numbers = related(to: action)
      guard failed.isDisjoint(with: numbers) else {
        tick.print("Skipped: \(action)")
        continue
      }
      do {
        try await run(action)
        tick.print("Done: \(action)")
      } catch {
        failed.formUnion(numbers)
        tick.print("Failed: \(action): \(error)")
      }
    }
  }

  /// Makes the workers' clone and pear's mirror when they are missing, from GitHub. It changes
  /// nothing in the main clone.
  private func makeClones() async {
    let remote = "https://github.com/\(tick.config.owner)/\(tick.config.repo).git"
    do {
      if try await WorktreeManager(folder: tick.folder, runner: tick.runner).makeWorkersClone(from: remote) {
        tick.print("Done: make the workers' clone from \(remote)")
      }
    } catch {
      // Each worktree that needs the clone fails by itself, and says so.
      tick.print("Failed: make the workers' clone: \(error)")
    }
    do {
      if try await WorktreeManager(folder: tick.folder, runner: tick.runner).makeMirror(from: remote) {
        tick.print("Done: make pear's mirror from \(remote)")
      }
    } catch {
      // Each review and each decision that needs the mirror fails by itself, and says so.
      tick.print("Failed: make pear's mirror: \(error)")
    }
  }

  /// Gets the new commits of GitHub into the workers' clone, for the workers. It changes no
  /// branch and no file there. It goes through the worktree manager, which turns off what a
  /// worker can plant.
  private func fetch() async {
    do {
      let result = try await WorktreeManager(folder: tick.folder, runner: tick.runner)
        .run(["fetch", "--quiet", "origin"])
      if result.exitCode != 0 { throw Problem(description: result.message) }
    } catch {
      // A worktree that needs a missing commit fails by itself, and says so.
      tick.print("Failed: git fetch: \(error)")
    }
  }

  private mutating func run(_ action: Action) async throws {
    switch action {
    case .finishRun(let id, let outcome):
      let store = RunStore(folder: tick.folder.runs)
      var record = try store.load(id: id)
      record.outcome = outcome
      try store.save(record)
    case .start(let request):
      try await start(request)
    case .addLabel(let label, let number):
      try await github.addLabel(label, to: number)
      if label == Label.claimed { claimed.insert(number) }
    case .removeLabel(let label, let number):
      try await github.removeLabel(label, from: number)
    case .comment(let text, let number):
      try await github.comment(text, on: number)
    case .setStatus(let status, let ticket):
      try await github.setStatus(status, ticket: ticket)
    case .stopRun(let id, let reason):
      guard let session = try liveSession(of: id) else { return }
      // Before the signal: the next tick knows of the stop, also when this one ends here.
      try store.saveStop(RunStore.Stop(at: tick.now(), reason: reason), id: id)
      try await signal("TERM", session: session)
    case .killRun(let id):
      guard let session = try liveSession(of: id) else { return }
      try await signal("KILL", session: session)
    case .salvageRun(let id):
      try await salvage(id)
    case .requestCopilotReview(let number, let sha):
      try await requestCopilotReview(number, sha: sha)
    case .setPRReviewStatus(let state, _, let sha):
      try await github.setPRReviewStatus(
        state,
        sha: sha,
        description: GitHubWriter.copilotStatusDescription(state)
      )
    case .passOwnerApproval(_, let sha):
      try await github.setPRReviewStatus(
        .success,
        sha: sha,
        description: GitHubWriter.ownerApprovalDescription
      )
    case .publishVerdict(let verdict, let id, let number, let sha):
      try await publish(verdict, run: id, pullRequest: number, sha: sha)
    case .explainCopilotFallback(let text, let number, let sha):
      try await github.comment(text, on: number)
      try copilotRequests.add(
        CopilotRequestEvent(pullRequest: number, sha: sha, at: tick.now(), event: .explained)
      )
    case .turnOnAutoMerge(let number, let sha):
      try await github.turnOnAutoMerge(pullRequest: number, sha: sha)
    case .restartCIJobs(let number, let sha, let run, let jobs):
      // The record is only for the history, so it has the restarts that GitHub took.
      try await github.rerunFailedJobs(run: run)
      try CIRestartStore(file: tick.folder.ciRestarts).add(
        CIRestart(pullRequest: number, sha: sha, run: run, jobs: jobs, at: tick.now())
      )
    case .startPRBuild(let number, let sha):
      try await startPRBuild(number, sha: sha)
    case .commentOnPRBuild(let text, let number, let sha, let builtSHA):
      try await github.comment(text, on: number)
      try prBuilds.add(
        PRBuildEvent(pullRequest: number, sha: sha, at: tick.now(), event: .commented, builtSHA: builtSHA)
      )
    case .addIdeaLabel(let label, let number):
      try await github.addLabel(label, to: number, repo: tick.config.inboxRepo)
    case .removeIdeaLabel(let label, let number):
      try await github.removeLabel(label, from: number, repo: tick.config.inboxRepo)
    case .commentOnIdea(let text, let number):
      try await github.comment(text, on: number, repo: tick.config.inboxRepo)
    case .openQuestionSession(let request):
      try await openQuestionSession(request)
    case .mentionBrian(let run, let ticket):
      try await mentionBrian(run: run, ticket: ticket)
    case .noteQuestionAnswered(let run, let ticket, let pullRequest):
      try questionSessions.add(
        QuestionSessionEvent(
          run: run,
          ticket: ticket,
          at: tick.now(),
          event: .answered,
          pullRequest: pullRequest
        )
      )
    case .endQuestionSession(let run, let ticket, let end):
      if end != .ended {
        guard let id = try questionSessions.sessions().last(where: { $0.run == run })?.id else {
          throw Problem(description: "No question session of run \(run) opened.")
        }
        try await questionSessionClient.stop(id)
      }
      try questionSessions.add(
        QuestionSessionEvent(run: run, ticket: ticket, at: tick.now(), event: .ended, end: end)
      )
    }
  }

  private var questionSessions: QuestionSessionStore {
    QuestionSessionStore(file: tick.folder.questionSessions)
  }

  private var questionSessionClient: QuestionSessionClient {
    QuestionSessionClient(folder: tick.folder, config: tick.config, runner: tick.runner, token: token)
  }

  /// The request is on the record before `claude` starts, so a question never gets two sessions,
  /// also when pear stops before `claude` answers. When no session opens, Brian gets the question
  /// on GitHub, and the tick still says why.
  private func openQuestionSession(_ request: QuestionSessionRequest) async throws {
    let run = request.run
    let ticket = request.request.ticket
    guard let record = plan.records.first(where: { $0.id == run }) else {
      throw Problem(description: "Run \(run) has no record.")
    }
    try questionSessions.add(
      QuestionSessionEvent(run: run, ticket: ticket, at: tick.now(), event: .requested)
    )
    let id: String
    do {
      id = try await questionSessionClient.open(request, worktree: record.worktree)
    } catch {
      try questionSessions.add(
        QuestionSessionEvent(run: run, ticket: ticket, at: tick.now(), event: .failed, reason: "\(error)")
      )
      try await mentionBrian(run: run, ticket: ticket)
      throw error
    }
    try questionSessions.add(
      QuestionSessionEvent(run: run, ticket: ticket, at: tick.now(), event: .opened, session: id)
    )
  }

  private func mentionBrian(run: String, ticket: Int) async throws {
    try await github.comment(QuestionSession.mention(config: tick.config), on: ticket)
    try questionSessions.add(
      QuestionSessionEvent(run: run, ticket: ticket, at: tick.now(), event: .mentioned)
    )
  }

  private var copilotRequests: CopilotRequestStore { CopilotRequestStore(file: tick.folder.copilotRequests) }

  private var prBuilds: PRBuildStore { PRBuildStore(file: tick.folder.prBuilds) }

  /// A PR that Xcode Cloud does not know yet gets no record, so the next tick tries again.
  private func startPRBuild(_ number: Int, sha: String) async throws {
    let xcodeCloud = XcodeCloud(config: tick.config, runner: tick.runner)
    guard let pullRequestID = try await xcodeCloud.pullRequestID(number: number) else {
      throw Problem(description: "Xcode Cloud does not know PR #\(number) yet.")
    }
    try await PRBuildEvent.recordStart(
      pullRequest: number,
      sha: sha,
      now: tick.now,
      add: prBuilds.add,
      start: { try await xcodeCloud.startBuild(pullRequestID: pullRequestID) }
    )
  }

  /// The record says when the review went out, so a later tick does not post it a second time
  /// when the status failed. The status comes last, so that the shepherd finds every finding.
  private func publish(_ verdict: CriticVerdict, run id: String, pullRequest number: Int, sha: String)
    async throws
  {
    var record = try store.load(id: id)
    if record.reviewPostedAt == nil {
      try await github.postReview(verdict, pullRequest: number, sha: sha)
      record.reviewPostedAt = tick.now()
      try store.save(record)
    }
    let state: CheckState = verdict.state == .success ? .success : .failure
    try await github.setPRReviewStatus(state, sha: sha, description: verdict.statusDescription)
  }

  /// The request is on the record before it goes out, so the wait for the review starts there.
  /// A refusal is on the record too: the next tick starts the critic.
  private func requestCopilotReview(_ number: Int, sha: String) async throws {
    try copilotRequests.add(CopilotRequestEvent(pullRequest: number, sha: sha, at: tick.now(), event: .sent))
    switch try await github.requestCopilotReview(pullRequest: number) {
    case .accepted:
      try copilotRequests.add(
        CopilotRequestEvent(pullRequest: number, sha: sha, at: tick.now(), event: .accepted)
      )
    case .refused(let reason):
      try copilotRequests.add(
        CopilotRequestEvent(pullRequest: number, sha: sha, at: tick.now(), event: .refused, reason: reason)
      )
      throw Problem(description: "\(reason). The critic reviews the commit.")
    }
  }

  /// The session of a run that pear can stop, or nothing when the run ended.
  ///
  /// The lock of the run proves that the supervisor still lives. After its end, another
  /// program can get its process id, and then the signal would go to that program.
  private func liveSession(of id: String) throws -> Int32? {
    let record = try store.load(id: id)
    guard let session = record.session else {
      // Checked before the stop is saved: a run that pear cannot signal is never stopped.
      throw Problem(description: "Run \(id) has no session of its own, so pear cannot stop it.")
    }
    return try store.isLive(id: id) ? session : nil
  }

  /// Sends a signal to every process in the process group of a live run. The supervisor
  /// ignores SIGTERM, so that it can write down the end of `claude`.
  ///
  /// `pkill` on macOS has no option for a session. The supervisor leads its session, so the
  /// id of its session is also the id of its process group, and `claude` stays in that group.
  private func signal(_ name: String, session: Int32) async throws {
    let result = try await tick.runner.run(Command("pkill", Tick.signalArguments(name, session: session)))
    // 1 means that no process was left.
    guard [0, 1].contains(result.exitCode) else { throw Problem(description: result.message) }
  }

  /// A failure is final: the record says so, and the next plan makes the ticket stuck.
  private func salvage(_ id: String) async throws {
    var record = try store.load(id: id)
    guard try !store.isLive(id: id) else { throw Problem(description: "Run \(id) still runs.") }
    let manager = WorktreeManager(folder: tick.folder, runner: tick.runner)
    do {
      record.salvage = try await manager.salvage(
        URL(filePath: record.worktree),
        ticket: record.request.ticket,
        run: id,
        at: tick.now(),
        token: token
      )
      try store.save(record)
    } catch {
      var pushedTo: String?
      if case WorktreeManager.Problem.notMoved(_, let branch, _) = error { pushedTo = branch }
      record.salvage = Salvage(at: tick.now(), branch: pushedTo, failed: true)
      try store.save(record)
      throw error
    }
  }

  /// The order is important. After a stop between two steps, the next tick sees a claim
  /// with no run, and starts it again.
  private func start(_ request: WorkerRequest) async throws {
    guard request.role.worksOnTickets else {
      try await startEarly(request)
      return
    }
    guard let ticket = plan.snapshot.tickets.first(where: { $0.number == request.ticket }) else {
      throw Problem(description: "#\(request.ticket) is not in the snapshot.")
    }
    let pullRequest = plan.snapshot.pullRequests.first { $0.number == request.pullRequest }
    let startedAt = tick.now()
    let time = startedAt.formatted(Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted))
    let id = "\(request.ticket)-\(request.role.rawValue)-\(time)"
    let branch = pullRequest?.headBranch ?? branch(of: ticket)
    let store = RunStore(folder: tick.folder.runs)
    // Two ticks in one second get the same id. The retry limits need every record.
    guard try !store.ids().contains(id) else { throw Problem(description: "The run \(id) exists.") }

    if needsLease(ticket) {
      let lease = Lease(
        run: id,
        worker: request.worker,
        role: request.role,
        branch: branch,
        startedAt: startedAt
      )
      try await github.comment(try lease.comment, on: ticket.number)
    }
    var prompt = request.prompt
    if request.role == .shepherd {
      do {
        if let log = try await saveFailedLog(ticket, pullRequest) {
          prompt += " The log of the failed CI jobs is in \(log.path)."
        }
      } catch {
        // GitHub can have no log for a job. The shepherd can still start that job again.
        tick.print("Failed: save the CI log of #\(ticket.number): \(error)")
      }
    }
    prompt += retryNote(for: request)
    let manager = WorktreeManager(folder: tick.folder, runner: tick.runner)
    let worktree = try await manager.prepare(request, branch: branch)
    if let pullRequest, [.implementer, .shepherd].contains(request.role) {
      prompt += try await update(worktree, request.role, pullRequest, manager)
    }
    let record = RunRecord(
      id: id,
      request: request,
      branch: branch,
      worktree: worktree.path,
      prompt: prompt,
      isHighRisk: ticket.risk == .high || ticket.labels.contains("risk:high"),
      startedAt: startedAt
    )
    try store.save(record)
    try tick.startSupervisor(record)
  }

  /// Brings the worktree to the head of the PR, and merges `main` into it when the PR has a
  /// conflict. When pear cannot do it, an implementer starts as it is: the worktree can have its
  /// own unfinished work. A shepherd works on what GitHub has, so it does not start on a conflict.
  /// - Returns: What the worker still has to do, for the end of its prompt.
  private func update(
    _ worktree: URL,
    _ role: Role,
    _ pullRequest: PullRequest,
    _ manager: WorktreeManager
  ) async throws -> String {
    do {
      try await manager.fastForward(worktree, to: pullRequest.headSHA)
    } catch {
      tick.print("Failed: bring the worktree to the head of PR #\(pullRequest.number): \(error)")
    }
    guard pullRequest.mergeability == .conflicting else { return "" }
    do {
      return try await mergeMain(into: worktree, manager)
    } catch {
      guard role == .implementer else { throw error }
      tick.print("Failed: merge main for PR #\(pullRequest.number): \(error)")
      return ""
    }
  }

  /// Merges the commit of `main` from the snapshot into the worktree, because the sandbox of the
  /// worker stops a merge that changes a protected file.
  /// - Returns: What the worker still has to do, for the end of its prompt.
  private func mergeMain(into worktree: URL, _ manager: WorktreeManager) async throws -> String {
    guard let main = plan.snapshot.mainCommit else {
      throw Problem(description: "GitHub named no commit of main, so pear cannot merge it.")
    }
    let merged = "pear merged main (\(main.prefix(7))) into the worktree"
    switch try await manager.mergeMain(main, into: worktree) {
    case .conflicts:
      return " \(merged), and left the conflicts in the files. Resolve them and commit the merge, "
        + "then push it after the early review. Do not merge main again."
    case .merged:
      return " \(merged) and committed it. Push it after make verify. Do not merge main again."
    case .upToDate:
      return ""
    }
  }

  /// Starts the shaper, the planner or the designer. They make their own branches, so the
  /// worktree starts at `main`, and nothing claims an issue: the records on this Mac say what runs.
  private func startEarly(_ request: WorkerRequest) async throws {
    let startedAt = tick.now()
    let time = startedAt.formatted(Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted))
    let id = "\(request.subjectName)-\(request.role.rawValue)-\(time)"
    let store = RunStore(folder: tick.folder.runs)
    guard try !store.ids().contains(id) else { throw Problem(description: "The run \(id) exists.") }
    let branch = "main"
    let worktree = try await WorktreeManager(folder: tick.folder, runner: tick.runner)
      .prepare(request, branch: branch)
    var prompt = request.prompt
    // A planner runs again on a merge only when no earlier run left the sign, so each earlier
    // run can have done a part of the work.
    if request.role == .planner, plan.records.contains(where: { $0.request.isSameSubject(as: request) }) {
      prompt += PlannerSign.retry
    }
    let record = RunRecord(
      id: id,
      request: request,
      branch: branch,
      worktree: worktree.path,
      prompt: prompt,
      isHighRisk: false,
      startedAt: startedAt
    )
    try store.save(record)
    try tick.startSupervisor(record)
  }

  /// The records of the work on tickets. The number of another record is not a ticket.
  private var ticketRecords: [RunRecord] { plan.records.filter(\.request.role.worksOnTickets) }

  /// A stop after the label leaves a claim with no comment. The next tick adds it.
  private func needsLease(_ ticket: Ticket) -> Bool {
    claimed.contains(ticket.number)
      || !ticketRecords.contains { $0.request.ticket == ticket.number }
        && !ticket.comments.contains {
          $0.author == tick.config.robotLogin && $0.body.contains(Lease.marker)
        }
  }

  /// Brian can change the title of a ticket after the first run.
  private func branch(of ticket: Ticket) -> String {
    ticketRecords.filter { $0.request.ticket == ticket.number }
      .max { $0.startedAt < $1.startedAt }?.branch
      ?? WorktreeManager.branch(ticket: ticket.number, title: ticket.title)
  }

  private func saveFailedLog(_ ticket: Ticket, _ pullRequest: PullRequest?) async throws -> URL? {
    guard
      let pullRequest, [pullRequest.checks["lint"], pullRequest.checks["test"]].contains(.failure),
      let log = try await github.failedLog(sha: pullRequest.headSHA)
    else { return nil }
    let file = tick.folder.ciLog(ticket: ticket.number, sha: pullRequest.headSHA)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try log.write(to: file, options: .atomic)
    return file
  }

  /// Tells the worker why the newest earlier run of the same work did not do its job, and where its
  /// work and the end of its log are. Nothing when there was no such run, or when pear did not stop
  /// it and it did not end unfinished. A stopped run gets the note whatever its outcome, because
  /// its salvage branch can hold work that is nowhere else.
  /// The implementer and the shepherd do the same work: either can go on from the other.
  ///
  /// It reads the record and the stop again, because this plan can have judged and salvaged that
  /// run. A failure here costs only the note, not the start.
  private func retryNote(for request: WorkerRequest) -> String {
    let sameWork = ticketRecords.filter {
      $0.request.ticket == request.ticket
        && ($0.request.role == request.role || $0.request.role.makesWork && request.role.makesWork)
    }
    guard let last = sameWork.max(by: { $0.startedAt < $1.startedAt }) else { return "" }
    do {
      let record = try store.load(id: last.id)
      let stop = try store.loadStop(id: last.id)
      guard stop != nil || record.outcome == .unfinished else { return "" }
      return RetryNote.text(
        stop: stop?.reason,
        salvageBranch: record.salvage?.branch,
        log: try saveRetryLog(of: record)
      )
    } catch {
      tick.print("Failed: tell the retry of #\(request.ticket) about run \(last.id): \(error)")
      return ""
    }
  }

  /// Writes the readable end of the log of a run where the next worker can read it. Only what the
  /// worker said and the names of its tools, with no private parts. Nothing when the run has no log.
  private func saveRetryLog(of record: RunRecord) throws -> URL? {
    guard let lines = LogTail.lines(of: tick.folder.log(of: record)) else { return nil }
    let file = tick.folder.retryLog(of: record)
    try Data(LogTail.page(of: lines, home: tick.folder.home).utf8).write(to: file, options: .atomic)
    return file
  }

  /// The issues and PRs of the action, with each PR of a ticket and each ticket of a PR. An idea
  /// is in another repo, so its key is apart from the numbers of this repo.
  private func related(to action: Action) -> Set<String> {
    var numbers: Set<Int>
    switch action {
    case .finishRun(let id, _), .stopRun(let id, _), .killRun(let id), .salvageRun(let id):
      guard let request = plan.records.first(where: { $0.id == id })?.request else { return [] }
      if request.role == .shaper { return [Self.ideaKey(request.ticket)] }
      numbers = Set([request.ticket, request.pullRequest].compactMap(\.self))
    case .start(let request):
      if request.role == .shaper { return [Self.ideaKey(request.ticket)] }
      numbers = Set([request.ticket, request.pullRequest].compactMap(\.self))
    case .addLabel(_, let number), .removeLabel(_, let number), .comment(_, let number),
      .setStatus(_, let number), .requestCopilotReview(let number, _), .setPRReviewStatus(_, let number, _),
      .passOwnerApproval(let number, _), .publishVerdict(_, _, let number, _),
      .explainCopilotFallback(_, let number, _), .turnOnAutoMerge(let number, _),
      .restartCIJobs(let number, _, _, _), .startPRBuild(let number, _),
      .commentOnPRBuild(_, let number, _, _), .mentionBrian(_, let number),
      .noteQuestionAnswered(_, let number, _),
      .endQuestionSession(_, let number, _):
      numbers = [number]
    case .openQuestionSession(let request):
      numbers = Set([request.request.ticket, request.request.pullRequest].compactMap(\.self))
    case .addIdeaLabel(_, let number), .removeIdeaLabel(_, let number), .commentOnIdea(_, let number):
      return [Self.ideaKey(number)]
    }
    for pullRequest in plan.snapshot.pullRequests where pullRequest.isFromWorker(tick.config) {
      let group = Set(pullRequest.closingIssues + [pullRequest.number])
      if !group.isDisjoint(with: numbers) { numbers.formUnion(group) }
    }
    return Set(numbers.map { "#\($0)" })
  }

  private static func ideaKey(_ number: Int) -> String { "idea #\(number)" }
}

/// Says on GitHub which worker has a ticket. The second line is for programs.
struct Lease: Encodable {
  static let marker = "<!-- pear:lease"

  /// For a claim of a ticket with a PR. No worker has it yet.
  static func claimComment(pullRequest: Int) -> String {
    """
    pear claimed this ticket again. The state of PR #\(pullRequest) decides the next worker.

    \(claimMarker(pullRequest: pullRequest)) -->
    """
  }

  /// What the claim lease of a PR holds.
  static func claimMarker(pullRequest: Int) -> String {
    "\(marker) {\"pullRequest\":\(pullRequest)}"
  }

  var run: String
  var worker: String
  var role: Role
  var branch: String
  var startedAt: Date

  var comment: String {
    get throws {
      let encoder = JSONEncoder()
      encoder.dateEncodingStrategy = .iso8601
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      let json = String(decoding: try encoder.encode(self), as: UTF8.self)
      return """
        pear gave this ticket to the \(role.rawValue) \(worker), on the branch `\(branch)`.

        \(Self.marker) \(json) -->
        """
    }
  }
}

extension Tick {
  /// The arguments of `pkill` that send a signal to the process group of a run.
  static func signalArguments(_ name: String, session: Int32) -> [String] {
    ["-\(name)", "-g", "\(session)"]
  }
}
