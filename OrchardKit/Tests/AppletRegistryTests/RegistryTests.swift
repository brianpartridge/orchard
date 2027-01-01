import AppletKit
import AppletRegistry
import Foundation
import Testing

@MainActor
@Suite
struct RegistryTests {
  @Test
  func everyManifestIsValid() {
    #expect(AppletManifest.violations(in: AppletRegistry.all.map(\.manifest)) == [])
  }

  @Test
  func theOrderStartsWithCounterThenQuotes() {
    #expect(AppletRegistry.all.prefix(2).map(\.manifest.id) == ["counter", "quotes"])
  }

  @Test
  func counterIsRegistered() throws {
    let counter = try #require(AppletRegistry.all.first { $0.manifest.id == "counter" }).manifest

    #expect(String(localized: counter.displayName) == "Counter")
    #expect(counter.symbol == "plus.forwardslash.minus")
    #expect(counter.tint == .orange)
    #expect(counter.capabilities == [.cloudSync(container: "iCloud.net.brianpartridge.orchard.counter")])
    #expect(counter.cloudCopyNote.map { String(localized: $0) } == "Your counters come back from iCloud.")
    #expect(counter.platforms == [.iPhone, .iPad, .mac])
    #expect(counter.visibility == .visible)
  }

  @Test
  func quotesIsRegistered() throws {
    let quotes = try #require(AppletRegistry.all.first { $0.manifest.id == "quotes" }).manifest

    #expect(String(localized: quotes.displayName) == "Quotes")
    #expect(quotes.symbol == "quote.opening")
    #expect(quotes.tint == .indigo)
    #expect(
      quotes.capabilities == [
        .localNotifications(budget: 14),
        .backgroundRefresh(task: "refresh"),
        .cloudSync(container: "iCloud.net.brianpartridge.orchard.quotes"),
      ]
    )
    #expect(
      quotes.cloudCopyNote.map { String(localized: $0) }
        == "Your favorites come back from iCloud. The history of past days does not come back."
    )
    #expect(quotes.backgroundTaskIdentifiers == ["net.brianpartridge.orchard.quotes.refresh"])
    #expect(quotes.platforms == [.iPhone, .iPad, .mac])
    #expect(quotes.visibility == .visible)
  }

  @Test
  func homeKitBrowserIsRegistered() throws {
    let browser = try #require(AppletRegistry.all.first { $0.manifest.id == "homekitbrowser" }).manifest

    #expect(AppletRegistry.all.prefix(3).map(\.manifest.id) == ["counter", "quotes", "homekitbrowser"])
    #expect(String(localized: browser.displayName) == "HomeKit Browser")
    #expect(browser.symbol == "homekit")
    #expect(browser.tint == .teal)
    #expect(browser.capabilities == [])
    #expect(browser.syncsWithICloud == false)
    #expect(browser.platforms == [.iPhone, .iPad, .mac])
    #expect(browser.visibility == .visible)
  }

  @Test
  func comfortZoneIsRegistered() throws {
    let comfortZone = try #require(AppletRegistry.all.first { $0.manifest.id == "comfortzone" }).manifest

    #expect(
      AppletRegistry.all.prefix(4).map(\.manifest.id) == [
        "counter", "quotes", "homekitbrowser", "comfortzone",
      ]
    )
    #expect(String(localized: comfortZone.displayName) == "Comfort Zone")
    #expect(comfortZone.symbol == "sofa.fill")
    #expect(comfortZone.tint == .green)
    #expect(
      comfortZone.capabilities == [.cloudSync(container: "iCloud.net.brianpartridge.orchard.comfortzone")]
    )
    #expect(
      comfortZone.cloudCopyNote.map { String(localized: $0) }
        == "Your presets and favorite zones come back from iCloud."
    )
    #expect(comfortZone.syncsWithICloud == true)
    #expect(comfortZone.platforms == [.iPhone, .iPad, .mac])
    #expect(comfortZone.visibility == .visible)
  }

  @Test
  func acceptsBudgetsOfExactly64() {
    let manifests = [
      manifest(id: "counter", capabilities: [.localNotifications(budget: 50)]),
      manifest(id: "quotes", capabilities: [.localNotifications(budget: 14)]),
    ]

    #expect(AppletManifest.violations(in: manifests) == [])
  }

  @Test
  func findsRepeatedIDs() {
    let manifests = [manifest(id: "counter"), manifest(id: "quotes"), manifest(id: "counter")]

    #expect(AppletManifest.violations(in: manifests) == [.repeatedID("counter")])
  }

  @Test
  func findsABadID() {
    var manifests: [AppletManifest] = []
    withKnownIssue("A literal that is not an id reports an issue") {
      manifests = [manifest(id: "Counter")]
    }

    #expect(AppletManifest.violations(in: manifests) == [.badID("Counter")])
  }

  @Test
  func findsBudgetsOver64() {
    let manifests = [
      manifest(id: "counter", capabilities: [.localNotifications(budget: 50)]),
      manifest(id: "quotes", capabilities: [.localNotifications(budget: 14)]),
      manifest(id: "weather", capabilities: [.localNotifications(budget: 1)]),
    ]

    #expect(AppletManifest.violations(in: manifests) == [.notificationBudgetsOverLimit(total: 65)])
  }

  @Test
  func findsANegativeBudget() {
    let manifests = [
      manifest(id: "counter", capabilities: [.localNotifications(budget: 70)]),
      manifest(id: "quotes", capabilities: [.localNotifications(budget: -6)]),
    ]

    #expect(
      AppletManifest.violations(in: manifests) == [
        .negativeNotificationBudget("quotes"),
        .notificationBudgetsOverLimit(total: 70),
      ]
    )
  }

  @Test
  func infoPlistListsEveryTask() throws {
    let plist = try propertyList(at: "App/Info.plist")

    #expect(
      AppletManifest.infoPlistViolations(
        in: AppletRegistry.all.map(\.manifest),
        permittedTaskIdentifiers: plist["BGTaskSchedulerPermittedIdentifiers"] as? [String] ?? [],
        backgroundModes: plist["UIBackgroundModes"] as? [String] ?? []
      ) == []
    )
  }

  @Test
  func namesATaskAfterItsApplet() {
    let quotes = manifest(id: "quotes", capabilities: [.backgroundRefresh(task: "refresh")])

    #expect(quotes.backgroundTaskIdentifiers == ["net.brianpartridge.orchard.quotes.refresh"])
  }

  @Test
  func findsATaskThatInfoPlistDoesNotList() {
    let manifests = [manifest(id: "quotes", capabilities: [.backgroundRefresh(task: "refresh")])]

    #expect(
      AppletManifest.infoPlistViolations(
        in: manifests,
        permittedTaskIdentifiers: [],
        backgroundModes: ["fetch"]
      )
        == [.taskNotPermitted("net.brianpartridge.orchard.quotes.refresh")]
    )
  }

  @Test
  func findsATaskThatNoAppletNames() {
    #expect(
      AppletManifest.infoPlistViolations(
        in: [manifest(id: "quotes")],
        permittedTaskIdentifiers: ["net.brianpartridge.orchard.quotes.refresh"],
        backgroundModes: []
      ) == [.taskWithoutApplet("net.brianpartridge.orchard.quotes.refresh")]
    )
  }

  @Test
  func findsAMissingBackgroundMode() {
    let manifests = [manifest(id: "quotes", capabilities: [.backgroundRefresh(task: "refresh")])]

    #expect(
      AppletManifest.infoPlistViolations(
        in: manifests,
        permittedTaskIdentifiers: ["net.brianpartridge.orchard.quotes.refresh"],
        backgroundModes: ["remote-notification"]
      ) == [.missingBackgroundMode("fetch")]
    )
  }

  @Test
  func acceptsAMatchingInfoPlist() {
    let manifests = [manifest(id: "quotes", capabilities: [.backgroundRefresh(task: "refresh")])]

    #expect(
      AppletManifest.infoPlistViolations(
        in: manifests,
        permittedTaskIdentifiers: ["net.brianpartridge.orchard.quotes.refresh"],
        backgroundModes: ["fetch"]
      ) == []
    )
  }

  @Test
  func findsABadTaskName() {
    let manifests = [manifest(id: "quotes", capabilities: [.backgroundRefresh(task: "Daily.Refresh")])]

    #expect(AppletManifest.violations(in: manifests) == [.badTaskName("quotes", "Daily.Refresh")])
  }

  @Test
  func findsARepeatedTask() {
    let manifests = [
      manifest(
        id: "quotes",
        capabilities: [
          .backgroundRefresh(task: "refresh"),
          .backgroundRefresh(task: "refresh"),
          .backgroundRefresh(task: "refresh"),
        ]
      ),
      manifest(id: "counter", capabilities: [.backgroundRefresh(task: "refresh")]),
    ]

    #expect(
      AppletManifest.violations(in: manifests) == [
        .repeatedTask("quotes", "refresh"),
        .refreshTasksOverLimit(total: 2),
      ]
    )
  }

  @Test
  func findsRefreshTasksOverLimit() {
    let manifests = [
      manifest(id: "quotes", capabilities: [.backgroundRefresh(task: "refresh")]),
      manifest(id: "counter", capabilities: [.backgroundRefresh(task: "tidy")]),
    ]

    #expect(AppletManifest.violations(in: manifests) == [.refreshTasksOverLimit(total: 2)])
  }

  @Test
  func acceptsOneRefreshTask() {
    let manifests = [
      manifest(id: "quotes", capabilities: [.backgroundRefresh(task: "refresh")]),
      manifest(id: "counter"),
    ]

    #expect(AppletManifest.violations(in: manifests) == [])
  }

  @Test
  func acceptsASyncWithItsOwnContainerAndANote() {
    let manifests = [
      manifest(
        id: "counter",
        capabilities: [.cloudSync(container: "iCloud.net.brianpartridge.orchard.counter")],
        cloudCopyNote: "Your counters come back from iCloud."
      ),
      manifest(id: "quotes"),
    ]

    #expect(AppletManifest.violations(in: manifests) == [])
    #expect(manifests.map(\.syncsWithICloud) == [true, false])
  }

  @Test
  func findsAContainerOfAnotherApplet() {
    let manifests = [
      manifest(
        id: "counter",
        capabilities: [.cloudSync(container: "iCloud.net.brianpartridge.orchard.quotes")],
        cloudCopyNote: "Your counters come back from iCloud."
      ),
      manifest(
        id: "quotes",
        capabilities: [.cloudSync(container: "iCloud.net.brianpartridge.orchard")],
        cloudCopyNote: "Your favorites come back from iCloud."
      ),
    ]

    #expect(
      AppletManifest.violations(in: manifests) == [
        .badContainer("counter", "iCloud.net.brianpartridge.orchard.quotes"),
        .badContainer("quotes", "iCloud.net.brianpartridge.orchard"),
      ]
    )
  }

  @Test
  func findsASecondCloudSync() {
    let manifests = [
      manifest(
        id: "counter",
        capabilities: [
          .cloudSync(container: "iCloud.net.brianpartridge.orchard.counter"),
          .cloudSync(container: "iCloud.net.brianpartridge.orchard.counter"),
          .cloudSync(container: "iCloud.net.brianpartridge.orchard.counter"),
        ],
        cloudCopyNote: "Your counters come back from iCloud."
      )
    ]

    #expect(AppletManifest.violations(in: manifests) == [.repeatedCloudSync("counter")])
  }

  @Test
  func findsASyncWithoutANote() {
    let manifests = [
      manifest(
        id: "counter",
        capabilities: [.cloudSync(container: "iCloud.net.brianpartridge.orchard.counter")]
      )
    ]

    #expect(AppletManifest.violations(in: manifests) == [.missingCloudCopyNote("counter")])
  }

  @Test
  func findsANoteWithoutSync() {
    let manifests = [manifest(id: "counter", cloudCopyNote: "Your counters come back from iCloud.")]

    #expect(AppletManifest.violations(in: manifests) == [.cloudCopyNoteWithoutSync("counter")])
  }

  @Test
  func entitlementsListEveryContainer() throws {
    let entitlements = try propertyList(at: "App/Orchard.entitlements")
    let plist = try propertyList(at: "App/Info.plist")

    #expect(
      AppletManifest.entitlementsViolations(
        in: AppletRegistry.all.map(\.manifest),
        iCloudServices: entitlements["com.apple.developer.icloud-services"] as? [String] ?? [],
        iCloudContainers: entitlements["com.apple.developer.icloud-container-identifiers"] as? [String]
          ?? [],
        pushEnvironment: entitlements["aps-environment"] as? String,
        backgroundModes: plist["UIBackgroundModes"] as? [String] ?? []
      ) == []
    )
  }

  @Test
  func findsAContainerThatTheEntitlementsLack() {
    let manifests = [counterThatSyncs, quotesThatSyncs]

    #expect(
      AppletManifest.entitlementsViolations(
        in: manifests,
        iCloudServices: ["CloudKit"],
        iCloudContainers: ["iCloud.net.brianpartridge.orchard.counter"],
        pushEnvironment: "development",
        backgroundModes: ["fetch", "remote-notification"]
      ) == [.containerNotEntitled("iCloud.net.brianpartridge.orchard.quotes")]
    )
  }

  @Test
  func findsMissingCloudKit() {
    #expect(
      AppletManifest.entitlementsViolations(
        in: [counterThatSyncs],
        iCloudServices: [],
        iCloudContainers: ["iCloud.net.brianpartridge.orchard.counter"],
        pushEnvironment: "development",
        backgroundModes: ["remote-notification"]
      ) == [.missingCloudKit]
    )
  }

  @Test
  func findsMissingPush() {
    #expect(
      AppletManifest.entitlementsViolations(
        in: [counterThatSyncs],
        iCloudServices: ["CloudKit"],
        iCloudContainers: ["iCloud.net.brianpartridge.orchard.counter"],
        pushEnvironment: nil,
        backgroundModes: ["remote-notification"]
      ) == [.missingPush]
    )
  }

  @Test
  func findsAMissingRemoteNotificationMode() {
    #expect(
      AppletManifest.entitlementsViolations(
        in: [counterThatSyncs],
        iCloudServices: ["CloudKit"],
        iCloudContainers: ["iCloud.net.brianpartridge.orchard.counter"],
        pushEnvironment: "development",
        backgroundModes: ["fetch"]
      ) == [.missingBackgroundMode("remote-notification")]
    )
  }

  @Test
  func acceptsMatchingEntitlements() {
    #expect(
      AppletManifest.entitlementsViolations(
        in: [counterThatSyncs, quotesThatSyncs],
        iCloudServices: ["CloudKit"],
        iCloudContainers: [
          "iCloud.net.brianpartridge.orchard.counter",
          "iCloud.net.brianpartridge.orchard.quotes",
        ],
        pushEnvironment: "production",
        backgroundModes: ["fetch", "remote-notification"]
      ) == []
    )
  }

  @Test
  func needsNothingWhenNoAppletSyncs() {
    #expect(
      AppletManifest.entitlementsViolations(
        in: [manifest(id: "counter"), manifest(id: "quotes")],
        iCloudServices: [],
        iCloudContainers: [],
        pushEnvironment: nil,
        backgroundModes: []
      ) == []
    )
  }

  private var counterThatSyncs: AppletManifest {
    manifest(
      id: "counter",
      capabilities: [.cloudSync(container: "iCloud.net.brianpartridge.orchard.counter")],
      cloudCopyNote: "Your counters come back from iCloud."
    )
  }

  private var quotesThatSyncs: AppletManifest {
    manifest(
      id: "quotes",
      capabilities: [.cloudSync(container: "iCloud.net.brianpartridge.orchard.quotes")],
      cloudCopyNote: "Your favorites come back from iCloud."
    )
  }

  /// The property list at `path` in the repo.
  private func propertyList(at path: String) throws -> [String: Any] {
    // OrchardKit/Tests/AppletRegistryTests/RegistryTests.swift -> the repo.
    let repo = URL(filePath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let data = try Data(contentsOf: repo.appending(path: path))
    return try #require(
      try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    )
  }

  private func manifest(
    id: AppletID,
    capabilities: [AppletCapability] = [],
    cloudCopyNote: LocalizedStringResource? = nil
  ) -> AppletManifest {
    AppletManifest(
      id: id,
      displayName: "Test",
      symbol: "app",
      tint: .gray,
      capabilities: capabilities,
      cloudCopyNote: cloudCopyNote
    )
  }
}
