import Foundation

/// The fixed names that pear works with.
public struct PearConfig: Equatable, Sendable {
  public var owner = "brianpartridge"
  public var repo = "orchard"
  /// The private repo of ideas, which the shaper shapes. It has the same owner.
  public var inboxRepo = "orchard-inbox"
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
  /// pear starts nothing while less than this part of a usage window of the Claude plan is
  /// left, so that the owner keeps some for other work.
  public var usageReserve = 0.10

  // The limits of "Stuck detection" in section 6 of the spec.

  /// pear stops a worker with no log output and no commit for this long.
  public var silenceLimit: TimeInterval = 30 * 60
  /// pear stops a worker that runs this long.
  public var runLimit: TimeInterval = 2 * 60 * 60
  /// This many pushes in a row with red CI make a ticket stuck.
  public var redPushLimit = 3
  /// More review rounds than this, with an open bug thread, ask Brian.
  public var reviewRoundLimit = 3
  /// A ticket that came back to Ready this many times is stuck.
  public var readyReturnLimit = 2
  /// The critic reviews a commit when Copilot did not review it this long after the first request.
  public var copilotWait: TimeInterval = 30 * 60
  /// How far the clock of this Mac can be ahead of GitHub's.
  public var clockSkew: TimeInterval = 60

  public init() {}
}
