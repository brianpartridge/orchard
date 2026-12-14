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
      snapshot.summary == """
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
}
