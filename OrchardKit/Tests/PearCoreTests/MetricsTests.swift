import Foundation
import Synchronization
import Testing

@testable import PearCore

@Suite struct MetricsTests {
  private let home = URL(filePath: "/Users/someone")
  private let lease = Ticket.Comment(
    author: "pear-robot",
    createdAt: minute(0),
    body: "pear gave this ticket to the implementer 1.\n\n<!-- pear:lease {\"run\":\"1-implementer\"} -->"
  )

  private func update(
    _ tickets: [TrackedTicket],
    _ ticket: Ticket,
    _ pullRequests: [PullRequest],
    at date: Date,
    reviewer: (Int, String) -> PearSettings.Reviewer? = { _, _ in .claude }
  ) -> [TrackedTicket] {
    TrackedTicket.update(
      tickets,
      snapshot: Snapshot(tickets: [ticket], pullRequests: pullRequests, truncated: []),
      reviewer: reviewer,
      now: date,
      config: PearConfig()
    )
  }

  private func metrics(
    tickets: [TrackedTicket] = [],
    ciRuns: [CIRunTimes] = [],
    history: [HistoryEntry] = []
  ) -> MetricsFile {
    MetricsFile(
      tickets: tickets,
      ciRuns: ciRuns,
      history: history,
      since: minute(0),
      generatedAt: minute(10_000),
      config: PearConfig(),
      home: home
    )
  }

  private func entry(
    _ run: String,
    role: Role = .implementer,
    ticket: Int = 1,
    minutes: Int,
    model: String?
  ) -> HistoryEntry {
    HistoryEntry(
      run: run,
      role: role,
      worker: "1",
      ticket: ticket,
      pullRequest: nil,
      startedAt: minute(100),
      endedAt: minute(100 + minutes),
      outcome: .finished,
      model: model,
      stopped: nil,
      cost: nil,
      requestedModel: "opus",
      effort: "medium",
      usedFallbackModel: false
    )
  }

  // MARK: Time to merge

