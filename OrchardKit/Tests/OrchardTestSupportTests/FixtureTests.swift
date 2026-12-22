import Foundation
import OrchardTestSupport
import SQLiteData
import Testing

@Suite struct FixtureTests {
  let root = URL.temporaryDirectory.appending(
    component: "FixtureTests-\(UUID().uuidString)",
    directoryHint: .isDirectory
  )
  var copy: URL { root.appending(components: "copies", "demo", directoryHint: .isDirectory) }

  func fixtures(recording: Bool) -> Fixtures {
    Fixtures(
      root: root.appending(component: "Fixtures", directoryHint: .isDirectory),
      environment: recording ? [Fixtures.recordVariable: "1"] : [:]
    )
  }

  @Test func refusesToOverwriteAFixture() throws {
    let fixture = fixtures(recording: false).directory(applet: "demo", version: 1)
    try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
    try Data("shipped".utf8).write(to: fixture.appending(component: "data.txt"))
    var recorded = false

    #expect(throws: FixtureError.alreadyRecorded(fixture)) {
      try fixtures(recording: true).copy(applet: "demo", version: 1, to: copy) { _ in recorded = true }
    }
    #expect(!recorded)
    #expect(try Data(contentsOf: fixture.appending(component: "data.txt")) == Data("shipped".utf8))
  }

  @Test func recordsThenCopiesInRecordMode() throws {
    let copied = try fixtures(recording: true).copy(applet: "demo", version: 1, to: copy) { sandbox in
      try Data("new".utf8).write(to: sandbox.appending(component: "data.txt"))
    }

    let fixture = fixtures(recording: false).directory(applet: "demo", version: 1)
    #expect(try Data(contentsOf: fixture.appending(component: "data.txt")) == Data("new".utf8))
    #expect(try Data(contentsOf: copied.appending(component: "data.txt")) == Data("new".utf8))
  }

  @Test func aMissingFixtureSaysHowToRecordIt() throws {
    let fixture = fixtures(recording: false).directory(applet: "demo", version: 1)
    var recorded = false

    #expect(throws: FixtureError.missing(fixture)) {
      try fixtures(recording: false).copy(applet: "demo", version: 1, to: copy) { _ in recorded = true }
    }
    #expect(!recorded)
  }

  @Test func migratesACopyNotTheOriginal() throws {
    let fixture = fixtures(recording: false).directory(applet: "demo", version: 1)
    try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
    let original = fixture.appending(component: "demo.sqlite")
    try DatabaseQueue(path: original.path(percentEncoded: false)).write { db in
      try db.execute(sql: #"CREATE TABLE "items" ("title" TEXT)"#)
      try db.execute(sql: #"INSERT INTO "items" ("title") VALUES ('First')"#)
    }
    let shipped = try Data(contentsOf: original)

    let copied = try fixtures(recording: false).copy(applet: "demo", version: 1, to: copy) { _ in }
    try DatabaseQueue(path: copied.appending(component: "demo.sqlite").path(percentEncoded: false)).write {
      db in
      try db.execute(sql: #"ALTER TABLE "items" ADD COLUMN "note" TEXT"#)
    }

    #expect(copied != fixture)
    #expect(try Data(contentsOf: original) == shipped)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: fixture.path(percentEncoded: false)) == [
        "demo.sqlite"
      ]
    )
  }

  @Test func theFixturesAreInTheTestsFolder() {
    let fixtures = Fixtures(filePath: "/repo/OrchardKit/Tests/CounterAppletTests/CounterMigrationTests.swift")

    #expect(
      fixtures.directory(applet: "counter", version: 1).path()
        == "/repo/OrchardKit/Tests/Fixtures/counter/v1/"
    )
  }
}
