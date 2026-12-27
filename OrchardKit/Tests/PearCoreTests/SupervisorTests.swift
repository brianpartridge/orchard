import Foundation
import Synchronization
import Testing

@testable import PearCore

@Suite struct SupervisorTests {
  private let home: TemporaryFolder
  private let folder: PearFolder
  private let store: RunStore

  init() throws {
    home = try TemporaryFolder()
    folder = PearFolder(home: home.url)
    store = RunStore(folder: folder.runs)
  }

  private static let sandbox =
    #"{"sandbox": {"enabled": true, "failIfUnavailable": true, "allowUnsandboxedCommands": false}}"#

  private static let sha = String(repeating: "a", count: 40)

  /// The files on `main`.
  private static func main(settings: String = sandbox) -> [String: String] {
    [
      "AGENTS.md": "the rules",
      ".claude/settings.json": #"{"permissions": {"allow": ["Read"]}, "hooks": {"PreToolUse": []}}"#,
      ".claude/worker-settings.json": settings,
      ".claude/hooks/guard-bash.py": "import sys\nsys.exit(2)",
      ".claude/agents/implementer.md": "---\nname: implementer\nmodel: opus\neffort: medium\n---\nan agent",
      ".claude/agents/critic.md": "---\nname: critic\nmodel: opus\neffort: high\n---\nan agent",
      "docs/plans/0000-a-plan.md": "the plan",
      "docs/specs/0000-a-spec.md": "the spec",
      "docs/pear/README.md": "not for a worker",
    ]
  }

  /// The reply of GitHub with a copy of the repo.
  private static func archive(_ files: [String: String]) async throws -> CommandResult {
    let folder = try TemporaryFolder()
    for (path, text) in files {
      let file = folder.url.appending(path: "owner-orchard-aaa/\(path)")
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try Data(text.utf8).write(to: file)
    }
    return try await CommandRunner.live.run(
      Command("/usr/bin/tar", ["-czf", "-", "-C", folder.url.path, "owner-orchard-aaa"])
    )
  }

