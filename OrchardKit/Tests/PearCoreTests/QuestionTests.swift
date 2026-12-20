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

  /// A PR that has the question since this minute.
  private func asking(since minutes: Int) -> PullRequest {
    pullRequest {
      $0.labels = ["needs:brian"]
      $0.labelEvents = [
        PullRequest.LabelEvent(
          kind: .added,
          label: "needs:brian",
          actor: "pear-robot",
          createdAt: minute(minutes)
        )
      ]
    }
  }

  private let asked = run(request(.implementer, "1"), .judged(.askedBrian))

  @Test func anAnswerFromBrianResumesTheWork() {
    let comments = [(author: "pear-robot", minute: 2), (author: "brianpartridge", minute: 3)]

    #expect(
      plan([ticket(comments)], runs: [asked]) == [
        .removeLabel("needs:brian", from: 1), .start(request(.implementer, "1")),
      ]
    )
    #expect(plan([ticket(comments, asks: false)], runs: [asked]) == [.start(request(.implementer, "1"))])
  }

  @Test func anAnsweredTicketKeepsTheOnlyPlace() {
    let comments = [(author: "pear-robot", minute: 2), (author: "brianpartridge", minute: 3)]
    var settings = PearSettings.running
    settings.workerCount = 1

    #expect(
      plan([ticket(comments), readyTicket(2)], runs: [asked], settings: settings) == [
        .removeLabel("needs:brian", from: 1), .start(request(.implementer, "1")),
      ]
    )
  }

  @Test func anAnsweredTicketKeepsOneOfTwoPlaces() {
    let comments = [(author: "pear-robot", minute: 2), (author: "brianpartridge", minute: 3)]
    var settings = PearSettings.running
    settings.workerCount = 2

    #expect(
      plan([ticket(comments), readyTicket(2), readyTicket(3)], runs: [asked], settings: settings)
        == [.removeLabel("needs:brian", from: 1), .start(request(.implementer, "1"))]
        + claim(2, worker: "2")
    )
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
      plan([ticket(comments)], [asking(since: 2)]) == [
        .removeLabel("needs:brian", from: 1), .removeLabel("needs:brian", from: 100),
      ]
    )
  }

  @Test func anAnswerIsLaterThanAQuestionOnThePR() {
    let asking = asking(since: 5)
    let remark = [(author: "pear-robot", minute: 0), (author: "brianpartridge", minute: 3)]
    let answer = remark + [(author: "brianpartridge", minute: 6)]

    #expect(plan([ticket(remark, asks: false)], [asking]) == [])
    #expect(plan([ticket(answer, asks: false)], [asking]) == [.removeLabel("needs:brian", from: 100)])
  }

  @Test func anAnswerCountsWhenTheQuestionIsCutOff() {
    let comments = [(author: "someone", minute: 2), (author: "brianpartridge", minute: 3)]
    let cutOff = Snapshot.Truncation(list: .comments, number: 1)

    #expect(
      plan([ticket(comments)], truncated: [cutOff]) == [
        .removeLabel("needs:brian", from: 1), .start(request(.implementer, "1")),
      ]
    )
    #expect(plan([ticket(comments)]) == [])
  }

  @Test func waitsWhenTheTimeOfAQuestionOnThePRIsCutOff() {
    let comments = [(author: "pear-robot", minute: 2), (author: "brianpartridge", minute: 3)]
    let truncated = [
      Snapshot.Truncation(list: .comments, number: 1), Snapshot.Truncation(list: .labelEvents, number: 100),
    ]
    let asking = pullRequest { $0.labels = ["needs:brian"] }

    #expect(plan([ticket(comments)], [asking], truncated: truncated) == [])
    #expect(plan([ticket([comments[1]])], [asking], truncated: truncated) == [])
  }

  @Test(arguments: ["needs:brian", "pear:stuck"])
  func aLabelStopsEachTicketOfThePR(label: String) {
    let waiting = claimedTicket(1) {
      $0.labels.insert(label)
      $0.status = .inReview
    }
    let other = claimedTicket(2) { $0.status = .inReview }
    let shared = reviewedPullRequest { $0.closingIssues = [1, 2] }

    #expect(plan([waiting, other], [shared]) == [])
  }

  @Test func anAnswerFromAnotherAccountDoesNot() {
    #expect(plan([ticket([(author: "pear-robot", minute: 2), (author: "someone", minute: 3)])]) == [])
  }

  @Test func aCommentBeforeTheQuestionIsNotAnAnswer() {
    #expect(plan([ticket([(author: "brianpartridge", minute: 1), (author: "pear-robot", minute: 2)])]) == [])
    #expect(plan([ticket([(author: "brianpartridge", minute: 1)])]) == [])
  }
}
