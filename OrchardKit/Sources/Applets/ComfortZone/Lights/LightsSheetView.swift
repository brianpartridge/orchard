import ComposableArchitecture
import DesignSystem
import SwiftUI

/// The lights sheet, as the old `LightsControlSheet` showed it: the text, a
/// grid of the modes, the brightness for Dim, and Applies to.
@ViewAction(for: LightsSheetFeature.self)
struct LightsSheetView: View {
  @Bindable var store: StoreOf<LightsSheetFeature>

  /// The narrowest a mode's button gets, so the grid has fewer columns at
  /// larger text sizes.
  @ScaledMetric(relativeTo: .subheadline) private var modeMinimumWidth: CGFloat = 130
  /// The least height of a mode's button. It grows with its text.
  @ScaledMetric(relativeTo: .subheadline) private var modeMinimumHeight: CGFloat = 96

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: Spacing.xLarge) {
          Text(
            "Choose a configuration to apply to all lights in \(store.zone.name).",
            bundle: .module,
            comment: "Comfort Zone: the text at the top of the lights sheet. The value is the zone."
          )
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .padding(.horizontal, Spacing.xSmall)

          modes
          if store.showsBrightness {
            brightness
          }
          if let savePreset = store.scope(\.savePreset, action: \.savePreset) {
            SavePresetButton(store: savePreset, zoneName: store.zone.name, isEnabled: store.canSavePreset)
          }
          appliesTo
        }
        .padding(Spacing.large)
      }
      .navigationTitle(store.title)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            send(.cancelButtonTapped)
          } label: {
            Text(
              "Cancel",
              bundle: .module,
              comment:
                "Comfort Zone: closes the sheet that Configure opened, or the alert that names a preset, and changes nothing."
            )
          }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button {
            send(.applyButtonTapped)
          } label: {
            Text(
              "Apply",
              bundle: .module,
              comment:
                "Comfort Zone: in the sheet that Configure opened, applies the chosen settings to the zone."
            )
          }
          .disabled(!store.canApply)
        }
      }
    }
  }

  private var modes: some View {
    LazyVGrid(
      columns: [GridItem(.adaptive(minimum: modeMinimumWidth), spacing: Spacing.medium)],
      spacing: Spacing.medium
    ) {
      ForEach(LightsMode.allCases, id: \.rawValue) { mode in
        let isSelected = mode == store.mode
        let tint = mode.tint.color
        Button {
          send(.modeTapped(mode))
        } label: {
          VStack(spacing: Spacing.small) {
            Image(systemName: mode.symbol)
              .font(.cardSymbol)
              .foregroundStyle(tint)
              .accessibilityHidden(true)
            Text(mode.label)
              .font(.subheadline.weight(.semibold))
              .multilineTextAlignment(.center)
          }
          .padding(Spacing.small)
          .frame(maxWidth: .infinity, minHeight: modeMinimumHeight)
          .background(
            RoundedRectangle(cornerRadius: Spacing.groupCornerRadius)
              .fill(tint.opacity(isSelected ? 0.25 : 0.08))
          )
          .overlay(
            RoundedRectangle(cornerRadius: Spacing.groupCornerRadius)
              .strokeBorder(tint.opacity(isSelected ? 0.9 : 0.3), lineWidth: isSelected ? 2 : 1)
          )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
      }
    }
  }

  private var brightness: some View {
    VStack(alignment: .leading, spacing: Spacing.medium) {
      Text(
        "Parameters",
        bundle: .module,
        comment: "Comfort Zone: the header above the settings of a climate configuration or a lights mode."
      )
      .font(.headline)
      VStack(alignment: .leading, spacing: Spacing.xSmall) {
        HStack {
          Text(
            "Brightness",
            bundle: .module,
            comment: "Comfort Zone: the brightness that Dim sets, in percent."
          )
          Spacer()
          Text(store.brightnessPercent, format: .percent)
            .monospacedDigit()
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        Slider(value: $store.brightness.sending(\.view.brightnessChanged), in: 1...100, step: 1) {
          Text(
            "Brightness",
            bundle: .module,
            comment: "Comfort Zone: the brightness that Dim sets, in percent."
          )
        }
        // A slider reads its place in the range, so 50 would be read as 49%.
        .accessibilityValue(Text(store.brightnessPercent, format: .percent))
      }
    }
    .padding(Spacing.medium)
    .background(RoundedRectangle(cornerRadius: Spacing.cornerRadius).fill(.background.secondary))
  }

  private var appliesTo: some View {
    VStack(alignment: .leading, spacing: Spacing.xSmall) {
      Text(
        "Applies to",
        bundle: .module,
        comment: "Comfort Zone: the header above the accessories that the chosen settings change."
      )
      .font(.headline)
      ForEach(store.lights) { light in
        HStack(spacing: Spacing.small) {
          Image(systemName: "lightbulb")
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
          Text(light.displayName)
            .font(.subheadline)
          Spacer()
          if light.canDim {
            Text(
              "Dimmable",
              bundle: .module,
              comment: "Comfort Zone: in Applies to, a light that has a brightness."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }
        .padding(.vertical, Spacing.xxSmall)
      }
    }
  }
}