  /// Runs a guard hook of these tests as Python does. On GitHub's runner, the first start of
  /// `/usr/bin/python3` takes seconds. What pear does with each exit code is what these test.
  private static func python(_ command: Command) throws -> CommandResult {
    #expect(command.arguments.first == "-I")
    #expect(command.input.contains(#""tool_name": "Bash""#))
    let hook = try String(contentsOfFile: try #require(command.arguments.last), encoding: .utf8)
    let exitCodes = [
      "import sys\nsys.exit(2)": 2,
      "import sys\nsys.exit(0)": 0,
      // A syntax error.
      "this is not Python": 1,
    ]
    return CommandResult(exitCode: Int32(try #require(exitCodes[hook])))
  }

  private func supervisor(
    claude: String = "echo started",
    main: [String: String] = main(),
    keychain: [String: CommandResult] = [
      "pear-robot-github": CommandResult(output: Data("secret-123\n".utf8)),
      "pear-robot-github-read": CommandResult(output: Data("read-789\n".utf8)),
    ],
    tick: @escaping @Sendable (Command) throws -> CommandResult = { _ in CommandResult() }
  ) throws -> Supervisor {
    Supervisor(
      folder: folder,
      runner: CommandRunner { command in
        switch command.executable {
        case "security":
          #expect(command.arguments.prefix(3) == ["find-generic-password", "-a", "pear-robot"])
          return keychain[command.arguments[4]]
            ?? CommandResult(exitCode: 44, errorOutput: Data("not found\n".utf8))
        case "/bin/launchctl": return try tick(command)
        case "gh" where [["GH_TOKEN": "secret-123"], ["GH_TOKEN": "read-789"]].contains(command.environment):
          return switch command.arguments.joined(separator: " ") {
          case "api repos/brianpartridge/orchard/git/ref/heads/main --jq .object.sha":
            CommandResult(output: Data("\(Self.sha)\n".utf8))
          case "api repos/brianpartridge/orchard/tarball/\(Self.sha)": try await Self.archive(main)
          default: throw CocoaError(.featureUnsupported)
          }
        case "/usr/bin/tar": return try await CommandRunner.live.run(command)
        case "/usr/bin/python3": return try Self.python(command)
        default: throw CocoaError(.executableNotLoadable)
        }
      },
      environment: ["PATH": "/usr/bin:/bin", "SECRET_OF_BRIAN": "1"],
      claude: try home.script("fake-claude.sh", "printf '%s\\n' \"$*\" >> \"$here/arguments\"\n\(claude)"),
      now: { minute(9) }
    )
  }

  private func save(_ role: Role = .implementer, isHighRisk: Bool = false) throws -> RunRecord {
    let request = request(role, role.workers[0], sha: role == .implementer ? nil : "aaa")
    let record = RunRecord(
      id: "run",
      request: request,
      branch: "pear/1-a-ticket",
      worktree: home.url.path,
      prompt: request.prompt,
      isHighRisk: isHighRisk,
      startedAt: minute(1)
    )
    try store.save(record)
    return record
  }

  private func log(_ record: RunRecord) throws -> String {
    try String(contentsOf: folder.log(of: record), encoding: .utf8)
  }

  private func arguments() throws -> [String] {
    try String(contentsOf: home.url.appending(path: "arguments"), encoding: .utf8)
      .split(separator: "\n").map(String.init)
  }

  @Test func recordsTheExitCode() async throws {
    var record = try save()

    try await supervisor(claude: "echo started; echo problem >&2; exit 3").run(id: "run")

    record.exitCode = 3
    record.endedAt = minute(9)
    // From the agent file.
    record.requestedModel = "opus"
    record.effort = "medium"
    #expect(try store.load(id: "run") == record)
    #expect(try log(record) == "started\nproblem\n")
  }

  /// The tick then sees the run as ended, with its record, and judges it.
  @Test func startsATickAfterTheEndIsSaved() async throws {
    _ = try save()
    let store = store
    let calls = Mutex<[Command]>([])

    try await supervisor(
      tick: { command in
        let endedAt = try store.load(id: "run").endedAt
        let isLive = try store.isLive(id: "run")
        #expect(endedAt == minute(9))
        #expect(!isLive)
        calls.withLock { $0.append(command) }
        return CommandResult()
      }
    ).run(id: "run")

    #expect(
      calls.withLock { $0 } == [
        Command("/bin/launchctl", ["kickstart", "gui/\(getuid())/net.brianpartridge.pear.tick"])
      ]
    )
  }

  /// The timed tick still comes.
  @Test(
    arguments: [
      (
        CommandResult(exitCode: 113, errorOutput: Data("Could not find service\n".utf8)),
        "Could not find service"
      ),
      (nil, "CocoaError"),
    ] as [(CommandResult?, String)]
  )
  func aTickThatDoesNotStartChangesNothingElse(reply: CommandResult?, message: String) async throws {
    var record = try save()

    try await supervisor(
      claude: "echo started",
      tick: { _ in
        guard let reply else { throw CocoaError(.executableNotLoadable) }
        return reply
      }
    ).run(id: "run")

    record.exitCode = 0
    record.endedAt = minute(9)
    record.requestedModel = "opus"
    record.effort = "medium"
    #expect(try store.load(id: "run") == record)
    let lines = try log(record).split(separator: "\n")
    #expect(lines.first == "started")
    #expect(lines.count == 2)
    #expect(lines.last?.hasPrefix("pear: launchctl did not start a tick: ") == true)
    #expect(lines.last?.contains(message) == true)
  }

  @Test func startsNoTickForARunThatEndedAlready() async throws {
    _ = try save()
    try await supervisor().run(id: "run")
    let calls = Mutex(0)

    await #expect(throws: Supervisor.Problem.alreadyEnded("run")) {
      try await supervisor(tick: { _ in
        calls.withLock { $0 += 1 }
        return CommandResult()
      }).run(id: "run")
    }

    #expect(calls.withLock { $0 } == 0)
  }

  @Test func startsClaudeWithOnlyTheRulesOfMain() async throws {
    _ = try save(.critic)

    try await supervisor().run(id: "run")

    let rules = folder.rules.appending(path: Self.sha).path
    let hook = "'/usr/bin/python3' '-I' '\(rules)/orchard/hooks/guard-bash.py'"
    let settings =
      #"{"hooks":{"PreToolUse":[{"hooks":[{"command":"\#(hook)","type":"command"}],"matcher":"Bash"}]},"#
      + #""permissions":{"allow":["Read"]},"#
      + #""sandbox":{"allowUnsandboxedCommands":false,"enabled":true,"failIfUnavailable":true}}"#
    #expect(
      try arguments() == [
        "-p --agent orchard:critic --setting-sources  --settings \(settings) "
          + "--plugin-dir \(rules)/orchard --append-system-prompt-file \(rules)/rules.md --strict-mcp-config "
          + "--permission-mode dontAsk --output-format stream-json --verbose --name critic #100 \(request(.critic, "critic", sha: "aaa").prompt)"
      ]
    )
    let text = try String(contentsOfFile: "\(rules)/rules.md", encoding: .utf8)
    #expect(text.contains("\(rules)/orchard/skills/<skill>/SKILL.md"))
    #expect(text.hasSuffix("the rules"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.rules.path) == [Self.sha])
  }

