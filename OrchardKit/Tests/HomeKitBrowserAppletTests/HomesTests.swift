import AppletKit
import ComposableArchitecture
import Foundation
import HomeKitClient
import Testing

@testable import HomeKitBrowserApplet

@MainActor
@Suite
struct HomesTests {
  @Test
  func nothingReadsTheHomesBeforeTheRootAppears() async {
    let reads = LockIsolated(0)
    let (updates, continuation) = AsyncStream.makeStream(of: HomesUpdate.self)
    var homeKit = HomeKitClient()
    homeKit.homes = {
      reads.withValue { $0 += 1 }
      return updates
    }
    _ = withDependencies {
      $0.homeKit = homeKit
    } operation: {
      HomeKitBrowserApplet.makeSession()
    }
    let store = TestStore(initialState: HomeKitBrowserApplet.initialState()) {
      RootFeature()
    } withDependencies: {
      $0.homeKit = homeKit
    }
    #expect(reads.value == 0)

    let task = await store.send(.view(.task))
    continuation.yield(HomesUpdate(access: .denied, homes: []))
    await store.receive(\.homesUpdated) {
      $0.update = HomesUpdate(access: .denied, homes: [])
    }

    #expect(reads.value == 1)
    await task.cancel()
  }

  @Test
  func staysLoadingUntilTheFirstUpdate() async {
    let (updates, continuation) = AsyncStream.makeStream(of: HomesUpdate.self)
    let store = TestStore(initialState: RootFeature.State()) {
      RootFeature()
    } withDependencies: {
      $0.homeKit.homes = { updates }
    }

    let task = await store.send(.view(.task))
    #expect(store.state.content == .loading)

    continuation.yield(HomesUpdate(access: .authorized, homes: []))
    await store.receive(\.homesUpdated) {
      $0.update = HomesUpdate(access: .authorized, homes: [])
    }
    #expect(store.state.content == .noHomes)
    await task.cancel()
  }

  @Test
  func aDenialShowsNoAccess() async {
    let (updates, continuation) = AsyncStream.makeStream(of: HomesUpdate.self)
    let store = TestStore(initialState: RootFeature.State()) {
      RootFeature()
    } withDependencies: {
      $0.homeKit.homes = { updates }
    }

    let task = await store.send(.view(.task))
    continuation.yield(HomesUpdate(access: .denied, homes: []))
    await store.receive(\.homesUpdated) {
      $0.update = HomesUpdate(access: .denied, homes: [])
    }

    #expect(store.state.content == .noAccess)
    await task.cancel()
  }

  @Test
  func restrictedAccessShowsNoAccess() async {
    let (updates, continuation) = AsyncStream.makeStream(of: HomesUpdate.self)
    let store = TestStore(initialState: RootFeature.State()) {
      RootFeature()
    } withDependencies: {
      $0.homeKit.homes = { updates }
    }

    let task = await store.send(.view(.task))
    continuation.yield(HomesUpdate(access: .restricted, homes: []))
    await store.receive(\.homesUpdated) {
      $0.update = HomesUpdate(access: .restricted, homes: [])
    }

    #expect(store.state.content == .noAccess)
    await task.cancel()
  }

  @Test
  func openSettingsAsksTheShell() async {
    let opens = LockIsolated(0)
    let store = TestStore(
      initialState: RootFeature.State(update: HomesUpdate(access: .denied, homes: []))
    ) {
      RootFeature()
    } withDependencies: {
      $0.appletContext.openAppSettings = { opens.withValue { $0 += 1 } }
    }

    await store.send(.view(.openSettingsButtonTapped))
    await store.finish()

    #expect(opens.value == 1)
  }

  @Test
  func noHomesShowsNoHomes() async {
    let (updates, continuation) = AsyncStream.makeStream(of: HomesUpdate.self)
    let store = TestStore(initialState: RootFeature.State()) {
      RootFeature()
    } withDependencies: {
      $0.homeKit.homes = { updates }
    }

    let task = await store.send(.view(.task))
    continuation.yield(HomesUpdate(access: .authorized, homes: []))
    await store.receive(\.homesUpdated) {
      $0.update = HomesUpdate(access: .authorized, homes: [])
    }

    #expect(store.state.content == .noHomes)
    await task.cancel()
  }

  @Test
  func leavingTheRootStopsReadingTheHomes() async {
    let (updates, continuation) = AsyncStream.makeStream(of: HomesUpdate.self)
    let ended = LockIsolated(false)
    continuation.onTermination = { _ in ended.setValue(true) }
    let store = TestStore(initialState: RootFeature.State()) {
      RootFeature()
    } withDependencies: {
      $0.homeKit.homes = { updates }
    }

    let task = await store.send(.view(.task))
    await task.cancel()

    #expect(ended.value)
  }
}
