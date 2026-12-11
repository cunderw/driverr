import XCTest

/// Open a Port, from the host screen.
///
/// The sheet is presented at `ContentView`'s root from a row in the host screen, which on
/// iPad is the detail column, where a presentation of its own fails silently. The page comes
/// from the fake host through the real `PortForwarder` and a real `WKWebView`, so this also
/// fails if the listener, the forward or the web view breaks. The model's rules are
/// `PortPreviewModelTests`, and the forward's are `PortForwardTests`.
///
/// It cannot be a hosted test: the sheet's wiring to the scene phase and the root's
/// presentation from the detail column need the running app.
///
/// One test, so one launch. It types no port: the remembered port outlives the launch, so a
/// typed one would change what the next run's field holds.
@MainActor
final class PortPreviewUITests: XCTestCase {
  override func setUp() {
    super.setUp()
    continueAfterFailure = false
  }

  func testOpenShowsTheHostsPageAndItComesBackAfterTheBackground() {
    let app = connectedHostApp()
    waitFor(app, "session.pane", "Expected the seeded session on the host screen", timeout: 15)
    let row = element(app, "host.portPreview")
    for _ in 0..<8 where !(row.exists && row.isHittable) {
      app.swipeUp()
    }
    XCTAssertTrue(row.waitForExistence(timeout: 5), "Expected Open a Port on the host screen")
    row.tap()

    waitFor(app, "portPreview.open", "Expected the port field's Open").tap()
    waitFor(app, "portPreview.web", "Expected the page", timeout: 15)
    let page = pageText(app)
    XCTAssertTrue(
      page.waitForExistence(timeout: 15),
      "Expected the fake host's page through the forward.\nTree was:\n\(app.debugDescription)")

    // The background closes the forward, and coming back opens a new one.
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "The app did not go to the background")
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "The app did not come back")
    XCTAssertTrue(pageText(app).waitForExistence(timeout: 15), "The page did not come back")
    XCTAssertFalse(
      element(app, "portPreview.error").exists, "The page came back with a problem showing")

    waitFor(app, "portPreview.done", "Expected Done").tap()
    requireGone(app, "portPreview.web", "Done did not close the sheet")
    XCTAssertTrue(row.waitForExistence(timeout: 5), "Expected the host screen again")
  }

  // MARK: - Helpers

  /// The fake page's heading, inside the web view.
  private func pageText(_ app: XCUIApplication) -> XCUIElement {
    app.webViews.staticTexts
      .matching(NSPredicate(format: "label CONTAINS %@", "Driverr test page on port 3000"))
      .firstMatch
  }

  private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: identifier).firstMatch
  }

  /// Waits for absence rather than sampling once.
  private func requireGone(
    _ app: XCUIApplication,
    _ identifier: String,
    _ message: String,
    timeout: TimeInterval = 5,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    let match = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline && match.exists {
      _ = match.waitForExistence(timeout: 0.2)
    }
    XCTAssertFalse(
      match.exists,
      "\(message)\n'\(identifier)' was still there. Tree was:\n\(app.debugDescription)",
      file: file,
      line: line
    )
  }
}
