import SwiftUI

// SwiftUI API that one platform lacks, behind one name for all of them. Applets
// may not check the platform, so they use these. `#if os(iOS)` is also true
// for Mac Catalyst. The `os(macOS)` side exists because `swift test` builds
// the package for the Mac host.

extension View {
  /// Shows the navigation title in the bar, in the small style.
  ///
  /// macOS has only that style, so there it changes nothing.
  public func inlineTitle() -> some View {
    #if os(iOS)
      navigationBarTitleDisplayMode(.inline)
    #else
      self
    #endif
  }

  /// A list of rounded sections, inset from the edges.
  ///
  /// macOS has no inset grouped style, so it uses its inset style.
  public func groupedListStyle() -> some View {
    #if os(iOS)
      listStyle(.insetGrouped)
    #else
      listStyle(.inset)
    #endif
  }
}

extension ToolbarItemPlacement {
  /// Where a screen's main action goes, such as Add or Save: the trailing end of
  /// the navigation bar, or the main place in the Mac toolbar.
  public static var primaryToolbarItem: Self {
    #if os(iOS)
      .topBarTrailing
    #else
      .primaryAction
    #endif
  }
}

extension DynamicViewContent {
  /// Lets the rows of a list be dragged into a new order.
  ///
  /// - Parameter move: Gets the offsets of the moved rows and their new place,
  ///   as for `onMove(perform:)`.
  public func reorderable(_ move: @escaping (IndexSet, Int) -> Void) -> some DynamicViewContent {
    onMove(perform: move)
  }
}
