import CloudKit
import Dependencies
import Testing

@testable import Platform

@Suite struct CloudAccountTests {
  /// CloudKit stand-in that records each call, and has a signed-in account.
  let calls = LockIsolated<[String]>([])

  var cloudKit: CloudKitAccount {
    CloudKitAccount(
      status: { [calls] container in
        calls.withValue { $0.append("status \(container)") }
        return .available
      },
      changes: { [calls] in
        calls.withValue { $0.append("changes") }
        return AsyncStream { $0.finish() }
      }
    )
  }

  /// Every call that a screen makes: the build flag, a status, and the changes.
  func useEveryCall(of client: CloudAccountClient) async -> (Bool, CloudAccountStatus, Int) {
    let isEnabled = client.isEnabledInThisBuild()
    let status = await client.status("iCloud.net.brianpartridge.orchard.garden")
    var changes = 0
    for await _ in client.changes() {
      changes += 1
    }
    return (isEnabled, status, changes)
  }

  @Test func aBuildWithoutCloudKitTouchesNothing() async {
    let client = CloudAccountClient.live(infoValue: "NO", cloudKit: cloudKit)

    let (isEnabled, status, changes) = await useEveryCall(of: client)

    #expect(!isEnabled)
    #expect(status == .notKnown)
    #expect(changes == 0)
    #expect(calls.value.isEmpty)
  }

  @Test func aMissingKeyMeansNoCloudKit() async {
    let client = CloudAccountClient.live(infoValue: nil, cloudKit: cloudKit)

    let (isEnabled, status, changes) = await useEveryCall(of: client)

    #expect(!isEnabled)
    #expect(status == .notKnown)
    #expect(changes == 0)
    #expect(calls.value.isEmpty)
  }

  @Test func anotherValueMeansNoCloudKit() async {
    // An unexpanded build setting, as when `ORCHARD_CLOUDKIT` is not defined.
    let client = CloudAccountClient.live(infoValue: "$(ORCHARD_CLOUDKIT)", cloudKit: cloudKit)

    let (isEnabled, status, _) = await useEveryCall(of: client)

    #expect(!isEnabled)
    #expect(status == .notKnown)
    #expect(calls.value.isEmpty)
  }

  @Test func aBuildWithCloudKitAsksCloudKit() async {
    let client = CloudAccountClient.live(infoValue: "YES", cloudKit: cloudKit)

    let (isEnabled, status, _) = await useEveryCall(of: client)

    #expect(isEnabled)
    #expect(status == .available)
    #expect(calls.value == ["status iCloud.net.brianpartridge.orchard.garden", "changes"])
  }

  @Test func mapsEachAccountStatus() {
    #expect(CloudAccountStatus(.available) == .available)
    #expect(CloudAccountStatus(.noAccount) == .signedOut)
    #expect(CloudAccountStatus(.restricted) == .restricted)
    #expect(CloudAccountStatus(.couldNotDetermine) == .notKnown)
    #expect(CloudAccountStatus(.temporarilyUnavailable) == .notKnown)
  }

  @Test func theTestValueHasNoCloudKit() async {
    let (isEnabled, status, changes) = await useEveryCall(of: CloudAccountClient.testValue)

    #expect(!isEnabled)
    #expect(status == .notKnown)
    #expect(changes == 0)
  }
}
