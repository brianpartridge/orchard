import Foundation
import Testing

@testable import PearCore

/// The modes of `settings.json`, and a file that pear cannot use.
@Suite struct ModeTests {
  /// A ready ticket, a claimed one with no worker, and a PR that needs the critic.
  private let tickets = [readyTicket(1), claimedTicket(2), claimedTicket(3) { $0.status = .inReview }]
  private let pullRequests = [
    unreviewedPullRequest {
      $0.number = 103
      $0.closingIssues = [3]
    }
  ]

  @Test func runWorksAsBefore() {
    let critic = WorkerRequest(role: .critic, worker: "critic", ticket: 3, pullRequest: 103, headSHA: "aaa")

    #expect(
      plan(tickets, pullRequests, settings: settings(.run))
        == [.start(request(.implementer, "1", ticket: 2)), .start(critic)] + claim(1, worker: "2")
    )
  }

  @Test(arguments: [PearSettings.Mode.pause, .stop])
  func pauseAndStopStartNothingAndTakeNoTicket(mode: PearSettings.Mode) {
    #expect(plan(tickets, pullRequests, settings: settings(mode)) == [])
  }

  @Test func aBadFileStartsNothingAndTakesNoTicket() {
    #expect(plan(tickets, pullRequests, settings: nil) == [])
  }

  @Test(arguments: [PearSettings.Mode.pause, .stop])
  func pauseAndStopStillJudgeEndedRuns(mode: PearSettings.Mode) {
    let ended = run(request(.implementer, "1", ticket: 2), .ended)

    #expect(plan(tickets, runs: [ended], settings: settings(mode)) == [.finishRun(id: "run", .unfinished)])
  }

  @Test func pauseLetsARunningWorkerFinish() {
    let live = run(request(.implementer, "1", ticket: 2), .live)

    #expect(plan(tickets, runs: [live], settings: settings(.pause)) == [])
  }

  /// A stuck worker would run forever otherwise.
  @Test func pauseStillStopsASilentWorker() {
    let silent = run(request(.implementer, "1", ticket: 2), .live)

    #expect(
      plan(tickets, runs: [silent], now: minute(31), settings: settings(.pause))
        == [.stopRun(id: "run", .silent)]
    )
  }

  @Test(arguments: [Role.implementer, .critic, .shepherd, .shaper, .planner, .designer])
  func stopStopsEachRunningWorker(role: Role) {
    let live = run(request(role, role.workers[0], ticket: 2), .live)

    #expect(plan(tickets, runs: [live], settings: settings(.stop)) == [.stopRun(id: "run", .stopMode)])
  }

  @Test func aBadFileStopsEachRunningWorker() {
    let live = run(request(.implementer, "1", ticket: 2), .live)

    #expect(plan(tickets, runs: [live], settings: nil) == [.stopRun(id: "run", .stopMode)])
  }

  @Test func stopKillsAWorkerThatDidNotStop() {
    var stopped = run(request(.implementer, "1", ticket: 2), .live)
    stopped.stoppedAt = minute(5)

    #expect(plan(tickets, runs: [stopped], settings: settings(.stop)) == [.killRun(id: "run")])
  }

  @Test(arguments: [settings(.stop), nil] as [PearSettings?])
  func stopSavesTheWorkOfAStoppedWorker(settings: PearSettings?) {
    var stopped = run(request(.implementer, "1", ticket: 2), .judged(.unfinished))
    stopped.stoppedAt = minute(5)

    #expect(plan(tickets, runs: [stopped], settings: settings) == [.salvageRun(id: "run")])
  }

  /// The work is on GitHub and in the quarantine, so nothing waits for the owner.
  @Test func stopStartsNoRetryAfterTheSalvage() {
    var stopped = run(request(.implementer, "1", ticket: 2), .judged(.unfinished))
    stopped.stoppedAt = minute(5)
    stopped.salvage = Salvage(at: minute(6), branch: "pear/salvage/2-x", folder: "/quarantine/x")

    #expect(plan(tickets, runs: [stopped], settings: settings(.stop)) == [])
  }
}

private func settings(_ mode: PearSettings.Mode) -> PearSettings {
  var settings = PearSettings.withoutWorkLimits
  settings.mode = mode
  return settings
}
