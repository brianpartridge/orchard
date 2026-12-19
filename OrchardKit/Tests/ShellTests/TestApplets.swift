import AppletKit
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
