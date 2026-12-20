import Testing

@testable import PearCore

@Suite struct IncompleteSnapshotTests {
  private let ended = run(request(.implementer, "1"), .ended)

  @Test(
    arguments: [
      Snapshot.Truncation(list: .openIssues),
      Snapshot.Truncation(list: .openPullRequests),
      Snapshot.Truncation(list: .closingIssues, number: 100),
      // An issue that can be a ticket, with the label cut off.
      Snapshot.Truncation(list: .labels, number: 9),
    ]
  )
  func startsNoTicketWhenSomethingCanBeHidden(truncation: Snapshot.Truncation) {
    let other = pullRequest { $0.closingIssues = [] }

    #expect(plan([claimedTicket(1), readyTicket(2)], [other], runs: [ended], truncated: [truncation]) == [])
    #expect(plan([], [other], runs: [ended], truncated: [truncation]) == [])
  }

  @Test(
    arguments: [{ $0.author = "someone" }, { $0.isFromFork = true }]
      as [@Sendable (inout PullRequest) -> Void]
  )
  func aPRFromAStrangerDoesNotStopTheWork(change: @Sendable (inout PullRequest) -> Void) {
    #expect(
      plan(
        [readyTicket(1)],
        [pullRequest(change)],
        truncated: [Snapshot.Truncation(list: .closingIssues, number: 100)]
      ) == claim(1, worker: "1")
    )
  }

  @Test func aTicketWithAPRGoesOnWhenIssuesAreHidden() {
    #expect(
      plan(
        [claimedTicket(1) { $0.status = .inReview }, readyTicket(2)],
        [reviewedPullRequest()],
        truncated: [Snapshot.Truncation(list: .openIssues)]
      ) == [.turnOnAutoMerge(pullRequest: 100, sha: "aaa")]
    )
  }

  @Test func leavesAnIncompleteItemAloneAndKeepsItsModules() {
    let incomplete = readyTicket(1) { $0.body.sections[.modules] = "Shell" }
    let sameModule = readyTicket(2) { $0.body.sections[.modules] = "Shell" }

    #expect(
      plan(
        [incomplete, sameModule, readyTicket(3)],
        truncated: [Snapshot.Truncation(list: .labels, number: 1)]
      ) == claim(3, worker: "1")
    )
  }

  @Test func leavesAnIncompletePRAlone() {
    #expect(
      plan(
        [claimedTicket(1) { $0.status = .inReview }],
        [reviewedPullRequest()],
        runs: [ended],
        truncated: [Snapshot.Truncation(list: .reviewThreads, number: 100)]
      ) == []
    )
  }

  @Test func listsThatTheRulesDoNotReadDoNotStopTheWork() {
    #expect(
      plan(
        [claimedTicket(1) { $0.status = .inReview }],
        [reviewedPullRequest()],
        truncated: [
          Snapshot.Truncation(list: .epicLabels, number: 1),
          Snapshot.Truncation(list: .comments, number: 1),
          Snapshot.Truncation(list: .labelEvents, number: 100),
          Snapshot.Truncation(list: .latestReviews, number: 100),
        ]
      ) == [.turnOnAutoMerge(pullRequest: 100, sha: "aaa")]
    )
  }
}
