import Testing

@testable import PearCore

@Suite struct ReadyTicketTests {
  @Test func picksTheHighestPriorityThenTheOldest() {
    let tickets = [
      readyTicket(1) { $0.priority = nil },
      readyTicket(2) { $0.priority = .p1 },
      readyTicket(4) { $0.priority = .p0 },
      readyTicket(3) { $0.priority = .p0 },
    ]

    #expect(plan(tickets) == claim(3, worker: "1") + claim(4, worker: "2"))
  }

  @Test func waitsForAnOpenBlocker() {
    let ticket = readyTicket(1) { $0.blockers = [Ticket.Blocker(number: 9, isClosed: false)] }

    #expect(plan([ticket]) == [])
  }

  @Test func waitsForAModuleInUseUntilItsPRMerges() {
    let running = claimedTicket(1) {
      $0.body.sections[.modules] = "Shell, Platform"
      $0.status = .inReview
    }
    let waiting = readyTicket(2) { $0.body.sections[.modules] = "platform" }
    let waitingForBrian = reviewedPullRequest { $0.autoMergeIsOn = true }

    #expect(plan([running, waiting], [waitingForBrian]) == [])
    #expect(plan([waiting]) == claim(2, worker: "1"))
  }

  @Test func aTicketOfAPersonKeepsItsModules() {
    let running = claimedTicket(1) {
      $0.body.sections[.modules] = "Shell"
      $0.assignees = ["brianpartridge"]
    }
    let waiting = readyTicket(2) { $0.body.sections[.modules] = "Shell" }

    #expect(plan([running, waiting]) == [])
  }

  @Test func twoReadyTicketsWithTheSameModuleDoNotStartTogether() {
    let first = readyTicket(1) { $0.body.sections[.modules] = "Shell" }
    let second = readyTicket(2) { $0.body.sections[.modules] = "Shell" }

    #expect(plan([first, second]) == claim(1, worker: "1"))
  }

  @Test func onlyClaimsATicketThatHasAPR() {
    let first = readyTicket(1) { $0.body.sections[.modules] = "Shell" }
    let second = readyTicket(2) { $0.body.sections[.modules] = "Shell" }

    #expect(
      plan([first, second], [reviewedPullRequest()]) == claim(1, worker: "1").dropLast() + [
        .comment(Lease.claimComment(pullRequest: 100), on: 1)
      ]
    )
  }

  @Test func startsTwoImplementersAtMost() {
    #expect(
      plan([readyTicket(1), readyTicket(2), readyTicket(3)]) == claim(1, worker: "1") + claim(2, worker: "2")
    )
  }

  @Test func usesTheFreeWorker() {
    let live = run(request(.implementer, "1"), .live)

    #expect(
      plan([claimedTicket(1), readyTicket(2), readyTicket(3)], runs: [live]) == claim(2, worker: "2")
    )
  }

  @Test func skipsATicketWithoutATestPlan() {
    #expect(plan([readyTicket(1) { $0.body.sections[.testPlan] = nil }]) == [])
  }

  @Test func skipsATicketWithAnAssignee() {
    #expect(plan([readyTicket(1) { $0.assignees = ["brianpartridge"] }]) == [])
    #expect(plan([claimedTicket(1) { $0.assignees = ["brianpartridge"] }]) == [])
  }
}
