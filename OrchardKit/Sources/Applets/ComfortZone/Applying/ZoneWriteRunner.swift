import ComposableArchitecture
import Foundation
import HomeKitClient
import Platform
import os

/// What an apply to a zone did.
struct ApplyResult: Equatable, Sendable {
  /// The display names of the accessories with a write that failed, once
  /// each, in `localizedStandardCompare` order. Empty when every write succeeded.
  var failed: [String]

  static let noFailure = ApplyResult(failed: [])

  /// The failures of both results, in `localizedStandardCompare` order. A
  /// name that both have shows once.
  func merging(_ other: ApplyResult) -> ApplyResult {
    var seen: Set<String> = []
    let names = (failed + other.failed).filter { seen.insert($0).inserted }
    return ApplyResult(failed: names.sorted(by: Self.isInNameOrder))
  }

  /// Whether `first` comes before `second`, as Finder sorts names.
  static func isInNameOrder(_ first: String, _ second: String) -> Bool {
    first.localizedStandardCompare(second) == .orderedAscending
  }
}

/// Applies writes to a zone through `\.homeKitWriter`. It knows nothing
/// about climate or lights: a plan gives it the writes of each room.
struct ZoneWriteRunner {
  @Dependency(\.homeKitWriter) var homeKitWriter
  @Dependency(\.appletLogger) var logger

  /// Runs the rooms at the same time, and the writes of each room one after
  /// another, in order. A write that throws is counted for its accessory,
  /// and the next write runs, so the other accessories still change.
  func run(_ rooms: [RoomWrites]) async -> ApplyResult {
    let failedWrites = await withTaskGroup(of: [PlannedWrite].self) { group in
      for room in rooms {
        group.addTask { [homeKitWriter, logger] in
          await Self.run(room, writer: homeKitWriter, logger: logger)
        }
      }
      var failed: [PlannedWrite] = []
      for await writes in group {
        failed += writes
      }
      return failed
    }
    var accessoryIDs: Set<UUID> = []
    let failedOnce = failedWrites.filter { accessoryIDs.insert($0.accessoryID).inserted }
    let names = failedOnce.map(\.accessoryDisplayName)
    return ApplyResult(failed: names.sorted(by: ApplyResult.isInNameOrder))
  }

  /// Runs the writes of `room` in order, and returns those that failed.
  private static func run(_ room: RoomWrites, writer: HomeKitWriter, logger: Logger) async -> [PlannedWrite] {
    var failed: [PlannedWrite] = []
    for write in room.writes {
      // Only closing the applet cancels an apply. Then nothing more is written.
      guard !Task.isCancelled else { break }
      do {
        try await writer.write(write.characteristicID, write.value)
      } catch {
        logger.error(
          "Could not write \(write.characteristicID.uuidString, privacy: .public): \(logCode(of: error), privacy: .public)"
        )
        failed.append(write)
      }
    }
    return failed
  }

  /// The code of `error`, with no name, for the log.
  private static func logCode(of error: any Error) -> String {
    switch error {
    case HomeKitWriteError.unknownCharacteristic:
      return "unknownCharacteristic"
    case HomeKitWriteError.failed(let code):
      return "failed \(code)"
    default:
      let error = error as NSError
      return "\(error.domain) \(error.code)"
    }
  }
}
