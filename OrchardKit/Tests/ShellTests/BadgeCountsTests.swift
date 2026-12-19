import AppletKit
import Foundation
@_spi(AppletHost) import Platform
import Testing
import os

@testable import Shell

@Suite struct BadgeCountsTests {
  @Test func aCountThatIsNotSavedIsNotPublished() async throws {
    // The unscoped store reports an issue on every call and throws on every write.
    let badges = BadgeCounts(store: .unscoped, logger: Logger(subsystem: "OrchardTests", category: "badges"))
    var changes: AsyncStream<[String: Int]>?
    withKnownIssue {
      changes = badges.changes()
      badges.set(3, for: "almanac")
    }
    let stream = try #require(changes)

    // A cancelled listener still gets what is buffered, then ends. The buffer
    // keeps only the newest counts, so a published 3 would replace the first.
    let listener = Task {
      var seen: [[String: Int]] = []
      for await counts in stream { seen.append(counts) }
      return seen
    }
    listener.cancel()

    #expect(await listener.value == [[:]])
  }
}
