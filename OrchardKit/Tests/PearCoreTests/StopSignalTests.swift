import Foundation
import Testing

@testable import PearCore

@Suite struct StopSignalTests {
  /// The other tests check only the text of the command. This one runs it, because `pkill`
  /// on macOS has fewer options than on Linux, and pear once used one that macOS lacks.
  ///
  /// It waits only with `await`. A blocking wait, such as `waitUntilExit`, holds a thread of
  /// the shared pool. Once it hung there, and the whole test run stopped on CI.
  @Test(
    .disabled("Fails in the sandbox of a pear worker: issue 115"),
    .bug("https://github.com/brianpartridge/orchard/issues/115")
  )
  func theSignalReachesTheProcessGroupOfARun() async throws {
    let child = Process()
    child.executableURL = URL(filePath: "/usr/bin/perl")
    // Leads a process group of its own, as a supervisor does, then waits for a signal.
    child.arguments = ["-e", #"setpgrp(0, 0); $| = 1; print "ready\n"; sleep 60;"#]
    let output = Pipe()
    child.standardOutput = output
    let (ends, end) = AsyncStream.makeStream(of: Int32.self)
    child.terminationHandler = { process in
      let signalOffset: Int32 = process.terminationReason == .uncaughtSignal ? 128 : 0
      end.yield(signalOffset + process.terminationStatus)
      end.finish()
    }
    try child.run()
    defer { if child.isRunning { kill(child.processIdentifier, SIGKILL) } }
    var lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
    #expect(try await lines.next() == "ready")

    let result = try await CommandRunner.live.run(
      Command("pkill", Tick.signalArguments("TERM", session: child.processIdentifier))
    )

    // A require, so that a failed signal ends the test at once, not after the 60 s sleep.
    try #require(result.exitCode == 0)
    #expect(await ends.first { _ in true } == 128 + SIGTERM)
  }
}
