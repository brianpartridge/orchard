/// The question that Quotes asks after a change of the iCloud account: keep
/// the favorites on this device, or remove them.
///
/// The delegate saves it under ``key`` in Quotes' suite, so that it stays
/// open until the user answers, also when Quotes was closed when it came.
struct QuotesAccountQuestion: Codable, Equatable, Sendable {
  /// The key in Quotes' suite.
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
