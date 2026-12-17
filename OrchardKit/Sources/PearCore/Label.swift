/// The labels that decide what pear does.
enum Label {
  static let claimed = "pear:claimed"
  static let stuck = "pear:stuck"
  static let needsBrian = "needs:brian"
  static let modelFallback = "model:fallback"
  /// Only Brian's counts. It frees the tickets of a design.
  static let approvedDesign = "approved:design"
  static let epic = "epic"
}
