import ComposableArchitecture

/// Carries an applet's "link not recognised" to the app, which shows the banner.
///
/// An applet reports through its `AppletContext`, from any isolation. Each
/// window of the app listens with ``reports()``. A report that comes while no
/// window listens is kept, so that a link that opens Orchard from a cold start
/// still shows the banner.
final class LinkReports: Sendable {
  private struct State {
    var listeners: [Int: AsyncStream<Void>.Continuation] = [:]
    var nextListener = 0
    var unheard = false
  }

  private let state = LockIsolated(State())

  /// Tells every listener that an applet did not recognise a link.
  func report() {
    let listeners = state.withValue { state in
      if state.listeners.isEmpty { state.unheard = true }
      return Array(state.listeners.values)
    }
    for listener in listeners {
      listener.yield()
    }
  }

  /// A new stream of reports. It ends when its listener stops.
  func reports() -> AsyncStream<Void> {
    let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let (id, unheard) = state.withValue { state in
      let id = state.nextListener
      state.nextListener += 1
      state.listeners[id] = continuation
      defer { state.unheard = false }
      return (id, state.unheard)
    }
    continuation.onTermination = { [weak self] _ in
      self?.state.withValue { _ = $0.listeners.removeValue(forKey: id) }
    }
    if unheard {
      continuation.yield()
    }
    return stream
  }
}
