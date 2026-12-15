import AppletKit
import AppletRegistry
import Testing

@MainActor
@Suite
struct RegistryTests {
  @Test
  func everyManifestIsValid() {
    #expect(AppletManifest.violations(in: AppletRegistry.all.map(\.manifest)) == [])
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

  private func manifest(id: AppletID, capabilities: [AppletCapability] = []) -> AppletManifest {
    AppletManifest(id: id, displayName: "Test", symbol: "app", tint: .gray, capabilities: capabilities)
  }
}
