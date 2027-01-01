/// The question that Comfort Zone asks after a change of the iCloud account:
/// keep the presets and favorite zones on this device, or remove them.
///
/// The delegate saves it under ``key`` in Comfort Zone's suite, so that it
/// stays open until the user answers, also when Comfort Zone was closed when
/// it came. #268 asks it.
struct ComfortZoneAccountQuestion: Codable, Equatable, Sendable {
  /// The key in Comfort Zone's suite.
  static let key = "accountQuestion.v1"

  /// What happened to the account.
  enum Change: String, Codable, Sendable {
    /// The user signed out of iCloud.
    case signOut
    /// Another account signed in in place of the one before.
    case switchAccounts
  }

  var change: Change
}
