import AppletKit
import ComposableArchitecture
import Foundation
@_spi(AppletHost) import Platform
import Testing

@testable import Shell

@MainActor
@Suite struct AppletInfoTests {
  let roots = StorageRoots.testValue
  let host = AppletHost.testApplets()

  func makeStore(
    _ state: AppletInfoFeature.State = AppletInfoFeature.State(tile: Tile(GardenApplet.manifest))
  ) -> TestStoreOf<AppletInfoFeature> {
    TestStore(initialState: state) {
      AppletInfoFeature()
    } withDependencies: {
      $0.appInfo = AppInfo(version: "0.3", build: "42", gitSHA: "local")
      $0.appletHost = host
      $0.storageRoots = roots
      $0.date.now = exportedAt
      $0.timeZone = TimeZone(identifier: "UTC")!
      $0.uuid = .incrementing
    }
  }

  @Test func showsTheVersionAndTheSize() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    try makeSandboxFile("weather.sqlite", of: "weather", in: roots, text: "rain")
    try makeSandboxFile("almanac.sqlite", of: "almanac", in: roots, text: "1897")
    let store = makeStore()

    await store.send(\.view.task) {
      $0.version = "0.3"
    }
    await store.receive(\.data.view.task) {
      $0.data.loads = 1
    }
    // Only this applet's line: no other applet, and no retired sandbox.
    await store.receive(\.data.rowsLoaded) {
      $0.data.rows = [DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .bytes(5))]
    }

    #expect(store.state.row?.size == .bytes(5))
    // Reading the size prepared no applet.
    #expect(host.view(for: "garden") == nil)
  }

  @Test func usesTheSameActionsAsSettings() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    let garden = DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .bytes(5))
    var state = AppletInfoFeature.State(tile: Tile(GardenApplet.manifest))
    state.data.rows = [garden]
    let store = makeStore(state)
    let archive = expectedArchive(of: "garden", in: roots)

    await store.send(\.data.view.exportTapped, "garden") {
      $0.data.rows[id: "garden"]?.export = .exporting
    }
    await store.receive(\.data.exportFinished) {
      $0.data.rows[id: "garden"]?.export = .ready(archive)
    }

    await store.send(\.data.view.moveAsideTapped, "garden") {
      $0.data.alert = DataFeature.moveAsideAlert(for: garden)
    }
    await store.send(\.data.alert.presented.moveAsideConfirmed, "garden") {
      $0.data.alert = nil
      $0.data.rows[id: "garden"]?.isMovingAside = true
    }
    await store.receive(\.data.movedAside) {
      $0.data.rows[id: "garden"]?.isMovingAside = false
      $0.data.loads = 1
    }
    let entries = try QuarantineInventory(roots: roots).entries()
    await store.receive(\.data.rowsLoaded) {
      $0.data.rows = [DataRow(id: "garden", displayName: "Garden", symbol: "leaf", export: .ready(archive))]
      $0.data.entries = IdentifiedArray(
        uniqueElements: entries.map { QuarantineRow(entry: $0, displayName: "Garden", symbol: "leaf") }
      )
    }

    #expect(entries.map(\.applet) == ["garden"])
    #expect(!FileManager.default.fileExists(atPath: AppletPaths(id: "garden", roots: roots).sandbox.path()))
  }

  @Test func doneClosesTheSheet() async {
    let store = TestStore(
      initialState: LauncherFeature.State(
        applets: [Tile(GardenApplet.manifest)],
        destination: .info(AppletInfoFeature.State(tile: Tile(GardenApplet.manifest)))
      )
    ) {
      LauncherFeature()
    }

    await store.send(\.destination.info.view.doneButtonTapped)
    await store.receive(\.destination.dismiss) {
      $0.destination = nil
    }
  }
}
