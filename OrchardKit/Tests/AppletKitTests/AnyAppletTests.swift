import AppletKit
import Dependencies
import SwiftUI
import Testing
import URLRouting

@MainActor
@Suite
struct AnyAppletTests {
  @Test
  func givesItsManifest() {
    let applet = AnyApplet(GreetingApplet.self)

    #expect(applet.manifest.id == "greeting")
    #expect(applet.manifest.capabilities == [.localNotifications(budget: 2)])
    #expect(applet.manifest.platforms == [.iPhone, .iPad, .mac])
    #expect(applet.manifest.visibility == .visible)
  }

  @Test
  func addsItsOwnDependencies() {
    let applet = AnyApplet(GreetingApplet.self)
    var dependencies = DependencyValues()

    applet.prepareDependencies(&dependencies)

    #expect(dependencies.greeting == "Hello from the applet")
  }

  @Test
  func makesItsSessionInsideTheScope() {
    let applet = AnyApplet(GreetingApplet.self)

    let session = withDependencies {
      applet.prepareDependencies(&$0)
    } operation: {
      applet.makeSession()
    }

    #expect(session.open(URLRequestData(path: "Hello from the applet")))
    #expect(!session.open(URLRequestData(path: "Hello")))
  }

  @Test
  func forwardsScopeWillEnd() {
    let applet = AnyApplet(GreetingApplet.self)
    let ended = LockIsolated<[String]>([])

    withDependencies {
      applet.prepareDependencies(&$0)
      $0.endedScopes = ended
    } operation: {
      applet.scopeWillEnd()
    }

    #expect(ended.value == ["Hello from the applet"])
  }
}

/// An applet that adds a dependency of its own and builds its session from it.
private enum GreetingApplet: Applet {
  static let manifest = AppletManifest(
    id: "greeting",
    displayName: "Greeting",
    symbol: "hand.wave",
    tint: .blue,
    capabilities: [.localNotifications(budget: 2)]
  )

  static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.greeting = "Hello from the applet"
  }

  static func makeSession() -> AppletSession<Text> {
    @Dependency(\.greeting) var greeting
    return AppletSession(rootView: Text(greeting)) { link in
      link.path.joined(separator: "/") == greeting
    }
  }

  /// Records the greeting of the scope that it runs in.
  static func scopeWillEnd() {
    @Dependency(\.greeting) var greeting
    @Dependency(\.endedScopes) var ended
    ended.withValue { $0.append(greeting) }
  }
}

private enum GreetingKey: TestDependencyKey {
  static let testValue = "Hello from the test"
}

private enum EndedScopesKey: TestDependencyKey {
  static var testValue: LockIsolated<[String]> { LockIsolated([]) }
}

extension DependencyValues {
  fileprivate var greeting: String {
    get { self[GreetingKey.self] }
    set { self[GreetingKey.self] = newValue }
  }

  fileprivate var endedScopes: LockIsolated<[String]> {
    get { self[EndedScopesKey.self] }
    set { self[EndedScopesKey.self] = newValue }
  }
}
