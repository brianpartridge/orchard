import ComposableArchitecture
import Foundation

/// The system's notices that the device's time zone changed.
///
/// `\.timeZone` is the auto-updating time zone, so code that reads it after a
/// notice already sees the new one.
@DependencyClient
struct TimeZoneChangesClient: Sendable {
  /// One element for each change, until the caller stops reading.
  var changes: @Sendable () -> AsyncStream<Void> = { .finished }
}

extension TimeZoneChangesClient: DependencyKey {
  static var liveValue: TimeZoneChangesClient {
    TimeZoneChangesClient(changes: {
      AsyncStream { continuation in
        let center = NotificationCenter.default
        let observer = center.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: nil) { _ in
          continuation.yield()
        }
        // The observer token is not marked `Sendable`. It is only handed back
        // to `removeObserver(_:)`, which Apple documents as thread-safe.
        let token = UncheckedSendable(observer)
        continuation.onTermination = { _ in
          center.removeObserver(token.value)
        }
      }
    })
  }

  static let testValue = TimeZoneChangesClient()
}

extension DependencyValues {
  var timeZoneChanges: TimeZoneChangesClient {
    get { self[TimeZoneChangesClient.self] }
    set { self[TimeZoneChangesClient.self] = newValue }
  }
}