  @Test(
    arguments: [
      "AGENTS.md", ".claude/settings.json", ".claude/worker-settings.json", ".claude/hooks/guard-bash.py",
      ".claude/agents/implementer.md", "docs/plans/0000-a-plan.md", "docs/specs/0000-a-spec.md",
    ]
  )
  func startsNoWorkerWithoutARuleOfMain(file: String) async throws {
    let record = try save()
    var main = Self.main()
    main[file] = nil

    try await supervisor(main: main).run(id: "run")

    #expect(throws: CocoaError.self) { try arguments() }
    #expect(try log(record).hasPrefix("pear: The worker rules on main "))
  }

  /// `claude` lets a command run when its hook fails in another way than exit code 2.
  @Test(arguments: ["import sys\nsys.exit(0)", "this is not Python"])
  func startsNoWorkerWithAGuardThatDoesNotBlock(hook: String) async throws {
    let record = try save()
    var main = Self.main()
    main[".claude/hooks/guard-bash.py"] = hook

    try await supervisor(main: main).run(id: "run")

    #expect(throws: CocoaError.self) { try arguments() }
    #expect(try log(record).hasPrefix("pear: The guard hook on main does not block"))
  }

  @Test func downloadsEachCommitOfMainOnce() async throws {
    _ = try save()
    try await supervisor().run(id: "run")
    _ = try save()

    // There is no archive now, so a second download fails.
    try await supervisor(main: [:]).run(id: "run")

    #expect(try arguments().count == 2)
  }

  @Test func runsInItsOwnSession() throws {
    let record = try save()
    try home.gate()
    let pear = try home.script("fake-pear.sh", "echo \"$@\"; read -r line < \"$here/gate\"")

    let id = try supervisor().start(record, pear: pear)
    try home.release {
      #expect(getsid(id) == id)
      // This process has no lock any more. The new one has it.
      let isLive = try store.isLive(id: "run")
      #expect(isLive)
      #expect(throws: Supervisor.Problem.alreadyRuns("run")) {
        try supervisor().start(record, pear: pear)
      }
    }

