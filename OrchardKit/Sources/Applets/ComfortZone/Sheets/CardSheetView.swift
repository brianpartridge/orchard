import ComposableArchitecture
import DesignSystem
import SwiftUI

/// The sheet of a card: the summary at the top, as the old
/// `DashboardSummaryHeader` showed it, Configure when the card has it, then
/// each section with its count.
@ViewAction(for: CardSheetFeature.self)
struct CardSheetView: View {
  @Bindable var store: StoreOf<CardSheetFeature>

  var body: some View {
    NavigationStack {
      List {
        Section {
          SheetSummaryHeader(card: store.summary)
        }
        if store.showsConfigure {
          Section {
            Button {
              send(.configureButtonTapped)
            } label: {
              Label {
                Text(
                  "Configure",
                  bundle: .module,
                  comment:
                    "Comfort Zone: in a card's sheet, opens the sheet that sets every accessory of the card's kind."
                )
              } icon: {
                Image(systemName: "slider.horizontal.3")
              }
            }
          }
        }
        ForEach(store.sections, id: \.kind) { section in
          Section {
            ForEach(section.rows) { row in
              SheetRowView(row: row)
            }
          } header: {
            Text(
              "\(section.kind.title) (\(section.rows.count))",
              bundle: .module,
              comment:
                "Comfort Zone: the header of a section in a card's sheet. The first value is the section, such as “On”, the second the number of accessories in it."
            )
          }
        }
      }
      .navigationTitle(store.title)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button {
            send(.doneButtonTapped)
          } label: {
            Text("Done", bundle: .module, comment: "Comfort Zone: the button that closes a card's sheet.")
          }
        }
      }
    }
    .task { await send(.task).finish() }
    .sheet(item: $store.scope(\.destination?.climate, action: \.destination.climate)) { sheet in
      ClimateSheetView(store: sheet)
    }
    .sheet(item: $store.scope(\.destination?.lights, action: \.destination.lights)) { sheet in
      LightsSheetView(store: sheet)
    }
  }
}

/// The summary at the top of a sheet: the card's symbol, its large value,
/// and the lines under it. It lists no names, because the sections do.
private struct SheetSummaryHeader: View {
  let card: CardSummary
  @Environment(\.locale) private var locale

  var body: some View {
    let lines = card.lines(locale: locale)
    let tint = card.tint.color
    HStack(alignment: .top, spacing: Spacing.large) {
      Image(systemName: card.symbol)
        .font(.cardSymbol)
        .foregroundStyle(tint)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: Spacing.xSmall) {
        Text(lines.value)
          .font(.cardValue)
        if let state = lines.state {
          Text(state)
            .font(.cardState)
            .foregroundStyle(tint)
        }
        if let caption = lines.caption {
          Text(caption)
            .font(.cardCaption)
            .foregroundStyle(.secondary)
        }
        if let detail = lines.detail {
          Text(detail)
            .font(.cardCaption)
            .foregroundStyle(.secondary)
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
      Spacer(minLength: 0)
    }
    .padding(.vertical, Spacing.xSmall)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(card.accessibilityLabel(locale: locale))
  }
}

/// An accessory in a sheet, with its symbol, and what it does for climate.
private struct SheetRowView: View {
  let row: SheetRow

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: Spacing.xxSmall) {
        Text(row.displayName)
        if let detail = row.detail {
          Text(detail)
            .font(.cardDetail)
            .foregroundStyle(.secondary)
        }
      }
    } icon: {
      Image(systemName: row.symbol)
        .foregroundStyle(row.tint.color)
    }
  }
}
