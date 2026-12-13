import Testing

@testable import PearCore

@Suite struct QuestionTests {
  private func ticket(_ comments: [(author: String, minute: Int)], asks: Bool = true) -> Ticket {
    claimedTicket(1) {
      if asks { $0.labels.insert("needs:brian") }
      $0.comments = comments.map {
        Ticket.Comment(author: $0.author, createdAt: minute($0.minute), body: "Text.")
      }
    }
  }

  private let asked = run(request(.implementer, "1"), .judged(.askedBrian))

  @Test func anAnswerFromBrianResumesTheWork() {
    let comments = [(author: "pear-robot", minute: 2), (author: "brianpartridge", minute: 3)]

    #expect(plan([ticket(comments)], runs: [asked]) == [.removeLabel("needs:brian", from: 1)])
    #expect(plan([ticket(comments, asks: false)], runs: [asked]) == [.start(request(.implementer, "1"))])
  }

  @Test func anAnswerResumesAnImplementerThatHasAPR() {
    let comments = [(author: "pear-robot", minute: 2), (author: "brianpartridge", minute: 3)]

    #expect(
      plan([ticket(comments, asks: false)], [pullRequest()], runs: [asked]) == [
        .start(request(.implementer, "1", sha: "aaa"))
      ]
    )
  }

  @Test func anAnswerAlsoRemovesTheLabelFromThePR() {
    let comments = [(author: "pear-robot", minute: 2), (author: "brianpartridge", minute: 3)]

    #expect(
      plan([ticket(comments)], [pullRequest { $0.labels = ["needs:brian"] }]) == [
        .removeLabel("needs:brian", from: 1), .removeLabel("needs:brian", from: 100),
      ]
    )
  }

  @Test func anAnswerFromAnotherAccountDoesNot() {
    #expect(plan([ticket([(author: "pear-robot", minute: 2), (author: "someone", minute: 3)])]) == [])
  }

  @Test func aCommentBeforeTheQuestionIsNotAnAnswer() {
    #expect(plan([ticket([(author: "brianpartridge", minute: 1), (author: "pear-robot", minute: 2)])]) == [])
    #expect(plan([ticket([(author: "brianpartridge", minute: 1)])]) == [])
  }
}
