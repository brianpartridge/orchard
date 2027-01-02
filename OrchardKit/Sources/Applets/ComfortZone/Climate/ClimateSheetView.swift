import ComposableArchitecture
import DesignSystem
import SwiftUI

/// The climate sheet, as the old `ClimateControlSheet` showed it: the text, a
/// grid of the configurations, the settings, and Applies to.
@ViewAction(for: ClimateSheetFeature.self)
struct ClimateSheetView: View {
  @Bindable var store: StoreOf<ClimateSheetFeature>

  /// The narrowest a configuration's button gets, so the grid has fewer
  /// columns at larger text sizes.
  @ScaledMetric(relativeTo: .subheadline) private var configurationMinimumWidth: CGFloat = 130
  /// The least height of a configuration's button. It grows with its text.
  @ScaledMetric(relativeTo: .subheadline) private var configurationMinimumHeight: CGFloat = 96

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: Spacing.xLarge) {
          Text(
            "Choose a configuration to apply to all applicable accessories in \(store.zone.name).",
            bundle: .module,
            comment: "Comfort Zone: the text at the top of the climate sheet. The value is the zone."
          )
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .padding(.horizontal, Spacing.xSmall)

          configurations
          if store.showsSettings {
            settings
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

  private var configurations: some View {
    LazyVGrid(
      columns: [GridItem(.adaptive(minimum: configurationMinimumWidth), spacing: Spacing.medium)],
      spacing: Spacing.medium
    ) {
      ForEach(ClimateConfiguration.allCases, id: \.rawValue) { configuration in
        let canChoose = store.state.canChoose(configuration)
        let isSelected = canChoose && configuration == store.configuration
        let tint = configuration.tint.color
        Button {
          send(.configurationTapped(configuration))
        } label: {
          VStack(spacing: Spacing.small) {
            Image(systemName: configuration.symbol)
              .font(.cardSymbol)
              .foregroundStyle(tint)
              .accessibilityHidden(true)
            Text(configuration.label)
              .font(.subheadline.weight(.semibold))
              .multilineTextAlignment(.center)
          }
          .padding(Spacing.small)
          .frame(maxWidth: .infinity, minHeight: configurationMinimumHeight)
          .background(
            RoundedRectangle(cornerRadius: Spacing.groupCornerRadius)
              .fill(tint.opacity(isSelected ? 0.25 : 0.08))
          )
          .overlay(
            RoundedRectangle(cornerRadius: Spacing.groupCornerRadius)
              .strokeBorder(tint.opacity(isSelected ? 0.9 : 0.3), lineWidth: isSelected ? 2 : 1)
          )
          .opacity(canChoose ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!canChoose)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
      }
    }
  }

  private var settings: some View {
    VStack(alignment: .leading, spacing: Spacing.large) {
      Text(
        "Parameters",
        bundle: .module,
        comment: "Comfort Zone: the header above the settings of a climate configuration or a lights mode."
      )
      .font(.headline)
      if store.showsTarget {
        TargetStepper(title: store.targetTitle, value: store.state.text(of: .primary)) { up in
          send(.targetStepped(.primary, up: up))
        }
      }
      if store.showsRadiatorTarget {
        TargetStepper(title: store.radiatorTargetTitle, value: store.state.text(of: .radiator)) { up in
          send(.targetStepped(.radiator, up: up))
        }
      }
      if store.showsFanSpeed {
        fanSpeed
        if store.showsOscillation {
          Toggle(isOn: $store.settings.oscillates.sending(\.view.oscillationChanged)) {
            Text(
              "Oscillate",
              bundle: .module,
              comment: "Comfort Zone: in the climate sheet, whether the fans swing from side to side."
            )
          }
        }
      }
    }
    .padding(Spacing.medium)
    .background(RoundedRectangle(cornerRadius: Spacing.cornerRadius).fill(.background.secondary))
  }

  private var fanSpeed: some View {
    VStack(alignment: .leading, spacing: Spacing.xSmall) {
      Text(
        "Fan speed",
        bundle: .module,
        comment: "Comfort Zone: in the climate sheet, the speed of the fans."
      )
      .font(.subheadline)
      .foregroundStyle(.secondary)
      Picker(selection: $store.settings.fanSpeed.sending(\.view.fanSpeedChanged)) {
        ForEach(store.fanSpeeds, id: \.rawValue) { speed in
          Text(speed.label).tag(speed)
        }
      } label: {
        Text(
          "Fan speed",
          bundle: .module,
          comment: "Comfort Zone: in the climate sheet, the speed of the fans."
        )
      }
      .pickerStyle(.segmented)
    }
  }

  private var appliesTo: some View {
    VStack(alignment: .leading, spacing: Spacing.xSmall) {
      Text(
        "Applies to",
        bundle: .module,
        comment: "Comfort Zone: the header above the accessories that the chosen settings change."
      )
      .font(.headline)
      ForEach(store.appliesTo) { accessory in
        HStack(spacing: Spacing.small) {
          Image(systemName: accessory.kind.symbol)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
          Text(accessory.displayName)
            .font(.subheadline)
          Spacer()
          Text(accessory.kind.label)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, Spacing.xxSmall)
      }
    }
  }
}

/// A target, with a button that lowers it and one that raises it by 1 degree,
/// as the old `TemperatureStepper`. VoiceOver reads it as one adjustable value.
private struct TargetStepper: View {
  let title: String
  let value: String
  let step: (_ up: Bool) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: Spacing.xSmall) {
      Text(title)
        .font(.subheadline)
        .foregroundStyle(.secondary)
      HStack(spacing: Spacing.medium) {
        Button {
          step(false)
        } label: {
          Image(systemName: "minus.circle.fill")
            .font(.title)
        }
        .buttonStyle(.plain)
        Text(value)
          .font(.cardValue)
          .monospacedDigit()
        Button {
          step(true)
        } label: {
          Image(systemName: "plus.circle.fill")
            .font(.title)
        }
        .buttonStyle(.plain)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(title))
    .accessibilityValue(Text(value))
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: step(true)
      case .decrement: step(false)
      @unknown default: break
      }
    }
  }
}
