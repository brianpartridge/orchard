import AppletKit
import ComfortZoneApplet
import CounterApplet
import HomeKitBrowserApplet
import QuotesApplet

/// The only list of every applet. Adding an applet adds one line here.
@MainActor
public enum AppletRegistry {
  /// Every applet in the order in which it was added to the app. This is the
  /// order of the launcher, so a new applet goes at the end, never between two
  /// others.
  public static let all: [AnyApplet] = [
    AnyApplet(CounterApplet.self),
    AnyApplet(QuotesApplet.self),
    AnyApplet(HomeKitBrowserApplet.self),
    AnyApplet(ComfortZoneApplet.self),
  ]
}
