import Foundation
import Testing

@testable import PearCore

@Suite struct StatusTests {
  private let ready = Ticket(
    number: 20,
    title: "A ticket",
    body: TicketBody(
      sections: [.acceptanceCriteria: "- [ ] It works.", .testPlan: "`Tests`", .modules: "pear"]
    ),
    labels: ["ticket"],
    assignees: [],
    blockers: [Ticket.Blocker(number: 10, isClosed: true)],
    comments: [],
    status: .ready,
    size: .small
  )

  @Test(arguments: [Ticket.Size.small, .medium])
  func aCompleteTicketIsReady(size: Ticket.Size) {
    var ticket = ready
    ticket.size = size

    #expect(ticket.isReady)
  }

  @Test(
    arguments: [
      { $0.status = .inbox },
      { $0.size = .large },
      { $0.size = nil },
      { $0.assignees = ["brianpartridge"] },
      { $0.blockers.append(Ticket.Blocker(number: 11, isClosed: false)) },
      { $0.body.sections[.testPlan] = nil },
      { $0.labels.insert("pear:claimed") },
      { $0.labels.insert("pear:stuck") },
      { $0.labels.insert("needs:brian") },
    ] as [@Sendable (inout Ticket) -> Void]
  )
  func isNotReady(change: @Sendable (inout Ticket) -> Void) {
    var ticket = ready
    change(&ticket)

    #expect(!ticket.isReady)
  }

