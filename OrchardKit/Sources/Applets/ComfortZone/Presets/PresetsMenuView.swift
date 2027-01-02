import DesignSystem
import SwiftUI

/// A zone's presets menu, as in the old `DashboardZoneRow`: `bookmark.fill`
/// when a preset fits the zone, else `bookmark`, and the presets that fit, in
/// name order, then "Manage Presets…". While the zone applies, it shows a
/// `ProgressView` and is off.
struct PresetsMenuView: View {
  let menu: DashboardFeature.PresetsMenu
  let onPresetTap: (Preset.ID) -> Void
  let onManagePresetsTap: () -> Void

  var body: some View {
    Menu {
      if menu.presets.isEmpty {
        Text(menu.noPresetsText)
      } else {
        ForEach(menu.presets) { preset in
          Button {
            onPresetTap(preset.id)
          } label: {
            Label(preset.name, systemImage: preset.symbol)
          }
        }
      }
      Divider()
      Button(action: onManagePresetsTap) {
        Label {
          Text(
            "Manage Presets…",
            bundle: .module,
            comment: "Comfort Zone: in a zone's presets menu, opens the list of every preset."
          )
        } icon: {
          Image(systemName: "slider.horizontal.3")
        }
      }
    } label: {
      Group {
        if menu.isApplying {
          ProgressView()
            .controlSize(.small)
        } else {
          Image(systemName: menu.symbol)
            .font(.groupAccessory)
            .foregroundStyle(.secondary)
        }
      }
      .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .disabled(menu.isApplying)
    .accessibilityLabel(
      Text(
        "Presets",
        bundle: .module,
        comment: "Comfort Zone: what VoiceOver reads for a zone's presets menu."
      )
    )
    .accessibilityValue(Text(menu.accessibilityValue))
  }
}
