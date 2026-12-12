import XCTest

/// The host list's transcript search, from the field to a result to the pane's chat.
///
/// **Why not a kit test.** What is searched, the host's command and the results' order are
/// `TranscriptSearchTests`, `TranscriptSearchCommandTests` and `TranscriptSearchModelTests`.
/// This is the wiring only: the field submits, the results replace the list, a failed host is
/// a row of its own, and a tap opens the pane on its chat.
///
/// Both seeded hosts serve the same tree and conversation. `-uiTestingSearchFails` makes beta
/// refuse the search command, so beta is the failed row and every result is workbox's.
///
/// Relaunches per test: connecting records a trust decision (CLAUDE.md, "When a UI test class
/// may share one app launch").
final class TranscriptSearchUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor
  func testASearchListsAMatchNamesTheFailedHostAndOpensTheChat() {
    XCUIDevice.shared.orientation = .portrait
    let app = XCUIApplication()
    app.launchArguments += [
      "-uiTesting", "-uiTestingSeedHost", "-uiTestingSecondHost", "-uiTestingConnected",
      "-uiTestingSearchFails",
    ]
    app.launch()

    // Each host's tree is read before leaving it, so the search finds both connected. On the
    // iPad, `connect.connected` is already on screen from the first host.
    connect(app, to: "beta")
    waitForBothBlockedPanes(app)
    returnToTheHostList(app)
    connect(app, to: "workbox")
    waitForBothBlockedPanes(app)
    returnToTheHostList(app)

    let field = app.searchFields.firstMatch
    XCTAssertTrue(
      field.waitForExistence(timeout: 10),
      "Expected the host list's search field.\nTree was:\n\(app.debugDescription)")
    field.tap()
    field.typeText("connection pool")
    submit(app, field)

    // A match in workbox's conversation, on the pane every chat test opens.
    let result = app.buttons.matching(identifier: "search.result")
      .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
        "needs a decision", "make the connection pool async"))
      .firstMatch
    XCTAssertTrue(
      result.waitForExistence(timeout: 20),
      "Expected a result for the seeded conversation.\nTree was:\n\(app.debugDescription)")

    // beta refused the search: one row that names it, not an empty host.
    let failed = app.descendants(matching: .any).matching(identifier: "search.failedHost")
      .matching(NSPredicate(format: "label CONTAINS %@", "beta"))
      .firstMatch
    XCTAssertTrue(
      failed.waitForExistence(timeout: 5),
      "Expected beta named as a failed host.\nTree was:\n\(app.debugDescription)")
    XCTAssertEqual(
      app.buttons.matching(identifier: "search.result")
        .matching(NSPredicate(format: "label CONTAINS %@", "beta")).count, 0,
      "beta's search failed, so no result can be beta's")

    result.tap()

    // The pane opens on its chat.
    require(app, "pane.chat", "Expected the result to open the pane's chat", timeout: 20)
  }

  // MARK: - Helpers

  /// The software keyboard's search key, or a typed return when there is no software keyboard.
  @MainActor
  private func submit(_ app: XCUIApplication, _ field: XCUIElement) {
    let key = app.keyboards.buttons
      .matching(NSPredicate(format: "label ==[c] %@ OR identifier ==[c] %@", "search", "search"))
      .firstMatch
    if key.waitForExistence(timeout: 3) {
      key.tap()
    } else {
      field.typeText("\n")
    }
  }

  @MainActor
  private func hostRow(_ app: XCUIApplication, named name: String) -> XCUIElement {
    app.descendants(matching: .any)
      .matching(identifier: "hosts.row")
      .matching(NSPredicate(format: "label CONTAINS %@", name))
      .firstMatch
  }

  /// Opens `name`'s host screen and waits for it to connect on appearance.
  @MainActor
  private func connect(_ app: XCUIApplication, to name: String) {
    let row = hostRow(app, named: name)
    XCTAssertTrue(
      row.waitForExistence(timeout: 15),
      "Expected a row for '\(name)'.\nTree was:\n\(app.debugDescription)")
    row.tap()
    require(app, "connect.connected", "Expected '\(name)' to connect on appearance", timeout: 20)
  }

  /// Back to the host list. On the phone the host screen was pushed; on `Driverr iPad` the
  /// sidebar never left. Probed rather than branched on size class.
  @MainActor
  private func returnToTheHostList(_ app: XCUIApplication) {
    let back = app.navigationBars.buttons["Hosts"].firstMatch
    if back.waitForExistence(timeout: 3), back.isHittable { back.tap() }
  }

  @discardableResult
  @MainActor
  private func require(
    _ app: XCUIApplication, _ identifier: String, _ message: String, timeout: TimeInterval = 10
  ) -> XCUIElement {
    let match = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    XCTAssertTrue(
      match.waitForExistence(timeout: timeout),
      "\(message)\nLooked for '\(identifier)'. Tree was:\n\(app.debugDescription)")
    return match
  }
}
