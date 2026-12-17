import AppletKit
import Dependencies
import Foundation
import Sharing

extension DependencyValues {
  /// Gives every storage client and the logger to the applet `id`.
  ///
  /// Its files are rooted at its sandbox directory in `storageRoots`, its
  /// key-value store and `@Shared(.appStorage)` use its suite, its keychain
  /// uses its service, and its messages go to its category. Each client is
  /// made with these values in place, so a client that logs uses the
  /// applet's logger. Nothing here touches the disk: the shell creates the
  /// sandbox directory with ``AppletPaths/createSandbox()``.
  ///
  /// It is SPI, so an applet cannot import it by accident and take another
  /// applet's storage. Only the shell's host uses it.
  @_spi(AppletHost) public mutating func scope(to id: AppletID) {
    appletLogger = .applet(id)
    let values = self
    self = Dependencies.withDependencies {
      $0 = values
    } operation: {
      var scoped = values
      let defaults = values.userDefaultsSuites.defaults(for: id)
      scoped.appletFiles = .live(paths: AppletPaths(id: id, roots: values.storageRoots))
      scoped.keyValueStore = KeyValueStore(defaults: defaults)
      scoped.defaultAppStorage = defaults
      scoped.keychain = .live(id: id, backend: values.keychainBackend)
      return scoped
    }
  }
}

extension AppletPaths {
  /// Creates the sandbox directory, `Application Support/Applets/<id>/`, and
  /// the folders above it. It leaves a directory that exists as it is. Only
  /// the shell's host uses it.
  ///
  /// It throws ``AppletSandboxError/linked`` when the sandbox or the
  /// `Applets` folder is a symbolic link, and changes nothing. The applet's
  /// file calls refuse such a sandbox too.
  @_spi(AppletHost) public func createSandbox() throws {
    guard !sandboxIsALink else { throw AppletSandboxError.linked }
    try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
  }
}

@_spi(AppletHost) public enum AppletSandboxError: Error, Equatable, Sendable {
  /// The sandbox, or the `Applets` folder above it, is a symbolic link.
  case linked
}
