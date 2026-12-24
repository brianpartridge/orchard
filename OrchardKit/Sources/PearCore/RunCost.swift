import Foundation

/// What a run used, as Claude Code reports it in the `result` events of
/// `claude --output-format stream-json`. The numbers count every model of the run, also the
/// agents that the worker started, such as the reviewer.
public struct RunCost: Codable, Equatable, Sendable {
  /// `total_cost_usd`: an estimate at list prices. On a subscription it is not a bill; the token
  /// counts are the facts.
  public var costUSD: Double
  /// `num_turns`.
  public var turns: Int
  /// The sums of `inputTokens`, `outputTokens`, `cacheReadInputTokens` and
  /// `cacheCreationInputTokens` of each model in `modelUsage`.
  public var inputTokens: Int
  public var outputTokens: Int
  public var cacheReadInputTokens: Int
  public var cacheCreationInputTokens: Int
  /// The runs of `claude` that these numbers add up: two when Opus took over after a refusal.
  public var attempts: Int

  public init(
    costUSD: Double,
    turns: Int,
    inputTokens: Int,
    outputTokens: Int,
    cacheReadInputTokens: Int,
    cacheCreationInputTokens: Int,
    attempts: Int
  ) {
    self.costUSD = costUSD
    self.turns = turns
    self.inputTokens = inputTokens
    self.outputTokens = outputTokens
    self.cacheReadInputTokens = cacheReadInputTokens
    self.cacheCreationInputTokens = cacheCreationInputTokens
    self.attempts = attempts
  }

  /// The numbers of one run of `claude`. Nothing when its output has no `result` event with a
  /// cost, as when pear stopped it.
  ///
  /// `claude` ends a turn with a `result` event, and goes on when an agent in the background
  /// ends. The cost and `modelUsage` of each event count from the start, and `num_turns` counts
  /// only since the event before.
  static func read(output: Data) -> RunCost? {
    let decoder = JSONDecoder()
    // A line with no brace is no event, as for the usage limit.
    let results = output.split(separator: UInt8(ascii: "\n"))
      .filter { $0.contains(UInt8(ascii: "{")) }
      .compactMap { try? decoder.decode(ResultEvent.self, from: $0) }
      .filter { $0.type == "result" }
    guard let last = results.last, let cost = last.totalCostUSD else { return nil }
    let models = last.modelUsage.map { Array($0.values) } ?? []
    return RunCost(
      costUSD: cost,
      turns: results.reduce(0) { $0 + ($1.numTurns ?? 0) },
      inputTokens: models.reduce(0) { $0 + ($1.inputTokens ?? 0) },
      outputTokens: models.reduce(0) { $0 + ($1.outputTokens ?? 0) },
      cacheReadInputTokens: models.reduce(0) { $0 + ($1.cacheReadInputTokens ?? 0) },
      cacheCreationInputTokens: models.reduce(0) { $0 + ($1.cacheCreationInputTokens ?? 0) },
      attempts: 1
    )
  }

  /// The numbers of both, or of the one that is there.
  static func sum(_ first: RunCost?, _ second: RunCost?) -> RunCost? {
    guard let first, let second else { return first ?? second }
    return RunCost(
      costUSD: first.costUSD + second.costUSD,
      turns: first.turns + second.turns,
      inputTokens: first.inputTokens + second.inputTokens,
      outputTokens: first.outputTokens + second.outputTokens,
      cacheReadInputTokens: first.cacheReadInputTokens + second.cacheReadInputTokens,
      cacheCreationInputTokens: first.cacheCreationInputTokens + second.cacheCreationInputTokens,
      attempts: first.attempts + second.attempts
    )
  }
}

/// A `result` event, with only what the cost needs.
private struct ResultEvent: Decodable {
  struct ModelUsage: Decodable {
    var inputTokens: Int?
    var outputTokens: Int?
    var cacheReadInputTokens: Int?
    var cacheCreationInputTokens: Int?
  }

  var type: String
  var totalCostUSD: Double?
  var numTurns: Int?
  var modelUsage: [String: ModelUsage]?

  private enum CodingKeys: String, CodingKey {
    case type, modelUsage
    case totalCostUSD = "total_cost_usd"
    case numTurns = "num_turns"
  }
}
