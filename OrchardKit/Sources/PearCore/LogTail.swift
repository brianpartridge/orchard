import Foundation

/// The end of a worker's log, for a public comment and for the status page.
///
/// A log has the content of files and the output of commands. Those can be private, so
/// only these parts get out: what the worker said, the names of its tools and the result.
/// The lines that are not events stay on the Mac. pear and `claude` write those when a start
/// fails, and they can have the error output of any command.
enum LogTail {
  static let noLog = "The run has no log."

  static func text(of log: URL, home: URL) -> String {
    guard let lines = lines(of: log) else { return noLog }
    return text(of: lines, home: home)
  }

  static func text(of lines: [Data], home: URL) -> String {
    let safe =
      readableLines(of: lines, home: home)
      // The comment puts the text between two such lines.
      .map { $0.replacing(/~{3,}/, with: "") }
      .filter { !$0.isEmpty }
      .suffix(20)
      .joined(separator: "\n")
    let hasOtherLines = lines.contains { !isEvent($0) }
    let parts = [String(safe.suffix(3000)), hasOtherLines ? otherLines : ""].filter { !$0.isEmpty }
    return parts.isEmpty ? "The log has nothing to show." : parts.joined(separator: "\n")
  }

  /// The text of `www/runs/<run>.txt`: the last readable lines, and a note when the log on
  /// the Mac has more.
  static func page(of lines: [Data], home: URL) -> String {
    var page = Array(readableLines(of: lines, home: home).suffix(pageLines))
    if lines.contains(where: { !isEvent($0) }) { page.append(otherLines) }
    return page.joined(separator: "\n") + "\n"
  }

  static let otherLines = "The log on the Mac has more lines, for example errors of pear or claude."

  /// How many lines the status page shows of each running log.
  static let pageLines = 200

  /// The lines at the end of a log, or nothing when there is no log.
  static func lines(of log: URL) -> [Data]? {
    guard let file = try? FileHandle(forReadingFrom: log) else { return nil }
    defer { try? file.close() }
    let size = (try? file.seekToEnd()) ?? 0
    let start = size > Self.limit ? size - Self.limit : 0
    try? file.seek(toOffset: start)
    var lines = ((try? file.readToEnd()) ?? Data()).split(separator: UInt8(ascii: "\n"))
    // The first line can be the end of an event, and that does not look like one.
    if start > 0, !lines.isEmpty { lines.removeFirst() }
    return lines
  }

  /// What the worker said, one line for each line of its text, with no private parts.
  static func readableLines(of lines: [Data], home: URL) -> [String] {
    Redaction.clean(lines.flatMap(Self.publicParts).joined(separator: "\n"), home: home)
      .split(separator: "\n")
      .map(String.init)
  }

  /// The model of the last start of `claude` in a log. A log has a second start when Fable
  /// refused the first one.
  static func model(in log: URL) -> String? {
    struct Start: Decodable {
      var type: String
      var subtype: String?
      var model: String?
    }

    // The start is at the top, and the second one can be anywhere, so this reads the whole log.
    guard let data = try? Data(contentsOf: log, options: .alwaysMapped) else { return nil }
    let marker = Data("init".utf8)
    var model: String?
    for line in data.split(separator: UInt8(ascii: "\n")) where isEvent(line) && line.range(of: marker) != nil
    {
      guard let start = try? JSONDecoder().decode(Start.self, from: line),
        start.type == "system", start.subtype == "init", let name = start.model
      else { continue }
      model = name
    }
    return model
  }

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
