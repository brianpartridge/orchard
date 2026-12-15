import Foundation
import URLRouting

/// An `orchard://` link: the launcher, or an applet with the rest of the link.
///
/// The host is the applet's id. The applet sees only the path and the query.
public enum DeepLink: Equatable, Sendable {
  case launcher
  case applet(AppletID, URLRequestData)

  public static let scheme = "orchard"

  /// Returns `nil` for another scheme, a host that is not an applet id, or a
  /// part that no applet sees: a user, a port or a fragment.
  public init?(url: URL) {
    guard
      url.scheme?.lowercased() == Self.scheme,
      let request = URLRequestData(url: url),
      request.user == nil, request.password == nil, request.port == nil, request.fragment == nil
    else { return nil }
    guard let host = request.host, !host.isEmpty else {
      guard request.path.isEmpty, request.query.isEmpty else { return nil }
      self = .launcher
      return
    }
    guard let id = AppletID(rawValue: host) else { return nil }
    var link = URLRequestData()
    link.path = request.path
    link.query = request.query
    self = .applet(id, link)
  }

  /// The link as a URL. It is `nil` only for an id from a string literal that
  /// breaks the rule, which already reported an issue.
  ///
  /// It prints only the path and the query of an applet's link, the two parts
  /// that `init?(url:)` keeps, so the URL always parses again.
  public var url: URL? {
    var components: URLComponents
    switch self {
    case .launcher:
      components = URLComponents()
      components.host = ""
    case .applet(let id, let request):
      var link = URLRequestData()
      link.path = request.path
      link.query = request.query
      components = URLComponents(data: link)
      components.host = id.rawValue
      if link.path.isEmpty {
        components.path = ""
      }
    }
    components.scheme = Self.scheme
    return components.url
  }
}