    #expect(try ChildProcess(id: id).wait(0) == 0)
    #expect(try !store.isLive(id: "run"))
    #expect(try log(record) == "run-worker run\n")
  }

  @Test func fallsBackWhenFableIsRefused() async throws {
    let record = try save(.critic, isHighRisk: true)
    let refusal = try #require(
      Bundle.module.url(forResource: "fable-refusal", withExtension: "jsonl", subdirectory: "Fixtures")
    )
    let verdict = try Self.fixture("critic-verdict")

    try await supervisor(
      claude: """
        case "$*" in *"--model fable"*) cat "\(refusal.path)"; exit 1 ;; esac
        cat "\(verdict.path)"
        """
    ).run(id: "run")

    let ended = try store.load(id: "run")
    #expect(ended.usedFallbackModel)
    // The try of Opus, with the agent file.
    #expect(ended.requestedModel == "opus")
    #expect(ended.effort == "high")
    #expect(ended.exitCode == 0)
    let calls = try arguments()
    #expect(calls.count == 2)
    #expect(calls.first?.contains("--model fable") == true)
    #expect(calls.last?.contains("--model") == false)
    // Opus wrote the verdict. The refused try of Fable has none, and that does not count.
    #expect(ended.verdict?.state == .failure)
    #expect(try !log(record).contains("pear: "))
  }

  private static func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: name, withExtension: "jsonl", subdirectory: "Fixtures"))
  }

  @Test func recordsTheVerdictOfACritic() async throws {
    _ = try save(.critic)

    try await supervisor(claude: "cat \"\(try Self.fixture("critic-verdict").path)\"").run(id: "run")

    let verdict = try #require(try store.load(id: "run").verdict)
    #expect(verdict.state == .failure)
    #expect(verdict.findings.map(\.line) == [77, 12])
  }

  /// The end of the log says why, for the comment when the ticket gets stuck.
  @Test func aCriticWithoutAVerdictSaysSoInTheLog() async throws {
    let record = try save(.critic)

    try await supervisor(claude: "cat \"\(try Self.fixture("critic-without-verdict").path)\"").run(id: "run")

    #expect(try store.load(id: "run").verdict == nil)
    #expect(try log(record).hasSuffix("pear: The last message of the critic has no block `pear-verdict`.\n"))
  }

  @Test func onlyACriticHasAVerdict() async throws {
    let record = try save(.implementer)

    try await supervisor(claude: "cat \"\(try Self.fixture("critic-verdict").path)\"").run(id: "run")

    #expect(try store.load(id: "run").verdict == nil)
    #expect(try !log(record).contains("pear: "))
  }

  /// The agent files of the shaper and the planner ask for Fable. Opus takes over at xhigh effort.
  @Test(arguments: [Role.shaper, .planner])
  func theShaperAndThePlannerFallBackToOpus(role: Role) async throws {
    _ = try save(role)
    var main = Self.main()
    main[".claude/agents/\(role.rawValue).md"] = "an agent"
    let refusal = try #require(
      Bundle.module.url(forResource: "fable-refusal", withExtension: "jsonl", subdirectory: "Fixtures")
    )

    try await supervisor(
      claude: """
        case "$*" in *"--model opus"*) echo shaped; exit 0 ;; esac
        cat "\(refusal.path)"; exit 1
        """,
      main: main
    ).run(id: "run")

    #expect(try store.load(id: "run").usedFallbackModel)
    let calls = try arguments()
    #expect(calls.count == 2)
    #expect(calls.first?.contains("--model") == false)
    #expect(calls.last?.contains("--model opus --effort xhigh") == true)
  }

  /// The designer gets no write access to the repo: its own allow list replaces the one on `main`.
  @Test func theDesignerCannotWriteFilesOrUseGit() async throws {
    _ = try save(.designer)
    var main = Self.main()
    main[".claude/settings.json"] =
      #"{"permissions": {"allow": ["Read", "Bash(make:*)", "Bash(git push:*)"], "deny": ["Bash(rm:*)"]}}"#
    main[".claude/agents/designer.md"] = "an agent"

    try await supervisor(main: main).run(id: "run")

    let call = try #require(try arguments().first)
    let allowed = WorkerRules.allowedToTheDesigner.map { "\"\($0)\"" }.joined(separator: ",")
    let denied = WorkerRules.deniedToTheDesigner.map { "\"\($0)\"" }.joined(separator: ",")
    #expect(call.contains(#""permissions":{"allow":[\#(allowed)],"deny":["Bash(rm:*)",\#(denied)]}"#))
    #expect(call.contains(#""sandbox":{"allowUnsandboxedCommands":false,"enabled":true"#))
    #expect(!call.contains("Bash(make:*)"))
    #expect(denied.contains(#""Bash(git:*)""#))
    #expect(denied.contains(#""Bash(gh project delete:*)""#))
  }

  /// `startsClaudeWithOnlyTheRulesOfMain` checks that another worker gets no server.
  @Test func theDesignerGetsFigmaAndNoOtherServer() async throws {
    _ = try save(.designer)
    var main = Self.main()
    main[".claude/agents/designer.md"] = "an agent"

    try await supervisor(main: main).run(id: "run")

    let call = try #require(try arguments().first)
    #expect(
      call.contains(
        #"--mcp-config {"mcpServers":{"figma":{"type":"http","url":"https://mcp.figma.com/mcp"}}} "#
          + "--strict-mcp-config --permission-mode dontAsk"
      )
    )
  }

  /// Its folder has no checkout, so it finds the plan and the spec next to its rules.
  @Test func theDesignerCanReadThePlansAndSpecsOfMain() async throws {
    _ = try save(.designer)
    var main = Self.main()
    main[".claude/agents/designer.md"] = "an agent"

    try await supervisor(main: main).run(id: "run")

    let rules = folder.rules.appending(path: Self.sha)
    let docs = rules.appending(path: "docs")
    let text = try String(contentsOf: rules.appending(path: "rules.md"), encoding: .utf8)
    #expect(text.contains("read the plans and specs of `main` in `\(docs.path)/`"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: docs.path).sorted() == ["plans", "specs"])
    #expect(
      try String(contentsOf: docs.appending(path: "plans/0000-a-plan.md"), encoding: .utf8) == "the plan"
    )
    #expect(
      try String(contentsOf: docs.appending(path: "specs/0000-a-spec.md"), encoding: .utf8) == "the spec"
    )
  }

  /// No command that writes a file or starts another command, and of `gh`, only the ones for the
  /// epic.
  @Test func theDesignerIsAllowedOnlyToReadAndToWriteItsEpic() {
    #expect(
      WorkerRules.allowedToTheDesigner == [
        "Read", "Glob", "Grep", "WebFetch(domain:github.com)", "mcp__figma__whoami",
        "mcp__figma__create_session", "mcp__figma__use_figma", "mcp__figma__get_metadata",
        "mcp__figma__get_screenshot", "mcp__figma__get_comments", "Bash(gh issue view:*)",
        "Bash(gh issue list:*)", "Bash(gh issue comment:*)",
        "Bash(gh issue edit:*)", "Bash(gh project view:*)", "Bash(gh project item-list:*)",
        "Bash(gh project field-list:*)", "Bash(gh project item-edit:*)", "Bash(ls:*)", "Bash(jq:*)",
        "Bash(head:*)", "Bash(tail:*)", "Bash(wc:*)", "Bash(date:*)",
      ]
    )
    let commands = [
      "make", "mkdir", "touch", "cp", "mv", "swift", "xcodebuild", "git", "Scripts/", "sort", "sqlite3",
    ]
    for rule in WorkerRules.allowedToTheDesigner {
      #expect(!commands.contains { rule.hasPrefix("Bash(\($0)") })
      #expect(!WorkerRules.deniedToTheDesigner.contains(rule))
    }
  }

  /// In the form of every `Bash` rule in the settings on `main`, and without the commands of
  /// `gh` that write to GitHub, apart from the three that the designer agent needs.
  @Test func theDesignerKeepsOnlyTheWritesOfItsEpic() {
    let rules = WorkerRules.deniedToTheDesigner.filter { $0.hasPrefix("Bash(") }

    #expect(rules.allSatisfy { $0.hasSuffix(":*)") })
    for kept in ["gh issue comment", "gh issue edit", "gh project item-edit", "gh project item-list"] {
      #expect(!rules.contains("Bash(\(kept):*)"))
    }
    for denied in ["gh issue create", "gh issue close", "gh project create", "gh project item-delete"] {
      #expect(rules.contains("Bash(\(denied):*)"))
    }
  }

  @Test func aLimitOfFableDoesNotCountWhenOpusDidTheWork() async throws {
    _ = try save(.critic, isHighRisk: true)

    try await supervisor(
      claude: """
        case "$*" in *"--model fable"*)
          echo '{"rate_limit_info":{"status":"rejected","resetsAt":1200,"rateLimitType":"seven_day"}}'
          echo '{"type":"result","is_error":true}'
          exit 1 ;;
        esac
        """
    ).run(id: "run")

    let ended = try store.load(id: "run")
    #expect(ended.usedFallbackModel)
    #expect(ended.usageLimitEndsAt == nil)
  }

  @Test func doesNotFallBackAfterFableWorked() async throws {
    _ = try save(.critic, isHighRisk: true)

    try await supervisor(
      claude: """
        echo '{"type":"assistant","message":{"content":[{"type":"tool_use"}]}}'
        echo '{"type":"result","is_error":true}'
        exit 1
        """
    ).run(id: "run")

    let ended = try store.load(id: "run")
    #expect(!ended.usedFallbackModel)
    #expect(ended.requestedModel == "fable")
    #expect(ended.effort == "high")
    #expect(try arguments().count == 1)
  }

  @Test(arguments: [(1, minute(20)), (0, nil)] as [(Int, Date?)])
  func recordsTheUsageLimitThatStoppedTheWorker(exitCode: Int, end: Date?) async throws {
    _ = try save(.implementer)

    try await supervisor(
      claude: """
        echo '{"rate_limit_info":{"status":"rejected","resetsAt":1200,"rateLimitType":"five_hour"}}'
        exit \(exitCode)
        """
    ).run(id: "run")

    #expect(try store.load(id: "run").usageLimitEndsAt == end)
  }

  @Test func recordsTheUseOfThePlan() async throws {
    _ = try save(.implementer)

    try await supervisor(
      claude: """
        echo '{"rate_limit_info":{"status":"allowed","unifiedWindows":{"five_hour":{"utilization":0.5,"resetsAt":1200}}}}'
        exit 0
        """
    ).run(id: "run")

    #expect(
      try store.load(id: "run").usage == [
        UsageWindow(name: "five_hour", utilization: 0.5, resetsAt: minute(20))
      ]
    )
  }

  /// The recorded log has two `result` events of one `claude`: it went on when the reviewer ended.
  /// The cost and the tokens of the second count from the start, and the turns do not.
  @Test func recordsTheCostOfTheRun() async throws {
    _ = try save(.implementer)

    try await supervisor(claude: "cat \"\(try Self.fixture("run-cost").path)\"").run(id: "run")

    #expect(
      try store.load(id: "run").cost
        == RunCost(
          costUSD: 2.5722706000000002,
          turns: 77,
          inputTokens: 29_992,
          outputTokens: 54_530,
          cacheReadInputTokens: 3_571_160,
          cacheCreationInputTokens: 123_580,
          attempts: 1
        )
    )
  }

  /// Fable refused, so Opus did the work. Both tries count.
  @Test func addsTheCostOfEachTry() async throws {
    _ = try save(.critic, isHighRisk: true)

    try await supervisor(
      claude: """
        case "$*" in *"--model fable"*) cat "\(try Self.fixture("fable-refusal").path)"; exit 1 ;; esac
        cat "\(try Self.fixture("run-cost").path)"
        """
    ).run(id: "run")

    let ended = try store.load(id: "run")
    #expect(ended.usedFallbackModel)
    #expect(
      ended.cost
        == RunCost(
          costUSD: 2.5722706000000002,
          turns: 78,
          inputTokens: 29_992,
          outputTokens: 54_530,
          cacheReadInputTokens: 3_571_160,
          cacheCreationInputTokens: 123_580,
          attempts: 2
        )
    )
  }

  /// As when pear stopped the worker before it ended.
  @Test func aRunWithoutAResultHasNoCost() async throws {
    _ = try save(.implementer)

    try await supervisor(
      claude: """
        echo '{"type":"assistant","message":{"content":[{"type":"tool_use"}]}}'
        kill -TERM $$
        """
    ).run(id: "run")

    let ended = try store.load(id: "run")
    #expect(ended.exitCode == 128 + SIGTERM)
    #expect(ended.cost == nil)
  }

  @Test func releasesItsLockOnExit() async throws {
    _ = try save()
    try home.gate()
    let supervisor = try supervisor(claude: "read -r line < \"$here/gate\"")

    async let run: Void = supervisor.run(id: "run")
    try home.release {
      let isLive = try store.isLive(id: "run")
      #expect(isLive)
    }
    try await run

    #expect(try !store.isLive(id: "run"))
  }

  @Test(
    arguments: [
      "", "{", "[]", "{}",
      #"{"sandbox": {"enabled": false, "failIfUnavailable": true, "allowUnsandboxedCommands": false}}"#,
      #"{"sandbox": {"enabled": true, "allowUnsandboxedCommands": false}}"#,
      #"{"sandbox": {"enabled": true, "failIfUnavailable": true}}"#,
      #"{"sandbox": {"enabled": true, "failIfUnavailable": true, "allowUnsandboxedCommands": true}}"#,
      #"{"sandbox": {"enabled": true, "failIfUnavailable": true, "allowUnsandboxedCommands": false, "excludedCommands": ["git"]}}"#,
    ]
  )
  func refusesSettingsWithoutASandbox(settings: String) async throws {
    let record = try save()

    try await supervisor(main: Self.main(settings: settings)).run(id: "run")

    #expect(throws: CocoaError.self) { try arguments() }
    let ended = try store.load(id: "run")
    #expect(ended.endedAt == minute(9))
    #expect(ended.exitCode == nil)
    #expect(try log(record).hasPrefix("pear: The worker "))
  }

  @Test func saysWhyThereIsNoToken() async throws {
    let record = try save()

    try await supervisor(keychain: [:]).run(id: "run")

    #expect(throws: CocoaError.self) { try arguments() }
    #expect(
      try log(record)
        == "pear: The token of pear-robot is not in the keychain item pear-robot-github: not found\n"
    )
  }

  /// The critic writes nothing on GitHub, so it gets a token that cannot write. `RobotToken`
  /// picks the token that can write for every other role.
  @Test(arguments: [(Role.critic, "read-789"), (.implementer, "secret-123")])
  func eachRoleGetsTheTokenOfItsAccess(role: Role, token: String) async throws {
    _ = try save(role)

    try await supervisor(claude: "printf '%s' \"$GH_TOKEN\" > \"$here/token\"").run(id: "run")

    #expect(try String(contentsOf: home.url.appending(path: "token"), encoding: .utf8) == token)
  }

  /// A missing read-only token never falls back to the token that can write.
  @Test func aCriticWithoutTheReadOnlyTokenDoesNotStart() async throws {
    let record = try save(.critic)

    try await supervisor(
      keychain: ["pear-robot-github": CommandResult(output: Data("secret-123\n".utf8))]
    ).run(id: "run")

    #expect(throws: CocoaError.self) { try arguments() }
    #expect(
      try log(record)
        == "pear: The token of pear-robot is not in the keychain item pear-robot-github-read: not found\n"
    )
  }

  @Test func writesTheTokenNowhere() async throws {
    _ = try save()

    try await supervisor(claude: "env; printf \"$GH_TOKEN and $GH_TOKEN\"").run(id: "run")

    let record = try store.load(id: "run")
    #expect(try log(record).hasSuffix("[token] and [token]\n"))
    let files = try #require(FileManager.default.enumerator(at: folder.root, includingPropertiesForKeys: nil))
    let texts = files.compactMap { ($0 as? URL).flatMap { try? String(contentsOf: $0, encoding: .utf8) } }
    #expect(!texts.isEmpty)
    #expect(!texts.contains { $0.contains("secret-123") })
    #expect(!texts.contains { $0.contains("SECRET_OF_BRIAN") })
  }

  @Test(arguments: ["", "..", ".hidden", "../run", "/run", "a/b"])
  func refusesAnIDThatIsNotAFileName(id: String) async throws {
    await #expect(throws: RunStore.Problem.badID(id)) { try await supervisor().run(id: id) }
  }

  @Test func refusesARecordWithTheIDOfAnotherRun() async throws {
    _ = try save()
    try FileManager.default.copyItem(at: store.file(id: "run", "json"), to: store.file(id: "copy", "json"))

    await #expect(throws: RunStore.Problem.badID("run")) { try await supervisor().run(id: "copy") }
  }

  @Test func doesNotRunTheSameRunTwice() async throws {
    _ = try save()
    try await supervisor().run(id: "run")

    await #expect(throws: Supervisor.Problem.alreadyEnded("run")) { try await supervisor().run(id: "run") }
  }

  @Test func doesNotFollowALinkToAnotherFile() async throws {
    let record = try save()
    let other = home.url.appending(path: "other.txt")
    try Data("mine".utf8).write(to: other)
    let log = folder.log(of: record)
    try FileManager.default.createDirectory(
      at: log.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try FileManager.default.createSymbolicLink(at: log, withDestinationURL: other)

    await #expect(throws: POSIXError(.ELOOP)) { try await supervisor().run(id: "run") }

    #expect(try String(contentsOf: other, encoding: .utf8) == "mine")
    #expect(throws: CocoaError.self) { try arguments() }
  }

  @Test func endsWhenAProgramInTheBackgroundWritesWithoutEnd() async throws {
    _ = try save()

    try await supervisor(claude: "yes & exit 3").run(id: "run")

    #expect(try store.load(id: "run").exitCode == 3)
  }

  @Test func endsWhenTheWorkerLeavesAProgramBehind() async throws {
    let record = try save()
    try home.gate()

    // The program in the background keeps the output open.
    try await supervisor(claude: "(read -r line < \"$here/gate\") & echo done").run(id: "run")

    #expect(try log(record) == "done\n")
    try home.release()
  }
}

