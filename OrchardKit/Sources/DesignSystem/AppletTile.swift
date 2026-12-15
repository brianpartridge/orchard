import SwiftUI

/// One applet in the launcher: its symbol on its tint, its name, and an optional badge.
///
/// The tile is a button. VoiceOver reads the name and the badge count, and the
/// pointer highlights it on iPad and Mac. The shell adds its own context menu.
public struct AppletTile: View {
  private let title: Text
  private let symbol: String
  private let tint: Color
  private let badgeCount: Int
  private let action: () -> Void

  @ScaledMetric(relativeTo: .title) private var iconSize: CGFloat = 60

  /// - Parameters:
  ///   - title: The applet's display name.
  ///   - symbol: The name of an SF Symbol.
  ///   - tint: The applet's colour, behind the symbol.
  ///   - badgeCount: The applet's own count. Zero or less shows no badge.
  ///   - action: Opens the applet.
  public init(
    _ title: Text,
    symbol: String,
    tint: Color,
    badgeCount: Int = 0,
    action: @escaping () -> Void
  ) {
    self.title = title
    self.symbol = symbol
    self.tint = tint
    self.badgeCount = badgeCount
    self.action = action
  }

  public var body: some View {
    Button(action: action) {
      VStack(spacing: Spacing.small) {
        Image(systemName: symbol)
          .font(.tileSymbol)
          .foregroundStyle(.tileSymbol)
          .frame(width: iconSize, height: iconSize)
          .background(tint.gradient, in: .rect(cornerRadius: Spacing.cornerRadius))
          .overlay(alignment: .topTrailing) {
            if let badge = BadgeText.text(for: badgeCount) {
              BadgeView(text: badge)
                .alignmentGuide(.top) { $0[VerticalAlignment.center] }
                .alignmentGuide(.trailing) { $0[HorizontalAlignment.center] }
            }
          }
        title
          .font(.tileTitle)
          .foregroundStyle(.primary)
          .multilineTextAlignment(.center)
          .lineLimit(2)
      }
      .frame(maxWidth: .infinity)
      .padding(Spacing.small)
      .contentShape(.rect(cornerRadius: Spacing.cornerRadius))
    }
    .buttonStyle(.plain)
    .pointerHover()
    .accessibilityLabel(title)
    .accessibilityValue(accessibilityValue)
  }

  private var accessibilityValue: Text {
    guard badgeCount > 0 else { return Text(verbatim: "") }
    return Text(
      "\(badgeCount) new",
      bundle: .module,
      comment: "VoiceOver value of an applet tile with a badge."
    )
  }
}

private struct BadgeView: View {
  let text: String

  @ScaledMetric(relativeTo: .caption2) private var horizontalPadding = Spacing.xSmall + Spacing.xxSmall
  @ScaledMetric(relativeTo: .caption2) private var verticalPadding = Spacing.xxSmall
  @ScaledMetric(relativeTo: .caption2) private var minWidth: CGFloat = 20

  var body: some View {
    Text(verbatim: text)
      .font(.badge)
      .foregroundStyle(.badgeText)
      .padding(.horizontal, horizontalPadding)
      .padding(.vertical, verticalPadding)
      .frame(minWidth: minWidth)
      .background(.badgeFill, in: .capsule)
  }
}
