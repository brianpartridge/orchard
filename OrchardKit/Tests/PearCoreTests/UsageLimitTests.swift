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
}
