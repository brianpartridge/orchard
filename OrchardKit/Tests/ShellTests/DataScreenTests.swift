import AppletKit
import ComposableArchitecture
import Foundation
import Platform
import Testing

@testable import Shell

@MainActor
@Suite struct DataScreenTests {
  let roots = StorageRoots.testValue
  let host = AppletHost.testApplets()

  func makeStore() -> TestStoreOf<DataFeature> {
    TestStore(initialState: DataFeature.State()) {
      DataFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.storageRoots = roots
    }
  }

  @Test func listsHiddenAndRetiredApplets() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    try makeSandboxFile("almanac.sqlite", of: "almanac", in: roots, text: "1897")
    // Neither is a sandbox that the shell made.
    try FileManager.default.createDirectory(
      at: roots.applicationSupport.appending(components: "Applets", "Not An ID"),
      withIntermediateDirectories: true
    )
    try Data("loose".utf8).write(to: roots.applicationSupport.appending(components: "Applets", "loose.txt"))
    let store = makeStore()

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [
        DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .bytes(5)),
        DataRow(id: "weather", displayName: "Weather", symbol: "cloud"),
        DataRow(id: "timer", displayName: "Timer", symbol: "timer"),
        DataRow(id: "lights", displayName: "Lights", symbol: "lightbulb"),
        DataRow(id: "compass", displayName: "Compass", symbol: "safari", isHidden: true),
        DataRow(id: "almanac", size: .bytes(4)),
      ]
    }

    #expect(store.state.rows[id: "almanac"]?.isRetired == true)
    #expect(store.state.rows[id: "compass"]?.isRetired == false)
    // Listing prepared no applet: no new sandbox, and no session.
    #expect(try appletFolders(in: roots) == ["Not An ID", "almanac", "garden", "loose.txt"])
    #expect(host.view(for: "garden") == nil)
    #expect(host.view(for: "compass") == nil)
  }

  @Test func showsTheSizes() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    try makeSandboxFile("Backups/before-migration/garden.sqlite", of: "garden", in: roots, text: "old")
    try makeSandboxFile(".hidden", of: "garden", in: roots, text: "x")
    // A file that nothing may open still has its size: the screen reads
    // only what the file system records about it.
    let locked = AppletPaths(id: "garden", roots: roots).sandbox.appending(component: "locked")
    try Data("1234567890".utf8).write(to: locked)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0],
      ofItemAtPath: locked.path(percentEncoded: false)
    )
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o644],
        ofItemAtPath: locked.path(percentEncoded: false)
      )
    }
    try FileManager.default.createDirectory(
      at: AppletPaths(id: "weather", roots: roots).sandbox,
      withIntermediateDirectories: true
    )
    let store = makeStore()

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [
        DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .bytes(19)),
        DataRow(id: "weather", displayName: "Weather", symbol: "cloud", size: .bytes(0)),
        DataRow(id: "timer", displayName: "Timer", symbol: "timer"),
        DataRow(id: "lights", displayName: "Lights", symbol: "lightbulb"),
        DataRow(id: "compass", displayName: "Compass", symbol: "safari", isHidden: true),
      ]
    }
  }

  @Test func aLinkCountsAsTheLinkNotItsTarget() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    let garden = AppletPaths(id: "garden", roots: roots).sandbox
    // The link's own size is its target path: 13 bytes, not the 5 of the file.
    try FileManager.default.createSymbolicLink(
      atPath: garden.appending(component: "current").path(percentEncoded: false),
      withDestinationPath: "garden.sqlite"
    )
    // A sandbox with only a link, whose target is not there.
    let weather = AppletPaths(id: "weather", roots: roots).sandbox
    try FileManager.default.createDirectory(at: weather, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: weather.appending(component: "gone").path(percentEncoded: false),
      withDestinationPath: "nowhere"
    )
    let store = makeStore()

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [
        DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .bytes(18)),
        DataRow(id: "weather", displayName: "Weather", symbol: "cloud", size: .bytes(7)),
        DataRow(id: "timer", displayName: "Timer", symbol: "timer"),
        DataRow(id: "lights", displayName: "Lights", symbol: "lightbulb"),
        DataRow(id: "compass", displayName: "Compass", symbol: "safari", isHidden: true),
      ]
    }
  }

  @Test func aSandboxThatCannotBeListedSaysSo() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    let garden = AppletPaths(id: "garden", roots: roots).sandbox
    try FileManager.default.setAttributes(
      [.posixPermissions: 0],
      ofItemAtPath: garden.path(percentEncoded: false)
    )
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: garden.path(percentEncoded: false)
      )
    }
    let store = makeStore()

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [
        DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .unknown),
        DataRow(id: "weather", displayName: "Weather", symbol: "cloud"),
        DataRow(id: "timer", displayName: "Timer", symbol: "timer"),
        DataRow(id: "lights", displayName: "Lights", symbol: "lightbulb"),
        DataRow(id: "compass", displayName: "Compass", symbol: "safari", isHidden: true),
      ]
    }
  }

  @Test func aSandboxThatCannotBeReadSaysSo() async throws {
    try makeSandboxFile("Locked/garden.sqlite", of: "garden", in: roots, text: "seeds")
    try makeSandboxFile("weather.sqlite", of: "weather", in: roots, text: "rain")
    let locked = AppletPaths(id: "garden", roots: roots).sandbox.appending(component: "Locked")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0],
      ofItemAtPath: locked.path(percentEncoded: false)
    )
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: locked.path(percentEncoded: false)
      )
    }
    let store = makeStore()

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [
        DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .unknown),
        DataRow(id: "weather", displayName: "Weather", symbol: "cloud", size: .bytes(4)),
        DataRow(id: "timer", displayName: "Timer", symbol: "timer"),
        DataRow(id: "lights", displayName: "Lights", symbol: "lightbulb"),
        DataRow(id: "compass", displayName: "Compass", symbol: "safari", isHidden: true),
      ]
    }
  }

  @Test func aListThatCannotBeReadShowsNoSizes() async throws {
    try makeSandboxFile("garden.sqlite", of: "garden", in: roots, text: "seeds")
    let applets = roots.applicationSupport.appending(component: "Applets")
    try FileManager.default.setAttributes(
      [.posixPermissions: 0],
      ofItemAtPath: applets.path(percentEncoded: false)
    )
    defer {
      try? FileManager.default.setAttributes(
        [.posixPermissions: 0o755],
        ofItemAtPath: applets.path(percentEncoded: false)
      )
    }
    let store = makeStore()

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [
        DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .unknown),
        DataRow(id: "weather", displayName: "Weather", symbol: "cloud", size: .unknown),
        DataRow(id: "timer", displayName: "Timer", symbol: "timer", size: .unknown),
        DataRow(id: "lights", displayName: "Lights", symbol: "lightbulb", size: .unknown),
        DataRow(id: "compass", displayName: "Compass", symbol: "safari", isHidden: true, size: .unknown),
      ]
    }
  }

  @Test func aLinkedAppletsFolderShowsNoSizes() async throws {
    let outside = roots.applicationSupport.appending(component: "Outside", directoryHint: .isDirectory)
    for id in ["garden", "almanac"] {
      try FileManager.default.createDirectory(
        at: outside.appending(component: id),
        withIntermediateDirectories: true
      )
    }
    try Data("seeds".utf8).write(to: outside.appending(components: "garden", "garden.sqlite"))
    try FileManager.default.createSymbolicLink(
      at: roots.applicationSupport.appending(component: "Applets"),
      withDestinationURL: outside
    )
    let store = makeStore()

    // Nothing behind the link is listed: no size, and no retired row.
    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [
        DataRow(id: "garden", displayName: "Garden", symbol: "leaf", size: .unknown),
        DataRow(id: "weather", displayName: "Weather", symbol: "cloud", size: .unknown),
        DataRow(id: "timer", displayName: "Timer", symbol: "timer", size: .unknown),
        DataRow(id: "lights", displayName: "Lights", symbol: "lightbulb", size: .unknown),
        DataRow(id: "compass", displayName: "Compass", symbol: "safari", isHidden: true, size: .unknown),
      ]
    }
  }

  // MARK: - iCloud

  let log = HostLog()

  static let herbs = SyncingApplet(id: "herbs", displayName: "Herbs", symbol: "camera.macro")
  static let harvest = SyncingApplet(id: "harvest", displayName: "Harvest", symbol: "basket")

  /// The lines of `syncingHost()` with no sandboxes.
  static let syncingRows: IdentifiedArrayOf<DataRow> = [
    DataRow(id: "garden", displayName: "Garden", symbol: "leaf"),
    DataRow(
      id: "herbs",
      displayName: "Herbs",
      symbol: "camera.macro",
      cloudCopyNote: "Your herbs come back from iCloud."
    ),
    DataRow(
      id: "harvest",
      displayName: "Harvest",
      symbol: "basket",
      cloudCopyNote: "Your harvests come back from iCloud. The weights of past days do not come back."
    ),
  ]

  /// A host with `garden`, which does not sync, then `herbs` and `harvest`, which do.
  func syncingHost() -> AppletHost {
    withDependencies {
      $0.storageRoots = roots
      $0.hostLog = log
    } operation: {
      AppletHost {
        [AnyApplet(GardenApplet.self), AnyApplet(HerbsApplet.self), AnyApplet(HarvestApplet.self)]
      }
    }
  }

  func makeStore(
    _ state: DataFeature.State = DataFeature.State(),
    host: AppletHost,
    account: TestCloudAccount
  ) -> TestStoreOf<DataFeature> {
    TestStore(initialState: state) {
      DataFeature()
    } withDependencies: {
      $0.appletHost = host
      $0.storageRoots = roots
      $0.cloudAccount = account.client
    }
  }

  /// Shows the Data screen of `store`, with the lines of `syncingHost()`.
  func showSyncingScreen(_ store: TestStoreOf<DataFeature>) async -> TestStoreTask {
    let task = await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = Self.syncingRows
    }
    return task
  }

  @Test func showsTheAccountAndEachSyncingApplet() async {
    let host = syncingHost()
    host.syncStatuses.set(.upToDate, for: "herbs")
    host.syncStatuses.set(.failed(.iCloudFull), for: "harvest")
    let account = TestCloudAccount(.available)
    let store = makeStore(host: host, account: account)

    let task = await showSyncingScreen(store)
    await store.receive(\.iCloudRead) {
      $0.iCloud = ICloudSection(
        account: .available,
        applets: [Self.herbs, Self.harvest],
        reported: ["herbs": .upToDate, "harvest": .failed(.iCloudFull)]
      )
    }
    await task.cancel()

    #expect(
      store.state.iCloud?.rows == [
        SyncRow(id: "herbs", displayName: "Herbs", symbol: "camera.macro", status: .upToDate),
        SyncRow(id: "harvest", displayName: "Harvest", symbol: "basket", status: .failed(.iCloudFull)),
      ]
    )
    // One read, with the container of the first applet that syncs.
    #expect(account.containersAsked == ["iCloud.net.brianpartridge.orchard.herbs"])
  }

  @Test func hidesICloudWhenNoAppletSyncs() async {
    let account = TestCloudAccount(.available)
    let store = makeStore(host: host, account: account)

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [
        DataRow(id: "garden", displayName: "Garden", symbol: "leaf"),
        DataRow(id: "weather", displayName: "Weather", symbol: "cloud"),
        DataRow(id: "timer", displayName: "Timer", symbol: "timer"),
        DataRow(id: "lights", displayName: "Lights", symbol: "lightbulb"),
        DataRow(id: "compass", displayName: "Compass", symbol: "safari", isHidden: true),
      ]
    }
    await store.finish()

    #expect(store.state.iCloud == nil)
    #expect(account.containersAsked.isEmpty)
  }

  @Test func theInfoSheetHasNoICloudSection() async {
    let account = TestCloudAccount(.available)
    let store = makeStore(DataFeature.State(applet: "herbs"), host: syncingHost(), account: account)

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [Self.syncingRows[id: "herbs"]!]
    }
    await store.finish()

    #expect(store.state.iCloud == nil)
    #expect(account.containersAsked.isEmpty)
  }

  @Test func noAccountShowsWaitingForICloud() async {
    let host = syncingHost()
    host.syncStatuses.set(.failed(.couldNotSync), for: "herbs")
    host.syncStatuses.set(.syncing, for: "harvest")
    let store = makeStore(host: host, account: TestCloudAccount(.signedOut))

    let task = await showSyncingScreen(store)
    await store.receive(\.iCloudRead) {
      $0.iCloud = ICloudSection(
        account: .signedOut,
        applets: [Self.herbs, Self.harvest],
        reported: ["herbs": .failed(.couldNotSync), "harvest": .syncing]
      )
    }
    await task.cancel()

    #expect(store.state.iCloud?.rows.map(\.status) == [.waitingForICloud, .waitingForICloud])
  }

  @Test func anAccountThatIsNotKnownShowsWaitingForICloud() async {
    let host = syncingHost()
    host.syncStatuses.set(.upToDate, for: "herbs")
    let store = makeStore(host: host, account: TestCloudAccount(.notKnown))

    let task = await showSyncingScreen(store)
    await store.receive(\.iCloudRead) {
      $0.iCloud = ICloudSection(
        account: .notKnown,
        applets: [Self.herbs, Self.harvest],
        reported: ["herbs": .upToDate]
      )
    }
    await task.cancel()

    #expect(store.state.iCloud?.rows.map(\.status) == [.waitingForICloud, .waitingForICloud])
  }

  @Test func anAppletThatNeverReportedShowsNotSyncedYet() async {
    let host = syncingHost()
    host.syncStatuses.set(.upToDate, for: "harvest")
    let store = makeStore(host: host, account: TestCloudAccount(.available))

    let task = await showSyncingScreen(store)
    await store.receive(\.iCloudRead) {
      $0.iCloud = ICloudSection(
        account: .available,
        applets: [Self.herbs, Self.harvest],
        reported: ["harvest": .upToDate]
      )
    }
    await task.cancel()

    #expect(store.state.iCloud?.rows.map(\.status) == [.notSyncedYet, .upToDate])
  }

  @Test func aStatusFromANewerBuildShowsWaitingForICloud() async {
    let host = syncingHost()
    // As a newer build saved it.
    host.syncStatuses.set(.unknown("pausedForBattery"), for: "herbs")
    let store = makeStore(host: host, account: TestCloudAccount(.available))

    let task = await showSyncingScreen(store)
    await store.receive(\.iCloudRead) {
      $0.iCloud = ICloudSection(
        account: .available,
        applets: [Self.herbs, Self.harvest],
        reported: ["herbs": .unknown("pausedForBattery")]
      )
    }
    await task.cancel()

    #expect(store.state.iCloud?.rows.map(\.status) == [.waitingForICloud, .notSyncedYet])
  }

  @Test func aReportUpdatesTheRow() async {
    let host = syncingHost()
    let store = makeStore(host: host, account: TestCloudAccount(.available))
    let task = await showSyncingScreen(store)
    await store.receive(\.iCloudRead) {
      $0.iCloud = ICloudSection(account: .available, applets: [Self.herbs, Self.harvest])
    }

    host.syncStatuses.set(.syncing, for: "herbs")
    await store.receive(\.syncStatusesChanged) {
      $0.iCloud?.reported = ["herbs": .syncing]
    }
    #expect(store.state.iCloud?.rows.map(\.status) == [.syncing, .notSyncedYet])

    host.syncStatuses.set(.failed(.couldNotStart), for: "herbs")
    await store.receive(\.syncStatusesChanged) {
      $0.iCloud?.reported = ["herbs": .failed(.couldNotStart)]
    }
    await task.cancel()

    #expect(store.state.iCloud?.rows.map(\.status) == [.failed(.couldNotStart), .notSyncedYet])
  }

  @Test func anAccountChangeUpdatesTheRow() async {
    let host = syncingHost()
    host.syncStatuses.set(.upToDate, for: "herbs")
    let account = TestCloudAccount(.available)
    let store = makeStore(host: host, account: account)
    let task = await showSyncingScreen(store)
    await store.receive(\.iCloudRead) {
      $0.iCloud = ICloudSection(
        account: .available,
        applets: [Self.herbs, Self.harvest],
        reported: ["herbs": .upToDate]
      )
    }

    account.change(to: .signedOut)
    await store.receive(\.accountStatusRead) {
      $0.iCloud?.account = .signedOut
    }
    #expect(store.state.iCloud?.rows.map(\.status) == [.waitingForICloud, .waitingForICloud])

    account.change(to: .available)
    await store.receive(\.accountStatusRead) {
      $0.iCloud?.account = .available
    }
    await task.cancel()

    #expect(store.state.iCloud?.rows.map(\.status) == [.upToDate, .notSyncedYet])
  }

  @Test func readingStatusesPreparesNoApplet() async {
    let host = syncingHost()
    host.syncStatuses.set(.upToDate, for: "herbs")
    let account = TestCloudAccount(.available)
    let store = makeStore(host: host, account: account)

    let task = await showSyncingScreen(store)
    await store.receive(\.iCloudRead) {
      $0.iCloud = ICloudSection(
        account: .available,
        applets: [Self.herbs, Self.harvest],
        reported: ["herbs": .upToDate]
      )
    }
    host.syncStatuses.set(.upToDate, for: "harvest")
    await store.receive(\.syncStatusesChanged) {
      $0.iCloud?.reported = ["herbs": .upToDate, "harvest": .upToDate]
    }
    account.change(to: .restricted)
    await store.receive(\.accountStatusRead) {
      $0.iCloud?.account = .restricted
    }
    await task.cancel()

    // No applet was prepared, no session was made, and no sandbox was created.
    #expect(log.events.isEmpty)
    #expect(host.view(for: "herbs") == nil)
    #expect(host.view(for: "harvest") == nil)
    #expect(
      !FileManager.default.fileExists(
        atPath: roots.applicationSupport.appending(component: "Applets").path(percentEncoded: false)
      )
    )
  }

  @Test func noSandboxesListsEveryAppletWithNoData() async {
    let store = makeStore()

    await store.send(.view(.task)) {
      $0.loads = 1
    }
    await store.receive(\.rowsLoaded) {
      $0.rows = [
        DataRow(id: "garden", displayName: "Garden", symbol: "leaf"),
        DataRow(id: "weather", displayName: "Weather", symbol: "cloud"),
        DataRow(id: "timer", displayName: "Timer", symbol: "timer"),
        DataRow(id: "lights", displayName: "Lights", symbol: "lightbulb"),
        DataRow(id: "compass", displayName: "Compass", symbol: "safari", isHidden: true),
      ]
    }
  }
}
