import Foundation
import Testing

@testable import PearCore

/// Brian's `testflight` label starts PR Build once for each head commit, and pear comments the
/// build number on the PR once.
@Suite struct PRBuildTests {
  private func labelled(
    by actor: String? = "brianpartridge",
    _ change: (inout PullRequest) -> Void = { _ in }
  ) -> PullRequest {
    pullRequest {
      $0.labels = ["testflight"]
      $0.labelEvents = [added(by: actor, at: minute(2))]
      change(&$0)
    }
  }

  private func added(by actor: String?, at date: Date) -> PullRequest.LabelEvent {
    PullRequest.LabelEvent(kind: .added, label: "testflight", actor: actor, createdAt: date)
  }

  private func plan(
    _ pullRequest: PullRequest,
    builds: [PRBuild] = [],
    settings: PearSettings = .withoutWorkLimits
  ) -> [Action] {
    Dispatcher.plan(
      snapshot: Snapshot(tickets: [], pullRequests: [pullRequest], truncated: []),
      runs: [],
      prBuilds: builds,
      now: minute(10),
      settings: settings
    )
  }

  /// pear started a build of `aaa` of PR 100 at minute 3, and Xcode Cloud built `aaa`.
  private func build(_ change: (inout PRBuild) -> Void = { _ in }) -> PRBuild {
    var build = PRBuild(pullRequest: 100, sha: "aaa", requestedAt: minute(3), run: "run-1", builtSHA: "aaa")
    change(&build)
    return build
  }

  private let start = Action.startPRBuild(pullRequest: 100, sha: "aaa")

  /// The comment on PR 100 about the build that pear asked for `aaa`.
  private func comment(_ text: String, builtSHA: String? = "aaa") -> Action {
    .commentOnPRBuild(text, pullRequest: 100, sha: "aaa", builtSHA: builtSHA)
  }

  @Test func onlyBriansLabelCounts() {
    #expect(plan(labelled()) == [start])
    #expect(plan(labelled(by: "pear-robot")) == [])
    #expect(plan(labelled(by: "someone")) == [])
    #expect(plan(labelled(by: nil)) == [])
  }

  /// The label counts only when Brian added it the last time that someone did.
  @Test func aNewerLabelFromAnotherAccountDoesNotCount() {
    let readded = labelled {
      $0.labelEvents = [
        added(by: "brianpartridge", at: minute(1)),
        PullRequest.LabelEvent(kind: .removed, label: "testflight", actor: "someone", createdAt: minute(2)),
        added(by: "someone", at: minute(3)),
      ]
    }

    #expect(plan(readded) == [])
  }

