import Foundation
import Testing

@testable import HomeKitClient

@Suite struct HomeKitClientTests {
  @Test func theUnavailableBackendGivesRestrictedAccess() async {
    let client = HomeKitClient.live(hub: HomeKitHub(backend: .unavailable))

    var homes = client.homes().makeAsyncIterator()

    #expect(await homes.next() == HomesUpdate(access: .restricted, homes: []))
  }
}
