import Foundation
import Testing

@testable import HomeKitClient

@Suite struct HomeKitAccessTests {
  let home = Home(
    id: UUID(uuidString: "00000000-0000-0000-0000-000000000101")!,
    name: "Maple House",
    isPrimary: true,
    currentUserName: nil,
    rooms: [],
    zones: [],
    accessories: []
  )

  @Test func anUndeterminedStatusSendsNothing() {
    let update = HomeKitAccessRule.update(
      isDetermined: false,
      isRestricted: false,
      isAuthorized: false,
      homes: [home]
    )

    #expect(update == nil)
  }

  @Test func restrictedComesFirst() {
    let authorized = HomeKitAccessRule.update(
      isDetermined: true,
      isRestricted: true,
      isAuthorized: true,
      homes: [home]
    )
    let undetermined = HomeKitAccessRule.update(
      isDetermined: false,
      isRestricted: true,
      isAuthorized: false,
      homes: nil
    )

    #expect(authorized == HomesUpdate(access: .restricted, homes: []))
    #expect(undetermined == HomesUpdate(access: .restricted, homes: []))
  }

  @Test func determinedWithoutAuthorizationIsDenied() {
    let update = HomeKitAccessRule.update(
      isDetermined: true,
      isRestricted: false,
      isAuthorized: false,
      homes: nil
    )

    #expect(update == HomesUpdate(access: .denied, homes: []))
  }

  @Test func authorizedWaitsForTheHomes() {
    let beforeTheHomes = HomeKitAccessRule.update(
      isDetermined: true,
      isRestricted: false,
      isAuthorized: true,
      homes: nil
    )
    let withTheHomes = HomeKitAccessRule.update(
      isDetermined: true,
      isRestricted: false,
      isAuthorized: true,
      homes: [home]
    )

    #expect(beforeTheHomes == nil)
    #expect(withTheHomes == HomesUpdate(access: .authorized, homes: [home]))
  }
}