  @Test func aTicketThatWaitedForTheOwner() {
    let ticket = claimedTicket(1) { $0.comments = [lease] }

    var tickets = update([], ticket, [pullRequest()], at: minute(10))
    tickets = update(tickets, ticket, [pullRequest { $0.labels = ["needs:brian"] }], at: minute(20))
    tickets = update(tickets, ticket, [pullRequest()], at: minute(50))
    tickets = update(tickets, ticket, [reviewedPullRequest { $0.autoMergeIsOn = true }], at: minute(60))
    tickets[0].merged(at: minute(75))

    #expect(
      tickets == [
        TrackedTicket(
          ticket: 1,
          title: "A ticket",
          claimedAt: minute(0),
          pullRequest: 100,
          mergedAt: minute(75),
          ownerWaitSeconds: 45 * 60,
          seenAt: minute(60),
          waitsForOwner: false
        )
      ]
    )
    let row = metrics(tickets: tickets, history: [entry("a", minutes: 30, model: "claude-opus-5-5")]).tickets
    #expect(
      row == [
        MetricsFile.TicketRow(
          ticket: 1,
          title: "A ticket",
          url: "https://github.com/brianpartridge/orchard/issues/1",
          pullRequest: 100,
          claimedAt: minute(0),
          mergedAt: minute(75),
          seconds: 75 * 60,
          ownerWaitSeconds: 45 * 60,
          reviewRounds: 0,
          reviewers: [:],
          model: "claude-opus-5-5"
        )
      ]
    )
  }

  @Test func aStuckTicketWaitsForTheOwnerAndAReadyOneIsNotFollowed() {
    let stuck = claimedTicket(1) { $0.labels.insert("pear:stuck") }

    var tickets = update([], stuck, [], at: minute(10))
    tickets = update(tickets, stuck, [], at: minute(40))
    let ready = update([], readyTicket(2), [], at: minute(10))

    #expect(tickets.map(\.ownerWaitSeconds) == [30 * 60])
    // No lease on GitHub, so the claim counts from the tick that saw it.
    #expect(tickets.map(\.claimedAt) == [minute(10)])
    #expect(ready.isEmpty)
  }

  @Test func aTicketWithoutAMergeIsNotInTheMetrics() {
    let tickets = update([], claimedTicket(1), [pullRequest()], at: minute(10))

    #expect(metrics(tickets: tickets).tickets.isEmpty)
    #expect(!metrics(tickets: tickets).summaries.contains { $0.metric == .timeToMerge })
  }

  @Test func readsTheMergeOfAPullRequest() throws {
    let merged = Data(
      #"{"number":100,"state":"closed","merged_at":"2026-12-27T10:00:00Z","head":{"sha":"bbb"}}"#.utf8
    )
    let closed = Data(#"{"number":100,"state":"closed","merged_at":null,"head":{"sha":"bbb"}}"#.utf8)
    let open = Data(#"{"number":100,"state":"open","merged_at":null,"head":{"sha":"bbb"}}"#.utf8)

    #expect(
      try MetricsCheck.state(of: merged) == .merged(Date(timeIntervalSince1970: 1_798_365_600), sha: "bbb")
    )
    #expect(try MetricsCheck.state(of: closed) == .closed)
    #expect(try MetricsCheck.state(of: open) == .open)
  }

  // MARK: Review rounds

  @Test func aPullRequestWithThreeReviewRounds() {
    let records = [
      RunRecord(
        id: "1-critic-a",
        request: request(.critic, "review", sha: "a"),
        branch: "pear/1-a-ticket",
        worktree: "/review-100",
        prompt: "Review.",
        isHighRisk: false,
        startedAt: minute(1)
      )
    ]
    let reviewer = MetricsCheck.reviewer(
      records: records,
      copilotRequests: [copilotRequest { $0.sha = "b" }],
      setting: .copilot
    )
    let reviewed = pullRequest {
      $0.history = [
        PullRequest.CommitResult(sha: "a", prReview: status(.failure, at: minute(10))),
        PullRequest.CommitResult(sha: "b", prReview: status(.failure, at: minute(20))),
        PullRequest.CommitResult(sha: "c", prReview: status(.success, at: minute(30))),
        PullRequest.CommitResult(sha: "d", prReview: status(.pending, at: minute(40))),
      ]
    }

    let tickets = update([], claimedTicket(1), [reviewed], at: minute(50), reviewer: reviewer)

    #expect(
      tickets.first?.reviewRounds == [
        ReviewRound(pullRequest: 100, sha: "a", reviewer: .claude, state: .failure, at: minute(10)),
        ReviewRound(pullRequest: 100, sha: "b", reviewer: .copilot, state: .failure, at: minute(20)),
        ReviewRound(pullRequest: 100, sha: "c", reviewer: .copilot, state: .success, at: minute(30)),
      ]
    )
    var merged = tickets
    merged[0].merged(at: minute(60))
    let row = metrics(tickets: merged).tickets.first
    #expect(row?.reviewRounds == 3)
    #expect(row?.reviewers == ["claude": 1, "copilot": 2])
  }

  @Test func aLaterResultKeepsTheRoundAndItsReviewer() {
    func reviewed(_ state: CheckState) -> PullRequest {
      pullRequest {
        $0.history = [PullRequest.CommitResult(sha: "a", prReview: status(state, at: minute(10)))]
      }
    }

    var tickets = update([], claimedTicket(1), [reviewed(.failure)], at: minute(20)) { _, _ in .copilot }
    tickets = update(tickets, claimedTicket(1), [reviewed(.success)], at: minute(30)) { _, _ in .claude }

    #expect(
      tickets.first?.reviewRounds == [
        ReviewRound(pullRequest: 100, sha: "a", reviewer: .copilot, state: .success, at: minute(10))
      ]
    )
  }

  // MARK: CI

  @Test func aCIRunWithALongWaitForARunner() throws {
    let times = try CIRunTimes.read(
      jobs: Data(contentsOf: fixture("ci-run-jobs")),
      pullRequest: 100,
      sha: "aaa",
      run: 20_000_000_001,
      snapshotStart: nil
    )

    #expect(times.attempt == 1)
    #expect(times.jobs.map(\.runnerWaitSeconds) == [5, 2 * 3600])
    #expect(times.runnerWaitSeconds == 2 * 3600)
    #expect(times.buildSeconds == 180 + 150)
    #expect(times.testSeconds == 60)

    let file = metrics(ciRuns: [times], history: [entry("a", minutes: 30, model: "claude-opus-5-5")])
    #expect(
      file.ciRuns == [
        MetricsFile.CIRunRow(
          pullRequest: 100,
          run: 20_000_000_001,
          attempt: 1,
          url: "https://github.com/brianpartridge/orchard/actions/runs/20000000001",
          completedAt: Date(timeIntervalSince1970: 1_798_373_280),
          runnerWaitSeconds: 7200,
          buildSeconds: 330,
          testSeconds: 60,
          // No ticket of PR #100 is known.
          model: "unknown"
        )
      ]
    )
    #expect(
      file.summaries.filter { $0.model == nil && [.runnerWait, .buildTime, .testTime].contains($0.metric) }
        == [
          MetricsFile.Summary(metric: .runnerWait, model: nil, count: 1, median: 7200, slowest: 7200),
          MetricsFile.Summary(metric: .buildTime, model: nil, count: 1, median: 330, slowest: 330),
          MetricsFile.Summary(metric: .testTime, model: nil, count: 1, median: 60, slowest: 60),
        ]
    )
  }

  @Test func aJobThatNoRunnerStartedHasNoWait() throws {
    let cancelled = Data(
      #"""
      {"total_count":1,"jobs":[{"name":"test","run_attempt":1,"conclusion":"cancelled",
      "created_at":"2026-12-27T10:00:00Z","started_at":"2026-12-27T10:00:00Z",
      "completed_at":"2026-12-28T10:00:00Z","steps":[]}]}
      """#.utf8
    )

    let times = try CIRunTimes.read(jobs: cancelled, pullRequest: 100, sha: "aaa", run: 7, snapshotStart: nil)

    #expect(times.runnerWaitSeconds == nil)
    #expect(times.buildSeconds == nil)
    #expect(times.testSeconds == nil)
  }

  @Test func aRunIsReadOnceForEachStart() throws {
    let times = try CIRunTimes.read(
      jobs: Data(contentsOf: fixture("ci-run-jobs")),
      pullRequest: 100,
      sha: "aaa",
      run: 1,
      snapshotStart: minute(5)
    )

    #expect(CIRunTimes.isRead(run: 1, start: minute(5), in: [times]))
    // GitHub's start of the job.
    #expect(CIRunTimes.isRead(run: 1, start: Date(timeIntervalSince1970: 1_798_372_800), in: [times]))
    #expect(CIRunTimes.isRead(run: 1, start: nil, in: [times]))
    // A new attempt starts later.
    #expect(!CIRunTimes.isRead(run: 1, start: Date(timeIntervalSince1970: 1_798_380_000), in: [times]))
    #expect(!CIRunTimes.isRead(run: 2, start: nil, in: [times]))
  }

  // MARK: Models

  @Test func runsWithTwoModels() {
    let file = metrics(history: [
      entry("a", minutes: 10, model: "claude-opus-5-5"),
      entry("b", minutes: 30, model: "claude-opus-5-5"),
      entry("c", role: .shaper, minutes: 60, model: "claude-fable-1"),
    ])

    #expect(
      file.summaries.filter { $0.metric == .runTime } == [
        MetricsFile.Summary(metric: .runTime, model: nil, count: 3, median: 1800, slowest: 3600),
        MetricsFile.Summary(metric: .runTime, model: "claude-fable-1", count: 1, median: 3600, slowest: 3600),
        MetricsFile.Summary(
          metric: .runTime,
          model: "claude-opus-5-5",
          count: 2,
          median: 1200,
          slowest: 1800
        ),
      ]
    )
    #expect(file.runs.map(\.model) == ["claude-opus-5-5", "claude-opus-5-5", "claude-fable-1"])
    #expect(file.runs.map(\.effort) == ["medium", "medium", "medium"])
  }

  @Test func theTicketsOfEachModel() {
    var first = TrackedTicket(ticket: 1, title: "One", claimedAt: minute(0), seenAt: minute(0))
    first.merged(at: minute(60))
    var second = TrackedTicket(ticket: 2, title: "Two", claimedAt: minute(0), seenAt: minute(0))
    second.merged(at: minute(120))

    let file = metrics(
      tickets: [first, second],
      history: [
        entry("a", ticket: 1, minutes: 10, model: "claude-opus-5-5"),
        entry("b", ticket: 2, minutes: 10, model: "claude-fable-1"),
      ]
    )

    #expect(
      file.summaries.filter { $0.metric == .timeToMerge } == [
        MetricsFile.Summary(metric: .timeToMerge, model: nil, count: 2, median: 5400, slowest: 7200),
        MetricsFile.Summary(
          metric: .timeToMerge,
          model: "claude-fable-1",
          count: 1,
          median: 7200,
          slowest: 7200
        ),
        MetricsFile.Summary(
          metric: .timeToMerge,
          model: "claude-opus-5-5",
          count: 1,
          median: 3600,
          slowest: 3600
        ),
      ]
    )
    #expect(file.tickets.map(\.ticket) == [2, 1])
  }

  @Test func aHistoryLineWithoutAModelShowsUnknown() throws {
    let line = Data(
      #"""
      {"durationSeconds":600,"endedAt":"1970-01-01T02:00:00Z","outcome":"finished","role":"critic",\#
      "run":"a","startedAt":"1970-01-01T01:50:00Z","ticket":19,"worker":"review"}
      """#.utf8
    )
    let old = try RunHistory.decoder.decode(HistoryEntry.self, from: line)

    let file = metrics(history: [old])

    #expect(
      file.runs == [
        MetricsFile.RunRow(
          run: "a",
          role: .critic,
          ticket: 19,
          pullRequest: nil,
          startedAt: minute(110),
          endedAt: minute(120),
          durationSeconds: 600,
          model: "unknown",
          requestedModel: nil,
          effort: nil,
          usedFallbackModel: nil
        )
      ]
    )
    #expect(
      file.summaries
        == [MetricsFile.Summary(metric: .runTime, model: "unknown", count: 1, median: 600, slowest: 600)]
        .withEveryModel
    )
  }

  @Test func theAgentFileAndTheFlagsNameTheModelAndTheEffort() {
    let agent = ModelChoice(
      frontMatter: """
        ---
        name: critic
        model: opus
        effort: high
        tools: Read
        ---

        effort: low
        """
    )
    let shaper = ModelChoice(frontMatter: "---\nname: shaper\nmodel: fable\n---\n")

    #expect(agent == ModelChoice(model: "opus", effort: "high"))
    #expect(ModelPolicy.choice(arguments: [], agent: agent) == ModelChoice(model: "opus", effort: "high"))
    #expect(
      ModelPolicy.choice(arguments: ["--model", "fable"], agent: agent)
        == ModelChoice(model: "fable", effort: "high")
    )
    #expect(
      ModelPolicy.choice(arguments: [], agent: shaper) == ModelChoice(model: "fable", effort: "default")
    )
    #expect(
      ModelPolicy.choice(arguments: ["--model", "opus", "--effort", "xhigh"], agent: shaper)
        == ModelChoice(model: "opus", effort: "xhigh")
    )
    #expect(ModelChoice(frontMatter: "model: opus") == ModelChoice(model: nil, effort: nil))
  }

  // MARK: The tick's part

  @Test func readsEachFinishedRunAndEachMergeOnce() async throws {
    let temporary = try TemporaryFolder()
    let folder = PearFolder(home: temporary.url)
    let commands = Mutex<[String]>([])
    let jobs = try Data(contentsOf: fixture("ci-run-jobs"))
    let check = MetricsCheck(
      folder: folder,
      config: PearConfig(),
      runner: CommandRunner { command in
        let path = command.arguments.last ?? ""
        commands.withLock { $0.append(path) }
        if path.hasSuffix("/jobs?per_page=100") { return CommandResult(output: jobs) }
        if path.hasSuffix("/statuses?per_page=100") { return CommandResult(output: Data("[]".utf8)) }
        if path.contains("/runs?head_sha=") {
          // The run that pear read while the PR was open, with the start of its attempt.
          return CommandResult(
            output: Data(
              #"""
              {"workflow_runs":[{"id":20000000001,"status":"completed",
              "run_started_at":"2026-12-27T11:58:00Z"}]}
              """#.utf8
            )
          )
        }
        return CommandResult(
          output: Data(#"{"state":"closed","merged_at":"1970-01-01T02:00:00Z","head":{"sha":"aaa"}}"#.utf8)
        )
      },
      token: "token",
      now: { minute(100) },
      print: { _ in }
    )
    let open = Snapshot(
      tickets: [claimedTicket(1) { $0.comments = [lease] }],
      pullRequests: [
        pullRequest { $0.finishedCIRuns = [20_000_000_001: Date(timeIntervalSince1970: 1_798_372_800)] }
      ],
      truncated: []
    )
    let merged = Snapshot(tickets: [], pullRequests: [], truncated: [])

    try await check.run(snapshot: open, records: [], reviewer: .claude)
    try await check.run(snapshot: open, records: [], reviewer: .claude)
    try await check.run(snapshot: merged, records: [], reviewer: .claude)
    try await check.run(snapshot: merged, records: [], reviewer: .claude)

    #expect(
      commands.withLock { $0 } == [
        "repos/brianpartridge/orchard/actions/runs/20000000001/jobs?per_page=100",
        "repos/brianpartridge/orchard/pulls/100",
        "repos/brianpartridge/orchard/commits/aaa/statuses?per_page=100",
        "repos/brianpartridge/orchard/actions/workflows/ci.yml/runs?head_sha=aaa&per_page=100",
      ]
    )
    #expect(try TrackedTicketStore(file: folder.trackedTickets).load().map(\.mergedAt) == [minute(120)])
    #expect(try CIRunStore(file: folder.ciRuns).runs().map(\.run) == [20_000_000_001])
  }

  /// The tick that sets the last `pear/pr-review` result also turns on auto-merge, so the PR can
  /// merge before a later tick sees that result or the end of its last CI run.
  @Test func aPullRequestThatMergedBeforeTheNextTickKeepsItsLastRoundAndCIRun() async throws {
    let temporary = try TemporaryFolder()
    let folder = PearFolder(home: temporary.url)
    let commands = Mutex<[String]>([])
    let jobs = try Data(contentsOf: fixture("ci-run-jobs"))
    let check = MetricsCheck(
      folder: folder,
      config: PearConfig(),
      runner: CommandRunner { command in
        let path = command.arguments.last ?? ""
        commands.withLock { $0.append(path) }
        if path.hasSuffix("/jobs?per_page=100") { return CommandResult(output: jobs) }
        if path.hasSuffix("/statuses?per_page=100") {
          return CommandResult(
            output: Data(
              #"""
              [{"state":"success","context":"pear/pr-review","created_at":"1970-01-01T01:50:00Z"},
              {"state":"success","context":"other","created_at":"1970-01-01T01:55:00Z"},
              {"state":"pending","context":"pear/pr-review","created_at":"1970-01-01T01:45:00Z"}]
              """#.utf8
            )
          )
        }
        if path.contains("/runs?head_sha=") {
          return CommandResult(
            output: Data(
              #"""
              {"workflow_runs":[{"id":3,"status":"in_progress","run_started_at":"1970-01-01T01:56:00Z"},
              {"id":2,"status":"completed","run_started_at":"1970-01-01T01:46:00Z"}]}
              """#.utf8
            )
          )
        }
        return CommandResult(
          output: Data(#"{"state":"closed","merged_at":"1970-01-01T02:00:00Z","head":{"sha":"bbb"}}"#.utf8)
        )
      },
      token: "token",
      now: { minute(100) },
      print: { _ in }
    )
    let reviewing = pullRequest {
      $0.headSHA = "bbb"
      $0.history = [
        PullRequest.CommitResult(sha: "aaa", prReview: status(.failure, at: minute(80))),
        PullRequest.CommitResult(sha: "bbb", prReview: status(.pending, at: minute(105))),
      ]
    }
    let open = Snapshot(
      tickets: [claimedTicket(1) { $0.comments = [lease] }],
      pullRequests: [reviewing],
      truncated: []
    )

    try await check.run(snapshot: open, records: [], reviewer: .copilot)
    try await check.run(
      snapshot: Snapshot(tickets: [], pullRequests: [], truncated: []),
      records: [],
      reviewer: .copilot
    )

    #expect(
      commands.withLock { $0 } == [
        "repos/brianpartridge/orchard/pulls/100",
        "repos/brianpartridge/orchard/commits/bbb/statuses?per_page=100",
        "repos/brianpartridge/orchard/actions/workflows/ci.yml/runs?head_sha=bbb&per_page=100",
        "repos/brianpartridge/orchard/actions/runs/2/jobs?per_page=100",
      ]
    )
    let ticket = try #require(try TrackedTicketStore(file: folder.trackedTickets).load().first)
    #expect(
      ticket.reviewRounds == [
        ReviewRound(pullRequest: 100, sha: "aaa", reviewer: .copilot, state: .failure, at: minute(80)),
        ReviewRound(pullRequest: 100, sha: "bbb", reviewer: .copilot, state: .success, at: minute(110)),
      ]
    )
    #expect(ticket.mergedAt == minute(120))
    let runs = try CIRunStore(file: folder.ciRuns).runs()
    #expect(runs.map(\.run) == [2])
    #expect(runs.map(\.sha) == ["bbb"])
    #expect(runs.map(\.snapshotStart) == [minute(106)])
  }

  @Test func aFailedReadAtTheMergeWaitsForTheNextTick() async throws {
    let temporary = try TemporaryFolder()
    let folder = PearFolder(home: temporary.url)
    let lines = Mutex<[String]>([])
    let check = MetricsCheck(
      folder: folder,
      config: PearConfig(),
      runner: CommandRunner { command in
        let path = command.arguments.last ?? ""
        if path.hasSuffix("/statuses?per_page=100") {
          return CommandResult(exitCode: 1, errorOutput: Data("HTTP 502".utf8))
        }
        return CommandResult(
          output: Data(#"{"state":"closed","merged_at":"1970-01-01T02:00:00Z","head":{"sha":"bbb"}}"#.utf8)
        )
      },
      token: "token",
      now: { minute(100) },
      print: { line in lines.withLock { $0.append(line) } }
    )
    try TrackedTicketStore(file: folder.trackedTickets).save([
      TrackedTicket(ticket: 1, title: "A ticket", claimedAt: minute(0), pullRequest: 100, seenAt: minute(50))
    ])

    try await check.run(
      snapshot: Snapshot(tickets: [], pullRequests: [], truncated: []),
      records: [],
      reviewer: nil
    )

    #expect(lines.withLock { $0 } == ["Failed: read the merge of PR #100: gh failed with code 1: HTTP 502"])
    #expect(try TrackedTicketStore(file: folder.trackedTickets).load().map(\.mergedAt) == [nil])
  }

  @Test func aFailedReadOfACIRunAtTheMergeReadsOnlyThatRunAgain() async throws {
    let temporary = try TemporaryFolder()
    let folder = PearFolder(home: temporary.url)
    let commands = Mutex<[String]>([])
    let failsRun4 = Mutex(true)
    let jobs = try Data(contentsOf: fixture("ci-run-jobs"))
    let check = MetricsCheck(
      folder: folder,
      config: PearConfig(),
      runner: CommandRunner { command in
        let path = command.arguments.last ?? ""
        commands.withLock { $0.append(path) }
        if path.hasSuffix("runs/4/jobs?per_page=100"), failsRun4.withLock({ $0 }) {
          return CommandResult(exitCode: 1, errorOutput: Data("HTTP 502".utf8))
        }
        if path.hasSuffix("/jobs?per_page=100") { return CommandResult(output: jobs) }
        if path.hasSuffix("/statuses?per_page=100") {
          return CommandResult(
            output: Data(
              #"[{"state":"success","context":"pear/pr-review","created_at":"1970-01-01T01:50:00Z"}]"#.utf8
            )
          )
        }
        if path.contains("/runs?head_sha=") {
          return CommandResult(
            output: Data(
              #"""
              {"workflow_runs":[{"id":2,"status":"completed","run_started_at":"1970-01-01T01:46:00Z"},
              {"id":4,"status":"completed","run_started_at":"1970-01-01T01:47:00Z"}]}
              """#.utf8
            )
          )
        }
        return CommandResult(
          output: Data(#"{"state":"closed","merged_at":"1970-01-01T02:00:00Z","head":{"sha":"bbb"}}"#.utf8)
        )
      },
      token: "token",
      now: { minute(100) },
      print: { _ in }
    )
    try TrackedTicketStore(file: folder.trackedTickets).save([
      TrackedTicket(ticket: 1, title: "A ticket", claimedAt: minute(0), pullRequest: 100, seenAt: minute(50))
    ])
    let merged = Snapshot(tickets: [], pullRequests: [], truncated: [])

    try await check.run(snapshot: merged, records: [], reviewer: .claude)

    let waiting = try #require(try TrackedTicketStore(file: folder.trackedTickets).load().first)
    #expect(waiting.mergedAt == nil)
    #expect(waiting.reviewRounds.map(\.sha) == ["bbb"])
    #expect(try CIRunStore(file: folder.ciRuns).runs().map(\.run) == [2])

    failsRun4.withLock { $0 = false }
    commands.withLock { $0 = [] }
    try await check.run(snapshot: merged, records: [], reviewer: .claude)

    #expect(
      commands.withLock { $0 } == [
        "repos/brianpartridge/orchard/pulls/100",
        "repos/brianpartridge/orchard/commits/bbb/statuses?per_page=100",
        "repos/brianpartridge/orchard/actions/workflows/ci.yml/runs?head_sha=bbb&per_page=100",
        "repos/brianpartridge/orchard/actions/runs/4/jobs?per_page=100",
      ]
    )
    let ticket = try #require(try TrackedTicketStore(file: folder.trackedTickets).load().first)
    #expect(ticket.mergedAt == minute(120))
    #expect(ticket.reviewRounds.map(\.sha) == ["bbb"])
    #expect(try CIRunStore(file: folder.ciRuns).runs().map(\.run) == [2, 4])
  }

  @Test func aCIFileThatPearCannotReadKeepsTheTicketsUpToDate() async throws {
    let temporary = try TemporaryFolder()
    let folder = PearFolder(home: temporary.url)
    // A folder in place of the file, so that pear cannot read it.
    try FileManager.default.createDirectory(at: folder.ciRuns, withIntermediateDirectories: true)
    let commands = Mutex<[String]>([])
    let check = MetricsCheck(
      folder: folder,
      config: PearConfig(),
      runner: CommandRunner { command in
        commands.withLock { $0.append(command.arguments.last ?? "") }
        return CommandResult()
      },
      token: "token",
      now: { minute(100) },
      print: { _ in }
    )
    let snapshot = Snapshot(
      tickets: [claimedTicket(1) { $0.comments = [lease] }],
      pullRequests: [pullRequest { $0.finishedCIRuns = [7: nil] }],
      truncated: []
    )

    await #expect(throws: (any Error).self) {
      try await check.run(snapshot: snapshot, records: [], reviewer: nil)
    }

    #expect(try TrackedTicketStore(file: folder.trackedTickets).load().map(\.pullRequest) == [100])
    #expect(commands.withLock { $0 }.isEmpty)
  }

  @Test func aFailedReadWaitsForTheNextTick() async throws {
    let temporary = try TemporaryFolder()
    let folder = PearFolder(home: temporary.url)
    let lines = Mutex<[String]>([])
    let check = MetricsCheck(
      folder: folder,
      config: PearConfig(),
      runner: CommandRunner { _ in CommandResult(exitCode: 1, errorOutput: Data("HTTP 502".utf8)) },
      token: "token",
      now: { minute(100) },
      print: { line in lines.withLock { $0.append(line) } }
    )
    let snapshot = Snapshot(
      tickets: [],
      pullRequests: [pullRequest { $0.finishedCIRuns = [7: nil] }],
      truncated: []
    )
    try TrackedTicketStore(file: folder.trackedTickets).save([
      TrackedTicket(ticket: 1, title: "A ticket", claimedAt: minute(0), pullRequest: 99, seenAt: minute(50))
    ])

    try await check.run(snapshot: snapshot, records: [], reviewer: nil)

    #expect(
      lines.withLock { $0 } == [
        "Failed: read the merge of PR #99: gh failed with code 1: HTTP 502",
        "Failed: read the jobs of CI run 7 of PR #100: gh failed with code 1: HTTP 502",
      ]
    )
    #expect(try TrackedTicketStore(file: folder.trackedTickets).load().map(\.pullRequest) == [99])
    #expect(try CIRunStore(file: folder.ciRuns).runs().isEmpty)
  }

  @Test func aFileThatPearCannotReadIsKept() async throws {
    let temporary = try TemporaryFolder()
    let folder = PearFolder(home: temporary.url)
    try FileManager.default.createDirectory(
      at: folder.trackedTickets.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try Data("not JSON".utf8).write(to: folder.trackedTickets)
    let check = MetricsCheck(
      folder: folder,
      config: PearConfig(),
      runner: CommandRunner { _ in CommandResult() },
      token: "token",
      now: { minute(100) },
      print: { _ in }
    )

    await #expect(throws: (any Error).self) {
      try await check.run(
        snapshot: Snapshot(tickets: [], pullRequests: [], truncated: []),
        records: [],
        reviewer: nil
      )
    }
    #expect(try Data(contentsOf: folder.trackedTickets) == Data("not JSON".utf8))
  }

  private func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
  }
}

extension [MetricsFile.Summary] {
  /// Each summary of one model, after the same summary for every model together.
  fileprivate var withEveryModel: [MetricsFile.Summary] {
    flatMap { summary in
      var every = summary
      every.model = nil
      return [every, summary]
    }
  }
}
