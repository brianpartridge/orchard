/// The labels that decide what pear does.
enum Label {
  static let claimed = "pear:claimed"
  static let needsSelfReview = "pear:needs-self-review"
  static let changesRequested = "pear:changes-requested"
  static let stuck = "pear:stuck"
  static let needsBrian = "needs:brian"
  static let modelFallback = "model:fallback"
}
