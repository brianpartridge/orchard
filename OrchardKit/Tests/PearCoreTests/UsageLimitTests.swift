import Foundation
import Testing

@testable import PearCore

@Suite struct UsageLimitTests {
  private func event(_ status: String, _ rest: String = "") -> String {
    #"{"type":"rate_limit_event","rate_limit_info":{"status":"\#(status)","resetsAt":1200\#(rest)}}"#
  }

  private func end(_ lines: String...) -> Date? {
    UsageLimit.end(output: Data(lines.joined(separator: "\n").utf8))
  }

  private let window = #","rateLimitType":"five_hour""#

  @Test func readsTheEndOfTheLimit() {
    let result = #"{"type":"result","is_error":true}"#

    #expect(end(event("allowed_warning", window), event("rejected", window), result) == minute(20))
  }

  @Test func aWarningIsNotALimit() {
    #expect(end(event("allowed_warning", window)) == nil)
    #expect(end(event("rejected", window), event("allowed", window)) == nil)
    #expect(end("not JSON") == nil)
  }

  @Test func aRefusalOfOneModelIsNotALimit() {
    #expect(end(event("rejected", #","errorCode":"credits_required""#)) == nil)
  }

  @Test func readsTheNewestUseOfEachWindow() {
    let windows =
      #"{"five_hour":{"utilization":0.37,"resetsAt":1200,"status":"allowed"},"#
      + #""seven_day":{"utilization":0.91,"resetsAt":2400,"status":"allowed"}}"#
    let older = event("allowed", #","unifiedWindows":{"five_hour":{"utilization":0.2,"resetsAt":1200}}"#)
    let newer = event("allowed", #","unifiedWindows":"# + windows)

    #expect(
      UsageLimit.windows(output: Data([older, newer, event("allowed")].joined(separator: "\n").utf8))
        == [
          UsageWindow(name: "five_hour", utilization: 0.37, resetsAt: minute(20)),
          UsageWindow(name: "seven_day", utilization: 0.91, resetsAt: minute(40)),
        ]
    )
  }

  @Test func noEventTellsNoUse() {
    #expect(UsageLimit.windows(output: Data(event("allowed").utf8)) == nil)
    #expect(UsageLimit.windows(output: Data("not JSON".utf8)) == nil)
  }
}
