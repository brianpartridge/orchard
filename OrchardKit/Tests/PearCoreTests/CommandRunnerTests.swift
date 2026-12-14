import Foundation
import Testing

@testable import PearCore

@Suite struct CommandRunnerTests {
  @Test func returnsOutputAndExitCode() async throws {
    let result = try await CommandRunner.live.run(
      Command("/bin/sh", ["-c", "cat; echo problem >&2; exit 3"], input: "hello")
    )

    #expect(
      result == CommandResult(exitCode: 3, output: Data("hello".utf8), errorOutput: Data("problem\n".utf8))
    )
  }

  @Test func addsVariablesToTheEnvironment() async throws {
    let script = Command(
      "/bin/sh",
      ["-c", "echo \"$PEAR_TEST ${PATH:+path}\""],
      environment: ["PEAR_TEST": "added"]
    )
    #expect(try await CommandRunner.live.run(script).output == Data("added path\n".utf8))
  }

  /// A pipe holds 64 KB, so this command would never end with one that nobody reads.
  @Test func readsLargeOutput() async throws {
    let result = try await CommandRunner.live.run(Command("head", ["-c", "1000000", "/dev/zero"]))

    #expect(result.exitCode == 0)
    #expect(result.output.count == 1_000_000)
  }

  @Test func reportsACommandThatDoesNotExist() async throws {
    let result = try await CommandRunner.live.run(Command("pear-no-such-command"))

    #expect(result.exitCode == 127)
  }

  @Test func stopsACommandThatTakesTooLong() async throws {
    let result = try await CommandRunner.live(timeLimit: .zero).run(Command("tail", ["-f", "/dev/null"]))

    #expect(result.exitCode == 128 + SIGTERM)
    #expect(result.errorOutput == Data("pear stopped the command after 0.0 seconds.\n".utf8))
  }

  @Test func killsACommandThatIgnoresTheFirstSignal() async throws {
    let home = try TemporaryFolder()
    try home.gate()
    let script = try home.script(
      "deaf.sh",
      "trap '' TERM; read -r line < \"$here/gate\"; exec tail -f /dev/null"
    )
    let runner = CommandRunner.live(timeLimit: .zero) { duration in
      // The script reads the gate only after it ignores the signal.
      if duration == .zero { try home.release() }
    }

    #expect(try await runner.run(Command(script, [])).exitCode == 128 + SIGKILL)
  }

  @Test func stopsTheCommandBeforeACancelledCallerReturns() async throws {
    let home = try TemporaryFolder()
    try home.gate()
    let script = try home.script(
      "deaf.sh",
      "trap '' TERM; echo $$ > \"$here/pid\"; read -r line < \"$here/gate\"; exec tail -f /dev/null"
    )
    let (starts, start) = AsyncStream.makeStream(of: Never.self)
    let runner = CommandRunner.live(timeLimit: .seconds(60)) { duration in
      guard duration == .seconds(60) else { return }
      try home.release()
      start.finish()
      // The time limit never comes.
      let (never, end) = AsyncStream.makeStream(of: Never.self)
      for await _ in never {}
      end.finish()
      throw CancellationError()
    }

    let run = Task { try await runner.run(Command(script)) }
    for await _ in starts {}
    run.cancel()

    await #expect(throws: CancellationError.self) { try await run.value }
    let text = try String(contentsOf: home.url.appending(path: "pid"), encoding: .utf8)
    let id = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
    #expect(kill(id, 0) == -1)
  }

  @Test func reportsASignal() async throws {
    let result = try await CommandRunner.live.run(Command("/bin/sh", ["-c", "kill -TERM $$"]))

    #expect(result.exitCode == 143)
  }
}
