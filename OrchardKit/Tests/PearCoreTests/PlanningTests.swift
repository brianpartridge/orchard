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
    #expect(request.prompt.hasPrefix("Plan the spec that PR #70 merged. Follow AGENTS.md. "))
    #expect(request.prompt.contains("post your last comment on PR #70"))
    #expect(request.prompt.contains("with the line pear:planned on its own"))
  }

  @Test func aMergedPlanStartsTheFiling() {
    let request = planner(71, .plan)

    #expect(plan([merged(71, .plan)]) == [.start(request)])
    #expect(request.prompt.hasPrefix("File the tickets of the plan that PR #71 merged. Follow AGENTS.md. "))
    #expect(request.prompt.contains("post your last comment on PR #71"))
  }

  @Test func thePlannerRunsOncePerMerge() {
    let request = planner(70, .spec)

    #expect(plan([merged(70, .spec)], runs: [run(request, .live)]) == [])
    #expect(plan([merged(70, .spec)], runs: [run(request, .judged(.finished))]) == [])
    // A run that ended before it did its job starts once more.
    let ended = run(request, .ended)
    #expect(
      plan([merged(70, .spec)], runs: [ended]) == [.finishRun(id: "run", .unfinished), .start(request)]
    )
  }

  /// GitHub can show the sign some seconds late, so a planner that looks unfinished right after
  /// its end waits for a later tick. A sign or a label that GitHub shows already counts at once.
  @Test func aPlannerWithoutItsSignWaitsForGitHubRightAfterItsEnd() {
    var ended = run(planner(70, .spec), .ended)

    ended.endedAt = minute(10).addingTimeInterval(-59)
    #expect(plan([merged(70, .spec)], runs: [ended]) == [])
    ended.endedAt = minute(9)
    #expect(
      plan([merged(70, .spec)], runs: [ended]) == [
        .finishRun(id: "run", .unfinished), .start(planner(70, .spec)),
      ]
    )
    ended.endedAt = minute(10).addingTimeInterval(-5)
    var signed = merged(70, .spec)
    signed.comments = [
      Ticket.Comment(author: "pear-robot", createdAt: minute(9), body: "Done.\n\npear:planned")
    ]
    #expect(plan([signed], runs: [ended]) == [.finishRun(id: "run", .finished)])
    // The label is there, so the planner asked Brian at once.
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
    let ended = run(planner(70, .spec), .ended)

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

  @Test(arguments: [
    ("Filed #1 and #2.\n\npear:planned", true),
    ("Filed #1.\n  `pear:planned`  \n", true),
    ("pear:planned", true),
    ("Filed #1. pear:planned", false),
    // pear's stuck comment, with the end of the log of a planner that did not post its sign.
    ("The planner ended two times.\n\n~~~~~~\nMy last comment:\npear:planned\n~~~~~~", false),
    ("pear:planned-not", false),
    ("Which one?", false),
  ])
  func aLineOfItsOwnIsTheSign(text: String, isSign: Bool) {
    #expect(PlannerSign.isIn(text) == isSign)
  }
}
