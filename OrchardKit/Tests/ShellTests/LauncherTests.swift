import AppletKit
import ComposableArchitecture
@_spi(AppletHost) import Platform
import SwiftUI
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

  /// Thirteen tiles, one more than the launcher shows without search.
  let manyTiles = [
    Tile(AppletManifest(id: "cafe", displayName: "Café", symbol: "cup.and.saucer", tint: .brown)),
    Tile(AppletManifest(id: "ete", displayName: "Été", symbol: "sun.max", tint: .yellow)),
    Tile(AppletManifest(id: "garden", displayName: "Garden", symbol: "leaf", tint: .green)),
    Tile(AppletManifest(id: "weather", displayName: "Weather", symbol: "cloud", tint: .blue)),
    Tile(AppletManifest(id: "timer", displayName: "Timer", symbol: "timer", tint: .orange)),
    Tile(AppletManifest(id: "lights", displayName: "Lights", symbol: "lightbulb", tint: .yellow)),
    Tile(AppletManifest(id: "compass", displayName: "Compass", symbol: "safari", tint: .red)),
    Tile(AppletManifest(id: "library", displayName: "Library", symbol: "books.vertical", tint: .brown)),
    Tile(AppletManifest(id: "almanac", displayName: "Almanac", symbol: "calendar", tint: .gray)),
    Tile(AppletManifest(id: "counter", displayName: "Counter", symbol: "number", tint: .purple)),
    Tile(AppletManifest(id: "quotes", displayName: "Quotes", symbol: "quote.bubble", tint: .indigo)),
    Tile(AppletManifest(id: "attic", displayName: "Attic", symbol: "house", tint: .gray)),
    Tile(AppletManifest(id: "kitchen", displayName: "Kitchen", symbol: "fork.knife", tint: .mint)),
  ]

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
      $0.destination = .settings(SettingsFeature.State())
    }
  }

  @Test func doneClosesSettings() async {
    var state = loaded()
    state.destination = .settings(SettingsFeature.State())
    let store = makeStore(state)

    await store.send(\.destination.settings.view.doneButtonTapped)
    await store.receive(\.destination.dismiss) {
      $0.destination = nil
    }
  }

  @Test func infoOpensTheAppletsInfo() async {
    let store = makeStore(loaded())

    await store.send(\.view.infoTapped, "timer") {
      $0.destination = .info(AppletInfoFeature.State(tile: Tile(TimerApplet.manifest)))
    }
  }

  @Test func searchAppearsAfterTwelveApplets() async {
    let twelve = makeStore(LauncherFeature.State(applets: Array(manyTiles.prefix(12))))
    #expect(!twelve.state.isSearchable)
    // Without the field, text left from before filters nothing.
    await twelve.send(\.view.searchChanged, "zzz") {
      $0.searchText = "zzz"
    }
    #expect(twelve.state.tiles.count == 12)

    let thirteen = makeStore(LauncherFeature.State(applets: manyTiles))
    #expect(thirteen.state.isSearchable)
    await thirteen.send(\.view.searchChanged, "zzz") {
      $0.searchText = "zzz"
    }
    #expect(thirteen.state.tiles.isEmpty)
    #expect(thirteen.state.hasNoMatches)
  }

  @Test func searchIgnoresCaseAndAccents() async {
    let store = makeStore(LauncherFeature.State(applets: manyTiles))

    await store.send(\.view.searchChanged, "cafe") {
      $0.searchText = "cafe"
    }
    #expect(store.state.tiles.map(\.id) == ["cafe"])

    await store.send(\.view.searchChanged, "ÉTÉ ") {
      $0.searchText = "ÉTÉ "
    }
    #expect(store.state.tiles.map(\.id) == ["ete"])

    await store.send(\.view.searchChanged, "") {
      $0.searchText = ""
    }
    #expect(store.state.tiles.count == 13)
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
