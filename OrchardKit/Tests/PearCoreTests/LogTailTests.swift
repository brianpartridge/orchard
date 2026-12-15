import Foundation
import Testing

@testable import PearCore

@Suite struct LogTailTests {
  private let home = URL(filePath: "/Users/someone")

  private func tail(_ lines: String...) -> String {
    LogTail.text(of: lines.map { Data($0.utf8) }, home: home)
  }

  private func said(_ text: String) -> String {
    #"{"type":"assistant","message":{"content":[{"type":"text","text":"\#(text)"}]}}"#
  }

  @Test func showsWhatTheWorkerSaidButNoContentOfFiles() {
    let text = tail(
      #"{"type":"system","cwd":"/Users/someone/private"}"#,
      #"{"type":"assistant","message":{"content":[{"type":"text","text":"I read the file."}]}}"#,
      #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"path":"secret"}}]}}"#,
      #"{"type":"user","message":{"content":[{"type":"tool_result","content":"secret"}]}}"#,
      #"{"type":"result","is_error":true,"result":"It failed."}"#
    )

    #expect(text == "I read the file.\nTool: Read\nIt failed.")
  }

  /// Such a line can have the error output of `gh` or `git`.
  @Test func hidesTheLinesThatAreNotEvents() {
    #expect(tail("pear: gh failed: secret") == LogTail.otherLines)
    #expect(tail(said("I start."), "secret") == "I start.\n\(LogTail.otherLines)")
  }

  @Test func hidesTheHomeFolderAndEmailAddresses() {
    #expect(tail(said("/Users/someone/a of some.one+x@mail.example.com")) == "~/a of [email]")
    #expect(tail(said("/Users/someone. /Users/someoneelse/a")) == "~. /Users/someoneelse/a")
  }

  @Test func cannotCloseTheBlockInTheComment() {
    #expect(tail(said("~~~~~~ @someone")) == " @someone")
  }

  @Test func hidesAnEventThatItCannotRead() {
    #expect(tail(#"{"type":"user","secret"#) == "The log has nothing to show.")
  }

  @Test func showsOnlyTheEnd() {
    let lines = (1...30).map { Data(said("line \($0)").utf8) }
    let text = LogTail.text(of: lines, home: home).split(separator: "\n")
    #expect(text.count == 20)
    #expect(text.first == "line 11")
  }

  @Test func turnsStreamEventsIntoLines() {
    let lines = [
      #"{"type":"system","subtype":"init","cwd":"/Users/someone/private","model":"claude-opus-4-5"}"#,
      said(#"First line\nsecond line"#),
      #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"cat a"}}]}}"#,
      #"{"type":"user","message":{"content":[{"type":"tool_result","content":"secret"}]}}"#,
      said("Mail some.one@mail.example.com about /Users/someone/a"),
      #"{"type":"result","is_error":false,"result":"Done."}"#,
    ].map { Data($0.utf8) }

    #expect(
      LogTail.page(of: lines, home: home) == """
        First line
        second line
        Tool: Bash
        Mail [email] about ~/a
        Done.

        """
    )
    #expect(
      LogTail.page(of: lines + [Data("pear: gh failed".utf8)], home: home).hasSuffix(
        "\(LogTail.otherLines)\n"
      )
    )
  }

  @Test func keepsTheLast200Lines() {
    let lines = (1...250).map { Data(said("line \($0)").utf8) }

    let page = LogTail.page(of: lines, home: home).split(separator: "\n")

    #expect(page.count == 200)
    #expect(page.first == "line 51")
    #expect(page.last == "line 250")
  }

  /// Opus starts again in the same log when Fable refuses the run.
  @Test func namesTheModelOfTheLastStart() throws {
    let folder = try TemporaryFolder()
    let log = folder.url.appending(path: "run.log")
    let fixture = try #require(
      Bundle.module.url(forResource: "fable-refusal", withExtension: "jsonl", subdirectory: "Fixtures")
    )
    let start = #"{"type":"system","subtype":"init","model":"claude-opus-4-5"}"#
    try (Data(contentsOf: fixture) + Data("\(start)\n\(said("I start."))\n".utf8)).write(to: log)

    #expect(LogTail.model(in: fixture) == "claude-fable-5-1")
    #expect(LogTail.model(in: log) == "claude-opus-4-5")
    #expect(LogTail.model(in: folder.url.appending(path: "none")) == nil)
  }

  /// The start of the first line is cut off, so nobody can see that it is an event.
  @Test func hidesTheEndOfALongEvent() throws {
    let folder = try TemporaryFolder()
    let log = folder.url.appending(path: "run.log")
    let event =
      #"{"type":"user","secret":""# + String(repeating: "x", count: 1_000_100) + "\"}\n" + said("the end")
      + "\n"
    try Data(event.utf8).write(to: log)

    #expect(LogTail.text(of: log, home: home) == "the end")
    #expect(LogTail.text(of: folder.url.appending(path: "none"), home: home) == "The run has no log.")
  }
}
