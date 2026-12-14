import Foundation

/// The end of a worker's log, for a public comment.
///
/// A log has the content of files and the output of commands. Those can be private, so
/// only these parts get out: what the worker said, the names of its tools and the result.
/// The lines that are not events stay on the Mac. pear and `claude` write those when a start
/// fails, and they can have the error output of any command.
enum LogTail {
  static func text(of log: URL, home: URL) -> String {
    guard let file = try? FileHandle(forReadingFrom: log) else {
      return "The run has no log."
    }
    defer { try? file.close() }
    let size = (try? file.seekToEnd()) ?? 0
    let start = size > Self.limit ? size - Self.limit : 0
    try? file.seek(toOffset: start)
    var lines = ((try? file.readToEnd()) ?? Data()).split(separator: UInt8(ascii: "\n"))
    // The first line can be the end of an event, and that does not look like one.
    if start > 0, !lines.isEmpty { lines.removeFirst() }
    return text(of: lines, home: home)
  }

  static func text(of lines: [Data], home: URL) -> String {
    let said = lines.flatMap(Self.publicParts).joined(separator: "\n")
    let safe =
      said
      .replacing(home.path, with: "~")
      .replacing(/[\w.+\-]+@[\w\-]+(\.[\w\-]+)+/, with: "[email]")
      // The comment puts the text between two such lines.
      .replacing(/~{3,}/, with: "")
      .split(separator: "\n")
      .suffix(20)
      .joined(separator: "\n")
    let hasOtherLines = lines.contains { !isEvent($0) }
    let parts = [String(safe.suffix(3000)), hasOtherLines ? otherLines : ""].filter { !$0.isEmpty }
    return parts.isEmpty ? "The log has nothing to show." : parts.joined(separator: "\n")
  }

  static let otherLines = "The log on the Mac has more lines, for example errors of pear or claude."

  private static let limit: UInt64 = 1_000_000

  private static func isEvent(_ line: Data) -> Bool { line.first == UInt8(ascii: "{") }

  private static func publicParts(_ line: Data) -> [String] {
    struct Event: Decodable {
      struct Message: Decodable { var content: [Part] }
      struct Part: Decodable {
        var type: String
        var text: String?
        var name: String?
      }
      var type: String
      var message: Message?
      var result: String?
    }

    guard isEvent(line), let event = try? JSONDecoder().decode(Event.self, from: line) else { return [] }
    switch event.type {
    case "assistant":
      return (event.message?.content ?? []).compactMap { $0.text ?? $0.name.map { "Tool: \($0)" } }
    case "result":
      return [event.result ?? "The run ended with no result."]
    default:
      return []
    }
  }
}