  @Test func oneBuildPerCommit() {
    #expect(plan(labelled(), builds: [build()]) == [])
    #expect(
      plan(labelled { $0.headSHA = "bbb" }, builds: [build()]) == [
        .startPRBuild(pullRequest: 100, sha: "bbb")
      ]
    )
  }

  /// Nobody knows if Xcode Cloud started a build, so pear does not try the commit again.
  @Test func aFailedStartIsNotTriedAgain() {
    let failed = build {
      $0.run = nil
      $0.builtSHA = nil
      $0.failure = "asc failed with code 1: no"
    }
    let unanswered = build {
      $0.run = nil
      $0.builtSHA = nil
    }

    #expect(plan(labelled(), builds: [failed]).filter { $0 == start } == [])
    #expect(plan(labelled(), builds: [unanswered]).filter { $0 == start } == [])
  }

  @Test func removingTheLabelStopsBuilds() {
    let removed = labelled {
      $0.headSHA = "bbb"
      $0.labels = []
      $0.labelEvents.append(
        PullRequest.LabelEvent(
          kind: .removed,
          label: "testflight",
          actor: "brianpartridge",
          createdAt: minute(5)
        )
      )
    }

    #expect(plan(removed, builds: [build()]) == [])
  }

  @Test func commentsTheBuildNumberOnce() {
    let processed = build {
      $0.testFlightBuilds = [
        TestFlightBuild(version: "42", processingState: .valid),
        TestFlightBuild(version: "42", processingState: .valid),
      ]
    }
    let commented = build {
      $0.testFlightBuilds = processed.testFlightBuilds
      $0.isCommented = true
    }

    #expect(
      plan(labelled(), builds: [processed]) == [comment("TestFlight processed build 42 of commit aaa.")]
    )
    #expect(plan(labelled(), builds: [commented]) == [])
  }

  /// The comment comes once TestFlight is done with every build of the run.
  @Test func waitsWhileTestFlightProcesses() {
    let processing = build {
      $0.testFlightBuilds = [
        TestFlightBuild(version: "42", processingState: .valid),
        TestFlightBuild(version: "42", processingState: .processing),
      ]
    }
    let archiving = build { $0.testFlightBuilds = [] }
    let unread = build { $0.testFlightBuilds = nil }
    let unknown = build {
      $0.testFlightBuilds = [TestFlightBuild(version: "42", processingState: .other("NEW"))]
    }

    #expect(plan(labelled(), builds: [processing]) == [])
    #expect(plan(labelled(), builds: [archiving]) == [])
    #expect(plan(labelled(), builds: [unread]) == [])
    #expect(plan(labelled(), builds: [unknown]) == [])
  }

  /// The comment names only the builds that TestFlight processed.
  @Test func namesEachProcessedNumber() {
    let two = build {
      $0.testFlightBuilds = [
        TestFlightBuild(version: "42", processingState: .valid),
        TestFlightBuild(version: "43", processingState: .valid),
        TestFlightBuild(version: "44", processingState: .invalid),
      ]
    }

    #expect(
      plan(labelled(), builds: [two]) == [comment("TestFlight processed builds 42 and 43 of commit aaa.")]
    )
  }

  @Test func saysWhenTestFlightCouldNotProcessTheBuild() {
    let invalid = build {
      $0.testFlightBuilds = [
        TestFlightBuild(version: "42", processingState: .invalid),
        TestFlightBuild(version: "42", processingState: .failed),
      ]
    }

    #expect(
      plan(labelled(), builds: [invalid]) == [comment("TestFlight could not process build 42 of commit aaa.")]
    )
  }

  /// The reason stays in `tick.log`, because the PR is public.
  @Test func saysOnceThatABuildDidNotStart() {
    let failed = build {
      $0.run = nil
      $0.builtSHA = nil
      $0.failure = "asc failed with code 1: secret details"
    }
    let text =
      "Xcode Cloud did not start PR Build for commit aaa, or pear does not know if it did. "
      + "pear does not try this commit again: push a new commit, or start the build in App Store Connect. "
      + "The reason is in `tick.log`."

    #expect(plan(labelled(), builds: [failed]) == [comment(text, builtSHA: nil)])
    #expect(
      plan(
        labelled(),
        builds: [
          build {
            $0 = failed; $0.isCommented = true
          }
        ]
      ) == []
    )
  }

  /// The build of an older commit still gets its comment after a push and after the label is gone.
  @Test func commentsOnTheBuildOfAnOlderCommit() {
    let processed = build { $0.testFlightBuilds = [TestFlightBuild(version: "42", processingState: .valid)] }
    let pushed = labelled {
      $0.headSHA = "bbb"
      $0.labels = []
    }

    #expect(plan(pushed, builds: [processed]) == [comment("TestFlight processed build 42 of commit aaa.")])
  }

  /// Xcode Cloud built `bbb`, the head that it knew, when pear asked for `aaa`. The comment names
  /// `bbb`, and `bbb` gets no second build.
  @Test func countsTheCommitThatXcodeCloudBuilt() {
    let newer = build {
      $0.builtSHA = "bbb"
      $0.testFlightBuilds = [TestFlightBuild(version: "42", processingState: .valid)]
    }
    let commented = build {
      $0.builtSHA = "bbb"
      $0.isCommented = true
    }
    let text =
      "TestFlight processed build 42 of commit bbb. "
      + "pear asked for commit aaa, but Xcode Cloud built the head of the PR that it knew."

    #expect(plan(labelled { $0.headSHA = "bbb" }, builds: [newer]) == [comment(text, builtSHA: "bbb")])
    #expect(plan(labelled { $0.headSHA = "bbb" }, builds: [commented]) == [])
  }

  /// Without the commit of the run, the comment names the run, not a commit it may not contain.
  @Test func namesTheRunWhenTheCommitIsUnknown() {
    let unknown = build {
      $0.builtSHA = nil
      $0.testFlightBuilds = [TestFlightBuild(version: "42", processingState: .valid)]
    }

    #expect(
      plan(labelled(), builds: [unknown]) == [
        comment("TestFlight processed build 42 of PR Build run run-1.", builtSHA: nil)
      ]
    )
  }

  /// The tick could not read which commit run 1 built, so it may have built the head `bbb`. The
  /// PR waits for the next tick: no comment and no new build.
  @Test func anUnreadCommitHoldsBackThePullRequest() {
    let unread = build {
      $0.builtSHA = nil
      $0.builtSHAIsUnread = true
      $0.testFlightBuilds = [TestFlightBuild(version: "42", processingState: .valid)]
    }
    let commented = build {
      $0.builtSHA = nil
      $0.builtSHAIsUnread = true
      $0.isCommented = true
    }

    #expect(plan(labelled { $0.headSHA = "bbb" }, builds: [unread]) == [])
    #expect(
      plan(labelled { $0.headSHA = "bbb" }, builds: [commented]) == [
        .startPRBuild(pullRequest: 100, sha: "bbb")
      ]
    )
  }

  @Test func pauseStartsNoBuild() {
    var paused = PearSettings.withoutWorkLimits
    paused.mode = .pause

    #expect(plan(labelled(), settings: paused) == [])
  }

  // MARK: The record

  @Test func recordsEachStepOfABuild() throws {
    let home = try TemporaryFolder()
    let store = PRBuildStore(file: home.url.appending(path: "state/pr-builds.jsonl"))

    try store.add(PRBuildEvent(pullRequest: 100, sha: "aaa", at: minute(1), event: .requested))
    try store.add(PRBuildEvent(pullRequest: 100, sha: "bbb", at: minute(2), event: .requested))
    try store.add(PRBuildEvent(pullRequest: 100, sha: "aaa", at: minute(3), event: .started, run: "run-1"))
    try store.add(PRBuildEvent(pullRequest: 100, sha: "bbb", at: minute(3), event: .failed, reason: "no"))
    try store.add(
      PRBuildEvent(pullRequest: 100, sha: "aaa", at: minute(4), event: .commented, builtSHA: "ccc")
    )
    try store.add(PRBuildEvent(pullRequest: 100, sha: "bbb", at: minute(5), event: .commented))

    #expect(
      try store.builds() == [
        PRBuild(
          pullRequest: 100,
          sha: "aaa",
          requestedAt: minute(1),
          run: "run-1",
          builtSHA: "ccc",
          isCommented: true
        ),
        PRBuild(pullRequest: 100, sha: "bbb", requestedAt: minute(2), failure: "no", isCommented: true),
      ]
    )
  }

  /// Xcode Cloud started the build, so a failed write of the answer is not a failed start: the
  /// request stays without an answer, and nobody records the disk error as the reason.
  @Test func aFailedWriteAfterTheStartIsNoFailedStart() async throws {
    var events: [PRBuildEvent] = []
    var thrown: (any Error)?
    do {
      try await PRBuildEvent.recordStart(
        pullRequest: 100,
        sha: "aaa",
        now: { minute(1) },
        add: { event in
          if event.event == .started { throw DiskFull() }
          events.append(event)
        },
        start: { "run-1" }
      )
    } catch {
      thrown = error
    }

    #expect(thrown is DiskFull)
    #expect(events.map(\.event) == [.requested])
  }

  private struct DiskFull: Error {}

  @Test func aFailedStartIsRecordedWithItsReason() async throws {
    var events: [PRBuildEvent] = []
    var thrown: (any Error)?
    do {
      try await PRBuildEvent.recordStart(
        pullRequest: 100,
        sha: "aaa",
        now: { minute(1) },
        add: { events.append($0) },
        start: { throw XcodeCloudError(description: "no") }
      )
    } catch {
      thrown = error
    }

    #expect(thrown is XcodeCloudError)
    #expect(events.map(\.event) == [.requested, .failed])
    #expect(events.last?.reason == "no")
  }

  // MARK: The output of asc

  /// Recorded from `asc xcode-cloud scm repositories pull-requests` on issue 23.
  @Test func findsXcodeCloudsIDOfAPullRequest() throws {
    let output = try fixture("scm-pull-requests")

    #expect(try XcodeCloud.pullRequestID(number: 144, in: output) == "4c3b93d1-142d-4e37-8056-40a0a1e897f6")
    #expect(try XcodeCloud.pullRequestID(number: 145, in: output) == nil)
  }

  /// Written by hand, with the shape of `XcodeCloudRunResult` in the source of asc 7.12, because
  /// workers cannot start a build. Replace it with real output after the first PR Build.
  @Test func readsTheIDOfTheBuildRun() throws {
    #expect(try XcodeCloud.buildRunID(in: fixture("run")) == "9e1a7c55-2222-4b6c-8d9e-000000000042")
    #expect(throws: XcodeCloudError.self) { try XcodeCloud.buildRunID(in: Data(#"{"buildRunId": ""}"#.utf8)) }
  }

  /// Written by hand, with the shape of the API's JSON of `GET /v1/ciBuildRuns/{id}/builds`, which
  /// asc prints as it is. Replace it with real output after the first PR Build.
  @Test func readsTheBuildsOfARun() throws {
    #expect(
      try XcodeCloud.builds(in: fixture("build-run-builds")) == [
        TestFlightBuild(version: "42", processingState: .valid),
        TestFlightBuild(version: "42", processingState: .processing),
      ]
    )
  }

  /// Written by hand, with the shape of the API's JSON of `GET /v1/ciBuildRuns/{id}`, which asc
  /// prints as it is. Replace it with real output after the first PR Build.
  @Test func readsTheCommitOfARun() throws {
    #expect(
      try XcodeCloud.builtSHA(in: fixture("build-run")) == "e51bc14036c9f7386520160a6317f1a755e70029"
    )
    #expect(try XcodeCloud.builtSHA(in: Data(#"{"data": {"id": "r", "attributes": {}}}"#.utf8)) == nil)
    #expect(try XcodeCloud.builtSHA(in: Data("{}".utf8)) == nil)
    #expect(throws: DecodingError.self) { try XcodeCloud.builtSHA(in: Data("not JSON".utf8)) }
    #expect(
      try XcodeCloud.builtSHA(
        in: Data(#"{"data": {"id": "r", "attributes": {"sourceCommit": {"commitSha": ""}}}}"#.utf8)
      ) == nil
    )
  }

  private func fixture(_ name: String) throws -> Data {
    let url = try #require(
      Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/asc")
    )
    return try Data(contentsOf: url)
  }
}
