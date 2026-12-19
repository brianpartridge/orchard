import Foundation

/// Which model does a run. The table is in `docs/pear/README.md`, under "Models and effort".
enum ModelPolicy {
  /// The arguments for `claude` for each try. A later one is for when Fable refuses
  /// the run. No arguments mean the model and effort in the agent file.
  static func attempts(for role: Role, isHighRisk: Bool) -> [[String]] {
    switch role {
    case .critic: isHighRisk ? [["--model", "fable"], []] : [[]]
    // The agent files ask for Fable.
    case .shaper, .planner: [[], ["--model", "opus", "--effort", "xhigh"]]
    case .implementer, .reviewer, .shepherd, .designer: [[]]
    }
  }

  /// A refusal is an error result before any tool use. Then no work is lost.
  static func isRefusal(output: Data) -> Bool {
    struct Event: Decodable {
      var type: String
      var isError: Bool?
    }
    struct Reply: Decodable {
      struct Message: Decodable { var content: [Part] }
      struct Part: Decodable { var type: String }
      var message: Message
    }

    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    var isError = false
    for line in output.split(separator: UInt8(ascii: "\n")) {
      guard let event = try? decoder.decode(Event.self, from: line) else { continue }
      if event.type == "assistant", let reply = try? decoder.decode(Reply.self, from: line),
        reply.message.content.contains(where: { $0.type.hasSuffix("tool_use") })
      {
        return false
      }
      if event.type == "result" { isError = event.isError ?? false }
    }
    return isError
  }
}
