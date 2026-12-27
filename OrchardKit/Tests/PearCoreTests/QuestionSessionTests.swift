import Foundation
import Synchronization
import Testing

@testable import PearCore

/// The plan for the question sessions in the Claude app.
@Suite struct QuestionSessionTests {
  /// Ticket 1, whose implementer asked at minute 2.
  private func asking(_ change: (inout Ticket) -> Void = { _ in }) -> Ticket {
    claimedTicket(1) {
      $0.labels.insert("needs:brian")
      $0.comments = [Ticket.Comment(author: "pear-robot", createdAt: minute(2), body: "Which one?")]
      change(&$0)
    }
  }

  /// Brian answered on GitHub at minute 3.
  private func answeredOnGitHub() -> Ticket {
    asking {
      $0.comments.append(Ticket.Comment(author: "brianpartridge", createdAt: minute(3), body: "This one."))
    }
  }

  /// The session copied Brian's answer onto the ticket and removed the label.
  private func answeredInTheApp() -> Ticket {
    asking {
      $0.labels.remove("needs:brian")
      $0.comments.append(
        Ticket.Comment(author: "pear-robot", createdAt: minute(4), body: "Brian said: this one.")
      )
    }
  }

  private let asked = run(request(.implementer, "1"), .judged(.askedBrian), id: "asked")

  private let opening = Action.openQuestionSession(
    QuestionSessionRequest(run: "asked", request: request(.implementer, "1"), title: "A ticket")
  )

  /// The session of `asked`, which runs now.
  private func session(_ change: (inout QuestionSession) -> Void = { _ in }) -> QuestionSession {
    var session = QuestionSession(run: "asked", ticket: 1, requestedAt: minute(3), id: "s1", isLive: true)
    change(&session)
    return session
  }

  private func plan(
    _ tickets: [Ticket],
    _ pullRequests: [PullRequest] = [],
    runs: [Run]? = nil,
    sessions: [QuestionSession] = [],
    settings: PearSettings? = .withoutWorkLimits,
    canStart: Bool = true,
    now: Date = minute(10)
  ) -> [Action] {
    Dispatcher.plan(
      snapshot: Snapshot(tickets: tickets, pullRequests: pullRequests, truncated: []),
      runs: runs ?? [asked],
      questionSessions: sessions,
      now: now,
      canStart: canStart,
      settings: settings
    )
  }

  // MARK: Open

