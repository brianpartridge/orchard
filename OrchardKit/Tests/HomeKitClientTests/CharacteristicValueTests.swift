import Foundation
import Testing

@testable import HomeKitClient

@Suite struct CharacteristicValueTests {
  @Test func aNumberKeepsItsText() {
    let value = CharacteristicValue(homeKitValue: NSNumber(value: 21.5))

    #expect(value.text == "21.5")
    #expect(value.number == 21.5)
    #expect(value.string == nil)
  }

  @Test func aBooleanIsANumber() {
    // HomeKit gives a Boolean as an NSNumber, which shows as 1 or 0.
    let value = CharacteristicValue(homeKitValue: NSNumber(value: true))

    #expect(value.text == "1")
    #expect(value.number == 1)
    #expect(value.string == nil)
  }

  @Test func textStaysText() {
    let value = CharacteristicValue(homeKitValue: "1.2.3")

    #expect(value.text == "1.2.3")
    #expect(value.number == nil)
    #expect(value.string == "1.2.3")
  }

  @Test func dataShowsAsTheOldAppShowsIt() {
    let value = CharacteristicValue(homeKitValue: Data([0x01, 0x02, 0x03]))

    #expect(value.text == "3 bytes")
    #expect(value.number == nil)
    #expect(value.string == nil)
  }

  @Test func aSnapshotValueHasOnlyText() {
    let value = CharacteristicValue(text: "42")

    #expect(value.text == "42")
    #expect(value.number == nil)
    #expect(value.string == nil)
  }
}
