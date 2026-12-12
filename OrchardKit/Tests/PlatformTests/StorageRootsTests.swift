import Dependencies
import Foundation
import Platform
import Testing

@Suite struct StorageRootsTests {
  @Test func liveRootsAreInsideApplicationSupport() {
    let roots = StorageRoots.liveValue
    #expect(roots.applicationSupport.path(percentEncoded: false).hasSuffix("/Library/Application Support/"))
    #expect(roots.caches.path(percentEncoded: false).hasSuffix("/Library/Caches/"))
    #expect(roots.temporary == .temporaryDirectory)
  }

  @Test func testRootsAreTemporary() {
    @Dependency(\.storageRoots) var roots
    let temporary = URL.temporaryDirectory.path(percentEncoded: false)
    for root in [roots.applicationSupport, roots.caches, roots.temporary] {
      #expect(root.path(percentEncoded: false).hasPrefix(temporary + "OrchardTests-"))
    }
  }

  @Test func eachTestGetsItsOwnRoots() {
    #expect(StorageRoots.testValue != StorageRoots.testValue)
  }
}
