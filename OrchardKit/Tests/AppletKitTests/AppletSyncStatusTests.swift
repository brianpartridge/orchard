import AppletKit
import Foundation
import Testing

@Suite
struct AppletSyncStatusTests {
  @Test
  func eachKnownStatusHasItsOwnText() {
    #expect(
      AppletSyncStatus.allCases.map(\.rawValue) == [
        "upToDate",
        "syncing",
        "waitingForICloud",
        "failed.iCloudFull",
        "failed.couldNotStart",
        "failed.dataUnavailable",
        "failed.couldNotSync",
      ]
    )
  }

  @Test
  func aProblemReadsAsItsCase() {
    let status = AppletSyncStatus(rawValue: "failed.couldNotStart")

    let isTheProblem = if case .failed(.couldNotStart) = status { true } else { false }
    #expect(isTheProblem)
  }

  @Test
  func aStatusSurvivesCodable() throws {
    let data = try JSONEncoder().encode(["counter": AppletSyncStatus.failed(.iCloudFull)])

    #expect(String(decoding: data, as: UTF8.self) == #"{"counter":"failed.iCloudFull"}"#)
    #expect(
      try JSONDecoder().decode([String: AppletSyncStatus].self, from: data) == [
        "counter": .failed(.iCloudFull)
      ]
    )
  }
}
