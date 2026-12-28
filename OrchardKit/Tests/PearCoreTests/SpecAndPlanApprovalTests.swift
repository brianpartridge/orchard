import Foundation
import Testing

@testable import PearCore

/// The owner's approval is the review of a spec or plan PR: pear sets `pear/pr-review` and turns on
/// auto-merge, with no critic, no Copilot and no worker.
@Suite struct SpecAndPlanApprovalTests {
  private let passes: [Action] = [
    .passOwnerApproval(pullRequest: 200, sha: "aaa"),
    .turnOnAutoMerge(pullRequest: 200, sha: "aaa"),
  ]

  // MARK: The approval

  @Test func theApprovalOfTheOwnerSetsTheCheckAndTurnsOnAutoMerge() {
    #expect(plan([], [approvedSpec()]) == passes)
  }

  @Test func aPlanPRPassesToo() {
    let planPR = approvedSpec {
      $0.headBranch = "pear/plan-coffee"
      $0.changedFiles = [
        changedFile("docs/plans/0002-coffee.md"), changedFile("docs/specs/0002-coffee.md", .modified),
      ]
    }

    #expect(plan([], [planPR]) == passes)
  }

  /// The check passed and auto-merge is on, so a second tick has nothing more to do.
  @Test func aSecondTickDoesNothingMore() {
    let passed = approvedSpec {
      $0.statuses = ["pear/pr-review": status(.success)]
      $0.autoMergeIsOn = true
    }

    #expect(plan([], [passed]) == [])
  }

  /// For example when the start of auto-merge failed in the tick that set the check.
  @Test func aPassedCheckWithoutAutoMergeOnlyTurnsOnAutoMerge() {
    let passed = approvedSpec { $0.statuses = ["pear/pr-review": status(.success)] }

    #expect(plan([], [passed]) == [.turnOnAutoMerge(pullRequest: 200, sha: "aaa")])
  }

  @Test func theApprovalPassesTheCheckOnlyInModeRun() {
    var settings = PearSettings.withoutWorkLimits
    settings.mode = .pause

    #expect(plan([], [approvedSpec()], settings: settings) == [])
  }

  // MARK: What a spec or plan PR is

  @Test(arguments: notSpecsOrPlans)
  func theApprovalPassesOnlyASpecOrPlanPR(_ name: String, pullRequest: PullRequest) {
    #expect(plan([], [pullRequest]) == [], "\(name)")
  }

  /// The snapshot says so for the PR, so pear does not know all of what the rules read.
  @Test(arguments: [Snapshot.Truncation.List.labels, .reviewThreads, .closingIssues])
  func aCutOffListThatTheRulesReadStopsIt(list: Snapshot.Truncation.List) {
    let truncated = [Snapshot.Truncation(list: list, number: 200)]

    #expect(plan([], [approvedSpec()], truncated: truncated) == [])
  }

  // MARK: What stops it

  @Test(arguments: stops)
  func theseStopIt(_ name: String, pullRequest: PullRequest) {
    #expect(plan([], [pullRequest]) == [], "\(name)")
  }

  /// A push after the approval moves the head, so the approval is of an older commit.
  @Test func anApprovalOfAnOlderCommitDoesNotCount() {
    #expect(plan([], [specPullRequest { $0.latestReviews = [ownerReview(of: "zzz")] }]) == [])
    #expect(plan([], [specPullRequest { $0.latestReviews = [ownerReview(of: nil)] }]) == [])
  }

  @Test(arguments: ["someone", "pear-robot", "copilot-pull-request-reviewer[bot]", "brianpartridge[bot]"])
  func anApprovalByAnotherLoginDoesNotCount(login: String) {
    #expect(plan([], [specPullRequest { $0.latestReviews = [ownerReview(by: login)] }]) == [])
  }

  @Test(
    arguments: [.changesRequested, .commented, .dismissed, .pending, nil] as [PullRequest.LatestReview.State?]
  )
  func onlyAnApprovalCounts(state: PullRequest.LatestReview.State?) {
    #expect(plan([], [specPullRequest { $0.latestReviews = [ownerReview(state)] }]) == [])
  }

  // MARK: No review and no place

  /// With Copilot as the PR reviewer and one place, the ready ticket takes the place, before and
  /// after the approval. Nothing reviews the spec PR.
  @Test func startsNoCriticAsksNoCopilotAndTakesNoPlace() {
    var settings = PearSettings.withoutWorkLimits
    settings.workerCount = 1
    settings.prReviewer = .copilot

    #expect(plan([readyTicket(2)], [specPullRequest()], settings: settings) == claim(2, worker: "1"))
    #expect(plan([readyTicket(2)], [approvedSpec()], settings: settings) == passes + claim(2, worker: "1"))
  }

  /// A PR that closes a ticket keeps its review, whatever its branch and files.
  @Test func aPRThatClosesATicketKeepsItsReview() {
    let ticketPR = approvedSpec {
      $0.number = 100
      $0.closingIssues = [1]
    }
    let critic = WorkerRequest(role: .critic, worker: "critic", ticket: 1, pullRequest: 100, headSHA: "aaa")

    #expect(plan([claimedTicket(1) { $0.status = .inReview }], [ticketPR]) == [.start(critic)])
  }

