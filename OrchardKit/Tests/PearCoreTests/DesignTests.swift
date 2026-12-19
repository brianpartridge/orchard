import Foundation
import Testing

@testable import PearCore

@Suite struct DesignTests {
  private func added(by actor: String, at minutes: Int = 3) -> PullRequest.LabelEvent {
    PullRequest.LabelEvent(kind: .added, label: "approved:design", actor: actor, createdAt: minute(minutes))
  }

  /// Wireframes of epic 7. The designer drew them, so it is in Design review.
  private func epic(_ change: (inout EpicIssue) -> Void = { _ in }) -> EpicIssue {
    var epic = EpicIssue(
      number: 7,
      title: "An epic",
      labels: ["epic"],
      labelEvents: [],
      comments: [],
      status: .designReview
    )
    change(&epic)
    return epic
  }

  /// A ticket of epic 7 that waits for the design.
  private func designTicket(_ number: Int, _ change: (inout Ticket) -> Void = { _ in }) -> Ticket {
    readyTicket(number) {
      $0.status = .design
      $0.epic = Ticket.Epic(number: 7, labels: ["epic"])
      change(&$0)
    }
  }

  private func plan(_ tickets: [Ticket], epics: [EpicIssue], runs: [Run] = []) -> [Action] {
    var snapshot = Snapshot(tickets: tickets, pullRequests: [], truncated: [])
    snapshot.epics = epics
    return Dispatcher.plan(snapshot: snapshot, runs: runs, now: minute(10), settings: .withoutWorkLimits)
  }

  private let designer = WorkerRequest(role: .designer, worker: "design", ticket: 7)

  @Test func anApprovedEpicFreesItsTickets() {
    let approved = epic {
      $0.labels.insert("approved:design")
      $0.labelEvents = [added(by: "brianpartridge")]
    }
    let otherEpic = designTicket(46) { $0.epic = Ticket.Epic(number: 8, labels: ["epic"]) }

    #expect(
      plan([designTicket(44), designTicket(45), otherEpic], epics: [approved]) == [
        .setStatus(.ready, ticket: 44), .setStatus(.ready, ticket: 45),
      ]
    )
  }

  @Test func anApprovedTicketIsFreedAlone() {
    let approved = designTicket(44) {
      $0.labels.insert("approved:design")
      $0.labelEvents = [added(by: "brianpartridge")]
    }

    #expect(plan([approved, designTicket(45)], epics: [epic()]) == [.setStatus(.ready, ticket: 44)])
  }

  @Test func aLabelFromAnotherAccountIsIgnored() {
    for actor in ["pear-robot", "someone"] {
      let ticket = designTicket(44) {
        $0.labels.insert("approved:design")
        $0.labelEvents = [added(by: actor)]
      }
      let approved = epic {
        $0.labels.insert("approved:design")
        $0.labelEvents = [added(by: actor)]
      }

      #expect(plan([ticket, designTicket(45)], epics: [approved]) == [])
    }
  }

  /// Brian added it first, then someone else removed it and added it again.
  @Test func onlyTheNewestAdditionCounts() {
    let ticket = designTicket(44) {
      $0.labels.insert("approved:design")
      $0.labelEvents = [added(by: "brianpartridge", at: 2), added(by: "someone", at: 4)]
    }

    #expect(plan([ticket], epics: [epic()]) == [])
  }

  @Test func anEventWithoutTheLabelDoesNotCount() {
    let ticket = designTicket(44) { $0.labelEvents = [added(by: "brianpartridge")] }

    #expect(plan([ticket], epics: [epic()]) == [])
  }

  @Test func anEpicInDesignStartsTheDesigner() {
    #expect(plan([designTicket(44)], epics: [epic { $0.status = .design }]) == [.start(designer)])
    #expect(designer.prompt == "Draw the wireframes of epic #7. Follow AGENTS.md.")
  }

  @Test func theDesignerWaitsForBriansAnswer() {
    let asking = epic {
      $0.status = .design
      $0.labels.insert("needs:brian")
      $0.comments = [Ticket.Comment(author: "pear-robot", createdAt: minute(2), body: "Which one?")]
    }
    var answered = asking
    answered.comments.append(Ticket.Comment(author: "brianpartridge", createdAt: minute(3), body: "This."))

    #expect(plan([], epics: [asking]) == [])
    #expect(plan([], epics: [answered]) == [.removeLabel("needs:brian", from: 7)])
  }

  /// The designer's folder holds no work, so a stopped designer starts again.
  @Test func aStoppedDesignerStartsAgain() {
    var stopped = run(designer, .judged(.unfinished))
    stopped.stoppedAt = minute(5)

    #expect(plan([], epics: [epic { $0.status = .design }], runs: [stopped]) == [.start(designer)])
  }

  @Test func anEpicThatLeftDesignFinishesTheRun() {
    #expect(plan([], epics: [epic()], runs: [run(designer, .ended)]) == [.finishRun(id: "run", .finished)])
    #expect(
      plan([], epics: [epic { $0.status = .design }], runs: [run(designer, .ended)]) == [
        .finishRun(id: "run", .unfinished), .start(designer),
      ]
    )
  }
}
