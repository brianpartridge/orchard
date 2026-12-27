import Foundation

/// A Remote Control session in the Claude app for the question of one run, from
/// `state/question-sessions.jsonl`. Each question gets one, so it reaches Brian once.
///
/// The rules are in `docs/pear/README.md`, under "Questions in the Claude app".
public struct QuestionSession: Equatable, Sendable {
  /// Why pear ended a session.
  public enum End: String, Codable, Sendable {
    /// Brian answered on GitHub, so nobody needs the session.
    case answeredOnGitHub
    /// Brian answered in the app, and the session then did the job of its role.
    case didItsJob
    /// Brian answered in the app, and the session then ran for `PearSettings.runMinutes`.
    case ranTooLong
    /// The settings say `stop`, or pear cannot use them.
    case stopMode
    /// The ticket closed.
    case ticketClosed
    /// The session ended by itself, or someone stopped it. pear only writes this down.
    case ended
  }

  /// The PR of the ticket when a tick first saw the answer in the app. The session did its job only
  /// with work after the answer, because the run that asked can have pushed before it asked.
  public struct PullRequestState: Codable, Equatable, Sendable {
    public var headSHA: String
    public var isDraft: Bool

    public init(headSHA: String, isDraft: Bool) {
      self.headSHA = headSHA
      self.isDraft = isDraft
    }
  }

  /// The run that asked the question.
  public var run: String
  public var ticket: Int
  /// pear wrote this down before it started `claude`.
  public var requestedAt: Date
  /// The id that `claude --bg` printed. Nothing when no session opened, or when pear stopped
  /// before `claude` answered.
  public var id: String?
  /// pear asked Brian on GitHub instead.
  public var isMentioned = false
  /// When a tick first saw the question answered in the app while the session was open. The time
  /// limit of the session counts from it.
  public var answeredAt: Date?
  /// The PR at `answeredAt`. Nothing when the ticket had no PR then.
  public var answeredPullRequest: PullRequestState?
  /// When pear ended the session, or saw that it had ended.
  public var endedAt: Date?
  /// Whether `claude agents` lists the session now. The tick reads it for each open session.
  /// Nothing when it did not read it, or could not.
  public var isLive: Bool?

  public init(
    run: String,
    ticket: Int,
    requestedAt: Date,
    id: String? = nil,
    isMentioned: Bool = false,
    answeredAt: Date? = nil,
    answeredPullRequest: PullRequestState? = nil,
    endedAt: Date? = nil,
    isLive: Bool? = nil
  ) {
    self.run = run
    self.ticket = ticket
    self.requestedAt = requestedAt
    self.id = id
    self.isMentioned = isMentioned
    self.answeredAt = answeredAt
    self.answeredPullRequest = answeredPullRequest
    self.endedAt = endedAt
    self.isLive = isLive
  }

  /// A session opened, and pear has not seen its end.
  var isOpen: Bool { id != nil && endedAt == nil }

  /// No session opened for the question, or nobody knows if one did, because pear stopped before
  /// `claude` answered. Then Brian gets the question on GitHub, once.
  var needsMention: Bool { id == nil && !isMentioned }
}

/// The question session that pear opens for a run that asked Brian.
public struct QuestionSessionRequest: Equatable, Sendable {
  /// The run that asked. The session works in its worktree.
  public var run: String
  /// The request of that run. The session has its role.
  public var request: WorkerRequest
  /// The title of the ticket, for the name of the session.
  public var title: String

  /// "Question: #42 Counter totals". The app shows it.
  var name: String { "Question: #\(request.ticket) \(title)" }

  /// The agent's rules say what a question session does, with `PEAR_SESSION=question`.
  var prompt: String {
    // A shepherd asks on the PR.
    let place =
      request.pullRequest.map { "issue #\(request.ticket) or PR #\($0)" } ?? "issue #\(request.ticket)"
    return request.prompt
      + " This is a question session: your last run asked Brian on \(place)"
      + " and added needs:brian. Read the question there, and ask it with AskUserQuestion."
  }
}

