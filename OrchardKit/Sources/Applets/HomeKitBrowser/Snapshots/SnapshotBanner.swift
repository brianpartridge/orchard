import DesignSystem
import SwiftUI

/// The banner over the tree of an open snapshot: "Viewing Snapshot", the
/// file's name with its middle cut, and Return to Live. At the accessibility
/// text sizes the button goes under the text.
struct SnapshotBanner: View {
  let fileName: String
  let returnToLive: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    Group {
      if dynamicTypeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: Spacing.small) {
          title
          returnButton
        }
      } else {
        HStack(spacing: Spacing.small) {
          title
          Spacer(minLength: 0)
          returnButton
        }
      }
    }
    .padding(Spacing.medium)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.noticeFill)
  }

  private var title: some View {
    HStack(spacing: Spacing.small) {
      Image(systemName: "clock.arrow.circlepath")
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: Spacing.xxSmall) {
        Text(
          "Viewing Snapshot",
          bundle: .module,
          comment: "HomeKit Browser: the title of the banner over the tree of an open snapshot file."
        )
        .font(.subheadline.weight(.semibold))
        Text(fileName)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
      }
    }
    .accessibilityElement(children: .combine)
  }

  private var returnButton: some View {
    Button(action: returnToLive) {
      Text(
        "Return to Live",
        bundle: .module,
        comment: "HomeKit Browser: closes the open snapshot and shows the live home again."
      )
    }
    .buttonStyle(.bordered)
  }
}
