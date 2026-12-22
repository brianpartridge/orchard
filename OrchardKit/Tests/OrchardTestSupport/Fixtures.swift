import Foundation

/// The migration fixtures in `OrchardKit/Tests/Fixtures/<applet-id>/v<N>/`:
/// one snapshot of an applet's sandbox directory for each schema version that
/// shipped.
///
/// A test never opens a fixture itself. It asks for a copy, and migrates the
/// copy, so the fixture stays as it was recorded. Merged fixtures never change
/// (`Scripts/check-fixtures.sh`).
public struct Fixtures: Sendable {
  /// The environment variable that turns record mode on, with the value `1`.
  public static let recordVariable = "ORCHARD_RECORD_FIXTURES"

  /// The folder that holds a folder for each applet.
  public let root: URL
  private let isRecording: Bool

  /// The fixtures of this repo. Pass `#filePath` of the test file. The folder
  /// is `Fixtures` in the `Tests` folder above it.
  public init(
    filePath: StaticString = #filePath,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) {
    var tests = URL(filePath: "\(filePath)")
    while tests.lastPathComponent != "Tests", tests.pathComponents.count > 1 {
      tests.deleteLastPathComponent()
    }
    self.init(
      root: tests.appending(component: "Fixtures", directoryHint: .isDirectory),
      environment: environment
    )
  }

  /// The fixtures in `root`, for tests of this helper.
  public init(root: URL, environment: [String: String]) {
    self.root = root
    self.isRecording = environment[Self.recordVariable] == "1"
  }

  /// The fixture of schema version `version` of the applet `applet`.
  public func directory(applet: String, version: Int) -> URL {
    root.appending(components: applet, "v\(version)", directoryHint: .isDirectory)
  }

  /// A new copy of a fixture, inside `destination`, which must not exist yet.
  ///
  /// In record mode it first records the fixture: it makes an empty sandbox
  /// directory, calls `record` with it, and copies that directory to the
  /// fixture. `record` must leave every file complete: checkpoint and close a
  /// database. Record mode throws ``FixtureError/alreadyRecorded(_:)``, and
  /// calls nothing, when the fixture exists.
  ///
  /// - Returns: The copy, a sandbox directory that the test may change.
  public func copy(
    applet: String,
    version: Int,
    to destination: URL,
    record: (_ sandbox: URL) throws -> Void
  ) throws -> URL {
    let fixture = directory(applet: applet, version: version)
    let files = FileManager.default
    if isRecording {
      guard !files.fileExists(atPath: fixture.path(percentEncoded: false)) else {
        throw FixtureError.alreadyRecorded(fixture)
      }
      let sandbox = files.temporaryDirectory.appending(
        component: "OrchardFixture-\(UUID().uuidString)",
        directoryHint: .isDirectory
      )
      try files.createDirectory(at: sandbox, withIntermediateDirectories: true)
      try record(sandbox)
      try files.createDirectory(at: fixture.deletingLastPathComponent(), withIntermediateDirectories: true)
      try files.copyItem(at: sandbox, to: fixture)
    }
    guard files.fileExists(atPath: fixture.path(percentEncoded: false)) else {
      throw FixtureError.missing(fixture)
    }
    try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.copyItem(at: fixture, to: destination)
    return destination
  }
}

public enum FixtureError: Error, Equatable, CustomStringConvertible {
  /// Record mode found a fixture at this folder. A shipped fixture never changes:
  /// a new schema version gets a new folder.
  case alreadyRecorded(URL)
  /// No fixture at this folder. Record it with `ORCHARD_RECORD_FIXTURES=1`.
  case missing(URL)

  public var description: String {
    switch self {
    case .alreadyRecorded(let url):
      "A fixture is already recorded at \(url.path(percentEncoded: false)). Shipped fixtures never change."
    case .missing(let url):
      "No fixture at \(url.path(percentEncoded: false)). Record it with \(Fixtures.recordVariable)=1."
    }
  }
}