  @Test func opensOneSessionPerQuestion() {
    #expect(plan([asking()]) == [opening])

    let other = run(request(.implementer, "2", ticket: 2), .judged(.askedBrian), id: "other")
    #expect(
      plan([asking(), asking { $0.number = 2 }], runs: [asked, other]) == [
        opening,
        .openQuestionSession(
          QuestionSessionRequest(
            run: "other",
            request: request(.implementer, "2", ticket: 2),
            title: "A ticket"
          )
        ),
      ]
    )
  }

  /// The role comes from the run that asked, here a shepherd that asked on the PR.
  @Test func theSessionHasTheRoleOfTheRunThatAsked() {
    let shepherd = run(request(.shepherd, "shepherd", sha: "aaa"), .judged(.askedBrian), id: "asked")
    let asking = reviewedPullRequest {
      $0.labels = ["needs:brian"]
      $0.labelEvents = [
        PullRequest.LabelEvent(kind: .added, label: "needs:brian", actor: "pear-robot", createdAt: minute(2))
      ]
    }

    #expect(
      plan([claimedTicket(1) { $0.status = .inReview }], [asking], runs: [shepherd]) == [
        .openQuestionSession(
          QuestionSessionRequest(
            run: "asked",
            request: request(.shepherd, "shepherd", sha: "aaa"),
            title: "A ticket"
          )
        )
      ]
    )
  }

  /// Both tickets of the PR see the question of its shepherd.
  @Test func aPRWithTwoTicketsGetsOneSession() {
    let shepherd = run(request(.shepherd, "shepherd", sha: "aaa"), .judged(.askedBrian), id: "asked")
    let first = claimedTicket(1) { $0.status = .inReview }
    let second = claimedTicket(2) { $0.status = .inReview }
    let asking = reviewedPullRequest {
      $0.closingIssues = [1, 2]
      $0.labels = ["needs:brian"]
      $0.labelEvents = [
        PullRequest.LabelEvent(kind: .added, label: "needs:brian", actor: "pear-robot", createdAt: minute(2))
      ]
    }
    var answered = asking
    answered.comments = [
      Ticket.Comment(author: "brianpartridge", createdAt: minute(3), body: "This one.")
    ]

    #expect(
      plan([first, second], [asking], runs: [shepherd]) == [
        .openQuestionSession(
          QuestionSessionRequest(
            run: "asked",
            request: request(.shepherd, "shepherd", sha: "aaa"),
            title: "A ticket"
          )
        )
      ]
    )
    #expect(
      plan([first, second], [asking], runs: [shepherd], sessions: [session { $0.id = nil }]) == [
        .mentionBrian(run: "asked", ticket: 1)
      ]
    )
    #expect(
      plan([first, second], [answered], runs: [shepherd], sessions: [session()]).filter {
        if case .endQuestionSession = $0 { true } else { false }
      } == [.endQuestionSession(run: "asked", ticket: 1, .answeredOnGitHub)]
    )
  }

  /// pear asks with `needs:brian` too, when work does not help. No worker has a question then.
  @Test func opensNoSessionForAQuestionOfPear() {
    #expect(plan([asking()], runs: [run(request(.implementer, "1"), .judged(.finished))]) == [])
    #expect(plan([asking()], runs: []) == [])
  }

  @Test func opensNoSessionWhenPearCannotStartAWorker() {
    #expect(plan([asking()], canStart: false) == [])
  }

  @Test func doesNotOpenASecondSessionOnTheNextTick() {
    #expect(plan([asking()], sessions: [session()]) == [])
    // The session ended, and Brian has not answered on GitHub yet.
    #expect(plan([asking()], sessions: [session { $0.endedAt = minute(5) }]) == [])
    #expect(
      plan([asking()], sessions: [session { $0.isLive = false }]) == [
        .endQuestionSession(run: "asked", ticket: 1, .ended)
      ]
    )
  }

  @Test func mentionsBrianOnceWhenNoSessionOpens() {
    // No session opened, or pear stopped before `claude` answered.
    #expect(plan([asking()], sessions: [session { $0.id = nil }]) == [.mentionBrian(run: "asked", ticket: 1)])
    #expect(
      plan(
        [asking()],
        sessions: [
          session {
            $0.id = nil; $0.isMentioned = true
          }
        ]
      ) == []
    )
  }

  // MARK: While it runs

  /// The work goes on in the next tick, because `claude stop` may not wait for the session to exit.
  @Test func closesTheSessionAfterAGitHubAnswer() {
    #expect(
      plan([answeredOnGitHub()], sessions: [session()]) == [
        .endQuestionSession(run: "asked", ticket: 1, .answeredOnGitHub)
      ]
    )
    #expect(
      plan([answeredOnGitHub()], sessions: [session { $0.endedAt = minute(10) }]) == [
        .removeLabel("needs:brian", from: 1),
        .start(request(.implementer, "1")),
      ]
    )
  }

  @Test func aSessionThatEndedLetsTheWorkGoOn() {
    #expect(
      plan([answeredOnGitHub()], sessions: [session { $0.isLive = false }]) == [
        .endQuestionSession(run: "asked", ticket: 1, .ended),
        .removeLabel("needs:brian", from: 1),
        .start(request(.implementer, "1")),
      ]
    )
  }

  /// It can still work in the worktree.
  @Test func waitsWhileNobodyKnowsIfTheSessionRuns() {
    #expect(plan([asking()], sessions: [session { $0.isLive = nil }]) == [])
    #expect(
      plan([answeredInTheApp()], sessions: [session { $0.isLive = nil }]) == [
        .noteQuestionAnswered(run: "asked", ticket: 1, nil)
      ]
    )
    #expect(
      plan(
        [answeredInTheApp()],
        sessions: [
          session {
            $0.isLive = nil
            $0.answeredAt = minute(5)
          }
        ]
      ) == []
    )
  }

  /// Nobody needs it after an answer on GitHub, so pear stops it, also when the list failed.
  @Test func stopsASessionThatNobodyKnowsAboutAfterAGitHubAnswer() {
    #expect(
      plan([answeredOnGitHub()], sessions: [session { $0.isLive = nil }]) == [
        .endQuestionSession(run: "asked", ticket: 1, .answeredOnGitHub)
      ]
    )
  }

  /// After the answer in the app, the session goes on with the work, and no worker starts.
  @Test func anAnswerInTheAppLetsTheSessionWork() {
    #expect(
      plan([answeredInTheApp()], sessions: [session()]) == [
        .noteQuestionAnswered(run: "asked", ticket: 1, nil)
      ]
    )
    #expect(
      plan([answeredInTheApp()], [pullRequest()], sessions: [session()]) == [
        .noteQuestionAnswered(
          run: "asked",
          ticket: 1,
          QuestionSession.PullRequestState(headSHA: "aaa", isDraft: true)
        )
      ]
    )
    #expect(
      plan([answeredInTheApp()], [pullRequest()], sessions: [session { $0.answeredAt = minute(5) }]) == []
    )
  }

  /// The shepherd pushed `aaa` and then asked. Its push, or CI that runs on it, is not the work of
  /// the session. Only a push after the answer is.
  @Test func aShepherdSessionIsJudgedByAPushAfterTheAnswer() {
    let shepherd = run(request(.shepherd, "shepherd", sha: "old"), .judged(.askedBrian), id: "asked")
    let ticket = claimedTicket(1) { $0.status = .inReview }
    let ciRuns = unreviewedPullRequest { $0.checks = ["lint": .success, "test": .pending] }
    let answered = session {
      $0.answeredAt = minute(5)
      $0.answeredPullRequest = QuestionSession.PullRequestState(headSHA: "aaa", isDraft: false)
    }

    #expect(
      plan([ticket], [ciRuns], runs: [shepherd], sessions: [session()]) == [
        .noteQuestionAnswered(
          run: "asked",
          ticket: 1,
          QuestionSession.PullRequestState(headSHA: "aaa", isDraft: false)
        )
      ]
    )
    #expect(plan([ticket], [ciRuns], runs: [shepherd], sessions: [answered]) == [])
    #expect(plan([ticket], [unreviewedPullRequest()], runs: [shepherd], sessions: [answered]) == [])
    #expect(
      plan([ticket], [unreviewedPullRequest { $0.headSHA = "bbb" }], runs: [shepherd], sessions: [answered])
        == [
          .endQuestionSession(run: "asked", ticket: 1, .didItsJob)
        ]
    )
  }

  /// The PR was out of draft before the answer, so that says nothing about the session.
  @Test func anImplementerSessionIsJudgedByLeavingDraftAfterTheAnswer() {
    var inReview = answeredInTheApp()
    inReview.status = .inReview
    let answered = session {
      $0.answeredAt = minute(5)
      $0.answeredPullRequest = QuestionSession.PullRequestState(headSHA: "aaa", isDraft: false)
    }

    #expect(plan([inReview], [unreviewedPullRequest()], sessions: [answered]) == [])

    let whileDraft = session {
      $0.answeredAt = minute(5)
      $0.answeredPullRequest = QuestionSession.PullRequestState(headSHA: "aaa", isDraft: true)
    }
    #expect(
      plan([inReview], [unreviewedPullRequest()], sessions: [whileDraft]) == [
        .endQuestionSession(run: "asked", ticket: 1, .didItsJob)
      ]
    )
  }

  @Test func endsTheSessionWhenItDidItsJob() {
    let ticket = answeredInTheApp()
    var inReview = ticket
    inReview.status = .inReview

    #expect(
      plan([inReview], [unreviewedPullRequest()], sessions: [session { $0.answeredAt = minute(5) }]) == [
        .endQuestionSession(run: "asked", ticket: 1, .didItsJob)
      ]
    )
    #expect(
      plan(
        [inReview],
        [unreviewedPullRequest()],
        sessions: [
          session {
            $0.answeredAt = minute(5)
            $0.endedAt = minute(10)
          }
        ]
      ) == [.start(request(.critic, "critic", sha: "aaa"))]
    )
  }

  @Test func endsTheSessionThatRunsTooLongAfterTheAnswer() {
    let answered = session { $0.answeredAt = minute(5) }

    #expect(plan([answeredInTheApp()], sessions: [answered], now: minute(124)) == [])
    #expect(
      plan([answeredInTheApp()], sessions: [answered], now: minute(125)) == [
        .endQuestionSession(run: "asked", ticket: 1, .ranTooLong)
      ]
    )
  }

  /// The list failed, or no longer shows it. Its ticket must not wait forever.
  @Test func endsTheSessionThatNobodyKnowsAboutAfterTheTimeLimit() {
    let unknown = session {
      $0.answeredAt = minute(5)
      $0.isLive = nil
    }

    #expect(plan([answeredInTheApp()], sessions: [unknown], now: minute(124)) == [])
    #expect(
      plan([answeredInTheApp()], sessions: [unknown], now: minute(125)) == [
        .endQuestionSession(run: "asked", ticket: 1, .ranTooLong)
      ]
    )
  }

  @Test func modeStopEndsEachSession() {
    var stop = PearSettings.withoutWorkLimits
    stop.mode = .stop
    var pause = stop
    pause.mode = .pause

    #expect(
      plan([asking()], sessions: [session()], settings: stop) == [
        .endQuestionSession(run: "asked", ticket: 1, .stopMode)
      ]
    )
    #expect(
      plan([asking()], sessions: [session()], settings: nil) == [
        .endQuestionSession(run: "asked", ticket: 1, .stopMode)
      ]
    )
    #expect(
      plan([asking()], sessions: [session { $0.isLive = nil }], settings: stop) == [
        .endQuestionSession(run: "asked", ticket: 1, .stopMode)
      ]
    )
    #expect(plan([asking()], sessions: [session()], settings: pause) == [])
  }

  @Test func endsTheSessionOfAClosedTicket() {
    #expect(plan([], sessions: [session()]) == [.endQuestionSession(run: "asked", ticket: 1, .ticketClosed)])
    #expect(
      plan([], sessions: [session { $0.isLive = nil }]) == [
        .endQuestionSession(run: "asked", ticket: 1, .ticketClosed)
      ]
    )
    #expect(
      plan([], sessions: [session { $0.isLive = false }]) == [
        .endQuestionSession(run: "asked", ticket: 1, .ended)
      ]
    )
  }

  // MARK: The file

  @Test func theFileKeepsEachStep() throws {
    let home = try TemporaryFolder()
    let store = QuestionSessionStore(file: home.url.appending(path: "state/question-sessions.jsonl"))
    func add(_ event: QuestionSessionEvent.Kind, _ minutes: Int, session: String? = nil) throws {
      try store.add(
        QuestionSessionEvent(run: "asked", ticket: 1, at: minute(minutes), event: event, session: session)
      )
    }

    try add(.requested, 1)
    try add(.opened, 1, session: "s1")
    let answered = QuestionSession.PullRequestState(headSHA: "aaa", isDraft: false)
    try store.add(
      QuestionSessionEvent(run: "asked", ticket: 1, at: minute(2), event: .answered, pullRequest: answered)
    )
    try add(.answered, 3)
    try add(.ended, 4)
    try store.add(QuestionSessionEvent(run: "other", ticket: 2, at: minute(5), event: .requested))
    try store.add(QuestionSessionEvent(run: "other", ticket: 2, at: minute(5), event: .failed, reason: "No."))
    try store.add(QuestionSessionEvent(run: "other", ticket: 2, at: minute(6), event: .mentioned))

    #expect(
      try store.sessions() == [
        QuestionSession(
          run: "asked",
          ticket: 1,
          requestedAt: minute(1),
          id: "s1",
          answeredAt: minute(2),
          answeredPullRequest: answered,
          endedAt: minute(4)
        ),
        QuestionSession(run: "other", ticket: 2, requestedAt: minute(5), isMentioned: true),
      ]
    )
  }

  /// A shepherd asks on the PR.
  @Test func thePromptNamesThePlaceOfTheQuestion() {
    let implementer = QuestionSessionRequest(run: "asked", request: request(.implementer, "1"), title: "A")
    let shepherd = QuestionSessionRequest(
      run: "asked",
      request: request(.shepherd, "1", sha: "aaa"),
      title: "A"
    )

    #expect(implementer.prompt.contains("asked Brian on issue #1 and added needs:brian"))
    #expect(shepherd.prompt.contains("asked Brian on issue #1 or PR #100 and added needs:brian"))
  }

  @Test func readsTheIDThatClaudePrints() {
    #expect(
      QuestionSessionClient.sessionID(in: "warning: no agent named 'orchard:implementer'\nab12cd\n")
        == "ab12cd"
    )
    #expect(QuestionSessionClient.sessionID(in: "Workspace not trusted. Run `claude` in /a once.\n") == nil)
    #expect(QuestionSessionClient.sessionID(in: "") == nil)
  }
}

