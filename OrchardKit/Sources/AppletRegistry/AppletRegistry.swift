import AppletKit
import CounterApplet

/// The only list of every applet. Adding an applet adds one line here.
@MainActor
public enum AppletRegistry {
  public static let all: [AnyApplet] = [
    AnyApplet(CounterApplet.self)
  ]
}