/// One line of `state/question-sessions.jsonl`. pear only adds lines.
struct QuestionSessionEvent: Codable, Equatable, Sendable {
  enum Kind: String, Codable, Sendable {
    /// pear is about to start `claude`. It writes this first.
    case requested
    /// `claude` opened the session `session`.
    case opened
    /// No session opened, for `reason`.
    case failed
    /// pear asked Brian on GitHub.
    case mentioned
    /// A tick saw the question answered while the session was open.
    case answered
    /// The session ended, for `end`.
    case ended
  }

  var run: String
  var ticket: Int
  var at: Date
  var event: Kind
  /// The id of the session, for `opened`.
  var session: String?
  /// Why no session opened, for `failed`.
  var reason: String?
  /// Why the session ended, for `ended`.
  var end: QuestionSession.End?
  /// The PR of the ticket, for `answered`. Nothing when it had none.
  var pullRequest: QuestionSession.PullRequestState?
}

/// The file of the question sessions. No worker can write it, because it is in `state`.
struct QuestionSessionStore: Sendable {
  var file: URL

  func add(_ event: QuestionSessionEvent) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    var line = try RunHistory.encoder.encode(event)
    line.append(UInt8(ascii: "\n"))
    try appendLines(line, to: file)
  }

  /// One session for each run that asked, oldest first. A line that pear cannot read is left out.
  func sessions() throws -> [QuestionSession] {
    guard FileManager.default.fileExists(atPath: file.path) else { return [] }
    let events = try Data(contentsOf: file).split(separator: UInt8(ascii: "\n")).compactMap {
      try? RunHistory.decoder.decode(QuestionSessionEvent.self, from: $0)
    }
    var sessions: [QuestionSession] = []
    for event in events {
      let index: Int
      if let found = sessions.firstIndex(where: { $0.run == event.run }) {
        index = found
      } else {
        sessions.append(QuestionSession(run: event.run, ticket: event.ticket, requestedAt: event.at))
        index = sessions.endIndex - 1
      }
      switch event.event {
      case .requested, .failed: break
      case .opened: sessions[index].id = event.session
      case .mentioned: sessions[index].isMentioned = true
      case .answered:
        guard sessions[index].answeredAt == nil else { break }
        sessions[index].answeredAt = event.at
        sessions[index].answeredPullRequest = event.pullRequest
      case .ended: sessions[index].endedAt = sessions[index].endedAt ?? event.at
      }
    }
    return sessions
  }
}

/// Opens, lists and stops the question sessions, with the command that #21 found.
struct QuestionSessionClient: Sendable {
  struct Problem: Error, CustomStringConvertible {
    var description: String
  }

  var folder: PearFolder
  var config: PearConfig
  var runner: CommandRunner
  /// pear-robot's token that can write. Only the implementer and the shepherd get a session.
  var token: String
  /// pear's own environment. The session gets only the parts that a worker gets.
  var environment: [String: String] = ProcessInfo.processInfo.environment

  /// Opens the session in the worktree of the run that asked, with the rules of `main`, as a
  /// worker. `claude --bg` returns at once.
  /// - Returns: The id that `claude stop` takes.
  func open(_ request: QuestionSessionRequest, worktree: String) async throws -> String {
    guard FileManager.default.fileExists(atPath: worktree) else {
      throw Problem(description: "The worktree \(worktree) of run \(request.run) is gone.")
    }
    try folder.makeConfig()
    let rules = try await WorkerRules.onMain(config: config, folder: folder, token: token, runner: runner)
    var values = WorkerEnvironment(
      request: request.request,
      folder: folder,
      token: token,
      current: environment
    )
    .values
    // The agent's rules say what to do in a question session.
    values["PEAR_SESSION"] = "question"
    let arguments =
      ["--bg", "--remote-control", request.name, "--name", request.name]
      + (try rules.arguments(for: request.request.role))
      // A worker's mode `dontAsk` refuses `AskUserQuestion`.
      + ["--permission-mode", "default", request.prompt]
    let result = try await runner.run(
      Command("claude", arguments, environment: values, directory: worktree, inheritsEnvironment: false)
    )
    guard result.exitCode == 0, let id = Self.sessionID(in: result.text) else {
      let said = [result.text, result.message].filter { !$0.isEmpty }.joined(separator: " ")
      throw Problem(
        description: "claude exited with \(result.exitCode) and printed no session id: "
          + (said.isEmpty ? "no output" : said)
      )
    }
    return id
  }

