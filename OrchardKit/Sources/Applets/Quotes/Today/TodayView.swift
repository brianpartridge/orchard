import ComposableArchitecture
import DesignSystem
import SwiftUI

@ViewAction(for: TodayFeature.self)
struct TodayView: View {
  let store: StoreOf<TodayFeature>
  @Environment(\.scenePhase) private var scenePhase

  var body: some View {
    content
      .navigationTitle(title)
      .task { await send(.task).finish() }
      .onChange(of: scenePhase) { _, phase in
        send(.scenePhaseChanged(phase))
      }
  }

  @ViewBuilder private var content: some View {
    if let page = store.page {
      ScrollView {
        VStack(alignment: .leading, spacing: Spacing.xLarge) {
          if let entry = page.entry {
            card(entry)
          } else {
            EmptyState(
              Text(
                "No quote for this day",
                bundle: .module,
                comment: "Quotes: the title on Today when the day has no quote."
              ),
              systemImage: "quote.opening"
            )
          }
          if !page.isMorningQuoteOn {
            morningQuoteOff
          }
        }
        .padding(Spacing.large)
        .frame(maxWidth: 640, alignment: .leading)
        .frame(maxWidth: .infinity)
      }
    } else {
      ProgressView()
    }
  }

  private func card(_ entry: TodayFeature.Entry) -> some View {
    VStack(alignment: .leading, spacing: Spacing.large) {
      VStack(alignment: .leading, spacing: Spacing.medium) {
        Text(entry.quote.text)
          .font(.title2)
          .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: Spacing.xxSmall) {
          Text(entry.quote.author)
            .font(.headline)
          Text(entry.quote.work)
            .font(.subheadline)
            .italic()
            .foregroundStyle(.secondary)
        }
      }
      .accessibilityElement(children: .combine)

      HStack(spacing: Spacing.large) {
        Button {
          send(.favoriteButtonTapped)
        } label: {
          Label {
            Text(
              "Favourite",
              bundle: .module,
              comment: "Quotes: the button that keeps a quote as a favourite."
            )
          } icon: {
            Image(systemName: entry.isFavorite ? "heart.fill" : "heart")
          }
        }
        .accessibilityAddTraits(entry.isFavorite ? .isSelected : [])

        ShareLink(item: entry.shareText) {
          Label {
            Text(
              "Share",
              bundle: .module,
              comment: "Quotes: the button that shares the quote and its author."
            )
          } icon: {
            Image(systemName: "square.and.arrow.up")
          }
        }
      }
      .buttonStyle(.bordered)
    }
    .padding(Spacing.large)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.fill.quaternary, in: .rect(cornerRadius: Spacing.cornerRadius))
  }

  private var morningQuoteOff: some View {
    HStack(spacing: Spacing.small) {
      Label {
        Text(
          "Morning quote is off",
          bundle: .module,
          comment: "Quotes: the note on Today when the morning notification is off."
        )
      } icon: {
        Image(systemName: "bell.slash")
      }
      .foregroundStyle(.secondary)
      Spacer(minLength: Spacing.small)
      Button {
        send(.settingsLinkTapped)
      } label: {
        Text(
          "Go to Settings",
          bundle: .module,
          comment: "Quotes: the link on Today to Quotes' Settings, where the morning notification turns on."
        )
      }
    }
    .font(.subheadline)
  }

  /// "Today", or the date of a past day.
  private var title: Text {
    guard let date = store.page?.pastDate else {
      return Text("Today", bundle: .module, comment: "Quotes: the title of the quote of the day.")
    }
    return Text(date, format: Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt))
  }
}
