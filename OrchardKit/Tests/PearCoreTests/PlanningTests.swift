import Foundation
import Testing

@testable import PearCore

@Suite struct PlanningTests {
  private func merged(_ number: Int, _ kind: MergedDocument.Kind, labels: Set<String> = []) -> MergedDocument
  {
    MergedDocument(number: number, kind: kind, labels: labels, comments: [])
  }

  private func plan(_ documents: [MergedDocument], runs: [Run] = []) -> [Action] {
    var snapshot = Snapshot(tickets: [], pullRequests: [], truncated: [])
    snapshot.mergedDocuments = documents
    return Dispatcher.plan(snapshot: snapshot, runs: runs, now: minute(10), settings: .withoutWorkLimits)
  }

  private func planner(_ number: Int, _ kind: MergedDocument.Kind) -> WorkerRequest {
    WorkerRequest(role: .planner, worker: "plan", ticket: number, document: kind)
  }

  @Test func aMergedSpecStartsThePlan() {
    let request = planner(70, .spec)

    #expect(plan([merged(70, .spec)]) == [.start(request)])
    #expect(request.prompt == "Plan the spec that PR #70 merged. Follow AGENTS.md.")
  }

  @Test func aMergedPlanStartsTheFiling() {
    let request = planner(71, .plan)

    #expect(plan([merged(71, .plan)]) == [.start(request)])
    #expect(request.prompt == "File the tickets of the plan that PR #71 merged. Follow AGENTS.md.")
  }

  @Test func thePlannerRunsOncePerMerge() {
    let request = planner(70, .spec)

    #expect(plan([merged(70, .spec)], runs: [run(request, .live)]) == [])
    #expect(plan([merged(70, .spec)], runs: [run(request, .judged(.finished))]) == [])
    // An exit without an error is the end of its job.
    var ended = run(request, .ended)
    ended.exitCode = 0
    #expect(plan([merged(70, .spec)], runs: [ended]) == [.finishRun(id: "run", .finished)])
    // A run that ended before it did its job starts once more.
    ended.exitCode = 1
    #expect(
      plan([merged(70, .spec)], runs: [ended]) == [.finishRun(id: "run", .unfinished), .start(request)]
    )
  }

  /// A planner that asked Brian exits without an error, and GitHub can show its `needs:brian`
  /// some seconds late. A finished planner never runs again for that merge, so a planner that
  /// looks finished right after its end waits for a later tick.
  @Test func aFinishedPlannerWaitsForGitHubRightAfterItsEnd() {
    var ended = run(planner(70, .spec), .ended)
    ended.exitCode = 0

    ended.endedAt = minute(10).addingTimeInterval(-59)
    #expect(plan([merged(70, .spec)], runs: [ended]) == [])
    ended.endedAt = minute(9)
    #expect(plan([merged(70, .spec)], runs: [ended]) == [.finishRun(id: "run", .finished)])
    // The label is there, so the planner asked Brian at once.
    ended.endedAt = minute(10).addingTimeInterval(-5)
    #expect(
      plan([merged(70, .spec, labels: ["needs:brian"])], runs: [ended]) == [
        .finishRun(id: "run", .askedBrian)
      ]
    )
  }

  /// One shaper or planner at a time, so the second merge waits for the next tick.
  @Test func startsOnePlannerAtATime() {
    #expect(plan([merged(70, .spec), merged(71, .plan)]) == [.start(planner(70, .spec))])
    #expect(
      plan([merged(70, .spec), merged(71, .plan)], runs: [run(planner(70, .spec), .judged(.finished))]) == [
        .start(planner(71, .plan))
      ]
    )
  }

  @Test func anAnswerLetsThePlannerGoOn() {
    let asked = run(planner(70, .spec), .judged(.askedBrian))
    let answered = MergedDocument(
      number: 70,
      kind: .spec,
      labels: ["needs:brian"],
      comments: [
        Ticket.Comment(author: "pear-robot", createdAt: minute(2), body: "Which one?"),
        Ticket.Comment(author: "brianpartridge", createdAt: minute(3), body: "This one."),
      ]
    )

    #expect(plan([merged(70, .spec, labels: ["needs:brian"])], runs: [asked]) == [])
    #expect(plan([answered], runs: [asked]) == [.removeLabel("needs:brian", from: 70)])
    #expect(plan([merged(70, .spec)], runs: [asked]) == [.start(planner(70, .spec))])
  }

  @Test func aStoppedPlannerMakesTheMergeStuck() {
    var stopped = run(planner(70, .spec), .judged(.unfinished))
    stopped.stoppedAt = minute(5)

    let actions = plan([merged(70, .spec)], runs: [stopped])

    #expect(actions.count == 2)
    guard case .comment(let text, on: 70) = actions.first else {
      Issue.record("No comment on the PR: \(actions)")
      return
    }
    #expect(text.contains("does not start the planner again"))
    #expect(actions.last == .addLabel("pear:stuck", to: 70))
  }

  /// Its labels can hide `needs:brian` or `pear:stuck`.
  @Test func leavesAMergeWithCutOffLabelsAlone() {
    var document = merged(70, .spec)
    document.isCutOff = true
    var ended = run(planner(70, .spec), .ended)
    ended.exitCode = 0

    #expect(plan([document]) == [])
    #expect(plan([document], runs: [ended]) == [])
  }

  @Test(arguments: [
    ("pear/spec-coffee", ["docs/specs/0001-coffee.md"], MergedDocument.Kind?.some(.spec)),
    ("pear/plan-coffee", ["docs/plans/0001-coffee.md"], .plan),
    ("pear/plan-coffee", [], nil),
    ("pear/plan-coffee", ["docs/specs/0001-coffee.md"], nil),
    ("pear/12-a-ticket", ["docs/specs/0001-coffee.md"], nil),
    ("pear/spec-coffee", ["docs/specs/_template.md"], nil),
    ("pear/spec-coffee", ["docs/specs/old/0001-coffee.md"], nil),
  ])
  func aPRCountsWhenItsBranchAddsTheDocument(branch: String, added: [String], kind: MergedDocument.Kind?) {
    #expect(MergedDocument.kind(branch: branch, addedFiles: added) == kind)
  }
}
