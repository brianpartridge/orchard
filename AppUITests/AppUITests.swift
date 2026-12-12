import XCTest

/// Launches the real app on iPhone, iPad and the Mac.
///
/// UI tests need XCTest, so the name starts with `test` here only.
final class AppUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testLauncherAppears() {
    let app = XCUIApplication()
    app.launch()

    let launcher = app.descendants(matching: .any)["launcher"].firstMatch
    XCTAssertTrue(launcher.waitForExistence(timeout: 30), "The launcher did not appear")
    XCTAssertTrue(app.staticTexts["No applets yet"].firstMatch.exists)
  }
}
