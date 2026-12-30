import AppletKit
import Dependencies
import Platform
import SwiftUI

@testable import Shell

/// Stand-ins for real applets, until the registry has some.
enum GardenApplet: Applet {
  static let manifest = AppletManifest(id: "garden", displayName: "Garden", symbol: "leaf", tint: .green)

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Garden")) { _ in false }
  }
}

enum WeatherApplet: Applet {
  static let manifest = AppletManifest(id: "weather", displayName: "Weather", symbol: "cloud", tint: .blue)

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Weather")) { _ in false }
  }
}

enum TimerApplet: Applet {
  static let manifest = AppletManifest(id: "timer", displayName: "Timer", symbol: "timer", tint: .orange)

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Timer")) { _ in false }
  }
}

/// An applet that needs something the Mac lacks.
enum LightsApplet: Applet {
  static let manifest = AppletManifest(
    id: "lights",
    displayName: "Lights",
    symbol: "lightbulb",
    tint: .yellow,
    platforms: [.iPhone, .iPad]
  )

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Lights")) { _ in false }
  }
}

/// An applet that keeps its links but has no tile.
enum CompassApplet: Applet {
  static let manifest = AppletManifest(
    id: "compass",
    displayName: "Compass",
    symbol: "safari",
    tint: .red,
    visibility: .hidden
  )

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Compass")) { _ in false }
  }
}

/// An applet that syncs with iCloud, and records each time the host prepares it.
enum HerbsApplet: Applet {
  static let manifest = AppletManifest(
    id: "herbs",
    displayName: "Herbs",
    symbol: "camera.macro",
    tint: .mint,
    capabilities: [.cloudSync(container: "iCloud.net.brianpartridge.orchard.herbs")],
    cloudCopyNote: "Your herbs come back from iCloud."
  )

  static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.hostLog.record("prepare herbs")
  }

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Herbs")) { _ in false }
  }
}

/// A second applet that syncs with iCloud, and records each time the host prepares it.
enum HarvestApplet: Applet {
  static let manifest = AppletManifest(
    id: "harvest",
    displayName: "Harvest",
    symbol: "basket",
    tint: .brown,
    capabilities: [.cloudSync(container: "iCloud.net.brianpartridge.orchard.harvest")],
    cloudCopyNote: "Your harvests come back from iCloud. The weights of past days do not come back."
  )

  static func prepareDependencies(_ dependencies: inout DependencyValues) {
    dependencies.hostLog.record("prepare harvest")
  }

  static func makeSession() -> AppletSession<Text> {
    AppletSession(rootView: Text(verbatim: "Harvest")) { _ in false }
  }
}

/// An iCloud account that a test controls: its status, and its changes.
final class TestCloudAccount: Sendable {
  private let isEnabled: Bool
  private let account: LockIsolated<CloudAccountStatus>
  private let asked = LockIsolated<[String]>([])
  private let stream: AsyncStream<Void>
  private let continuation: AsyncStream<Void>.Continuation

  /// - Parameter isEnabled: Whether the build has CloudKit.
  init(_ account: CloudAccountStatus, isEnabled: Bool = true) {
    self.isEnabled = isEnabled
    self.account = LockIsolated(account)
    (stream, continuation) = AsyncStream.makeStream()
  }

  /// The containers whose status was read, in order.
  var containersAsked: [String] { asked.value }

  /// The client. Its changes are one stream, so one screen listens.
  var client: CloudAccountClient {
    CloudAccountClient(
      isEnabledInThisBuild: { [isEnabled] in isEnabled },
      status: { [account, asked] container in
        asked.withValue { $0.append(container) }
        return account.value
      },
      changes: { [stream] in stream }
    )
  }

  /// Makes `status` the account's status, and tells the listener.
  func change(to status: CloudAccountStatus) {
    account.setValue(status)
    continuation.yield()
  }
}

extension AppletHost {
  /// A host with the five test applets, in this order.
  static func testApplets() -> AppletHost {
    AppletHost {
      [
        AnyApplet(GardenApplet.self),
        AnyApplet(WeatherApplet.self),
        AnyApplet(TimerApplet.self),
        AnyApplet(LightsApplet.self),
        AnyApplet(CompassApplet.self),
      ]
    }
  }
}