  /// Whether each of the sessions runs now, from `claude agents --json --all`, which #21 saw list
  /// each session with its state. Nobody wrote down its fields, so pear looks for the id in any
  /// field of an entry. A session ended only when the state of its entry names an end, such as
  /// "stopped": the shallowest fields named `state` or `status`, or any field when the entry has
  /// neither.
  /// A session that the list does not show is left out: then nobody knows, and its ticket waits,
  /// because a worker must not start in a worktree that a session can still use.
  func liveness(of ids: Set<String>) async throws -> [String: Bool] {
    let result = try await runner.run(Command("claude", ["agents", "--json", "--all"]))
    guard result.exitCode == 0 else { throw Problem(description: result.message) }
    let list = try JSONSerialization.jsonObject(with: result.output)
    var liveness: [String: Bool] = [:]
    for entry in Self.entries(of: list) {
      var strings: Set<String> = []
      Self.collectStrings(entry, into: &strings)
      let states = Self.states(of: entry)
      // Another field, such as a last message "Done", says nothing about the session.
      let hasEnded = (states.isEmpty ? strings : states).contains { Self.endStates.contains($0.lowercased()) }
      for id in ids.intersection(strings) where liveness[id] != false { liveness[id] = !hasEnded }
    }
    return liveness
  }

  /// The keys of the fields that hold the state of a session.
  private static let stateKeys: Set<String> = ["state", "status"]

  /// The values of the fields named in `stateKeys`, at the shallowest depth that has one. A field
  /// deeper down, such as the status of a tool call, belongs to something in the session.
  private static func states(of entry: Any) -> Set<String> {
    var level = [entry]
    while !level.isEmpty {
      var states: Set<String> = []
      var next: [Any] = []
      for value in level {
        if let list = value as? [Any] { next += list }
        guard let object = value as? [String: Any] else { continue }
        for (key, item) in object {
          if stateKeys.contains(key.lowercased()), let state = item as? String {
            states.insert(state)
          } else {
            next.append(item)
          }
        }
      }
      if !states.isEmpty { return states }
      level = next
    }
    return []
  }

  /// The values of a state that say that a session no longer runs.
  static let endStates: Set<String> = [
    "stopped", "ended", "exited", "finished", "completed", "complete", "done", "failed", "killed",
    "terminated", "cancelled", "canceled", "crashed", "dead",
  ]

  /// The list itself, or the lists in an object around it, such as `{"agents": [...]}`.
  private static func entries(of value: Any) -> [Any] {
    if let list = value as? [Any] { return list }
    guard let object = value as? [String: Any] else { return [] }
    let lists = object.values.compactMap { $0 as? [Any] }
    return lists.isEmpty ? [object] : lists.flatMap(\.self)
  }

  /// Its conversation stays, so `claude attach` can open it again.
  func stop(_ id: String) async throws {
    let result = try await runner.run(Command("claude", ["stop", id]))
    guard result.exitCode == 0 else { throw Problem(description: result.message) }
  }

  /// The last line that `claude --bg` printed, when it looks like an id. Warnings come before it.
  static func sessionID(in output: String) -> String? {
    guard let line = output.split(whereSeparator: \.isNewline).last else { return nil }
    let id = line.trimmingCharacters(in: .whitespaces)
    return id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,63}/) == nil ? nil : id
  }

  private static func collectStrings(_ value: Any, into strings: inout Set<String>) {
    switch value {
    case let text as String: strings.insert(text)
    case let list as [Any]: for item in list { collectStrings(item, into: &strings) }
    case let object as [String: Any]: for item in object.values { collectStrings(item, into: &strings) }
    default: break
    }
  }
}

extension QuestionSession {
  /// What pear writes on the issue when no session opened.
  static func mention(config: PearConfig) -> String {
    """
    @\(config.gateLogin) pear could not open a session in the Claude app for the question with \
    needs:brian on this ticket or its PR, so please answer it on GitHub.
    """
  }
}
