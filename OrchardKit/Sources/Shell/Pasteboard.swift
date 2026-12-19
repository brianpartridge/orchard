import ComposableArchitecture

#if os(iOS)
  import UIKit
#else
  import AppKit
#endif

/// The system's general pasteboard.
@DependencyClient
struct Pasteboard: Sendable {
  /// Puts `text` on the pasteboard, in place of what was there.
  var copy: @MainActor @Sendable (_ text: String) -> Void
}

extension Pasteboard: DependencyKey {
  static let liveValue = Pasteboard { text in
    #if os(iOS)
      UIPasteboard.general.string = text
    #else
      // `swift test` builds the package for the Mac host.
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
    #endif
  }

  static let testValue = Pasteboard()
}

extension DependencyValues {
  var pasteboard: Pasteboard {
    get { self[Pasteboard.self] }
    set { self[Pasteboard.self] = newValue }
  }
}
