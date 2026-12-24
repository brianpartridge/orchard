import Foundation
import Testing

@testable import PearCore

/// pear runs at most `workerCount` workers on tickets, and an open ticket that needs a worker comes
/// before a new one. A ticket that only waits holds no place.
@Suite struct WorkLimitTests {
  private func plan(
    _ tickets: [Ticket],
    _ pullRequests: [PullRequest] = [],
    runs: [Run] = [],
    _ change: (inout PearSettings) -> Void = { _ in }
  ) -> [Action] {
    var settings = PearSettings.running
    change(&settings)
    return PearCoreTests.plan(tickets, pullRequests, runs: runs, settings: settings)
  }

  private func openTicket(_ number: Int, _ change: (inout Ticket) -> Void = { _ in }) -> Ticket {
    claimedTicket(number) {
      $0.status = .inReview
      change(&$0)
    }
  }

  /// The PR of a ticket, with 100 and the number of the ticket as its number.
  private func reviewed(_ ticket: Int, _ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
    reviewedPullRequest {
      $0.number = 100 + ticket
      $0.closingIssues = [ticket]
      change(&$0)
    }
  }

  /// The PR of a ticket, with a failed CI job, so it needs the shepherd.
  private func failing(_ ticket: Int, _ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
    reviewed(ticket) {
      $0.checks["lint"] = .failure
      change(&$0)
    }
  }

  private func shepherd(_ ticket: Int) -> Action {
    .start(
      WorkerRequest(
        role: .shepherd,
        worker: "shepherd",
        ticket: ticket,
        pullRequest: 100 + ticket,
        headSHA: "aaa"
      )
    )
  }

  @Test func startsOneReadyTicket() {
    #expect(plan([readyTicket(1), readyTicket(2)]) == claim(1, worker: "1"))
  }

  @Test func theWorkerCountComesFromTheSettings() {
    #expect(
      plan([readyTicket(1), readyTicket(2)]) { $0.workerCount = 2 }
        == claim(1, worker: "1") + claim(2, worker: "2")
    )
  }

  @Test func theLimitOfOpenTicketsComesFromTheSettings() {
    let open = (1...2).map { openTicket($0) }
    let waiting = (1...2).map { reviewed($0) { $0.autoMergeIsOn = true } }

    #expect(plan(open + [readyTicket(3)], waiting) { $0.openTickets = 2 } == [])
  }

  @Test func finishesAnOpenTicketBeforeItStartsANewOne() {
    let ready = readyTicket(2) { $0.priority = .p0 }

    #expect(plan([openTicket(1), ready], [failing(1)]) == [shepherd(1)])
  }

  @Test func worksOnTheOpenTicketWithTheHighestPriority() {
    let urgent = openTicket(2) { $0.priority = .p0 }
    let pullRequests = [reviewed(1) { $0.statuses = [:] }, failing(2)]

    #expect(plan([openTicket(1), urgent], pullRequests) == [shepherd(2)])
  }

  @Test func aLiveRunKeepsThePlace() {
    let live = run(request(.implementer, "1", ticket: 2), .live)

    #expect(plan([openTicket(1), claimedTicket(2), readyTicket(3)], [failing(1)], runs: [live]) == [])
  }

  @Test func aPRThatWaitsForCIGivesItsPlaceAway() {
    let pullRequests = [
      reviewed(1) {
        $0.checks["test"] = .pending
        $0.autoMergeIsOn = true
      },
      failing(2),
    ]

    #expect(plan([openTicket(1), openTicket(2), readyTicket(3)], pullRequests) == [shepherd(2)])
  }

  @Test(
    arguments: [
      { $0.isDraft = true },
      { $0.untrustedThreadCount = 1 },
      {
        $0.checks["test"] = .cancelled
        $0.autoMergeIsOn = true
      },
      // Every check is green, so GitHub waits for an approval.
      { $0.autoMergeIsOn = true },
      { $0.labels = ["needs:brian"] },
      { $0.labels = ["pear:stuck"] },
    ] as [@Sendable (inout PullRequest) -> Void]
  )
  func aPRThatWaitsForTheOwnerGivesItsPlaceAway(change: @Sendable (inout PullRequest) -> Void) {
    let pullRequests = [reviewed(1, change), failing(2)]

    #expect(plan([openTicket(1), openTicket(2)], pullRequests) == [shepherd(2)])
    #expect(plan([openTicket(1), readyTicket(2)], [pullRequests[0]]) == claim(2, worker: "1"))
  }

  @Test func aPRWhoseAutoMergePearTurnsOnGivesItsPlaceAwayWhenCIIsGreen() {
    let autoMerge = Action.turnOnAutoMerge(pullRequest: 101, sha: "aaa")

    #expect(plan([openTicket(1), openTicket(2)], [reviewed(1), failing(2)]) == [autoMerge, shepherd(2)])
    #expect(plan([openTicket(1), readyTicket(2)], [reviewed(1)]) == [autoMerge] + claim(2, worker: "1"))
  }

  @Test func aPRWhoseAutoMergePearTurnsOnGivesItsPlaceAwayWhileCIRuns() {
    let pullRequests = [reviewed(1) { $0.checks["test"] = .pending }, failing(2)]

    #expect(
      plan([openTicket(1), openTicket(2)], pullRequests) == [
        .turnOnAutoMerge(pullRequest: 101, sha: "aaa"), shepherd(2),
      ]
    )
  }

  @Test func takesNoNewTicketWhenEnoughAreOpen() {
    let open = (1...3).map { openTicket($0) }
    let waiting = (1...3).map { reviewed($0) { $0.autoMergeIsOn = true } }

    #expect(plan(open + [readyTicket(4)], waiting) == [])
    #expect(plan(Array(open.dropLast()) + [readyTicket(4)], waiting) == claim(4, worker: "1"))
  }

  /// No worker runs, but the open tickets still count.
  @Test func takesNoNewTicketWhenEnoughWaitForCI() {
    let open = (1...3).map { openTicket($0) }
    let waiting = (1...3).map {
      reviewed($0) {
        $0.autoMergeIsOn = true
        $0.checks["test"] = .pending
      }
    }

    #expect(plan(open + [readyTicket(4)], waiting) == [])
  }

  @Test func aTicketOfAPersonDoesNotCount() {
    let paused = (1...3).map { openTicket($0) { $0.assignees = ["brianpartridge"] } }

    #expect(plan(paused + [readyTicket(4)], (1...3).map { reviewed($0) }) == claim(4, worker: "1"))
  }

  @Test func aPRThatClosesTwoTicketsTakesOnePlace() {
    let shared = failing(1) { $0.closingIssues = [1, 2] }

    #expect(
      plan([openTicket(1), openTicket(2), openTicket(3)], [shared, failing(3)]) {
        $0.workerCount = 2
      } == [shepherd(1)]
    )
    #expect(
      plan([openTicket(1), openTicket(2), openTicket(3)], [shared, reviewed(3) { $0.statuses = [:] }]) {
        $0.workerCount = 2
      }.count == 2
    )
  }
}
