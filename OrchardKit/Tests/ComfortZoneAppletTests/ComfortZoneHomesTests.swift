import AppletKit
import ComposableArchitecture
import Foundation
import HomeKitClient
import Testing

@testable import ComfortZoneApplet

/// The states of the root: Loading, No access, No homes. The rules are
/// *Root* in `docs/plans/0003-comfort-zone.md`.
@MainActor
@Suite
struct ComfortZoneHomesTests {
  func makeStore(
    _ state: RootFeature.State = RootFeature.State(databaseStatus: .open),
    homes: @escaping @Sendable () -> AsyncStream<HomesUpdate>
  ) -> TestStoreOf<RootFeature> {
    TestStore(initialState: state) {
      RootFeature()
    } withDependencies: {
      $0.homeKit.homes = homes
      // A build without CloudKit, so the task only reads the homes.
      $0.comfortZoneSync.engineStatus = { .off }
    }
  }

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
      ComfortZoneApplet.makeSession()
    }
    let store = TestStore(initialState: ComfortZoneApplet.initialState()) {
      RootFeature()
    } withDependencies: {
      $0.homeKit = homeKit
      $0.comfortZoneSync.engineStatus = { .off }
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
    let store = makeStore { updates }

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
    let store = makeStore { updates }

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
    let store = makeStore { updates }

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
      initialState: RootFeature.State(
        databaseStatus: .open,
        update: HomesUpdate(access: .denied, homes: [])
      )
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
    let store = makeStore { updates }

    let task = await store.send(.view(.task))
    continuation.yield(HomesUpdate(access: .authorized, homes: []))
    await store.receive(\.homesUpdated) {
      $0.update = HomesUpdate(access: .authorized, homes: [])
    }

    #expect(store.state.content == .noHomes)
    await task.cancel()
  }

  @Test
  func aHomeShowsTheDashboard() {
    let state = RootFeature.State(
      databaseStatus: .open,
      update: HomesUpdate(access: .authorized, homes: [TestHomes.willow()]),
      chosenHomeID: TestHomes.willowID
    )

    #expect(state.content == .dashboard(TestHomes.willow()))
  }

  @Test
  func leavingTheRootStopsReadingTheHomes() async {
    let (updates, continuation) = AsyncStream.makeStream(of: HomesUpdate.self)
    let ended = LockIsolated(false)
    continuation.onTermination = { _ in ended.setValue(true) }
    let store = makeStore { updates }

    let task = await store.send(.view(.task))
    await task.cancel()

    #expect(ended.value)
  }
}