  // MARK: The wait for the owner

  @Test func pearStatusSaysThatASpecPRWaitsForTheApproval() {
    let waiting = Snapshot(tickets: [], pullRequests: [specPullRequest()], truncated: [])
    let approved = Snapshot(tickets: [], pullRequests: [approvedSpec()], truncated: [])

    #expect(waiting.summary().hasSuffix("PR #200 waits for your approval"))
    #expect(!approved.summary().contains("approval"))
  }

  @Test(arguments: noWaits)
  func theseDoNotWaitForTheApproval(_ name: String, pullRequest: PullRequest) {
    #expect(!pullRequest.waitsForApproval(config: PearConfig()), "\(name)")
  }
}

private let notSpecsOrPlans: [(String, PullRequest)] = [
  ("another author", approvedSpec { $0.author = "brianpartridge" }),
  ("an author who no longer exists", approvedSpec { $0.author = nil }),
  ("a fork", approvedSpec { $0.isFromFork = true }),
  ("a ticket branch", approvedSpec { $0.headBranch = "pear/1-a-ticket" }),
  ("a branch with spec in its name", approvedSpec { $0.headBranch = "pear/1-spec-coffee" }),
  ("a closed ticket", approvedSpec { $0.closingIssues = [1] }),
  (
    "a code file",
    approvedSpec { $0.changedFiles?.append(changedFile("OrchardKit/Package.swift", .modified)) }
  ),
  ("another folder of docs", approvedSpec { $0.changedFiles?.append(changedFile("docs/pear/README.md")) }),
  (
    "a folder inside docs/specs",
    approvedSpec { $0.changedFiles = [changedFile("docs/specs/old/0001-coffee.md")] }
  ),
  (
    "a file that is not Markdown",
    approvedSpec { $0.changedFiles = [changedFile("docs/specs/0002-coffee.txt")] }
  ),
  ("a file named .md", approvedSpec { $0.changedFiles = [changedFile("docs/specs/.md")] }),
  ("a deleted spec", approvedSpec { $0.changedFiles = [changedFile("docs/specs/0001-coffee.md", .deleted)] }),
  ("a renamed spec", approvedSpec { $0.changedFiles = [changedFile("docs/specs/0001-tea.md", .renamed)] }),
  ("a copied spec", approvedSpec { $0.changedFiles = [changedFile("docs/specs/0001-tea.md", .copied)] }),
  (
    "a spec that became a link",
    approvedSpec { $0.changedFiles = [changedFile("docs/specs/0001-coffee.md", .changed)] }
  ),
  ("an unknown change", approvedSpec { $0.changedFiles = [changedFile("docs/specs/0002-coffee.md", nil)] }),
  ("a cut-off list of files", approvedSpec { $0.changedFiles = nil }),
  ("no file", approvedSpec { $0.changedFiles = [] }),
]

private let stops: [(String, PullRequest)] = [
  ("a draft", approvedSpec { $0.isDraft = true }),
  ("an open thread", approvedSpec { $0.openThreadCount = 1 }),
  ("a thread of a stranger", approvedSpec { $0.untrustedThreadCount = 1 }),
  ("needs:brian", approvedSpec { $0.labels = ["needs:brian"] }),
  ("pear:stuck", approvedSpec { $0.labels = ["pear:stuck"] }),
]

private let noWaits: [(String, PullRequest)] = [
  ("a draft", specPullRequest { $0.isDraft = true }),
  ("an open thread", specPullRequest { $0.openThreadCount = 1 }),
  ("needs:brian", specPullRequest { $0.labels = ["needs:brian"] }),
  ("pear:stuck", specPullRequest { $0.labels = ["pear:stuck"] }),
  ("a code file", specPullRequest { $0.changedFiles?.append(changedFile("App/Info.plist")) }),
]

/// The spec PR, with the owner's approval of its head commit.
private func approvedSpec(_ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
  specPullRequest {
    $0.latestReviews = [ownerReview()]
    change(&$0)
  }
}

private func changedFile(_ path: String, _ change: PullRequest.ChangedFile.Change? = .added)
  -> PullRequest.ChangedFile
{
  PullRequest.ChangedFile(path: path, change: change)
}

private func ownerReview(
  by author: String? = "brianpartridge",
  _ state: PullRequest.LatestReview.State? = .approved,
  of sha: String? = "aaa"
) -> PullRequest.LatestReview {
  PullRequest.LatestReview(author: author, state: state, sha: sha)
}

/// A spec PR out of draft, which the owner did not approve yet. Only its files and its branch make
/// it one.
func specPullRequest(_ change: (inout PullRequest) -> Void = { _ in }) -> PullRequest {
  pullRequest {
    $0.number = 200
    $0.title = "Spec: coffee"
    $0.isDraft = false
    $0.headBranch = "pear/spec-coffee"
    $0.closingIssues = []
    $0.checks = [:]
    $0.changedFiles = [PullRequest.ChangedFile(path: "docs/specs/0002-coffee.md", change: .added)]
    change(&$0)
  }
}
