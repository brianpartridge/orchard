import AppletKit
import Dependencies

#if os(iOS)
  import UIKit
#endif

extension AppletPlatform {
  /// The platform that Orchard runs on now.
  @MainActor static var current: AppletPlatform {
    #if targetEnvironment(macCatalyst)
      .mac
    #elseif os(iOS)
      UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
    #else
      // `swift test` builds the package for the Mac host.
      .mac
    #endif
  }
}

/// `UIDevice` is main-actor only, so there is no live value to read from any
/// thread. ``OrchardShell`` reads ``AppletPlatform/current`` on the main actor
/// and sets the dependency for the app's store. A test sets the platform it needs.
private enum CurrentPlatformKey: TestDependencyKey {
  static let testValue = AppletPlatform.iPhone
}

extension DependencyValues {
  /// The platform the launcher shows applets for.
  var currentPlatform: AppletPlatform {
    get { self[CurrentPlatformKey.self] }
    set { self[CurrentPlatformKey.self] = newValue }
  }
}
