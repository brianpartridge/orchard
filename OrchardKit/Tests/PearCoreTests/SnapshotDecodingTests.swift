import Foundation
import Testing

@testable import PearCore

/// `Fixtures/snapshot.json` is recorded from the live repo. #7, #11 and #62 are real.
/// #12 and #64 are copies of #11 and #62, with values that the real ones do not have.
@Suite struct SnapshotDecodingTests {
  @Test func decodesTicketFieldsFromTheProject() throws {
    let ticket = try #require(recordedSnapshot().tickets.first)

    #expect(ticket.number == 11)
    #expect(ticket.title == "pear: read the GitHub state")
    #expect(ticket.status == .ready)
    #expect(ticket.priority == .p0)
    #expect(ticket.size == .medium)
    #expect(ticket.risk == .low)
    #expect(ticket.epic == Ticket.Epic(number: 7, labels: ["epic"]))
    #expect(ticket.blockers == [Ticket.Blocker(number: 10, isClosed: true)])
    #expect(ticket.assignees == ["brianpartridge"])
    #expect(ticket.body.modules == ["pear", "CI"])
    #expect(ticket.missing == [])
  }

  @Test func decodesChecksAndStatusesOnTheHeadCommit() throws {
    let pullRequest = try #require(recordedSnapshot().pullRequests.first)

    #expect(pullRequest.headSHA == "4be426a9a91d6551ff39bc572126106e31e3deab")
    #expect(
      pullRequest.checks == [
        "lint": .success,
        "test": .success,
        "pear/self-review": .success,
        "pear/pr-review": .success,
      ]
    )
  }

  @Test func usesTheNewestRunOfACheck() throws {
    let pullRequest = try #require(recordedSnapshot().pullRequests.last)

    #expect(pullRequest.checks == ["lint": .failure, "test": .pending, "pear/pr-review": .failure])
  }

  @Test func ignoresChecksOfAnOlderCommit() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""headRefOid":"4be426a"#,
      with: #""headRefOid":"0000000"#
    )

    #expect(snapshot.pullRequests.map(\.checks) == [[:], [:]])
  }

  @Test func decodesThePullRequest() throws {
    let pullRequests = try recordedSnapshot().pullRequests
    let first = try #require(pullRequests.first)
    let last = try #require(pullRequests.last)

    #expect(first.author == "pear-robot")
    #expect(first.headBranch == "pear/10-point-free-packages")
    #expect(first.closingIssues == [10])
    #expect(first.openThreadCount == 0)
    #expect(!first.isDraft && !first.isFromFork && !first.autoMergeIsOn)
    #expect(first.mergeability == .unknown)
    #expect(first.reviewDecision == nil)

    #expect(last.author == nil)
    #expect(last.openThreadCount == 1)
    #expect(last.isDraft && last.isFromFork && last.autoMergeIsOn)
    #expect(last.mergeability == .conflicting)
    #expect(last.reviewDecision == .reviewRequired)
    #expect(last.labels == ["testflight"])
    #expect(
      last.labelEvents == [
        PullRequest.LabelEvent(
          kind: .added,
          label: "testflight",
          actor: "brianpartridge",
          createdAt: Date(timeIntervalSince1970: 1_797_109_200)
        )
      ]
    )
  }

  @Test func ignoresIssuesWithoutTheTicketLabel() throws {
    #expect(try recordedSnapshot().tickets.map(\.number) == [11, 12])
  }

  @Test func reportsAnEmptyProjectStatus() throws {
    let ticket = try #require(recordedSnapshot().tickets.last)

    #expect(ticket.status == nil)
    #expect(ticket.missing == ["Test plan", "Status in the Project"])
  }

  @Test func readsComments() throws {
    let ticket = try #require(recordedSnapshot().tickets.last)

    #expect(
      ticket.comments == [
        Ticket.Comment(
          author: "pear-robot",
          createdAt: Date(timeIntervalSince1970: 1_797_109_200),
          body: "Which module?"
        )
      ]
    )
  }

  @Test func saysWhenGitHubHasMore() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""hasNextPage":false"#,
      with: #""hasNextPage":true"#
    )

    #expect(
      snapshot.truncated == [
        "open issues", "open PRs", "blockers of #11", "blockers of #12",
        "review threads on #62", "checks on #62", "review threads on #64", "checks on #64",
      ]
    )
  }
}

func recordedReply() throws -> Data {
  let url = try #require(
    Bundle.module.url(forResource: "snapshot", withExtension: "json", subdirectory: "Fixtures")
  )
  return try Data(contentsOf: url)
}

private func recordedSnapshot(replacing old: String = "", with new: String = "") throws -> Snapshot {
  var reply = try recordedReply()
  if !old.isEmpty {
    reply = Data(String(decoding: reply, as: UTF8.self).replacing(old, with: new).utf8)
  }
  return try Snapshot(graphQLResponse: reply, projectNumber: 3)
}
