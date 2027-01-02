import DesignSystem
import SwiftUI

/// The full card of an expanded zone. It grows with its text, so it never
/// cuts it, also at the largest Dynamic Type size, and it is never wider
/// than its zone's row.
struct ZoneCardView: View {
  let card: CardSummary
  @Environment(\.locale) private var locale
  @ScaledMetric(relativeTo: .body) private var width: CGFloat = 260

  var body: some View {
    let lines = card.lines(locale: locale)
    let tint = card.tint.color
    VStack(alignment: .leading, spacing: Spacing.medium) {
      Image(systemName: card.symbol)
        .font(.cardSymbol)
        .foregroundStyle(tint)
      VStack(alignment: .leading, spacing: Spacing.xSmall) {
        Text(lines.value)
          .font(.cardValue)
          .foregroundStyle(lines.valueIsActive ? .primary : .secondary)
        if let caption = lines.caption {
          Text(caption)
            .font(.cardCaption)
            .foregroundStyle(.secondary)
        }
        if let state = lines.state {
          Text(state)
            .font(.cardState)
            .foregroundStyle(tint)
        }
        if let detail = lines.detail {
          Text(detail)
            .font(.cardDetail)
            .foregroundStyle(.secondary)
        }
      }
      if !lines.names.shown.isEmpty {
        VStack(alignment: .leading, spacing: Spacing.xxSmall) {
          // By position, because two accessories of a room can share a name.
          ForEach(Array(lines.names.shown.enumerated()), id: \.offset) { _, name in
            Text(name)
              .font(.cardDetail)
              .foregroundStyle(.secondary)
          }
          if let more = lines.names.moreText {
            Text(more)
              .font(.cardMore)
              .foregroundStyle(.tertiary)
          }
        }
      }
      if let warning = lines.warning {
        Label {
          Text(warning)
        } icon: {
          Image(systemName: "exclamationmark.triangle.fill")
        }
        .font(.cardWarning)
        .foregroundStyle(.attention)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(Spacing.large)
    // The container is the row that scrolls sideways, with `Spacing.large`
    // on each side in `ZoneRowView`.
    .containerRelativeFrame(.horizontal, alignment: .topLeading) { length, _ in
      max(0, min(width, length - 2 * Spacing.large))
    }
    .tintedCard(tint, cornerRadius: Spacing.cardCornerRadius)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(card.accessibilityLabel(locale: locale))
  }
}

/// The small tinted icon of a card, when its zone is collapsed.
struct ZoneCardIcon: View {
  let card: CardSummary
  @Environment(\.locale) private var locale
  @ScaledMetric(relativeTo: .body) private var size: CGFloat = 48

  var body: some View {
    let tint = card.tint.color
    Image(systemName: card.symbol)
      .font(.cardSymbolSmall)
      .foregroundStyle(tint)
      .frame(width: size, height: size)
      .tintedCard(tint, cornerRadius: Spacing.cornerRadius)
      .accessibilityLabel(card.accessibilityLabel(locale: locale))
  }
}

extension ZoneTint {
  /// The color of the tint, from `DesignSystem`.
  var color: Color {
    switch self {
    case .heating: .heating
    case .readyToHeat: .readyToHeat
    case .cooling: .cooling
    case .readyToCool: .readyToCool
    case .fans: .fansRunning
    case .electricHeating: .electricHeating
    case .combinedHeating: .combinedHeating
    case .warning: .attention
    case .inactive: .inactive
    case .lightOn: .lightOn
    case .lightDimmed: .lightDimmed
    case .valveOpen: .valveOpen
    case .unlocked: .unlocked
    case .locked: .locked
    }
  }
}
