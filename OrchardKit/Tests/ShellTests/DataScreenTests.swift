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
