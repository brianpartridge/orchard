import Foundation

/// A review that Copilot posted on a PR.
public struct CopilotReview: Equatable, Sendable {
  /// The commit that it reviewed.
  public var sha: String
  public var submittedAt: Date
  /// False when Copilot said that it could not review. Such a review does not count.
  public var didReview: Bool

  public init(sha: String, submittedAt: Date, didReview: Bool = true) {
    self.sha = sha
    self.submittedAt = submittedAt
    self.didReview = didReview
  }
}

extension CopilotReview {
  /// Every review of Copilot on a PR, from all pages.
  /// - Parameter token: Without one, `gh` uses the account that it is signed in with.
  static func read(
    pullRequest number: Int,
    config: PearConfig,
    runner: CommandRunner,
    token: String?
  ) async throws -> [CopilotReview] {
    let result = try await runner.run(
      Command(
        "gh",
        [
          "api", "--paginate", "--slurp",
          "repos/\(config.owner)/\(config.repo)/pulls/\(number)/reviews?per_page=100",
        ],
        environment: token.map { ["GH_TOKEN": $0] } ?? [:]
      )
    )
    guard result.exitCode == 0 else { throw GitHubError(exitCode: result.exitCode, message: result.message) }
    return try reviews(inPages: result.output, config: config)
  }

  /// Copilot's reviews in the pages of `GET /repos/{owner}/{repo}/pulls/{number}/reviews`.
  ///
  /// A review counts only when GitHub says that Copilot code review made it, and its author is
  /// the bot of Copilot. GitHub says that the bot as author alone does not prove it.
  static func reviews(inPages data: Data, config: PearConfig) throws -> [CopilotReview] {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let pages = try decoder.decode([[RESTReview]].self, from: data)
    return pages.joined().compactMap { (review: RESTReview) -> CopilotReview? in
      guard review.isCopilotCodeReview == true, let user = review.user, user.type == "Bot",
        user.login == config.copilotLogin, let sha = review.commitID, let submittedAt = review.submittedAt
      else { return nil }
      return CopilotReview(sha: sha, submittedAt: submittedAt, didReview: didReview(review.body ?? ""))
    }
  }

  /// Every review of Copilot starts with an overview, and one that could not run says so.
  /// A text that pear does not know counts as no review, so the critic takes over after the wait.
  ///
  /// The words of a refusal count only on a line that starts with "Copilot", before the first
  /// `<details>`. The overview can say the same words about the code, and its folded parts retell
  /// the PR. The words are broad, so a refusal in other words does not let a commit pass that
  /// nobody reviewed. Copilot writes typographic apostrophes, so they count as straight ones.
  static func didReview(_ body: String) -> Bool {
    let refusals = [
      "unable to review", "not able to review", "wasn't able to review", "couldn't review",
      "could not review", "cannot review", "can't review", "encountered an error",
    ]
    let lowercased = body.lowercased()
      .replacingOccurrences(of: "\u{2019}", with: "'")
      .replacingOccurrences(of: "\u{2018}", with: "'")
    let summary = lowercased.range(of: "<details").map { lowercased[..<$0.lowerBound] } ?? lowercased[...]
    let refuses = summary.split(whereSeparator: \.isNewline).contains { line in
      let text = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t#*->_"))
      return text.hasPrefix("copilot") && refusals.contains { text.contains($0) }
    }
    return lowercased.contains("<!-- ccr-overview-") && !refuses
  }
}

private struct RESTReview: Decodable {
  struct User: Decodable {
    var login: String
    var type: String
  }

  var user: User?
  var body: String?
  var commitID: String?
  var submittedAt: Date?
  var isCopilotCodeReview: Bool?

  private enum CodingKeys: String, CodingKey {
    case user, body
    case commitID = "commit_id"
    case submittedAt = "submitted_at"
    case isCopilotCodeReview = "is_copilot_code_review"
  }
}

/// What pear asked of Copilot for one commit of a PR, from `state/pr-reviews.jsonl`.
public struct CopilotRequest: Equatable, Sendable {
  public var pullRequest: Int
  public var sha: String
  /// The first try. The wait for the review starts here.
  public var requestedAt: Date
  /// GitHub took a request: a review is on its way.
  public var isAccepted = false
  /// Why GitHub refused the request. Then the critic reviews the commit.
  public var refusal: String?
  /// pear said on the PR why the critic reviews the commit.
  public var isExplained = false

  public init(
    pullRequest: Int,
    sha: String,
    requestedAt: Date,
    isAccepted: Bool = false,
    refusal: String? = nil,
    isExplained: Bool = false
  ) {
    self.pullRequest = pullRequest
    self.sha = sha
    self.requestedAt = requestedAt
    self.isAccepted = isAccepted
    self.refusal = refusal
    self.isExplained = isExplained
  }
}

/// One line of `state/pr-reviews.jsonl`. pear only adds lines.
struct CopilotRequestEvent: Codable, Equatable, Sendable {
  enum Kind: String, Codable, Sendable {
    /// pear is about to send a request. It writes this first.
    case sent
    /// GitHub answered 201 or 409.
    case accepted
    /// GitHub answered 403 or 422.
    case refused
    /// pear commented on the PR that the critic reviews the commit.
    case explained
  }

  var pullRequest: Int
  var sha: String
  var at: Date
  var event: Kind
  /// Why GitHub refused, for `refused`.
  var reason: String?
}

/// The file of the requests to Copilot. No worker can write it, because it is in `state`.
struct CopilotRequestStore: Sendable {
  var file: URL

  func add(_ event: CopilotRequestEvent) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    var line = try RunHistory.encoder.encode(event)
    line.append(UInt8(ascii: "\n"))
    try appendLines(line, to: file)
  }

  /// One request for each commit. A line that pear cannot read is left out.
  func requests() throws -> [CopilotRequest] {
    guard FileManager.default.fileExists(atPath: file.path) else { return [] }
    let events = try Data(contentsOf: file).split(separator: UInt8(ascii: "\n")).compactMap {
      try? RunHistory.decoder.decode(CopilotRequestEvent.self, from: $0)
    }
    var requests: [CopilotRequest] = []
    for event in events {
      let index: Int
      if let found = requests.firstIndex(where: { $0.pullRequest == event.pullRequest && $0.sha == event.sha }
      ) {
        index = found
      } else {
        requests.append(CopilotRequest(pullRequest: event.pullRequest, sha: event.sha, requestedAt: event.at))
        index = requests.endIndex - 1
      }
      switch event.event {
      case .sent: break
      case .accepted: requests[index].isAccepted = true
      case .refused: requests[index].refusal = event.reason ?? "GitHub refused the request"
      case .explained: requests[index].isExplained = true
      }
    }
    return requests
  }
}
