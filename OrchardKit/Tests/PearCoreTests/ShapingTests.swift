import Foundation
import Testing

@testable import PearCore

@Suite struct ShapingTests {
  private func idea(_ change: (inout Idea) -> Void = { _ in }) -> Idea {
    var idea = Idea(number: 5, title: "An idea", labels: [], comments: [], status: .shaping)
    change(&idea)
    return idea
  }

  private func plan(_ ideas: [Idea], runs: [Run] = [], hasMoreIdeas: Bool = false) -> [Action] {
    var snapshot = Snapshot(tickets: [], pullRequests: [], truncated: [])
    snapshot.ideas = ideas
    snapshot.hasMoreIdeas = hasMoreIdeas
    return Dispatcher.plan(snapshot: snapshot, runs: runs, now: minute(10), config: .withoutWorkLimits)
  }

  private func comment(_ author: String, _ minutes: Int) -> Ticket.Comment {
    Ticket.Comment(author: author, createdAt: minute(minutes), body: "Text.")
  }

  private let shaper = WorkerRequest(role: .shaper, worker: "plan", ticket: 5)

  @Test func startsTheShaperForAnIdeaInShaping() {
    #expect(plan([idea()]) == [.start(shaper)])
    #expect(plan([idea { $0.status = .inbox }]) == [])
    #expect(plan([idea { $0.status = .specReview }]) == [])
  }

  @Test func startsTheShaperAfterBriansReply() {
    let asked = run(shaper, .judged(.askedBrian))
    let conversation = [comment("pear-robot", 2), comment("brianpartridge", 3)]
    let asking = idea {
      $0.labels = ["needs:brian"]
      $0.comments = conversation
    }

    #expect(plan([asking], runs: [asked]) == [.removeIdeaLabel("needs:brian", from: 5)])
    #expect(plan([idea { $0.comments = conversation }], runs: [asked]) == [.start(shaper)])
  }

  @Test func waitsWhileAQuestionIsOpen() {
    let asking = idea {
      $0.labels = ["needs:brian"]
      $0.comments = [comment("brianpartridge", 1), comment("pear-robot", 2), comment("someone", 3)]
    }

    #expect(plan([asking], runs: [run(shaper, .judged(.askedBrian))]) == [])
  }

  @Test func waitsForALiveShaper() {
    #expect(plan([idea()], runs: [run(shaper, .live)]) == [])
  }

  /// The shaper and the planner share one place.
  @Test func runsOneShaperOrPlannerAtATime() {
    let planner = WorkerRequest(role: .planner, worker: "plan", ticket: 70, document: .spec)

    #expect(plan([idea()], runs: [run(planner, .live)]) == [])
    #expect(plan([idea(), idea { $0.number = 6 }]) == [.start(shaper)])
  }

  /// A shaper does not take the place of a ticket.
  @Test func runsBesideTheWorkOnATicket() {
    var snapshot = Snapshot(tickets: [readyTicket(1)], pullRequests: [], truncated: [])
    snapshot.ideas = [idea()]
    var config = PearConfig()
    config.workingTickets = 1

    let actions = Dispatcher.plan(snapshot: snapshot, runs: [], now: minute(10), config: config)

    #expect(actions == claim(1, worker: "1") + [.start(shaper)])
  }

  @Test func anIdeaThatLeftShapingFinishesTheRun() {
    let ended = run(shaper, .ended)

    #expect(plan([idea { $0.status = .specReview }], runs: [ended]) == [.finishRun(id: "run", .finished)])
    #expect(plan([], runs: [ended]) == [.finishRun(id: "run", .finished)])
    #expect(plan([], runs: [ended], hasMoreIdeas: true) == [])
    #expect(
      plan([idea { $0.labels = ["needs:brian"] }], runs: [ended]) == [.finishRun(id: "run", .askedBrian)]
    )
  }

  @Test func marksTheIdeaStuckAfterTwoUnfinishedRuns() {
    let first = run(shaper, .judged(.unfinished), id: "first", startedAt: minute(1))
    let second = run(shaper, .judged(.unfinished), id: "second", startedAt: minute(2))

    #expect(plan([idea()], runs: [first]) == [.start(shaper)])
    let actions = plan([idea()], runs: [first, second])
    #expect(actions.count == 2)
    guard case .commentOnIdea(let text, on: 5) = actions.first else {
      Issue.record("No comment on the idea: \(actions)")
      return
    }
    #expect(text.contains("run `second`"))
    #expect(actions.last == .addIdeaLabel("pear:stuck", to: 5))
    #expect(plan([idea { $0.labels = ["pear:stuck"] }], runs: [first, second]) == [])
    // A comment from Brian starts the count again.
    #expect(
      plan([idea { $0.comments = [comment("brianpartridge", 3)] }], runs: [first, second]) == [.start(shaper)]
    )
  }

  /// Its worktree can have work, and pear does not save it. A start would fail on the changes.
  @Test func aStoppedShaperMakesTheIdeaStuck() {
    var stopped = run(shaper, .judged(.unfinished))
    stopped.stoppedAt = minute(5)

    let actions = plan([idea()], runs: [stopped])

    #expect(actions.count == 2)
    guard case .commentOnIdea(let text, on: 5) = actions.first else {
      Issue.record("No comment on the idea: \(actions)")
      return
    }
    #expect(text.contains("pear stopped run `run`"))
    #expect(actions.last == .addIdeaLabel("pear:stuck", to: 5))
    // A comment from before the stop does not free it.
    #expect(plan([idea { $0.comments = [comment("brianpartridge", 3)] }], runs: [stopped]).count == 2)
    // Brian moved the worktree aside, and wrote so.
    #expect(
      plan([idea { $0.comments = [comment("brianpartridge", 6)] }], runs: [stopped]) == [.start(shaper)]
    )
  }

  @Test func leavesAnIdeaWithCutOffLabelsAlone() {
    #expect(plan([idea { $0.isCutOff = true }]) == [])
  }

  @Test func theShaperGetsTheIdea() {
    #expect(shaper.prompt == "Shape idea #5 of the orchard-inbox repo. Follow AGENTS.md.")
    #expect(shaper.subjectName == "idea-5")
  }
}
