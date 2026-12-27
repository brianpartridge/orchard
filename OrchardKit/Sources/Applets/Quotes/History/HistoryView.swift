import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: HistoryFeature.self)
struct HistoryView: View {
  @Bindable var store: StoreOf<HistoryFeature>
  @Environment(\.scenePhase) private var scenePhase

  /// The name of History, for its title and for the toolbar button on Today.
  static var title: Text {
    Text(
      "History",
      bundle: .module,
      comment: "Quotes: the toolbar button on Today and the title of the list of past quotes."
    )
  }

  var body: some View {
    VStack(spacing: 0) {
      filter
        .padding(.horizontal, Spacing.large)
        .padding(.vertical, Spacing.small)
      content
        .frame(maxHeight: .infinity)
    }
    .navigationTitle(Self.title)
    .task { await send(.task).finish() }
    .onChange(of: scenePhase) { _, phase in
      send(.scenePhaseChanged(phase))
    }
  }

  private var filter: some View {
    Picker(selection: $store.isFavoritesOnly.sending(\.view.favoritesOnlyChanged)) {
      Text("All", bundle: .module, comment: "Quotes: the History filter that shows every past day.")
        .tag(false)
      Text("Favourites", bundle: .module, comment: "Quotes: the History filter that shows only favourites.")
        .tag(true)
    } label: {
      Text("Show", bundle: .module, comment: "Quotes: the label of the filter of the History list.")
    }
    .pickerStyle(.segmented)
    .labelsHidden()
  }

  @ViewBuilder private var content: some View {
    switch store.emptyState {
    case .noDays:
      EmptyState(
        Text(
          "No quotes yet",
          bundle: .module,
          comment: "Quotes: the title on History when no day has a quote."
        ),
        systemImage: "clock.arrow.circlepath",
        message: Text(
          "Each day’s quote appears here.",
          bundle: .module,
          comment: "Quotes: the message on History when no day has a quote."
        )
      )
    case .noFavorites:
      EmptyState(
        Text(
          "No favourites yet",
          bundle: .module,
          comment: "Quotes: the title on History when the favourites filter is on and no day is a favourite."
        ),
        systemImage: "heart",
        message: Text(
          "Tap Favourite on a quote to keep it here.",
          bundle: .module,
          comment:
            "Quotes: the message on History when the favourites filter is on and no day is a favourite. Favourite is the button on Today."
        )
      )
    case nil:
      if let entries = store.entries {
        List(entries) { entry in
          row(entry)
        }
        .groupedListStyle()
      } else {
        ProgressView()
      }
    }
  }

  private func row(_ entry: HistoryFeature.Entry) -> some View {
    Button {
      send(.dayTapped(entry.day))
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
          if let date = entry.date {
            Text(date, format: Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt))
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          Text(entry.quote.text)
            .lineLimit(2)
          Text(entry.quote.author)
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if entry.isFavorite {
          Image(systemName: "heart.fill")
            .foregroundStyle(.tint)
            .accessibilityLabel(
              Text(
                "Favourite",
                bundle: .module,
                comment:
                  "Quotes: the button on Today that keeps a quote as a favourite, and what VoiceOver says for the heart on a favourite day in History."
              )
            )
        }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
  }
}
