import Foundation
import Testing

@testable import PearCore

@Suite struct HistoryTests {
  private let folder: TemporaryFolder
  private let history: RunHistory

  init() throws {
    folder = try TemporaryFolder()
    history = RunHistory(folder: folder.url.appending(path: "history"), timeZone: .gmt)
  }

  /// 2026-12-15 at 12:00 UTC.
  private let noon = Date(timeIntervalSince1970: 1_797_336_000)

  private func entry(_ run: String, endedDaysAgo days: Double) -> HistoryEntry {
    let end = noon.addingTimeInterval(-days * 86_400)
    return HistoryEntry(
      run: run,
      role: .implementer,
      worker: "1",
      ticket: 19,
      pullRequest: nil,
      startedAt: end.addingTimeInterval(-600),
      endedAt: end,
      outcome: .finished,
      model: "claude-opus-4-5",
      stopped: nil,
      cost: nil
    )
  }

  /// Like the tick, with the runs that the files have.
  @discardableResult
  private func append(_ entries: [HistoryEntry], now: Date) throws -> [HistoryEntry] {
    try history.append(entries, known: try history.runs(), now: now)
  }

  @Test func appendsOnly() throws {
    let file = history.folder.appending(path: "2026-12-15.jsonl")
    try append([entry("a", endedDaysAgo: 0)], now: noon)
    let first = try Data(contentsOf: file)

    let added = try append([entry("a", endedDaysAgo: 0), entry("b", endedDaysAgo: 0)], now: noon)
    let second = try Data(contentsOf: file)

    #expect(added.map(\.run) == ["b"])
    #expect(second.starts(with: first))
    #expect(second.split(separator: UInt8(ascii: "\n")).count == 2)
    #expect(
      String(decoding: first, as: UTF8.self) == """
        {"durationSeconds":600,"endedAt":"2026-12-15T12:00:00Z","model":"claude-opus-4-5","outcome":"finished",\
        "role":"implementer","run":"a","startedAt":"2026-12-15T11:50:00Z","ticket":19,"worker":"1"}

        """
    )
  }

  @Test func keepsTheCost() throws {
    var run = entry("a", endedDaysAgo: 0)
    run.cost = RunCost(
      costUSD: 2.5722706,
      turns: 78,
      inputTokens: 29_992,
      outputTokens: 54_530,
      cacheReadInputTokens: 3_571_160,
      cacheCreationInputTokens: 123_580,
      attempts: 2
    )

    try append([run], now: noon)

    let line = try String(contentsOf: history.folder.appending(path: "2026-12-15.jsonl"), encoding: .utf8)
    #expect(
      line.hasPrefix(
        #"{"cost":{"attempts":2,"cacheCreationInputTokens":123580,"cacheReadInputTokens":3571160,"#
          + #""costUSD":2.5722706,"inputTokens":29992,"outputTokens":54530,"turns":78},"#
      )
    )
    #expect(history.lastSevenDays(now: noon) == [run])
  }

  /// A line from before pear kept the cost.
  @Test func readsALineWithoutTheCost() throws {
    let file = history.folder.appending(path: "2026-12-15.jsonl")
    try FileManager.default.createDirectory(at: history.folder, withIntermediateDirectories: true)
    let line = """
      {"durationSeconds":600,"endedAt":"2026-12-15T12:00:00Z","model":"claude-opus-4-5","outcome":"finished",\
      "role":"implementer","run":"a","startedAt":"2026-12-15T11:50:00Z","ticket":19,"worker":"1"}

      """
    try Data(line.utf8).write(to: file)

    #expect(history.lastSevenDays(now: noon) == [entry("a", endedDaysAgo: 0)])
  }

  /// A crash can leave half a line. It stays, and the next line starts on a line of its own.
  @Test func keepsAHalfLine() throws {
    let file = history.folder.appending(path: "2026-12-15.jsonl")
    try FileManager.default.createDirectory(at: history.folder, withIntermediateDirectories: true)
    try Data(#"{"run":"hal"#.utf8).write(to: file)

    try append([entry("a", endedDaysAgo: 0)], now: noon)

    let lines = try Data(contentsOf: file).split(separator: UInt8(ascii: "\n"))
    #expect(lines.first == Data(#"{"run":"hal"#.utf8))
    #expect(lines.count == 2)
    #expect(history.lastSevenDays(now: noon).map(\.run) == ["a"])
  }

  /// A run with no end goes into the file of the day when pear saw it end.
  @Test func knowsARunInAnOlderFile() throws {
    var unknownEnd = entry("a", endedDaysAgo: 0)
    unknownEnd.endedAt = nil
    try append([unknownEnd], now: noon.addingTimeInterval(-86_400))

    #expect(try append([unknownEnd], now: noon).isEmpty)
    #expect(try history.runs() == ["a"])
  }

  @Test func readsTheLastSevenDays() throws {
    try append(
      [
        entry("seven days ago", endedDaysAgo: 7),
        entry("six days ago", endedDaysAgo: 6),
        entry("yesterday", endedDaysAgo: 1),
        entry("this morning", endedDaysAgo: 0.25),
        entry("now", endedDaysAgo: 0),
      ],
      now: noon
    )

    #expect(
      history.lastSevenDays(now: noon).map(\.run) == ["now", "this morning", "yesterday", "six days ago"]
    )
  }
}
