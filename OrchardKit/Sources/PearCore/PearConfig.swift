/// The fixed names that pear works with.
public struct PearConfig: Equatable, Sendable {
  public var owner = "brianpartridge"
  public var repo = "orchard"
  public var projectNumber = 3
  /// The only account whose comments answer a question.
  public var gateLogin = "brianpartridge"
  /// The account of every worker. pear acts only on this account's PRs.
  public var robotLogin = "pear-robot"
  /// The item in Brian's keychain that has the token of `robotLogin`.
  public var tokenService = "pear-robot-github"

  public init() {}
}
