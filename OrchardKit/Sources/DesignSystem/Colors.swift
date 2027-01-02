import SwiftUI

extension ShapeStyle where Self == Color {
  /// The fill of a count badge, the same red as the app icon's badge.
  public static var badgeFill: Color { .red }

  /// The text on a count badge.
  public static var badgeText: Color { .white }

  /// The symbol on an applet tile, drawn on the applet's tint.
  public static var tileSymbol: Color { .white }

  /// The fill under a control while the pointer is over it.
  public static var pointerHighlight: Color { .primary.opacity(0.08) }

  /// The fill of a notice over content that is not live, such as an open
  /// snapshot in HomeKit Browser.
  public static var noticeFill: Color { .yellow.opacity(0.18) }
}

// The tints of a home's climate, lights, valves and locks, named for what
// they mean. They are the colors of the old HomeKit Browser's Dashboard.
extension ShapeStyle where Self == Color {
  /// Something heats, or is set to heat with oil.
  public static var heating: Color { .orange }

  /// A thermostat is set to heat, and nothing heats yet.
  public static var readyToHeat: Color { .orange.opacity(0.55) }

  /// Something cools, or is set to cool.
  public static var cooling: Color { .blue }

  /// A thermostat is set to cool, and nothing cools yet.
  public static var readyToCool: Color { .blue.opacity(0.55) }

  /// Only fans run, or are set to run.
  public static var fansRunning: Color { .teal }

  /// Heat pumps are set to heat with electricity.
  public static var electricHeating: Color { .yellow }

  /// Radiators and heat pumps are set to heat together.
  public static var combinedHeating: Color { .red }

  /// Something needs a look: units heat and cool at once, or a lock is jammed.
  public static var attention: Color { .yellow }

  /// Nothing runs, is on, or is open; or everything is set to off.
  public static var inactive: Color { .gray }

  /// A light is on, or lights are set to on.
  public static var lightOn: Color { .yellow }

  /// Lights are set to dim.
  public static var lightDimmed: Color { .orange }

  /// A valve is open.
  public static var valveOpen: Color { .cyan }

  /// A lock is unlocked.
  public static var unlocked: Color { .orange }

  /// Every lock is locked.
  public static var locked: Color { .green }
}
