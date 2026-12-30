/// The question that Counter asks after a change of the iCloud account: keep
/// the counters on this device, or remove them.
///
/// The delegate saves it under ``key`` in Counter's suite, so that it stays
/// open until the user answers, also when Counter was closed when it came.
struct CounterAccountQuestion: Codable, Equatable, Sendable {
  /// The key in Counter's suite.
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
