import AppletKit
import Dependencies
import Foundation
import Sharing
import os

extension DependencyValues {
  /// Gives every storage client and the logger to the applet `id`. The shell
  /// passes the applet's manifest instead, which adds its notifications.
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

  /// Gives every client of ``scope(to:)`` and the notification client to the
  /// applet that `manifest` describes. Its notifications keep to its id and
  /// its manifest's budget.
  ///
  /// Each call makes a new client with its own turn. So the shell calls it
  /// once for each scope that it keeps, and every client of the applet comes
  /// from that scope.
  @_spi(AppletHost) public mutating func scope(to manifest: AppletManifest) {
    scope(to: manifest.id)
    notifications = .live(
      for: manifest,
      center: systemNotificationCenter,
      turn: NotificationTurn()
    )
  }
}

extension DependencyValues {
  /// Gives the key-value store to the shell's own suite,
  /// `net.brianpartridge.orchard.shell`, for what the shell keeps about
  /// itself, such as the launcher's order. Messages go to the `_shell`
  /// category, a name that no applet id can have.
  ///
  /// It is SPI for the same reason as ``scope(to:)``: an applet must never
  /// reach the shell's suite. An applet's scope replaces both values.
  @_spi(AppletHost) public mutating func scopeToShell() {
    appletLogger = Logger(subsystem: StorageNames.bundleID, category: "_shell")
    let values = self
    keyValueStore = Dependencies.withDependencies {
      $0 = values
    } operation: {
      KeyValueStore(defaults: values.userDefaultsSuites.defaults(named: StorageNames.shell))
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
