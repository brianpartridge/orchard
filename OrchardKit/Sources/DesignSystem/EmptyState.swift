import SwiftUI

/// What a screen shows when it has nothing yet, such as "No counters yet".
///
/// It has the same look on every platform. Actions, such as an Add button, go under the message.
public struct EmptyState<Actions: View>: View {
  private let title: Text
  private let systemImage: String
  private let message: Text?
  private let actions: Actions

  public init(
    _ title: Text,
    systemImage: String,
    message: Text? = nil,
    @ViewBuilder actions: () -> Actions
  ) {
    self.title = title
    self.systemImage = systemImage
    self.message = message
    self.actions = actions()
  }

  public var body: some View {
    ContentUnavailableView {
      Label {
        title
      } icon: {
        Image(systemName: systemImage)
          .accessibilityHidden(true)
      }
    } description: {
      if let message {
        message
      }
    } actions: {
      actions
    }
  }
}

extension EmptyState where Actions == EmptyView {
  public init(_ title: Text, systemImage: String, message: Text? = nil) {
    self.init(title, systemImage: systemImage, message: message) {}
  }
}