@Suite struct ChildProcessTests {
  /// A program finds its lock at number 3, also when the lock has that number here.
  @Test func givesTheLockAtAnyNumber() throws {
    let home = try TemporaryFolder()
    var locks: [RunLock] = []
    // Open files until one has a number after 3.
    repeat {
      locks.append(try #require(try RunLock(file: home.url.appending(path: "\(locks.count).lock"))))
    } while locks.last.map { $0.descriptor <= RunLock.inheritedDescriptor } ?? true

    for lock in locks {
      let output = Pipe()
      let process = try ChildProcess.start(
        "/bin/sh",
        ["-c", "[ -e /dev/fd/3 ] && echo has a lock"],
        environment: [:],
        output: output.fileHandleForWriting,
        lock: lock
      )
      #expect(try process.wait(0) == 0)
    }
  }
}

@Suite struct ChildProcessSignalTests {
  /// The test runs on a thread that blocks SIGTERM, as pear does.
  @Test func aProgramCanBeStopped() async throws {
    let output = Pipe()
    let process = try ChildProcess.start(
      "/bin/sh",
      ["-c", "kill -TERM $$; echo it goes on"],
      environment: [:],
      output: output.fileHandleForWriting
    )

    #expect(try process.wait(0) == 128 + SIGTERM)
  }

