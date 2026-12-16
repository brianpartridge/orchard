import Foundation

/// A local notification that an applet schedules through ``NotificationClient``.
///
/// Every name here is the applet's own. The client adds the applet's prefix
/// on the way to the system and takes it off again on the way back.
public struct AppletNotification: Hashable, Sendable {
  /// The applet's own id for the request, such as `daily.2026-12-11`. The
  /// same id again replaces the request.
  public var id: String
  public var title: String
  public var body: String
  /// When the notification fires, in the calendar's local time, so the time
  /// holds across daylight-saving changes. It fires once.
  public var dateComponents: DateComponents
  /// The deep link that a tap opens, such as `orchard://quotes/day/2026-12-11`.
  public var link: URL
  /// The applet's own name for a notification category, such as `daily`. The
  /// client gives it to the system as `<applet-id>.<name>`.
  public var category: String?

  public init(
    id: String,
    title: String,
    body: String,
    dateComponents: DateComponents,
    link: URL,
    category: String? = nil
  ) {
    self.id = id
    self.title = title
    self.body = body
    self.dateComponents = dateComponents
    self.link = link
    self.category = category
  }
}
