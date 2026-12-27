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

  /// What the supervisor asks `claude` for in one try: the flags of the try over the agent file.
  /// An effort that neither names is the default of the model.
  static func choice(arguments: [String], agent: ModelChoice) -> ModelChoice {
    func flag(_ name: String) -> String? {
      guard let index = arguments.firstIndex(of: name), index + 1 < arguments.endIndex else { return nil }
      return arguments[index + 1]
    }
    return ModelChoice(
      model: flag("--model") ?? agent.model,
      effort: flag("--effort") ?? agent.effort ?? ModelChoice.defaultEffort
    )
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

/// A model and an effort level, as an agent file or the flags of `claude` name them.
struct ModelChoice: Equatable, Sendable {
  /// The effort when neither the agent file nor a flag names one.
  static let defaultEffort = "default"

  /// Such as `opus` or `fable`. Nothing when nobody named one.
  var model: String?
  var effort: String?

  init(model: String?, effort: String?) {
    self.model = model
    self.effort = effort
  }

  /// The keys `model` and `effort` of the front matter of an agent file: the lines between the
  /// first two lines `---`. Nothing for a key that it does not have.
  init(frontMatter text: String) {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespaces) }
    var values: [String: String] = [:]
    if lines.first == "---" {
      for line in lines.dropFirst() {
        if line == "---" { break }
        guard let colon = line.firstIndex(of: ":") else { continue }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if !value.isEmpty { values[String(line[..<colon])] = value }
      }
    }
    self.init(model: values["model"], effort: values["effort"])
  }
}
