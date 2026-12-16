import Foundation
import Testing

@testable import PearCore

@Suite struct StopSignalTests {
  /// The other tests check only the text of the command. This one runs it, because `pkill`
  /// on macOS has fewer options than on Linux, and pear once used one that macOS lacks.
  @Test func theSignalReachesTheProcessGroupOfARun() async throws {
    let child = Process()
    child.executableURL = URL(filePath: "/usr/bin/perl")
    // Leads a process group of its own, as a supervisor does, then waits for a signal.
    child.arguments = ["-e", #"setpgrp(0, 0); $| = 1; print "ready\n"; sleep 60;"#]
    let output = Pipe()
    child.standardOutput = output
    try child.run()
    defer { if child.isRunning { kill(child.processIdentifier, SIGKILL) } }
    let ready = try output.fileHandleForReading.read(upToCount: 6)
    #expect(ready == Data("ready\n".utf8))

    let result = try await CommandRunner.live.run(
      Command("pkill", Tick.signalArguments("TERM", session: child.processIdentifier))
    )

    // A require, so that a failed signal ends the test at once, not after the 60 s sleep.
    try #require(result.exitCode == 0)
    child.waitUntilExit()
    #expect(child.terminationReason == .uncaughtSignal)
    #expect(child.terminationStatus == SIGTERM)
  }
}
