import Foundation
import Synchronization
import Testing

@testable import PearCore

/// A Release build on TestFlight marks its tickets as shipped once, a finished epic closes, and
/// the status file counts the builds of this month.
@Suite struct ShippingTests {
  /// Build 42 of commit `bbb`.
  private let build = ShippedBuild(number: "42", run: "run-43", commit: "bbb", startedAt: minute(1))

  private func ticket(
    _ number: Int,
    merged commit: String?,
    _ change: (inout ClosedTicket) -> Void = { _ in }
  )
    -> ClosedTicket
  {
    var ticket = ClosedTicket(number: number, title: "Ticket \(number)", mergeCommit: commit)
    change(&ticket)
    return ticket
  }

  /// What the Project says about a sub-issue.
  private enum Sub {
    case open
    /// Closed, and its Status is not Shipped.
    case closed
    case shipped
    case notPlanned
    /// Closed and Shipped, in another repo.
    case elsewhere
  }

  private func epic(_ number: Int, _ subIssues: [(Int, Sub)]) -> OpenEpic {
    OpenEpic(
      number: number,
      subIssues: subIssues.map { number, sub in
        OpenEpic.SubIssue(
          number: number,
          isClosed: sub != .open,
          isNotPlanned: sub == .notPlanned,
          isShipped: sub == .shipped || sub == .elsewhere,
          isInRepo: sub != .elsewhere
        )
      }
    )
  }

