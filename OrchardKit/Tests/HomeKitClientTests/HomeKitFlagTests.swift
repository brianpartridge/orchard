import Foundation
import Testing

@testable import HomeKitClient

@Suite struct HomeKitFlagTests {
  @Test func yesTurnsHomeKitOn() {
    #expect(HomeKitFlag.isOn(in: ["OrchardHomeKit": "YES"]))
  }

  @Test func noKeepsItOff() {
    #expect(!HomeKitFlag.isOn(in: ["OrchardHomeKit": "NO"]))
  }

  @Test func aMissingKeyKeepsItOff() {
    #expect(!HomeKitFlag.isOn(in: ["CFBundleName": "Orchard"]))
  }
}
