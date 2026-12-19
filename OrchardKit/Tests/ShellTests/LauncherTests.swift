import AppletKit
import ComposableArchitecture
@_spi(AppletHost) import Platform
import Testing

@testable import Shell

@MainActor
@Suite struct LauncherTests {
  /// The shell's own key-value store, kept for the whole test, as on a device.
  let shellStore = withDependencies {
    $0.scopeToShell()
  } operation: {
    @Dependency(\.keyValueStore) var store
    return store
  }

  func makeStore(
    _ state: LauncherFeature.State = LauncherFeature.State(),
    platform: AppletPlatform = .iPhone
  ) -> TestStoreOf<LauncherFeature> {
    TestStore(initialState: state) {
      LauncherFeature()
    } withDependencies: {
      $0.appletHost = .testApplets()
      $0.currentPlatform = platform
      $0.keyValueStore = shellStore
    }
  }

  /// The launcher with every test applet that the iPhone shows.
  func loaded(recent: [String] = [], pinned: [String] = []) -> LauncherFeature.State {
    LauncherFeature.State(
      applets: [
        Tile(GardenApplet.manifest),
        Tile(WeatherApplet.manifest),
        Tile(TimerApplet.manifest),
        Tile(LightsApplet.manifest),
      ],
      order: LauncherOrder(pinned: pinned, recent: recent)
    )
  }

  @Test func pinnedAppletsComeFirst() async {
    let store = makeStore(loaded(recent: ["timer", "garden"]))

    await store.send(\.view.pinTapped, "lights") {
      $0.order.pinned = ["lights"]
    }

    #expect(store.state.tiles.map(\.id) == ["lights", "timer", "garden", "weather"])
  }

  @Test func settingsButtonOpensSettings() async {
    let store = makeStore(loaded())

    await store.send(\.view.settingsButtonTapped) {
      $0.settings = SettingsFeature.State()
    }
  }

  @Test func doneClosesSettings() async {
    var state = loaded()
    state.settings = SettingsFeature.State()
    let store = makeStore(state)

    await store.send(\.settings.presented.view.doneButtonTapped)
    await store.receive(\.settings.dismiss) {
      $0.settings = nil
    }
  }

  @Test func openingMovesAnAppletForward() async {
    let store = makeStore(loaded(recent: ["garden", "weather"]))

    await store.send(\.view.tileTapped, "timer") {
      $0.order.recent = ["timer", "garden", "weather"]
    }
    await store.receive(\.delegate.open, "timer")

    #expect(store.state.tiles.map(\.id) == ["timer", "garden", "weather", "lights"])
  }

  @Test func openingAPinnedAppletKeepsThePinnedFirst() async {
    let store = makeStore(loaded(recent: ["garden"], pinned: ["weather"]))

    await store.send(\.view.tileTapped, "timer") {
      $0.order.recent = ["timer", "garden"]
    }
    await store.receive(\.delegate.open, "timer")

    #expect(store.state.tiles.map(\.id) == ["weather", "timer", "garden", "lights"])
  }

  @Test func pinningSavesTheOrder() async {
    let first = makeStore(loaded())
    await first.send(\.view.tileTapped, "weather") {
      $0.order.recent = ["weather"]
    }
    await first.receive(\.delegate.open, "weather")
    await first.send(\.view.pinTapped, "timer") {
      $0.order.pinned = ["timer"]
    }

    // A relaunch: a new launcher with the same suite.
    let second = makeStore()
    await second.send(\.view.task) {
      $0.order = LauncherOrder(pinned: ["timer"], recent: ["weather"])
    }
    await second.receive(\.appletsLoaded) {
      $0.applets = self.loaded().applets
    }

    #expect(second.state.tiles.map(\.id) == ["timer", "weather", "garden", "lights"])
  }

  @Test func unpinningSavesTheOrder() async {
    let store = makeStore(loaded(pinned: ["timer", "garden"]))

    await store.send(\.view.unpinTapped, "timer") {
      $0.order.pinned = ["garden"]
    }

    #expect(
      shellStore.value(forKey: "launcher.v1", default: LauncherOrder()) == LauncherOrder(pinned: ["garden"])
    )
  }

  @Test func hidesAppletsForAnotherPlatform() async {
    let store = makeStore(platform: .mac)

    await store.send(\.view.task)
    await store.receive(\.appletsLoaded) {
      $0.applets = [
        Tile(GardenApplet.manifest),
        Tile(WeatherApplet.manifest),
        Tile(TimerApplet.manifest),
      ]
    }
  }

  @Test func hiddenAppletsHaveNoTile() async {
    let store = makeStore()

    await store.send(\.view.task)
    await store.receive(\.appletsLoaded) {
      $0.applets = self.loaded().applets
    }

    #expect(!store.state.tiles.map(\.id).contains("compass"))
  }

  @Test func keepsTheOrderOfAnAppletThisBuildDoesNotHave() async {
    let store = makeStore(loaded(recent: ["retired", "garden"], pinned: ["retired"]))

    await store.send(\.view.tileTapped, "timer") {
      $0.order.recent = ["timer", "retired", "garden"]
    }
    await store.receive(\.delegate.open, "timer")

    #expect(
      shellStore.value(forKey: "launcher.v1", default: LauncherOrder())
        == LauncherOrder(pinned: ["retired"], recent: ["timer", "retired", "garden"])
    )
    #expect(store.state.tiles.map(\.id) == ["timer", "garden", "weather", "lights"])
  }
}