  /// `aaa` merged before build 42, so the build has it. `ddd` merged after it.
  @Test func marksTicketsMergedSinceTheLastBuild() {
    let tickets = [
      ticket(8, merged: "aaa"),
      ticket(9, merged: "ddd"),
      // Closed by hand, so no build ships it.
      ticket(21, merged: nil),
    ]

    #expect(
      Shipping.actions(shipping: tickets, in: build, commits: ["aaa"]) == [
        .comment("Shipped in build 42.", ticket: 8),
        .markShipped(ticket: 8),
      ]
    )
  }

  /// A ticket with pear-robot's comment, whose Status failed, gets only the Status.
  @Test func commentsOnlyOnce() {
    let commented = ticket(8, merged: "aaa") { $0.hasShippedComment = true }

    #expect(Shipping.actions(shipping: [commented], in: build, commits: ["aaa"]) == [.markShipped(ticket: 8)])
  }

  @Test func countsTheMonthsBuildsByWorkflow() throws {
    let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    // 2026-12-15 at 12:00 UTC.
    let now = Date(timeIntervalSince1970: 1_797_336_000)
    let december = now.addingTimeInterval(-24 * 60 * 60)
    // 2026-12-01 at 07:30 UTC is still 30 November in Los Angeles.
    let lateNovember = Date(timeIntervalSince1970: 1_796_110_200)
    let record = ShippingRecord(
      checkedAt: now,
      runsReadAt: december,
      runs: [
        ShippingRecord.WorkflowRuns(
          workflow: "Release",
          startedAt: [now, december, lateNovember],
          isCutOff: true
        ),
        ShippingRecord.WorkflowRuns(workflow: "Release Mac", startedAt: [december], isCutOff: true),
        ShippingRecord.WorkflowRuns(workflow: "PR Build", startedAt: [], isCutOff: false),
      ]
    )

    let shipping = statusFile(record, now: now, timeZone: zone).shipping

    #expect(
      shipping.thisMonth == [
        StatusFile.Shipping.WorkflowBuilds(workflow: "Release", builds: 2, isAtLeast: false),
        StatusFile.Shipping.WorkflowBuilds(workflow: "Release Mac", builds: 1, isAtLeast: true),
        StatusFile.Shipping.WorkflowBuilds(workflow: "PR Build", builds: 0, isAtLeast: false),
      ]
    )
    #expect(shipping.checkedAt == now)
    // The counts say how old they are, because pear reads the runs only for merged work.
    #expect(shipping.runsReadAt == december)
  }

  @Test func closesAFinishedEpic() {
    let snapshot = ShippingSnapshot(
      unshipped: [ticket(9, merged: "ddd")],
      epics: [
        // 8 shipped, and 12 never ships.
        epic(7, [(8, .shipped), (12, .notPlanned)]),
        // 9 merged, and did not ship.
        epic(30, [(8, .shipped), (9, .closed)]),
        epic(31, [(8, .shipped), (10, .open)]),
        epic(32, []),
      ]
    )

    #expect(Shipping.epicsToClose(snapshot, shippedNow: []) == [7])
    // This check shipped 9.
    #expect(Shipping.epicsToClose(snapshot, shippedNow: [9]) == [7, 30])
  }

  /// A closed sub-issue that is not in the list of unshipped tickets, such as one without the
  /// label `ticket` or outside the Project, did not ship. Nor can pear know that a sub-issue of
  /// another repo shipped.
  @Test func aClosedSubIssueOutsideTheListKeepsItsEpicOpen() {
    let snapshot = ShippingSnapshot(
      unshipped: [],
      epics: [
        epic(7, [(8, .shipped), (13, .closed)]),
        epic(30, [(8, .shipped), (14, .elsewhere)]),
      ]
    )

    #expect(Shipping.epicsToClose(snapshot, shippedNow: []) == [])
  }

  /// A list of sub-issues that GitHub cut off can hide one that did not ship.
  @Test func aCutOffListClosesNoEpic() {
    var cutOff = epic(7, [(8, .shipped)])
    cutOff.subIssuesAreTruncated = true

    #expect(Shipping.epicsToClose(ShippingSnapshot(unshipped: [], epics: [cutOff]), shippedNow: []) == [])
  }

  @Test func asksAtMostOnceIn15Minutes() {
    let interval = PearConfig().shippingInterval

    #expect(Shipping.isDue(checkedAt: nil, now: minute(1), interval: interval))
    #expect(!Shipping.isDue(checkedAt: minute(1), now: minute(15), interval: interval))
    #expect(Shipping.isDue(checkedAt: minute(1), now: minute(16), interval: interval))
  }

  /// The newest finished run with a build that TestFlight processed. A run that still runs, or
  /// whose build TestFlight still processes, does not count.
  @Test func takesTheNewestProcessedReleaseBuild() async throws {
    let runs = [
      BuildRun(id: "run-44", number: 44, commit: "ccc", isComplete: false),
      BuildRun(id: "run-42", number: 42, createdAt: minute(1), commit: "aaa", isComplete: true),
      BuildRun(id: "run-43", number: 43, commit: "bbb", isComplete: true),
    ]
    let builds: [String: [TestFlightBuild]] = [
      "run-43": [TestFlightBuild(version: "43", processingState: .processing)],
      "run-42": [
        TestFlightBuild(version: "42", processingState: .invalid),
        TestFlightBuild(version: "42", processingState: .valid),
      ],
    ]

    let found = try await Shipping.newestShippedBuild(of: runs) { builds[$0] ?? [] }

    #expect(found == ShippedBuild(number: "42", run: "run-42", commit: "aaa", startedAt: minute(1)))
  }

  /// The last build keeps the tickets of each check, until a newer build ships.
  @Test func theLastBuildKeepsItsTickets() {
    var record = ShippingRecord()
    record.record(build, tickets: [ShippingRecord.Ticket(number: 8, title: "Eight")])
    record.record(
      build,
      tickets: [
        ShippingRecord.Ticket(number: 8, title: "Eight"), ShippingRecord.Ticket(number: 9, title: "Nine"),
      ]
    )

    #expect(record.lastBuild?.tickets.map(\.number) == [8, 9])

    let newer = ShippedBuild(number: "43", run: "run-44", commit: "ccc")
    record.record(newer, tickets: [])

    #expect(record.lastBuild == ShippingRecord.LastBuild(build: newer, tickets: []))
  }

  @Test func theStatusFileShowsTheLastBuild() {
    var record = ShippingRecord(checkedAt: minute(2))
    record.record(
      build,
      tickets: [ShippingRecord.Ticket(number: 8, title: "Token ghp_abcdefghijklmnopqrstuvwxyz0123456789")]
    )

    #expect(
      statusFile(record, now: minute(3), timeZone: .gmt).shipping.lastBuild
        == StatusFile.Shipping.Build(
          number: "42",
          commit: "bbb",
          startedAt: minute(1),
          tickets: [
            StatusFile.Shipping.ShippedTicket(
              number: 8,
              title: "Token [token]",
              url: "https://github.com/brianpartridge/orchard/issues/8"
            )
          ]
        )
    )
  }

  private func statusFile(_ record: ShippingRecord, now: Date, timeZone: TimeZone) -> StatusFile {
    StatusFile(
      snapshot: Snapshot(tickets: [], pullRequests: [], truncated: []),
      settings: .success(.running),
      workers: [],
      history: [],
      shipping: record,
      lastTick: now,
      generatedAt: now,
      timeZone: timeZone,
      config: PearConfig(),
      home: URL(filePath: "/Users/someone")
    )
  }

  // MARK: The replies of GitHub and asc

  /// Trimmed from the live reply on issue 24, with a stranger's ticket, an idea of the other repo,
  /// a duplicate and a ticket closed with no PR.
  @Test func readsTheProject() throws {
    let snapshot = try ShippingSnapshot(
      graphQLResponse: fixture("shipping", in: "Fixtures"),
      config: PearConfig()
    )

    #expect(
      snapshot.unshipped == [
        ClosedTicket(
          number: 8,
          title: "Pin Xcode 27.2 and make failed builds fail",
          mergeCommit: "7e2b56ec4d28aa677698170a7603ae28cbacf9f2"
        ),
        ClosedTicket(
          number: 9,
          title: "App skeleton for iPhone, iPad and Mac",
          mergeCommit: "7d3464dc88267ead07de20b43b8fd6266ffdc90c",
          hasShippedComment: true
        ),
        // The comment of a stranger does not count.
        ClosedTicket(number: 21, title: "Check a Remote Control session with no terminal", mergeCommit: nil),
        ClosedTicket(number: 56, title: "A duplicate", mergeCommit: nil),
      ]
    )
    #expect(!snapshot.unshippedIsTruncated)
    #expect(
      snapshot.epics == [
        // 8 is Shipped only in a stranger's Project 3, 57 only in another Project of Brian's, and
        // 3 is an idea of the other repo.
        epic(
          7,
          [(8, .closed), (10, .shipped), (24, .open), (56, .notPlanned), (57, .closed), (3, .elsewhere)]
        ),
        OpenEpic(
          number: 58,
          subIssues: [OpenEpic.SubIssue(number: 59, isClosed: true)],
          subIssuesAreTruncated: true
        ),
      ]
    )
  }

  /// Written by hand, with the shape of the API's JSON of `GET /v1/ciProducts/{id}/workflows`.
  @Test func readsTheWorkflows() throws {
    #expect(
      try XcodeCloud.workflows(in: fixture("workflows")) == [
        "Release": "a1c0ffee-0000-4000-8000-000000000001",
        "Release Mac": "a1c0ffee-0000-4000-8000-000000000002",
        "PR Build": "b3f28684-6932-46dc-ad16-8551f3962cdb",
      ]
    )
  }

  /// Written by hand, with the shape of the API's JSON of `GET /v1/ciWorkflows/{id}/buildRuns`.
  @Test func readsTheBuildRuns() throws {
    let page = try XcodeCloud.buildRuns(in: fixture("build-runs"))

    #expect(
      page
        == BuildRunPage(
          runs: [
            BuildRun(
              id: "run-44",
              number: 44,
              // 2026-12-21 at 18:30:00.123 UTC.
              createdAt: Date(timeIntervalSince1970: 1_797_877_800.123),
              commit: "cccccccccccccccccccccccccccccccccccccccc",
              isComplete: false
            ),
            BuildRun(
              id: "run-43",
              number: 43,
              // 17:58 UTC.
              createdAt: Date(timeIntervalSince1970: 1_797_875_880),
              commit: "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
              isComplete: true
            ),
            BuildRun(
              id: "run-42",
              number: 42,
              createdAt: Date(timeIntervalSince1970: 1_796_079_600),
              commit: nil,
              isComplete: false
            ),
          ],
          isCutOff: true
        )
    )
  }

  private func fixture(_ name: String, in folder: String = "Fixtures/asc") throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: folder))
    return try Data(contentsOf: url)
  }

  // MARK: The check

  private static let unshipped = """
    {"data":{"user":{"projectV2":{"unshipped":{"pageInfo":{"hasNextPage":false},"nodes":[
    {"content":{"number":8,"title":"Eight","stateReason":"COMPLETED","author":{"login":"brianpartridge"},
     "repository":{"nameWithOwner":"brianpartridge/orchard"},
     "closer":{"nodes":[{"closer":{"merged":true,"mergeCommit":{"oid":"aaa"}}}]},"comments":{"nodes":[]}}},
    {"content":{"number":9,"title":"Nine","stateReason":"COMPLETED","author":{"login":"brianpartridge"},
     "repository":{"nameWithOwner":"brianpartridge/orchard"},
     "closer":{"nodes":[{"closer":{"merged":true,"mergeCommit":{"oid":"ddd"}}}]},"comments":{"nodes":[]}}}
    ]},"epics":{"nodes":[
    {"content":{"number":7,"author":{"login":"brianpartridge"},"repository":{"nameWithOwner":"brianpartridge/orchard"},
     "subIssues":{"pageInfo":{"hasNextPage":false},"nodes":[{"number":8,"state":"CLOSED","stateReason":"COMPLETED",
      "repository":{"nameWithOwner":"brianpartridge/orchard"},
      "projectItems":{"nodes":[{"project":{"number":3,"owner":{"login":"brianpartridge"}},
       "status":{"name":"In review"}}]}}]}}}
    ]}}}}}
    """

  private static let shipped = """
    {"data":{"user":{"projectV2":{"unshipped":{"pageInfo":{"hasNextPage":false},"nodes":[]},"epics":{"nodes":[]}}}}}
    """

  private static let project = """
    {"data": {"repository": {"issue": {"projectItems": {"nodes": [
      {"id": "item", "project": {"id": "P3", "number": 3, "field": {"id": "field", "options": [
        {"id": "o1", "name": "Ready"}, {"id": "o2", "name": "Shipped"}
      ]}}}
    ]}}}}}
    """

  private let release = "a1c0ffee-0000-4000-8000-000000000001"
  private let releaseMac = "a1c0ffee-0000-4000-8000-000000000002"
  private let prBuild = "b3f28684-6932-46dc-ad16-8551f3962cdb"

  /// - Parameters:
  ///   - failing: GitHub refuses each call whose line has this text.
  ///   - printed: Gets each line that the check prints.
  private func check(
    home: URL,
    at now: Date,
    project: String,
    lines: ShippingCalls,
    failing: String? = nil,
    printed: ShippingCalls = ShippingCalls()
  ) -> ShippingCheck {
    let workflows = (try? fixture("workflows")) ?? Data()
    let runs = (try? fixture("build-runs")) ?? Data()
    let builds = (try? fixture("build-run-builds")) ?? Data()
    let runner = CommandRunner { command in
      let line = "\(command.executable) \(command.arguments.joined(separator: " "))"
      lines.add(line)
      if let failing, line.contains(failing) { return CommandResult(exitCode: 1) }
      if line.contains("-F project=3") { return CommandResult(output: Data(project.utf8)) }
      if line.contains("api graphql") { return CommandResult(output: Data(Self.project.utf8)) }
      if line.contains("workflows list") { return CommandResult(output: workflows) }
      if line.contains("build-runs list") { return CommandResult(output: runs) }
      if line.contains("build-runs builds") { return CommandResult(output: builds) }
      if line.contains("compare/aaa...") { return CommandResult(output: Data("ahead\n".utf8)) }
      if line.contains("compare/ddd...") { return CommandResult(output: Data("behind\n".utf8)) }
      return CommandResult()
    }
    return ShippingCheck(
      folder: PearFolder(home: home),
      config: PearConfig(),
      runner: runner,
      token: "token",
      now: { now },
      print: { printed.add($0) }
    )
  }

  /// The tickets past the list wait, and a pile of tickets closed as not planned could keep them
  /// out for good, so the log says so.
  @Test func saysWhenGitHubCutsOffTheUnshippedTickets() async throws {
    let home = try TemporaryFolder()
    let printed = ShippingCalls()
    let cutOff = Self.shipped.replacingOccurrences(of: "false", with: "true")

    try await check(home: home.url, at: minute(1), project: cutOff, lines: ShippingCalls(), printed: printed)
      .run()

    #expect(
      printed.all == [
        "GitHub cut off the closed tickets that are not Shipped at 100. The rest wait for a later check. "
          + "A ticket closed as not planned stays in that list: set its Status to Shipped."
      ]
    )
  }

  /// Build 42 of run 43 has ticket 8, so 8 ships, and epic 7, whose only ticket is 8, closes.
  @Test func recordsTheTicketsOfTheBuild() async throws {
    let home = try TemporaryFolder()
    let lines = ShippingCalls()

    try await check(home: home.url, at: minute(1), project: Self.unshipped, lines: lines).run()

    let commit = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    let issues = "gh api --silent -X"
    #expect(
      lines.all == [
        "gh api graphql -F query=@- -f owner=brianpartridge -F project=3",
        "asc xcode-cloud workflows list --app net.brianpartridge.orchard --paginate --output json",
        "asc xcode-cloud build-runs list --workflow-id \(release) --sort -number --limit 200 --output json",
        "asc xcode-cloud build-runs list --workflow-id \(releaseMac) --sort -number --limit 200 --output json",
        "asc xcode-cloud build-runs list --workflow-id \(prBuild) --sort -number --limit 200 --output json",
        "asc xcode-cloud build-runs builds --run-id run-43 --paginate --output json",
        "gh api repos/brianpartridge/orchard/compare/aaa...\(commit) --jq .status",
        "gh api repos/brianpartridge/orchard/compare/ddd...\(commit) --jq .status",
        "\(issues) POST repos/brianpartridge/orchard/issues/8/comments -F body=@-",
        "gh api graphql -F query=@- -f owner=brianpartridge -f repo=orchard -F number=8",
        "gh project item-edit --id item --project-id P3 --field-id field --single-select-option-id o2",
        "\(issues) PATCH repos/brianpartridge/orchard/issues/7 -f state=closed -f state_reason=completed",
      ]
    )
    let record = try ShippingStore(file: PearFolder(home: home.url).shipping).load()
    #expect(record.checkedAt == minute(1))
    #expect(
      record.lastBuild
        == ShippingRecord.LastBuild(
          build: ShippedBuild(
            number: "42",
            run: "run-43",
            commit: commit,
            startedAt: Date(timeIntervalSince1970: 1_797_875_880)
          ),
          tickets: [ShippingRecord.Ticket(number: 8, title: "Eight")]
        )
    )
    #expect(record.runs.map(\.workflow) == ["Release", "Release Mac", "PR Build"])
    #expect(record.runsReadAt == minute(1))
  }

  /// A ticket whose comment GitHub refused gets no Status, is not in the last build, and keeps
  /// its epic open, so the next check tries again.
  @Test func aFailedCommentRecordsNoTicket() async throws {
    let home = try TemporaryFolder()
    let lines = ShippingCalls()

    try await check(
      home: home.url,
      at: minute(1),
      project: Self.unshipped,
      lines: lines,
      failing: "issues/8/comments"
    )
    .run()

    #expect(!lines.all.contains { $0.hasPrefix("gh project item-edit") })
    #expect(!lines.all.contains { $0.contains("issues/7 ") })
    let record = try ShippingStore(file: PearFolder(home: home.url).shipping).load()
    #expect(record.lastBuild?.build.number == "42")
    #expect(record.lastBuild?.tickets == [])
  }

  /// The runs of Release Mac stay from the last check, so the counts keep their old age.
  @Test func aWorkflowThatFailsKeepsTheAgeOfTheCounts() async throws {
    let home = try TemporaryFolder()
    let lines = ShippingCalls()
    let file = PearFolder(home: home.url).shipping
    try ShippingStore(file: file).save(ShippingRecord(runsReadAt: minute(0)))

    try await check(home: home.url, at: minute(1), project: Self.unshipped, lines: lines, failing: releaseMac)
      .run()

    let record = try ShippingStore(file: file).load()
    #expect(record.runsReadAt == minute(0))
    #expect(record.runs.map(\.workflow) == ["Release", "PR Build"])
  }

  @Test func asksNothingWithin15Minutes() async throws {
    let home = try TemporaryFolder()
    let lines = ShippingCalls()
    try ShippingStore(file: PearFolder(home: home.url).shipping).save(ShippingRecord(checkedAt: minute(1)))

    try await check(home: home.url, at: minute(15), project: Self.unshipped, lines: lines).run()

    #expect(lines.all == [])
  }

  /// When every merged ticket shipped, pear does not ask Xcode Cloud.
  @Test func asksXcodeCloudOnlyForMergedWork() async throws {
    let home = try TemporaryFolder()
    let lines = ShippingCalls()

    try await check(home: home.url, at: minute(1), project: Self.shipped, lines: lines).run()

    #expect(lines.all == ["gh api graphql -F query=@- -f owner=brianpartridge -F project=3"])
    #expect(
      try ShippingStore(file: PearFolder(home: home.url).shipping).load()
        == ShippingRecord(checkedAt: minute(1))
    )
  }
}

private final class ShippingCalls: Sendable {
  private let lines = Mutex<[String]>([])

  func add(_ line: String) { lines.withLock { $0.append(line) } }

  var all: [String] { lines.withLock { $0 } }
}