/// What the tick does for the question sessions, with fixed replies for every command.
@Suite struct QuestionSessionTickTests {
  private let home: TemporaryFolder
  private let folder: PearFolder
  private let worktree: URL
  private let commands = Recorded<Command>()
  private let printed = Recorded<String>()
  private static let sha = String(repeating: "a", count: 40)

  init() throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
    worktree = folder.worktrees.appending(path: "1")
    try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
    try folder.save(.running)
    try ShippingStore(file: folder.shipping).save(ShippingRecord(checkedAt: minute(0)))
    // The rules of `main`, as a supervisor saved them.
    let rules = folder.rules.appending(path: Self.sha)
    let files = [
      "rules.md": "the rules",
      "orchard/settings.json": #"{"permissions": {"allow": ["Read"]}}"#,
      "orchard/worker-settings.json":
        #"{"sandbox": {"enabled": true, "failIfUnavailable": true, "allowUnsandboxedCommands": false}}"#,
      "orchard/hooks/guard-bash.py": "import sys\nsys.exit(2)",
      "orchard/agents/implementer.md": "---\nname: implementer\n---\nan agent",
    ]
    for (path, text) in files {
      let file = rules.appending(path: path)
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try Data(text.utf8).write(to: file)
    }
    var record = RunRecord(
      id: "asked",
      request: request(.implementer, "1"),
      branch: "pear/1-a-ticket",
      worktree: worktree.path,
      prompt: "Work on issue #1. Follow AGENTS.md.",
      isHighRisk: false,
      startedAt: minute(1)
    )
    record.endedAt = minute(2)
    record.outcome = .askedBrian
    try RunStore(folder: folder.runs).save(record)
  }

  private var store: QuestionSessionStore { QuestionSessionStore(file: folder.questionSessions) }

  private let asking = claimedTicket(1) {
    $0.labels.insert("needs:brian")
    $0.comments = [Ticket.Comment(author: "pear-robot", createdAt: minute(2), body: "Which one?")]
  }

  /// - Parameter claude: The reply of `claude`, by its first argument.
  private func tick(_ tickets: [Ticket], claude: [String: CommandResult]) -> Tick {
    var config = PearConfig()
    config.shippingInterval = 24 * 60 * 60
    return Tick(
      folder: folder,
      config: config,
      runner: CommandRunner { [commands] command in
        let line = command.arguments.joined(separator: " ")
        switch command.executable {
        case "security": return CommandResult(output: Data("token\n".utf8))
        case "/usr/bin/python3": return CommandResult(exitCode: 2)
        case "gh" where line == "api repos/brianpartridge/orchard/git/ref/heads/main --jq .object.sha":
          return CommandResult(output: Data("\(Self.sha)\n".utf8))
        case "claude":
          commands.withLock { $0.append(command) }
          return claude[command.arguments[0]] ?? CommandResult(exitCode: 1)
        case "gh" where line.contains("/comments"):
          commands.withLock { $0.append(command) }
          return CommandResult()
        default: return CommandResult()
        }
      },
      snapshot: { _ in Snapshot(tickets: tickets, pullRequests: [], truncated: []) },
      startSupervisor: { _ in },
      freeSpace: { 50_000_000_000 },
      builtFrom: nil,
      now: { minute(9) },
      print: { [printed] line in printed.withLock { $0.append(line) } }
    )
  }

  @Test func opensTheSessionInTheWorktreeWithTheRulesOfMain() async throws {
    try await tick([asking], claude: ["--bg": CommandResult(output: Data("warning\nab12cd\n".utf8))]).run()

    let command = try #require(commands.withLock { $0 }.first)
    let rules = folder.rules.appending(path: Self.sha).path
    let name = "Question: #1 A ticket"
    #expect(Array(command.arguments.prefix(5)) == ["--bg", "--remote-control", name, "--name", name])
    #expect(Array(command.arguments.suffix(3).dropLast()) == ["--permission-mode", "default"])
    #expect(
      command.arguments.last?.hasPrefix("Work on issue #1. Follow AGENTS.md. This is a question session")
        == true
    )
    #expect(command.arguments.contains("orchard:implementer"))
    #expect(command.arguments.contains("\(rules)/rules.md"))
    #expect(command.directory == worktree.path)
    #expect(!command.inheritsEnvironment)
    #expect(command.environment["PEAR_SESSION"] == "question")
    #expect(command.environment["PEAR_ROLE"] == "implementer")
    #expect(command.environment["GH_TOKEN"] == "token")
    #expect(
      Set(command.environment.keys).isSubset(of: [
        "HOME", "USER", "PATH", "TMPDIR", "LANG", "GH_TOKEN", "GH_CONFIG_DIR", "GIT_CONFIG_GLOBAL",
        "GIT_CONFIG_NOSYSTEM", "PEAR_ROLE", "PEAR_WORKER", "PEAR_OUTER_SANDBOX", "MISE_TRUSTED_CONFIG_PATHS",
        "FORCE_PROMPT_CACHING_5M", "PEAR_SESSION",
      ])
    )
    #expect(
      try store.sessions() == [QuestionSession(run: "asked", ticket: 1, requestedAt: minute(9), id: "ab12cd")]
    )
  }

  @Test func mentionsBrianWhenNoSessionOpens() async throws {
    let untrusted = CommandResult(
      output: Data("Workspace not trusted. Run `claude` in the folder once.\n".utf8)
    )

    try await tick([asking], claude: ["--bg": untrusted]).run()

    let comment = try #require(commands.withLock { $0 }.last)
    #expect(comment.input.hasPrefix("@brianpartridge pear could not open a session in the Claude app"))
    #expect(
      try store.sessions() == [
        QuestionSession(run: "asked", ticket: 1, requestedAt: minute(9), isMentioned: true)
      ]
    )
    #expect(
      printed.withLock { $0 }.contains {
        $0.hasPrefix("Failed: Open a question session") && $0.contains("not trusted")
      }
    )

    // The next tick neither opens a session nor asks again.
    commands.withLock { $0 = [] }
    try await tick([asking], claude: ["--bg": untrusted]).run()
    #expect(commands.withLock { $0 }.isEmpty)
  }

  @Test func stopsTheSessionAfterAGitHubAnswer() async throws {
    try store.add(
      QuestionSessionEvent(run: "asked", ticket: 1, at: minute(3), event: .opened, session: "ab12cd")
    )
    var answered = asking
    answered.comments.append(
      Ticket.Comment(author: "brianpartridge", createdAt: minute(4), body: "This one.")
    )
    // Another entry, and the id in a field of any name.
    let live = #"[{"id": "zz99"}, {"session": {"shortId": "ab12cd"}, "state": "running"}]"#

    try await tick(
      [answered],
      claude: ["agents": CommandResult(output: Data(live.utf8)), "stop": CommandResult()]
    )
    .run()

    #expect(
      commands.withLock { $0 }.filter { $0.executable == "claude" }.map(\.arguments) == [
        ["agents", "--json", "--all"], ["stop", "ab12cd"],
      ]
    )
    #expect(try store.sessions().first?.endedAt == minute(9))
  }

  /// The session copied the answer and removed the label.
  private let answeredInTheApp = claimedTicket(1) {
    $0.comments = [
      Ticket.Comment(author: "pear-robot", createdAt: minute(2), body: "Which one?"),
      Ticket.Comment(author: "pear-robot", createdAt: minute(4), body: "Brian said: this one."),
    ]
  }

  private func claudeCalls() -> [[String]] {
    commands.withLock { $0 }.filter { $0.executable == "claude" }.map(\.arguments)
  }

  @Test func writesDownASessionThatEndedWithoutStoppingIt() async throws {
    try store.add(
      QuestionSessionEvent(run: "asked", ticket: 1, at: minute(3), event: .opened, session: "ab12cd")
    )
    let list = #"{"agents": [{"id": "ab12cd", "state": "Stopped"}]}"#

    try await tick([answeredInTheApp], claude: ["agents": CommandResult(output: Data(list.utf8))]).run()

    #expect(claudeCalls() == [["agents", "--json", "--all"]])
    #expect(try store.sessions().first?.endedAt == minute(9))
  }

  /// Only the state says that a session ended, when the entry has one.
  @Test(arguments: [
    #"[{"id": "ab12cd", "session": {"Status": "running"}, "lastMessage": "Done"}]"#,
    #"[{"id": "ab12cd", "state": "running", "lastTool": {"status": "completed"}}]"#,
  ])
  func anotherFieldDoesNotEndASession(list: String) async throws {
    try store.add(
      QuestionSessionEvent(run: "asked", ticket: 1, at: minute(3), event: .opened, session: "ab12cd")
    )

    try await tick([asking], claude: ["agents": CommandResult(output: Data(list.utf8))]).run()

    #expect(claudeCalls() == [["agents", "--json", "--all"]])
    #expect(try store.sessions().first?.endedAt == nil)
  }

  /// Without a state field, any field can say that the session ended.
  @Test func anEndWordEndsASessionWithNoState() async throws {
    try store.add(
      QuestionSessionEvent(run: "asked", ticket: 1, at: minute(3), event: .opened, session: "ab12cd")
    )
    let list = #"[{"id": "ab12cd", "phase": "exited"}]"#

    try await tick([asking], claude: ["agents": CommandResult(output: Data(list.utf8))]).run()

    #expect(claudeCalls() == [["agents", "--json", "--all"]])
    #expect(try store.sessions().first?.endedAt == minute(9))
  }

  /// Nobody knows if it still works in the worktree, so nothing ends and no worker starts there.
  @Test func aSessionThatTheListDoesNotShowKeepsItsTicket() async throws {
    try store.add(
      QuestionSessionEvent(run: "asked", ticket: 1, at: minute(3), event: .opened, session: "ab12cd")
    )
    let list = #"[{"id": "zz99", "state": "running"}]"#

    try await tick([answeredInTheApp], claude: ["agents": CommandResult(output: Data(list.utf8))]).run()

    #expect(claudeCalls() == [["agents", "--json", "--all"]])
    // The time limit counts from now.
    #expect(
      try store.sessions() == [
        QuestionSession(run: "asked", ticket: 1, requestedAt: minute(3), id: "ab12cd", answeredAt: minute(9))
      ]
    )
    // No worker started.
    #expect(try RunStore(folder: folder.runs).ids() == ["asked"])
  }

  /// `claude stop` may not wait for the exit, so retirement leaves the worktree of a session that
  /// this tick stopped, though the file now says that it ended.
  @Test func keepsTheWorktreeOfASessionThatTheTickStopped() async throws {
    try store.add(
      QuestionSessionEvent(run: "asked", ticket: 1, at: minute(3), event: .opened, session: "ab12cd")
    )
    let live = #"[{"id": "ab12cd", "state": "running"}]"#

    // The ticket closed.
    try await tick([], claude: ["agents": CommandResult(output: Data(live.utf8)), "stop": CommandResult()])
      .run()

    #expect(claudeCalls() == [["agents", "--json", "--all"], ["stop", "ab12cd"]])
    #expect(try store.sessions().first?.endedAt == minute(9))
    // Retirement did not ask GitHub about the worktree.
    #expect(!printed.withLock { $0 }.contains { $0.contains("the worktree 1") })
    #expect(FileManager.default.fileExists(atPath: worktree.path))
  }

  /// pear stopped after it wrote the request and before `claude` answered.
  @Test func mentionsBrianWhenNobodyKnowsIfASessionOpened() async throws {
    try store.add(QuestionSessionEvent(run: "asked", ticket: 1, at: minute(3), event: .requested))

    try await tick([asking], claude: [:]).run()

    #expect(claudeCalls().isEmpty)
    let comment = try #require(commands.withLock { $0 }.last)
    #expect(comment.input.hasPrefix("@brianpartridge pear could not open a session"))
    #expect(try store.sessions().first?.isMentioned == true)
  }

  /// In mode `stop`, a file that pear cannot read must not keep the tick from its other work.
  @Test func modeStopGoesOnWhenTheFileCannotBeRead() async throws {
    var stop = PearSettings.running
    stop.mode = .stop
    try folder.save(stop)
    // A folder where the file should be.
    try FileManager.default.createDirectory(at: folder.questionSessions, withIntermediateDirectories: true)

    try await tick([asking], claude: [:]).run()

    #expect(printed.withLock { $0 }.contains { $0.hasPrefix("Failed: read the question sessions") })
    #expect(claudeCalls().isEmpty)
  }

  @Test func asksClaudeNothingWithoutAnOpenSession() async throws {
    try await tick([], claude: [:]).run()

    #expect(commands.withLock { $0 }.filter { $0.executable == "claude" }.isEmpty)
  }
}

/// What a fake command runner saw.
private final class Recorded<Value: Sendable>: Sendable {
  private let values = Mutex<[Value]>([])

  func withLock<Result>(_ body: (inout [Value]) -> Result) -> Result { values.withLock { body(&$0) } }
}
