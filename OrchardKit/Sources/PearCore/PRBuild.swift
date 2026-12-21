import Foundation

/// One build that TestFlight made from a build run of Xcode Cloud.
public struct TestFlightBuild: Equatable, Sendable {
  /// What App Store Connect says about the processing of a build.
  public enum ProcessingState: Equatable, Sendable {
    case processing
    case valid
    case failed
    case invalid
    /// A state that pear does not know. It counts as not processed yet.
    case other(String)

    init(_ value: String) {
      switch value {
      case "PROCESSING": self = .processing
      case "VALID": self = .valid
      case "FAILED": self = .failed
      case "INVALID": self = .invalid
      default: self = .other(value)
      }
    }

    /// TestFlight is done with the build, with or without success.
    var isFinal: Bool { [.valid, .failed, .invalid].contains(self) }
  }

  /// The build number, from `CI_BUILD_NUMBER`.
  public var version: String
  public var processingState: ProcessingState

  public init(version: String, processingState: ProcessingState) {
    self.version = version
    self.processingState = processingState
  }
}

/// What pear did to build one commit of a PR, from `state/pr-builds.jsonl`.
public struct PRBuild: Equatable, Sendable {
  public var pullRequest: Int
  /// The head commit of the PR when pear asked for the build.
  public var sha: String
  /// pear wrote this down before it asked Xcode Cloud.
  public var requestedAt: Date
  /// The id of the build run that Xcode Cloud started.
  public var run: String?
  /// The commit that `run` built. Xcode Cloud builds the head that it knows for the PR, which can
  /// differ from `sha` after a push. From the record of the comment, or else read by the tick
  /// while the build has no comment. Nothing when nobody read it yet.
  public var builtSHA: String?
  /// The tick could not read `builtSHA` from Xcode Cloud. Then the run may have built any commit,
  /// so pear neither comments on it nor starts another build for its PR, until it can read it.
  public var builtSHAIsUnread = false
  /// Why the start failed.
  public var failure: String?
  /// pear commented the result on the PR.
  public var isCommented = false
  /// The builds of `run`. A tick reads them only for a run that it did not comment on.
  /// Nothing when the tick did not read them, or could not.
  public var testFlightBuilds: [TestFlightBuild]?

  public init(
    pullRequest: Int,
    sha: String,
    requestedAt: Date,
    run: String? = nil,
    builtSHA: String? = nil,
    builtSHAIsUnread: Bool = false,
    failure: String? = nil,
    isCommented: Bool = false,
    testFlightBuilds: [TestFlightBuild]? = nil
  ) {
    self.pullRequest = pullRequest
    self.sha = sha
    self.requestedAt = requestedAt
    self.run = run
    self.builtSHA = builtSHA
    self.builtSHAIsUnread = builtSHAIsUnread
    self.failure = failure
    self.isCommented = isCommented
    self.testFlightBuilds = testFlightBuilds
  }

  /// pear asked for a build of this commit, or Xcode Cloud built it.
  func covers(_ commit: String) -> Bool { sha == commit || builtSHA == commit }

  /// A request with no answer means that pear stopped while it waited for Xcode Cloud. Then
  /// nobody knows if the build started, so pear does not try again.
  var startFailure: String? {
    guard run == nil else { return nil }
    return failure ?? "pear stopped before Xcode Cloud answered, so pear does not know if the build started"
  }
}

/// One line of `state/pr-builds.jsonl`. pear only adds lines.
struct PRBuildEvent: Codable, Equatable, Sendable {
  enum Kind: String, Codable, Sendable {
    /// pear is about to ask Xcode Cloud for a build. It writes this first.
    case requested
    /// Xcode Cloud started the build run `run`.
    case started
    /// Xcode Cloud did not start a build, for `reason`.
    case failed
    /// pear commented the result on the PR.
    case commented
  }

  var pullRequest: Int
  var sha: String
  var at: Date
  var event: Kind
  /// The id of the build run, for `started`.
  var run: String?
  /// The commit that the build run built, for `commented`, when pear knew it.
  var builtSHA: String?
  /// Why the start failed, for `failed`.
  var reason: String?

  /// Writes the request, starts the build, then writes its answer. The request is on the record
  /// before the start, so a commit never gets a second build, also when pear stops before Xcode
  /// Cloud answers. Only a failure of `start` is a failed start: when the answer of a started build
  /// cannot be written, the request stays without one.
  static func recordStart(
    pullRequest: Int,
    sha: String,
    now: () -> Date,
    add: (PRBuildEvent) throws -> Void,
    start: () async throws -> String
  ) async throws {
    try add(PRBuildEvent(pullRequest: pullRequest, sha: sha, at: now(), event: .requested))
    let run: String
    do {
      run = try await start()
    } catch {
      try add(PRBuildEvent(pullRequest: pullRequest, sha: sha, at: now(), event: .failed, reason: "\(error)"))
      throw error
    }
    try add(PRBuildEvent(pullRequest: pullRequest, sha: sha, at: now(), event: .started, run: run))
  }
}

/// The file of the builds that pear started. No worker can write it, because it is in `state`.
struct PRBuildStore: Sendable {
  var file: URL

  func add(_ event: PRBuildEvent) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    var line = try RunHistory.encoder.encode(event)
    line.append(UInt8(ascii: "\n"))
    try appendLines(line, to: file)
  }

  /// One build for each commit, oldest first. A line that pear cannot read is left out.
  func builds() throws -> [PRBuild] {
    guard FileManager.default.fileExists(atPath: file.path) else { return [] }
    let events = try Data(contentsOf: file).split(separator: UInt8(ascii: "\n")).compactMap {
      try? RunHistory.decoder.decode(PRBuildEvent.self, from: $0)
    }
    var builds: [PRBuild] = []
    for event in events {
      let index: Int
      if let found = builds.firstIndex(where: { $0.pullRequest == event.pullRequest && $0.sha == event.sha })
      {
        index = found
      } else {
        builds.append(PRBuild(pullRequest: event.pullRequest, sha: event.sha, requestedAt: event.at))
        index = builds.endIndex - 1
      }
      switch event.event {
      case .requested: break
      case .started: builds[index].run = event.run
      case .failed: builds[index].failure = event.reason ?? "Xcode Cloud did not start the build"
      case .commented:
        builds[index].isCommented = true
        builds[index].builtSHA = event.builtSHA
      }
    }
    return builds
  }
}
