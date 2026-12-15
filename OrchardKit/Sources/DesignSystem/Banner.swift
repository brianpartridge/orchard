import SwiftUI

/// A short message at the top of the screen, such as "Link not recognised".
///
/// A banner is not a control. It never takes a tap, so the screen under it keeps working.
public struct Banner: View {
  private let message: Text
  private let systemImage: String

  public init(_ message: Text, systemImage: String = "exclamationmark.triangle") {
    self.message = message
    self.systemImage = systemImage
  }

  public var body: some View {
    Label {
      message
    } icon: {
      Image(systemName: systemImage)
        .accessibilityHidden(true)
    }
    .font(.banner)
    .padding(.horizontal, Spacing.large)
    .padding(.vertical, Spacing.medium)
    .background(.regularMaterial, in: .capsule)
    .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
    .padding(.horizontal, Spacing.large)
    .allowsHitTesting(false)
    .accessibilityElement(children: .combine)
  }
}

extension View {
  /// Shows a ``Banner`` over the top of this view while `isPresented` is true.
  ///
  /// The caller decides when it goes away, so a test can drive it with a clock.
  public func banner(
    isPresented: Bool,
    message: Text,
    systemImage: String = "exclamationmark.triangle"
  ) -> some View {
    overlay(alignment: .top) {
      // The animation sits inside the overlay, so it moves only the banner and
      // never other changes to this view in the same update.
      ZStack {
        if isPresented {
          Banner(message, systemImage: systemImage)
            .padding(.top, Spacing.small)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
      }
      .animation(.default, value: isPresented)
    }
  }
}
