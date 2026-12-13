import Foundation
import Testing

@testable import PearCore

@Suite struct ModelPolicyTests {
  @Test func onlyAHighRiskReviewUsesFable() {
    for role in [Role.reviewer, .critic] {
      #expect(ModelPolicy.attempts(for: role, isHighRisk: true) == [["--model", "fable"], []])
      #expect(ModelPolicy.attempts(for: role, isHighRisk: false) == [[]])
    }
    for role in [Role.implementer, .shepherd] {
      #expect(ModelPolicy.attempts(for: role, isHighRisk: true) == [[]])
    }
  }

  @Test(
    arguments: [
      (#"{"type":"result","is_error":true}"#, true),
      (#"{"type":"result","is_error":false}"#, false),
      ("not JSON", false),
      ("", false),
      (
        #"{"type":"assistant","message":{"content":[{"type":"text"},{"type":"tool_use"}]}}"#
          + "\n" + #"{"type":"result","is_error":true}"#, false
      ),
    ]
  )
  func aRefusalIsAnErrorBeforeAnyToolUse(output: String, isRefusal: Bool) {
    #expect(ModelPolicy.isRefusal(output: Data(output.utf8)) == isRefusal)
  }
}
