import DesignSystem
import SwiftUI

/// A zone's row: a header that expands or collapses it, with the presets
/// menu and the star, then a small icon for each card when it is collapsed, or the full
/// cards in a row that scrolls sideways when it is expanded.
struct ZoneRowView: View {
  let row: DashboardFeature.ZoneRow
  let onHeaderTap: () -> Void
  let onCollapsedCardTap: () -> Void
  let onCardTap: (CardKind) -> Void
  let onPresetTap: (Preset.ID) -> Void
  let onManagePresetsTap: () -> Void
  let onStarTap: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: Spacing.medium) {
        header
        if let menu = row.presetsMenu {
          PresetsMenuView(menu: menu, onPresetTap: onPresetTap, onManagePresetsTap: onManagePresetsTap)
        }
        if let isFavorite = row.isFavorite {
          star(isFavorite: isFavorite)
        }
      }
      .padding(.horizontal, Spacing.large)
      .padding(.vertical, Spacing.medium)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: Spacing.medium) {
          ForEach(row.cards, id: \.kind) { card in
            if row.isExpanded {
              Button {
                onCardTap(card.kind)
              } label: {
                ZoneCardView(card: card)
              }
              .buttonStyle(.plain)
              .accessibilityHint(
                Text(
                  "Shows every accessory of the card.",
                  bundle: .module,
                  comment: "Comfort Zone: what a tap on a card of an expanded zone does."
                )
              )
            } else {
              Button(action: onCollapsedCardTap) {
                ZoneCardIcon(card: card)
              }
              .buttonStyle(.plain)
              .accessibilityHint(
                Text(
                  "Expands the zone.",
                  bundle: .module,
                  comment: "Comfort Zone: what a tap on a card's icon does."
                )
              )
            }
          }
        }
        .padding(.horizontal, Spacing.large)
        .padding(.bottom, row.isExpanded ? Spacing.large : Spacing.medium)
      }
    }
    .groupPanel()
  }

  /// The star, as in the old `DashboardZoneRow`: filled and yellow for a
  /// favorite, else an outline.
  private func star(isFavorite: Bool) -> some View {
    Button(action: onStarTap) {
      Image(systemName: isFavorite ? "star.fill" : "star")
        .font(.groupAccessory)
        .foregroundStyle(isFavorite ? Color.favorite : Color.secondary)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(
      Text(
        "Favorite",
        bundle: .module,
        comment: "Comfort Zone: what VoiceOver reads for the star of a zone, which puts the zone first."
      )
    )
    .accessibilityAddTraits(isFavorite ? .isSelected : [])
  }

  private var header: some View {
    Button(action: onHeaderTap) {
      HStack(spacing: Spacing.medium) {
        Image(systemName: "chevron.right")
          .font(.groupAccessory)
          .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
          .foregroundStyle(.secondary)
          .accessibilityHidden(true)
        Image(systemName: "square.stack.3d.up")
          .font(.groupSymbol)
          .foregroundStyle(.tint)
          .accessibilityHidden(true)
        Text(row.name)
          .font(.groupTitle)
          .multilineTextAlignment(.leading)
        if row.showsWarning {
          Image(systemName: "exclamationmark.triangle.fill")
            .font(.groupAccessory)
            .foregroundStyle(.attention)
            .accessibilityLabel(
              Text(
                "Heating and cooling at once",
                bundle: .module,
                comment:
                  "Comfort Zone: what VoiceOver reads for the warning of a zone where units heat and cool at once."
              )
            )
        }
        Spacer(minLength: 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityValue(
      row.isExpanded
        ? Text(
          "Expanded",
          bundle: .module,
          comment: "Comfort Zone: VoiceOver's state of a zone that shows its cards."
        )
        : Text(
          "Collapsed",
          bundle: .module,
          comment: "Comfort Zone: VoiceOver's state of a zone that shows only icons."
        )
    )
  }
}
