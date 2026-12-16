import Dependencies
import Foundation
import Sharing
import Testing

@testable import Platform

@Suite struct SharedAppStorageTests {
  let suites = UserDefaultsSuites.testValue

  @Test func sharedValuesLandInTheAppletsSuite() {
    withDependencies {
      $0.defaultAppStorage = suites.defaults(for: appletID("counter"))
    } operation: {
      @Shared(.appStorage("count")) var count = 0
      $count.withLock { $0 = 3 }
    }

    #expect(suites.defaults(for: appletID("counter")).integer(forKey: "count") == 3)
    #expect(suites.defaults(for: appletID("quotes")).object(forKey: "count") == nil)
  }

  /// Sharing needs one object for each suite, also when an applet opens again after a reset.
  @Test func anAppletGetsTheSameSuiteObjectEachTime() {
    #expect(suites.defaults(for: appletID("counter")) === suites.defaults(for: appletID("counter")))
    #expect(suites.defaults(for: appletID("counter")) !== suites.defaults(for: appletID("quotes")))
  }
}
