import Foundation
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

  private static let settingsOnMain =
    "repos/brianpartridge/orchard/contents/.claude/worker-settings.json?ref=refs/heads/main"

  private func supervisor(
    claude: String = "echo started",
    settings: String = sandbox,
    token: CommandResult = CommandResult(output: Data("secret-123\n".utf8))
  ) throws -> Supervisor {
    Supervisor(
      folder: folder,
      runner: CommandRunner { command in
        switch command.executable {
        case "security": token
        case "gh"
        where command.arguments.last == Self.settingsOnMain
          && command.environment == ["GH_TOKEN": "secret-123"]:
          CommandResult(output: Data(settings.utf8))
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
    #expect(try store.load(id: "run") == record)
    #expect(try log(record) == "started\nproblem\n")
  }

  @Test func startsClaudeWithTheSandboxAndThePrompt() async throws {
    _ = try save(.critic)

    try await supervisor().run(id: "run")

    #expect(
      try arguments() == [
        "-p --agent critic --settings \(Self.sandbox) --permission-mode dontAsk "
          + "--output-format stream-json --verbose --name critic #100 Review PR #100."
      ]
    )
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
    let record = try save(.reviewer, isHighRisk: true)
    let refusal = try #require(
      Bundle.module.url(forResource: "fable-refusal", withExtension: "jsonl", subdirectory: "Fixtures")
    )

    try await supervisor(
      claude: """
        case "$*" in *"--model fable"*) cat "\(refusal.path)"; exit 1 ;; esac
        echo reviewed
        """
    ).run(id: "run")

    let ended = try store.load(id: "run")
    #expect(ended.usedFallbackModel)
    #expect(ended.exitCode == 0)
    let calls = try arguments()
    #expect(calls.count == 2)
    #expect(calls.first?.contains("--model fable") == true)
    #expect(calls.last?.contains("--model") == false)
    #expect(try log(record).hasSuffix("reviewed\n"))
  }

  @Test func doesNotFallBackAfterFableWorked() async throws {
    _ = try save(.reviewer, isHighRisk: true)

    try await supervisor(
      claude: """
        echo '{"type":"assistant","message":{"content":[{"type":"tool_use"}]}}'
        echo '{"type":"result","is_error":true}'
        exit 1
        """
    ).run(id: "run")

    #expect(try !store.load(id: "run").usedFallbackModel)
    #expect(try arguments().count == 1)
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

    try await supervisor(settings: settings).run(id: "run")

    #expect(throws: CocoaError.self) { try arguments() }
    let ended = try store.load(id: "run")
    #expect(ended.endedAt == minute(9))
    #expect(ended.exitCode == nil)
    #expect(try log(record).hasPrefix("pear: The worker settings on main"))
  }

  @Test func saysWhyThereIsNoToken() async throws {
    let record = try save()
    let denied = CommandResult(exitCode: 44, errorOutput: Data("not found\n".utf8))

    try await supervisor(token: denied).run(id: "run")

    #expect(throws: CocoaError.self) { try arguments() }
    #expect(
      try log(record) == "pear: The token of pear-robot is not in the keychain: not found\n"
    )
  }

  @Test func writesTheTokenNowhere() async throws {
    _ = try save()

    try await supervisor(claude: "env; printf \"$GH_TOKEN and $GH_TOKEN\"").run(id: "run")

    let record = try store.load(id: "run")
    #expect(try log(record).hasSuffix("[token] and [token]\n"))
    let files = try #require(FileManager.default.enumerator(at: folder.root, includingPropertiesForKeys: nil))
    let texts = files.compactMap { ($0 as? URL).flatMap { try? String(contentsOf: $0, encoding: .utf8) } }
    #expect(texts.count == 4)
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
