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
/// typed one would change what the next run's field holds. It passes the port it expects as a
/// launch argument, so a port remembered by another run cannot change the field.
@MainActor
final class PortPreviewUITests: XCTestCase {
  override func setUp() {
    super.setUp()
    continueAfterFailure = false
  }

  func testOpenShowsTheHostsPageAndItComesBackAfterTheBackground() {
    // The port as a launch argument, which outranks what an earlier run or look remembered.
    let app = connectedHostApp(["-portPreview.lastPort", "3000"])
    waitFor(app, "session.pane", "Expected the seeded session on the host screen", timeout: 15)
    // On `Driverr iPad` the row can be in the tree at an infinite frame before it is laid out,
    // and can leave the tree between two reads. `isHittable`, `frame` and `tap()` each fail
    // the test outright on such a row, and `scrollIntoReach` waits for it to hold still. So
    // this reads a snapshot, which throws instead, taps the point it read, and tries again
    // until the sheet opens.
    let row = element(app, "host.portPreview")
    let window = app.windows.firstMatch.frame
    var opened = false
    for _ in 0..<8 where !opened {
      if let frame = (try? row.snapshot())?.frame, window.contains(frame) {
        app.coordinate(withNormalizedOffset: .zero)
          .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
          .tap()
        opened = element(app, "portPreview.open").waitForExistence(timeout: 5)
      } else {
        app.swipeUp()
      }
    }
    XCTAssertTrue(opened, "Expected Open a Port to open the sheet")

    waitFor(app, "portPreview.open", "Expected the port field's Open").tap()
    waitFor(app, "portPreview.web", "Expected the page", timeout: 15)
    let page = pageText(app)
    XCTAssertTrue(
      page.waitForExistence(timeout: 15),
      "Expected the fake host's page through the forward.\nTree was:\n\(app.debugDescription)")

    // The background closes the forward, and coming back opens a new one. The fake page names
    // the forwarded channel that served it, so a page left on screen from before cannot pass.
    let servedBefore = servedBy(app)
    XCTAssertTrue(
      servedBefore.waitForExistence(timeout: 10), "Expected the page to name its channel")
    let before = servedBefore.label
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "The app did not go to the background")
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "The app did not come back")
    let servedAgain = app.webViews.staticTexts
      .matching(
        NSPredicate(
          format: "label BEGINSWITH %@ AND label != %@", "Forwarded connection", before)
      )
      .firstMatch
    XCTAssertTrue(
      servedAgain.waitForExistence(timeout: 15),
      "The page was not served again after the background; it still says '\(before)'")
    XCTAssertTrue(pageText(app).exists, "The page came back without its heading")
    XCTAssertFalse(
      element(app, "portPreview.error").exists, "The page came back with a problem showing")

    waitFor(app, "portPreview.done", "Expected Done").tap()
    requireGone(app, "portPreview.web", "Done did not close the sheet")
    // Not a wait for the row: on `Driverr iPad` a laid-out row can leave the tree while it is
    // on screen, so its absence says nothing about where the app is. The sheet going is the
    // claim.
    requireGone(app, "portPreview.done", "Done stayed on screen after it was tapped")
  }

  // MARK: - Helpers

  /// The fake page's heading, inside the web view.
  private func pageText(_ app: XCUIApplication) -> XCUIElement {
    app.webViews.staticTexts
      .matching(NSPredicate(format: "label CONTAINS %@", "Driverr test page on port 3000"))
      .firstMatch
  }

  /// The fake page's line naming the forwarded channel that served it.
  private func servedBy(_ app: XCUIApplication) -> XCUIElement {
    app.webViews.staticTexts
      .matching(NSPredicate(format: "label BEGINSWITH %@", "Forwarded connection"))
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