  /// The second one does not stop, and writes more than a pipe holds.
  @Test(arguments: ["yes", "trap '' TERM; echo first; head -c 300000 /dev/zero"])
  func aFailedWriteStopsTheProgram(script: String) async throws {
    let output = Pipe()
    let process = try ChildProcess.start(
      "/bin/sh",
      ["-c", script],
      environment: ["PATH": "/usr/bin:/bin"],
      output: output.fileHandleForWriting
    )
    try output.fileHandleForWriting.close()

    #expect(throws: POSIXError(.ENOSPC)) {
      try process.copyOutput(from: output.fileHandleForReading.fileDescriptor) { _ in
        throw POSIXError(.ENOSPC)
      }
    }
    // The program is gone, so there is nothing to wait for.
    #expect(throws: POSIXError(.ECHILD)) { try process.wait(0) }
  }
}

@Suite struct WorkerLogTests {
  @Test func getsEachLineWhileTheWorkerRuns() async throws {
    let home = try TemporaryFolder()
    try home.gate()
    let script = try home.script("worker.sh", "echo one; read -r line < \"$here/gate\"; echo two")
    let output = Pipe()
    let file = Pipe()
    let process = try ChildProcess.start(
      script,
      [],
      environment: ["PATH": "/usr/bin:/bin"],
      output: output.fileHandleForWriting
    )
    try output.fileHandleForWriting.close()

    async let exitCode = copy(process, from: output, to: file)
    // The worker waits at the gate, so the first line is here before it ends.
    #expect(file.fileHandleForReading.availableData == Data("one\n".utf8))
    try home.release()
    #expect(file.fileHandleForReading.availableData == Data("two\n".utf8))
    #expect(try await exitCode == 0)
  }

  private func copy(_ process: ChildProcess, from output: Pipe, to file: Pipe) async throws -> Int32 {
    var log = WorkerLog(file: file.fileHandleForWriting, secret: "secret")
    return try process.copyOutput(from: output.fileHandleForReading.fileDescriptor) { try log.append($0) }
  }

  @Test func removesATokenThatComesInTwoParts() throws {
    let file = Pipe()
    var log = WorkerLog(file: file.fileHandleForWriting, secret: "secret")

    try log.append(Data("a sec".utf8))
    try log.append(Data("ret b\nc".utf8))
    try log.finish()

    #expect(file.fileHandleForReading.availableData == Data("a [token] b\nc\n".utf8))
  }

  @Test func removesATokenThatIsPartOfItsReplacement() throws {
    let file = Pipe()
    var log = WorkerLog(file: file.fileHandleForWriting, secret: "token")

    try log.append(Data("tokentoken\n".utf8))

    #expect(file.fileHandleForReading.availableData == Data("[token][token]\n".utf8))
  }
}
