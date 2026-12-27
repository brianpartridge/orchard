import Foundation

/// The fixed names and limits that pear works with. The owner's limits are in `PearSettings`.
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
  /// The item in Brian's keychain that has a token of `robotLogin` that only reads public data.
  /// The critic gets it. See *The token of each role* in `docs/pear/README.md`.
  public var readTokenService = "pear-robot-github-read"
  /// The Xcode Cloud workflow PR Build, which builds one PR for TestFlight. Its only start
  /// condition is a manual start for pull requests, so it builds only when pear or Brian starts it.
  public var prBuildWorkflowID = "b3f28684-6932-46dc-ad16-8551f3962cdb"
  /// Xcode Cloud's id for the repo `owner/repo`, for the ids of its PRs.
  public var xcodeCloudRepositoryID = "471637c4-2804-47ce-9e41-6175de1629e1"
  /// Orchard's app record in App Store Connect.
  public var appBundleID = "net.brianpartridge.orchard"
  /// The Xcode Cloud workflow that builds each change of `main` for TestFlight. pear finds it by name.
  public var releaseWorkflowName = "Release"
  /// The Xcode Cloud workflow that builds the Mac app each night. pear finds it by name.
  public var releaseMacWorkflowName = "Release Mac"
  /// The name of `prBuildWorkflowID` in the status file.
  public var prBuildWorkflowName = "PR Build"
  /// The file of the GitHub Actions workflow whose runs are pear's CI, in `.github/workflows`.
  public var ciWorkflowFile = "ci.yml"
  /// pear asks GitHub and Xcode Cloud about shipped builds at most this often.
  public var shippingInterval: TimeInterval = 15 * 60

  // The limits of "Stuck detection" in section 6 of the spec. The limits of a live worker are in
  // `PearSettings`.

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
  /// How long GitHub can take to show the last push, label or comment of a worker. A run that
  /// looks unfinished this soon after its end waits for a later tick.
  public var gitHubDelay: TimeInterval = 60
  /// The launchd job of `pear tick`, in `Tools/pear/launchd`. A supervisor starts it when its
  /// worker ends.
  public var tickJob = "net.brianpartridge.pear.tick"

  public init() {}
}
