/// The fixed names that pear works with.
public struct PearConfig: Equatable, Sendable {
  public var owner = "brianpartridge"
  public var repo = "orchard"
  public var projectNumber = 3
  /// The only account whose comments answer a question.
  public var gateLogin = "brianpartridge"
  /// The account of every worker. pear acts only on this account's PRs.
  public var robotLogin = "pear-robot"
  /// The bot that writes Copilot's reviews. No person can have a login with brackets.
  public var copilotLogin = "copilot-pull-request-reviewer[bot]"
  /// pear does nothing because of the text of anyone else.
  var trustedLogins: Set<String> { [gateLogin, robotLogin, copilotLogin] }
  /// The item in Brian's keychain that has the token of `robotLogin`.
  public var tokenService = "pear-robot-github"

  /// pear starts nothing below this many free bytes. One worktree needs about 5 GB.
  public var neededSpace = 20_000_000_000

  /// How many tickets pear works on at the same time. One that waits for the owner does not
  /// count.
  public var workingTickets = 1
  /// pear takes no new ticket while this many are open, also when each one waits for the owner.
  public var openTickets = 3

  public init() {}
}