  @Test func countsTicketsAndNamesWhatIsMissing() {
    var running = ready
    running.labels.insert("pear:claimed")
    var incomplete = ready
    incomplete.number = 21
    incomplete.body.sections[.testPlan] = nil
    incomplete.status = nil
    let snapshot = Snapshot(
      tickets: [ready, running, incomplete],
      pullRequests: [
        pullRequest {
          $0.untrustedThreadCount = 1
          $0.checks["lint"] = .cancelled
        }
      ],
      truncated: [Snapshot.Truncation(list: .openIssues)],
      untrustedTickets: [22],
      hasMoreUntrustedTickets: true
    )

    #expect(
      snapshot.summary() == """
        Ready tickets: 1
        Running tickets: 1
        Open PRs: 1
        #21 has no Test plan, Status in the Project
        Ignored: the author of ticket #22 is not trusted
        Ignored: more tickets can have an author who is not trusted
        PR #100 waits for you: the author of an open thread is not trusted
        PR #100 waits for you: GitHub cancelled the CI job lint. Start it again.
        Not complete: GitHub has more open issues than pear reads
        """
    )
  }

  // MARK: The status file

  private let home = URL(filePath: "/Users/someone")

  /// 2026-12-15 at 12:00 UTC, and a number of minutes before.
  private func noon(minus minutes: Int = 0) -> Date {
    Date(timeIntervalSince1970: 1_797_336_000 - TimeInterval(minutes * 60))
  }

  private func statusFile(
    _ tickets: [Ticket],
    _ pullRequests: [PullRequest] = [],
    workers: [StatusFile.Worker] = [],
    history: [HistoryEntry] = [],
    ciRestarts: [CIRestart] = [],
    shipping: ShippingRecord = ShippingRecord(),
    settings: Result<PearSettings, PearSettings.Problem> = .success(.running)
  ) -> StatusFile {
    StatusFile(
      snapshot: Snapshot(tickets: tickets, pullRequests: pullRequests, truncated: []),
      settings: settings,
      workers: workers,
      history: history,
      ciRestarts: ciRestarts,
      shipping: shipping,
      lastTick: noon(),
      generatedAt: noon(),
      timeZone: .gmt,
      config: PearConfig(),
      home: home
    )
  }

  private func comment(_ body: String, minutesAgo: Int) -> Ticket.Comment {
    Ticket.Comment(author: "pear-robot", createdAt: noon(minus: minutesAgo), body: body)
  }

  /// `Fixtures/status.json` has every part, for the status page and its screenshots.
  @Test func encodesEveryPart() throws {
    let tickets = [
      readyTicket(41) { $0.title = "Counter skeleton" },
      readyTicket(47) {
        $0.title = "Quotes skeleton"
        $0.priority = .p0
        $0.size = .medium
      },
      readyTicket(42) {
        $0.title = "Counter data"
        $0.blockers = [
          Ticket.Blocker(number: 41, isClosed: false), Ticket.Blocker(number: 27, isClosed: true),
        ]
      },
      claimedTicket(19) { $0.title = "pear: status file and run history" },
      claimedTicket(20) {
        $0.title = "pear: status page"
        $0.labels.insert("needs:brian")
        $0.comments = [comment("Which port should the page use?", minutesAgo: 90)]
      },
      claimedTicket(21) {
        $0.title = "Check a Remote Control session"
        $0.labels.insert("pear:stuck")
        $0.comments = [
          comment(
            "The implementer ended two times before it did its job, so pear does not start it again.\n\nThe end of the log",
            minutesAgo: 30
          )
        ]
      },
    ]
    let pullRequests = [
      reviewedPullRequest {
        $0.number = 90
        $0.title = "pear: status file and run history"
        $0.closingIssues = [19]
        $0.checks = ["lint": .success, "test": .pending]
        $0.history = [
          PullRequest.CommitResult(sha: "aaa", prReview: status(.failure)),
          PullRequest.CommitResult(sha: "bbb", prReview: status(.success)),
        ]
      },
      pullRequest {
        $0.number = 91
        $0.title = "pear: status page"
        $0.closingIssues = [20]
        $0.labels = ["needs:brian"]
        $0.labelEvents = [
          PullRequest.LabelEvent(
            kind: .added,
            label: "needs:brian",
            actor: "pear-robot",
            createdAt: noon(minus: 80)
          )
        ]
      },
      reviewedPullRequest {
        $0.number = 92
        $0.title = "pear: go on after the owner approves"
        $0.closingIssues = [22]
        $0.autoMergeIsOn = true
        $0.statuses = ["pear/pr-review": status(.success, at: noon(minus: 5))]
        $0.history = [PullRequest.CommitResult(sha: "aaa", prReview: status(.success, at: noon(minus: 5)))]
      },
    ]
    let workers = [
      StatusFile.Worker(
        run: "19-critic-20261215T114000Z",
        role: .critic,
        worker: "critic",
        ticket: 19,
        pullRequest: 90,
        model: "claude-opus-4-5",
        startedAt: noon(minus: 20),
        lastLine: "Tool: Read",
        tail: "runs/19-critic-20261215T114000Z.txt"
      )
    ]
    let history = [
      HistoryEntry(
        run: "19-implementer-20261215T104000Z",
        role: .implementer,
        worker: "1",
        ticket: 19,
        pullRequest: nil,
        startedAt: noon(minus: 80),
        endedAt: noon(minus: 25),
        outcome: .finished,
        model: "claude-opus-4-5",
        stopped: nil,
        cost: RunCost(
          costUSD: 2.5,
          turns: 77,
          inputTokens: 29_992,
          outputTokens: 54_530,
          cacheReadInputTokens: 3_571_160,
          cacheCreationInputTokens: 123_580,
          attempts: 1
        )
      ),
      HistoryEntry(
        run: "21-implementer-20261214T090000Z",
        role: .implementer,
        worker: "2",
        ticket: 21,
        pullRequest: nil,
        startedAt: noon(minus: 1620),
        endedAt: nil,
        outcome: .unfinished,
        model: nil,
        stopped: .silent,
        cost: nil
      ),
    ]

    let restarts = [
      CIRestart(pullRequest: 90, sha: "bbb", run: 4711, jobs: ["test"], at: noon(minus: 15))
    ]

    let shipping = ShippingRecord(
      checkedAt: noon(minus: 5),
      lastBuild: ShippingRecord.LastBuild(
        build: ShippedBuild(
          number: "42",
          run: "9e1a7c55-2222-4b6c-8d9e-000000000042",
          commit: "e51bc14036c9f7386520160a6317f1a755e70029",
          startedAt: noon(minus: 60)
        ),
        tickets: [
          ShippingRecord.Ticket(number: 18, title: "pear: start the shaper, planner and designer"),
          ShippingRecord.Ticket(number: 23, title: "pear: TestFlight builds from a PR"),
        ]
      ),
      runsReadAt: noon(minus: 20),
      runs: [
        ShippingRecord.WorkflowRuns(
          workflow: "Release",
          startedAt: [noon(minus: 60), noon(minus: 1500)],
          isCutOff: false
        ),
        ShippingRecord.WorkflowRuns(workflow: "Release Mac", startedAt: [noon(minus: 600)], isCutOff: false),
        ShippingRecord.WorkflowRuns(workflow: "PR Build", startedAt: [], isCutOff: false),
      ]
    )

    let file = statusFile(
      tickets,
      pullRequests,
      workers: workers,
      history: history,
      ciRestarts: restarts,
      shipping: shipping
    )
    let json = String(decoding: try StatusFile.encoder.encode(file), as: UTF8.self)

    let fixture = try #require(
      Bundle.module.url(forResource: "status", withExtension: "json", subdirectory: "Fixtures")
    )
    #expect(json == (try String(contentsOf: fixture, encoding: .utf8)).trimmingCharacters(in: .newlines))
    #expect(try StatusFile.decoder.decode(StatusFile.self, from: Data(contentsOf: fixture)) == file)
  }

  @Test(
    arguments: [
      (pullRequest(), .draft, 0),
      (pullRequest { $0.isDraft = false }, .prReview, 0),
      (reviewedPullRequest { $0.statuses["pear/pr-review"] = status(.failure) }, .prReview, 0),
      (reviewedPullRequest { $0.openThreadCount = 2 }, .prReview, 2),
      (reviewedPullRequest { $0.untrustedThreadCount = 1 }, .prReview, 1),
      (reviewedPullRequest { $0.checks["test"] = .failure }, .ci, 0),
      (reviewedPullRequest { $0.autoMergeIsOn = true }, .autoMerge, 0),
      (reviewedPullRequest(), .readyToMerge, 0),
    ] as [(PullRequest, StatusFile.PipelineItem.Stage, Int)]
  )
  func pipelineStageOfEachPR(
    pullRequest: PullRequest,
    stage: StatusFile.PipelineItem.Stage,
    openThreads: Int
  ) throws {
    let item = try #require(statusFile([], [pullRequest]).pullRequests.first)

    #expect(item.stage == stage)
    #expect(item.openThreads == openThreads)
  }

  /// A green PR with auto-merge waits for the owner until he approves its head commit. A PR with a
  /// question is in the list once.
  @Test func aGreenPRWaitsForTheApprovalOfTheOwner() {
    let green = reviewedPullRequest { $0.autoMergeIsOn = true }
    let approved = reviewedPullRequest {
      $0.autoMergeIsOn = true
      $0.latestReviews = [PullRequest.LatestReview(author: "brianpartridge", state: .approved, sha: "aaa")]
    }
    let asking = reviewedPullRequest {
      $0.autoMergeIsOn = true
      $0.labels = ["needs:brian"]
    }

    #expect(
      statusFile([], [green]).waitingOnBrian == [
        StatusFile.WaitingItem(
          kind: .pullRequest,
          number: 100,
          title: "A ticket",
          url: "https://github.com/brianpartridge/orchard/pull/100",
          since: minute(5),
          reason: .approval
        )
      ]
    )
    #expect(statusFile([], [approved]).waitingOnBrian == [])
    #expect(statusFile([], [asking]).waitingOnBrian.map(\.reason) == [.question])
  }

  /// The approval of the owner is the review of a spec or plan PR, so it waits for him with no
  /// `pear/pr-review`, no CI and no auto-merge.
  @Test func aSpecPRWaitsForTheApprovalOfTheOwner() {
    let approved = specPullRequest {
      $0.latestReviews = [PullRequest.LatestReview(author: "brianpartridge", state: .approved, sha: "aaa")]
    }

    #expect(
      statusFile([], [specPullRequest()]).waitingOnBrian == [
        StatusFile.WaitingItem(
          kind: .pullRequest,
          number: 200,
          title: "Spec: coffee",
          url: "https://github.com/brianpartridge/orchard/pull/200",
          since: nil,
          reason: .approval
        )
      ]
    )
    #expect(statusFile([], [approved]).waitingOnBrian == [])
  }

  @Test func queueIsInDispatchOrder() {
    let file = statusFile([
      readyTicket(5) { $0.priority = .p2 },
      readyTicket(3) { $0.priority = .p1 },
      readyTicket(4) { $0.priority = .p1 },
      readyTicket(9) { $0.priority = .p0 },
      readyTicket(2) { $0.priority = nil },
      readyTicket(8) { $0.size = .large },
    ])

    #expect(file.queue.ready.map(\.number) == [9, 3, 4, 5, 2])
  }

  /// A worker that this tick started has the ticket, so it is not in the queue.
  @Test func aStartedTicketLeavesTheQueue() {
    let worker = StatusFile.Worker(
      run: "3-implementer-20261215T120000Z",
      role: .implementer,
      worker: "1",
      ticket: 3,
      startedAt: noon(),
      tail: "runs/3-implementer-20261215T120000Z.txt"
    )

    #expect(statusFile([readyTicket(3), readyTicket(4)], workers: [worker]).queue.ready.map(\.number) == [4])
  }

  /// The number of an idea, a merged PR or an epic is not a ticket.
  @Test(arguments: [Role.shaper, .planner, .designer])
  func anEarlyStageKeepsATicketOfTheSameNumberInTheQueue(role: Role) {
    let worker = StatusFile.Worker(
      run: "3-\(role.rawValue)-20261215T120000Z",
      role: role,
      worker: role.workers[0],
      ticket: 3,
      startedAt: noon(),
      tail: "runs/3-\(role.rawValue)-20261215T120000Z.txt"
    )

    #expect(
      statusFile([readyTicket(3), readyTicket(4)], workers: [worker]).queue.ready.map(\.number) == [3, 4]
    )
  }

  @Test func blockedTicketsNameTheirBlockers() {
    let file = statusFile([
      readyTicket(3) {
        $0.blockers = [
          Ticket.Blocker(number: 1, isClosed: false), Ticket.Blocker(number: 2, isClosed: true),
          Ticket.Blocker(number: 7, isClosed: false),
        ]
      },
      readyTicket(4) { $0.blockers = [Ticket.Blocker(number: 1, isClosed: true)] },
      readyTicket(5) {
        $0.status = .design
        $0.blockers = [Ticket.Blocker(number: 1, isClosed: false)]
      },
    ])

    #expect(file.queue.blocked.map(\.number) == [3])
    #expect(file.queue.blocked.first?.blockers == [1, 7])
    #expect(file.queue.ready.map(\.number) == [4])
  }

  @Test func stuckTicketsGiveTheReason() {
    let lease = "pear gave this ticket to the implementer 1.\n\n<!-- pear:lease {} -->"
    let file = statusFile([
      claimedTicket(3) {
        $0.labels.insert("pear:stuck")
        $0.comments = [
          comment("CI failed on the last 3 pushes in a row.\n\nMore text.", minutesAgo: 9),
          Ticket.Comment(author: "brianpartridge", createdAt: noon(), body: "Not this one."),
        ]
      },
      claimedTicket(4) { $0.labels.insert("pear:stuck") },
      claimedTicket(5) { $0.comments = [comment(lease, minutesAgo: 1)] },
    ])

    #expect(file.queue.stuck.map(\.number) == [3, 4])
    #expect(file.queue.stuck.map(\.reason) == ["CI failed on the last 3 pushes in a row.", nil])
  }

  /// `settings` is new in schema version 1, so a reader still reads a file that an older pear wrote.
  @Test func readsAFileWithoutTheSettings() throws {
    var file = statusFile([])
    var json = try #require(
      try JSONSerialization.jsonObject(with: StatusFile.encoder.encode(file)) as? [String: Any]
    )
    json["settings"] = nil

    let decoded = try StatusFile.decoder.decode(
      StatusFile.self,
      from: JSONSerialization.data(withJSONObject: json)
    )

    file.settings = nil
    #expect(decoded == file)
  }

  @Test func showsEveryValueOfTheSettings() {
    #expect(statusFile([]).settings == StatusFile.Settings(values: .running))
  }

  /// The page is open to the home network, so the path has `~`.
  @Test func showsTheProblemOfTheSettings() {
    let problem = PearSettings.Problem("/Users/someone/Development/pear/settings.json has no mode")

    #expect(
      statusFile([], settings: .failure(problem)).settings
        == StatusFile.Settings(problem: "~/Development/pear/settings.json has no mode")
    )
  }

  /// The page is open to the home network.
  @Test func hidesTokensEmailsAndTheHomeFolder() throws {
    let file = statusFile(
      [readyTicket(3) { $0.title = "Read /Users/someone/notes from me@example.com" }],
      workers: [
        StatusFile.Worker(
          run: "3-implementer-20261215T120000Z",
          role: .implementer,
          worker: "1",
          ticket: 4,
          startedAt: noon(),
          lastLine:
            "The token is ghp_abcdefghijklmnopqrstuvwxyz0123456789 and github_pat_11ABCDEFG0123456789_abcdefghij",
          tail: "runs/3-implementer-20261215T120000Z.txt"
        )
      ]
    )

    let json = String(decoding: try StatusFile.encoder.encode(file), as: UTF8.self)
    #expect(file.queue.ready.first?.title == "Read ~/notes from [email]")
    #expect(file.now.workers.first?.lastLine == "The token is [token] and [token]")
    #expect(!json.contains("/Users/someone"))
    #expect(!json.contains("example.com"))
    #expect(!json.contains("ghp_"))
    #expect(!json.contains("github_pat_"))
  }
}
