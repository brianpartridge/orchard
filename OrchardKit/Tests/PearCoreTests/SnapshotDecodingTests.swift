import Foundation
import Testing

@testable import PearCore

/// `Fixtures/snapshot.json` is recorded from the live repo. #7, #11 and #62 are real.
/// #12 and #64 are copies of #11 and #62, with values that the real ones do not have.
/// The commits of `defaultBranchRef`, `newestTickets` and the authors are written by hand, and so
/// are `inbox`, `merged` and the `labelEvents` of the issues.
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

  @Test func findsTheNewestCommitOfPear() throws {
    #expect(try recordedSnapshot().newestPearCommit == "0ad97c42a663f70f911f71601fa023e39b5553b0")
  }

  @Test func readsTheCommitOfMain() throws {
    #expect(try recordedSnapshot().mainCommit == "24eacba09ad7d208563a9b628f0c8118dca67e76")
  }

  @Test func decodesChecksAndStatusesOnTheHeadCommit() throws {
    let pullRequest = try #require(recordedSnapshot().pullRequests.first)

    #expect(pullRequest.headSHA == "4be426a9a91d6551ff39bc572126106e31e3deab")
    #expect(
      pullRequest.checks == [
        "lint": .success,
        "test": .success,
      ]
    )
    #expect(
      pullRequest.statuses.mapValues(\.state) == ["pear/self-review": .success, "pear/pr-review": .success]
    )
  }

  @Test func usesTheNewestRunOfACheck() throws {
    let pullRequest = try #require(recordedSnapshot().pullRequests.last)

    #expect(pullRequest.checks["lint"] == .failure)
    #expect(pullRequest.checks["test"] == .pending)
  }

  @Test func aSkippedCheckIsASuccess() throws {
    let pullRequest = try #require(recordedSnapshot().pullRequests.last)

    #expect(pullRequest.checks["docs"] == .success)
    #expect(pullRequest.checks["links"] == .success)
  }

  /// #64 has a CI job with the name `pear/self-review`, and it passed.
  @Test func aCheckNeverCountsAsAReviewStatus() throws {
    let pullRequest = try #require(recordedSnapshot().pullRequests.last)

    let createdAt = try Date("2026-12-12T21:00:00Z", strategy: .iso8601)
    #expect(
      pullRequest.statuses == [
        "pear/self-review": PullRequest.CommitStatus(state: .pending, createdAt: createdAt),
        "pear/pr-review": PullRequest.CommitStatus(state: .failure, createdAt: createdAt),
      ]
    )
    #expect(pullRequest.checks["pear/self-review"] == .success)
  }

  /// Without this, every finished check would read as failed.
  @Test func aReplyWithoutConclusionsIsAnError() {
    #expect(throws: DecodingError.self) {
      try recordedSnapshot(replacing: #""conclusion""#, with: #""other""#)
    }
  }

  /// GitHub does this when no Mac is free for the job.
  @Test func aCancelledJobIsNotAFailure() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""conclusion":"FAILURE""#,
      with: #""conclusion":"CANCELLED""#
    )

    let states = snapshot.pullRequests.flatMap(\.checks.values)
    #expect(states.contains(.cancelled))
    #expect(!states.contains(.failure))
  }

  /// The jobs `lint` and `test` of the head commit of #62, cancelled with these steps.
  private func cancelledJobs(lintSteps: Int, testSteps: Int) throws -> PullRequest {
    let recorded = """
      "nodes":[{"type":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"SUCCESS",\
      "startedAt":"2026-12-12T20:45:11Z"},{"type":"CheckRun","name":"test","status":"COMPLETED",\
      "conclusion":"SUCCESS","startedAt":"2026-12-12T20:45:10Z"}
      """
    let cancelled = """
      "nodes":[{"type":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"CANCELLED",\
      "startedAt":"2026-12-12T20:45:11Z","steps":{"totalCount":\(lintSteps)},\
      "checkSuite":{"workflowRun":{"databaseId":7001}}},{"type":"CheckRun","name":"test",\
      "status":"COMPLETED","conclusion":"CANCELLED","startedAt":"2026-12-12T20:45:10Z",\
      "steps":{"totalCount":\(testSteps)},"checkSuite":{"workflowRun":{"databaseId":7001}}}
      """
    return try #require(recordedSnapshot(replacing: recorded, with: cancelled).pullRequests.first)
  }

  /// GitHub cancels a job that it has no runner for before its first step.
  @Test func readsTheJobsThatGotNoRunner() throws {
    let pullRequest = try cancelledJobs(lintSteps: 0, testSteps: 0)

    #expect(pullRequest.checks == ["lint": .cancelled, "test": .cancelled])
    #expect(pullRequest.jobsWithoutRunner == ["lint": 7001, "test": 7001])
  }

  /// A job that GitHub cancelled at the time limit has steps.
  @Test func aJobCancelledAfterItStartedHadARunner() throws {
    let pullRequest = try cancelledJobs(lintSteps: 0, testSteps: 4)

    #expect(pullRequest.jobsWithoutRunner == ["lint": 7001])
  }

  /// pear reads the times of a CI run once each of its jobs ended.
  @Test func readsTheCIRunsThatEnded() throws {
    let pullRequest = try cancelledJobs(lintSteps: 0, testSteps: 4)

    #expect(pullRequest.finishedCIRuns == [7001: try Date("2026-12-12T20:45:11Z", strategy: .iso8601)])
    // The recorded jobs say nothing of their CI run.
    #expect(try recordedSnapshot().pullRequests.map(\.finishedCIRuns) == [[:], [:]])
  }

  /// pear does not read a CI run while one of its jobs still runs, because it reads each run once.
  @Test func aCIRunWithAJobThatStillRunsHasNotEnded() throws {
    let recorded = """
      "nodes":[{"type":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"SUCCESS",\
      "startedAt":"2026-12-12T20:45:11Z"},{"type":"CheckRun","name":"test","status":"COMPLETED",\
      "conclusion":"SUCCESS","startedAt":"2026-12-12T20:45:10Z"}
      """
    let running = """
      "nodes":[{"type":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"SUCCESS",\
      "startedAt":"2026-12-12T20:45:11Z","steps":{"totalCount":3},\
      "checkSuite":{"workflowRun":{"databaseId":7001}}},{"type":"CheckRun","name":"test",\
      "status":"IN_PROGRESS","startedAt":"2026-12-12T20:45:10Z",\
      "steps":{"totalCount":2},"checkSuite":{"workflowRun":{"databaseId":7001}}}
      """
    let pullRequest = try #require(recordedSnapshot(replacing: recorded, with: running).pullRequests.first)

    #expect(pullRequest.checks["test"] == .pending)
    #expect(pullRequest.finishedCIRuns == [:])
  }

  /// Only the runs of pear's CI count, not a run of another workflow on the commit.
  @Test func aRunOfAnotherWorkflowIsNotACIRun() throws {
    let recorded = """
      "nodes":[{"type":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"SUCCESS",\
      "startedAt":"2026-12-12T20:45:11Z"},{"type":"CheckRun","name":"test","status":"COMPLETED",\
      "conclusion":"SUCCESS","startedAt":"2026-12-12T20:45:10Z"}
      """
    let other = """
      "nodes":[{"type":"CheckRun","name":"lint","status":"COMPLETED","conclusion":"SUCCESS",\
      "startedAt":"2026-12-12T20:45:11Z","steps":{"totalCount":3},\
      "checkSuite":{"workflowRun":{"databaseId":7001}}},{"type":"CheckRun","name":"test",\
      "status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-12T20:45:10Z",\
      "steps":{"totalCount":2},"checkSuite":{"workflowRun":{"databaseId":7001}}},\
      {"type":"CheckRun","name":"Agent","status":"COMPLETED","conclusion":"SUCCESS",\
      "startedAt":"2026-12-12T20:50:00Z","steps":{"totalCount":5},\
      "checkSuite":{"workflowRun":{"databaseId":7002}}}
      """
    let pullRequest = try #require(recordedSnapshot(replacing: recorded, with: other).pullRequests.first)

    #expect(pullRequest.finishedCIRuns == [7001: try Date("2026-12-12T20:45:11Z", strategy: .iso8601)])
  }

  /// The recorded jobs passed, and their reply has no steps.
  @Test func aJobThatPassedGotARunner() throws {
    #expect(try recordedSnapshot().pullRequests.map(\.jobsWithoutRunner) == [[:], [:]])
  }

  @Test func readsThatAPullRequestCanMerge() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""mergeable":"UNKNOWN""#,
      with: #""mergeable":"MERGEABLE""#
    )

    #expect(snapshot.pullRequests.first?.mergeability == .mergeable)
  }

  @Test func ignoresChecksOfAnOlderCommit() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""headRefOid":"4be426a"#,
      with: #""headRefOid":"0000000"#
    )

    #expect(snapshot.pullRequests.map(\.checks) == [[:], [:]])
    #expect(snapshot.pullRequests.map(\.statuses) == [[:], [:]])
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

    #expect(last.author == nil)
    // #64 also closes #25 of another repo.
    #expect(last.closingIssues == [10])
    #expect(last.openThreadCount == 1)
    #expect(last.isDraft && last.isFromFork && last.autoMergeIsOn)
    #expect(last.mergeability == .conflicting)
    #expect(last.labels == ["testflight"])
    #expect(
      last.labelEvents == [
        PullRequest.LabelEvent(
          kind: .added,
          label: "testflight",
          actor: "brianpartridge",
          createdAt: Date(timeIntervalSince1970: 1_797_109_200)
        ),
        PullRequest.LabelEvent(
          kind: .removed,
          label: "needs:brian",
          actor: "pear-robot",
          createdAt: Date(timeIntervalSince1970: 1_797_109_260)
        ),
      ]
    )
  }

  /// One open thread is from a person with the login of Copilot, and one from a deleted account.
  @Test func countsOnlyTheThreadsOfTrustedAuthors() throws {
    let pullRequest = try #require(recordedSnapshot().pullRequests.last)

    #expect(pullRequest.openThreadCount == 1)
    #expect(pullRequest.untrustedThreadCount == 2)
  }

  /// The open thread of Copilot starts with `[bug]`. The threads of other people never count.
  @Test func countsTheOpenBugThreads() throws {
    let pullRequests = try recordedSnapshot().pullRequests

    #expect(pullRequests.map(\.openBugThreadCount) == [0, 1])
  }

  @Test func aThreadWithAMinorTagIsNoBug() throws {
    let snapshot = try recordedSnapshot(replacing: "[bug] It fails.", with: " [style] It fails.")

    #expect(snapshot.pullRequests.last?.openBugThreadCount == 0)
  }

  @Test func aThreadWithoutATagIsABug() throws {
    let snapshot = try recordedSnapshot(replacing: "[bug] It fails.", with: "It fails.")

    #expect(snapshot.pullRequests.last?.openBugThreadCount == 1)
  }

  @Test func decodesTheHistoryOfThePullRequest() throws {
    let pullRequest = try #require(recordedSnapshot().pullRequests.first)

    func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }
    #expect(
      pullRequest.history == [
        PullRequest.CommitResult(
          sha: "1111111111111111111111111111111111111111",
          ci: PullRequest.CommitStatus(state: .failure, createdAt: try date("2026-12-12T20:01:00Z")),
          prReview: PullRequest.CommitStatus(state: .failure, createdAt: try date("2026-12-12T20:10:00Z"))
        ),
        PullRequest.CommitResult(sha: "2222222222222222222222222222222222222222"),
        PullRequest.CommitResult(
          sha: "4be426a9a91d6551ff39bc572126106e31e3deab",
          ci: PullRequest.CommitStatus(state: .success, createdAt: try date("2026-12-12T20:45:11Z")),
          prReview: PullRequest.CommitStatus(state: .success, createdAt: try date("2026-12-12T21:00:06Z"))
        ),
      ]
    )
    #expect(try #require(recordedSnapshot().pullRequests.last).history == [])
  }

  @Test func oneFailedJobMakesAPushRed() throws {
    let snapshot = try recordedSnapshot(
      replacing:
        #""name":"lint","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-12T20:00:00Z""#,
      with: #""name":"docs","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-12T20:00:00Z""#
    )

    #expect(snapshot.pullRequests.first?.history.first?.ci?.state == .failure)
  }

  @Test func onePassedJobDoesNotMakeAPushGreen() throws {
    let snapshot = try recordedSnapshot(
      replacing:
        #""name":"lint","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-12T20:45:11Z""#,
      with: #""name":"docs","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-12T20:45:11Z""#
    )

    #expect(snapshot.pullRequests.first?.history.last?.ci?.state == .pending)
  }

  @Test func namesTheTicketsOfOtherPeople() throws {
    let snapshot = try recordedSnapshot()

    #expect(snapshot.untrustedTickets == [13, 14])
    #expect(!snapshot.hasMoreUntrustedTickets)
  }

  @Test func saysWhenMoreTicketsCanBeFromOtherPeople() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""newestTickets":{"#,
      with: #""newestTickets":{"pageInfo":{"hasPreviousPage":true},"#
    )

    #expect(snapshot.hasMoreUntrustedTickets)
    // Other people cannot stop the work.
    #expect(snapshot.truncated == [])
  }

  @Test func readsTheTicketsOfPearRobot() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""robotIssues":{"pageInfo":{"hasNextPage":false},"nodes":[]}"#,
      with: #"""
        "robotIssues":{"nodes":[{"number":8,"title":"","body":"","labels":{"nodes":[{"name":"ticket"}]},
        "assignees":{"nodes":[]},"blockedBy":{"nodes":[]},"projectItems":{"nodes":[]},"comments":{"nodes":[]},
        "labelEvents":{"nodes":[]}}]}
        """#
    )

    #expect(snapshot.tickets.map(\.number) == [8, 11, 12])
  }

  @Test func decodesTheIdeasOfTheInbox() throws {
    let snapshot = try recordedSnapshot()

    #expect(
      snapshot.ideas == [
        Idea(
          number: 3,
          title: "A counter for coffee",
          labels: ["needs:brian"],
          comments: [
            Ticket.Comment(
              author: "pear-robot",
              createdAt: Date(timeIntervalSince1970: 1_797_109_200),
              body: "1. One counter?"
            )
          ],
          status: .shaping
        )
      ]
    )
    #expect(!snapshot.hasMoreIdeas)
  }

  @Test func saysWhenTheInboxHasMore() throws {
    let snapshot = try recordedSnapshot(replacing: #""hasNextPage":false"#, with: #""hasNextPage":true"#)

    #expect(snapshot.hasMoreIdeas)
    #expect(snapshot.ideas.map(\.isCutOff) == [true])
  }

  /// #72 only changes a plan, and #73 is the PR of a ticket.
  /// From both searches, the oldest change first.
  @Test func findsTheMergedSpecsAndPlans() throws {
    let snapshot = try recordedSnapshot()

    #expect(
      snapshot.mergedDocuments == [
        MergedDocument(number: 70, kind: .spec, labels: [], comments: []),
        MergedDocument(number: 71, kind: .plan, labels: [], comments: []),
        MergedDocument(number: 74, kind: .plan, labels: ["docs"], comments: [], isCutOff: true),
      ]
    )
  }

  /// The cut-off files of #72 can hide a new plan, so it stays, and pear leaves it alone. #70 and
  /// #71 show their document, and #73 is the PR of a ticket.
  @Test func keepsAMergeWhoseFilesAreCutOff() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""files":{"nodes":["#,
      with: #""files":{"pageInfo":{"hasNextPage":true},"nodes":["#
    )

    #expect(
      snapshot.mergedDocuments == [
        MergedDocument(number: 70, kind: .spec, labels: [], comments: []),
        MergedDocument(number: 71, kind: .plan, labels: [], comments: []),
        MergedDocument(number: 72, kind: .plan, labels: [], comments: [], isCutOff: true),
        MergedDocument(number: 74, kind: .plan, labels: ["docs"], comments: [], isCutOff: true),
      ]
    )
    let waiting = snapshot.summary().split(separator: "\n").suffix(2).map(String.init)
    let line = { (number: Int) in
      "Merged PR #\(number) waits for you: GitHub cut off its labels or files, so pear leaves it alone."
        + " Remove labels until it has 20 or fewer, or start the planner by hand."
    }
    #expect(waiting == [line(72), line(74)])
  }

  @Test func decodesTheEpicsWithWhoAddedALabel() throws {
    let epic = try #require(recordedSnapshot().epics.first)

    #expect(epic.number == 7)
    #expect(epic.status == .design)
    #expect(
      epic.labelEvents == [
        PullRequest.LabelEvent(
          kind: .added,
          label: "approved:design",
          actor: "brianpartridge",
          createdAt: Date(timeIntervalSince1970: 1_797_105_600)
        )
      ]
    )
  }

  @Test func ignoresThePullRequestsInOtherRepos() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""repository":{"nameWithOwner":"brianpartridge/orchard"}"#,
      with: #""repository":{"nameWithOwner":"someone/other"}"#
    )

    #expect(snapshot.pullRequests == [])
  }

  @Test func ignoresIssuesWithoutTheTicketLabel() throws {
    #expect(try recordedSnapshot().tickets.map(\.number) == [11, 12])
  }

  /// #12 is also Ready in another Project, where Size is not a list of options.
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

  /// The query reads only the reviews of the owner. A review that he did not submit has no time.
  @Test func decodesTheCommentsAndReviewsOfAPullRequest() throws {
    let pullRequests = try recordedSnapshot().pullRequests
    let last = try #require(pullRequests.last)

    func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }
    #expect(pullRequests.first?.comments == [])
    #expect(pullRequests.first?.reviews == [])
    #expect(
      last.comments == [
        Ticket.Comment(author: "pear-robot", createdAt: try date("2026-12-12T21:02:00Z"), body: "Fix it?"),
        Ticket.Comment(
          author: "brianpartridge",
          createdAt: try date("2026-12-12T21:03:00Z"),
          body: "Yes, fix it."
        ),
        Ticket.Comment(author: nil, createdAt: try date("2026-12-12T21:04:00Z"), body: "Gone."),
      ]
    )
    #expect(
      last.reviews == [
        PullRequest.Review(author: "brianpartridge", submittedAt: try date("2026-12-12T21:05:00Z"))
      ]
    )
  }

  /// The newest review of each person, from everyone. A bot gets `[bot]`, a review of a commit
  /// that GitHub no longer has has no commit, and a state that pear does not know has no state.
  @Test func decodesTheLatestReviewsWithTheAuthorStateAndCommit() throws {
    let pullRequests = try recordedSnapshot().pullRequests

    #expect(pullRequests.first?.latestReviews == [])
    #expect(
      pullRequests.last?.latestReviews == [
        PullRequest.LatestReview(
          author: "brianpartridge",
          state: .approved,
          sha: "4be426a9a91d6551ff39bc572126106e31e3deab"
        ),
        PullRequest.LatestReview(
          author: "copilot-pull-request-reviewer[bot]",
          state: .commented,
          sha: "1111111111111111111111111111111111111111"
        ),
        PullRequest.LatestReview(author: nil, state: .dismissed, sha: nil),
        PullRequest.LatestReview(
          author: "someone",
          state: nil,
          sha: "4be426a9a91d6551ff39bc572126106e31e3deab"
        ),
      ]
    )
  }

  /// A plain comment of the owner after his approval, such as a reply in a thread, does not hide
  /// the approval: GitHub leaves comments out of `latestOpinionatedReviews`.
  @Test func readsTheLatestReviewsWithoutComments() {
    #expect(snapshotQuery.contains("latestReviews: latestOpinionatedReviews(first: 20) {"))
    #expect(!snapshotQuery.contains(" latestReviews(first:"))
  }

  @Test func readsTheChangedFilesOfEachOpenPR() {
    #expect(snapshotQuery.contains("files(first: 30) { pageInfo { hasNextPage } nodes { path changeType } }"))
  }

  /// A cut-off list is unknown, and a change that pear does not know has none. A cut-off list is
  /// not in `truncated`, because only a spec or plan PR needs the files.
  @Test func decodesTheChangedFilesOfAnOpenPR() throws {
    let snapshot = try recordedSnapshot()

    #expect(
      snapshot.pullRequests.first?.changedFiles == [
        PullRequest.ChangedFile(path: "OrchardKit/Package.swift", change: .modified),
        PullRequest.ChangedFile(path: "docs/old.md", change: nil),
      ]
    )
    #expect(snapshot.pullRequests.last?.changedFiles == nil)
    #expect(snapshot.truncated == [])
  }

  /// GitHub can give no list of files. Then nobody knows them, and the rest of the snapshot counts.
  @Test func noListOfFilesIsUnknown() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""files":{"pageInfo":{"hasNextPage":false},"nodes":[{"path":"OrchardKit/Package.swift""#,
      with: #""files":null,"other":{"nodes":[{"path":"OrchardKit/Package.swift""#
    )

    #expect(snapshot.pullRequests.map(\.number) == [62, 64])
    #expect(snapshot.pullRequests.first?.changedFiles == nil)
  }

  @Test func saysWhenGitHubHasMoreLatestReviews() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""latestReviews":{"pageInfo":{"hasNextPage":false}"#,
      with: #""latestReviews":{"pageInfo":{"hasNextPage":true}"#
    )

    #expect(snapshot.truncated.map(\.description) == ["latest reviews of #62", "latest reviews of #64"])
  }

  @Test func saysWhenGitHubHasOlderLabelEvents() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""timelineItems":{"pageInfo":{"hasPreviousPage":false}"#,
      with: #""timelineItems":{"pageInfo":{"hasPreviousPage":true}"#
    )

    #expect(snapshot.truncated.map(\.description) == ["label events of #62", "label events of #64"])
  }

  @Test func saysWhenGitHubHasOlderCommentsOfAPullRequest() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""comments":{"pageInfo":{"hasPreviousPage":false}"#,
      with: #""comments":{"pageInfo":{"hasPreviousPage":true}"#
    )

    #expect(snapshot.truncated.map(\.description) == ["comments of #62", "comments of #64"])
  }

  @Test func saysWhenGitHubHasOlderComments() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""comments":{"nodes":[{"#,
      with: #""comments":{"pageInfo":{"hasPreviousPage":true},"nodes":[{"#
    )

    #expect(snapshot.truncated.map(\.description) == ["comments of #12"])
  }

  @Test func saysWhenGitHubHasMore() throws {
    let snapshot = try recordedSnapshot(
      replacing: #""hasNextPage":false"#,
      with: #""hasNextPage":true"#
    )

    #expect(
      snapshot.truncated.map(\.description) == [
        "open issues", "open PRs",
        "labels of #7",
        "labels of #11", "epic labels of #11", "blockers of #11", "Projects of #11",
        "labels of #12", "epic labels of #12", "blockers of #12", "Projects of #12",
        "labels of #62", "closing issues of #62", "review threads of #62", "latest reviews of #62",
        "checks of #62",
        "labels of #64", "closing issues of #64", "review threads of #64", "latest reviews of #64",
        "checks of #64",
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
  return try Snapshot(graphQLResponse: reply, config: PearConfig())
}
