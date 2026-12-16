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
}
