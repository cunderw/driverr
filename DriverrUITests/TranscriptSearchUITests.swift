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

  // MARK: - Opening at the matching turn

  /// A match older than the first page opens with its turn on screen and the way back to the
  /// newest offered.
  ///
  /// `-uiTestingPagedTranscript` serves 90 turns and a first page of 60, so step 3 is not in it,
  /// and `-uiTestingSlowTranscript` makes every read take a host's time, so the chat is up before
  /// the page that holds the turn lands. A fake that answers at once never runs that case.
  @MainActor
  func testAResultFromAnEarlierPageOpensAtItsTurn() {
    XCUIDevice.shared.orientation = .portrait
    let app = launchPaged()
    connect(app, to: "workbox")
    waitForBothBlockedPanes(app)
    returnToTheHostList(app)

    search(app, for: "Step 3: the guard")
    let result = resultRow(app, pane: "needs a decision", saying: "Step 3: the guard")
    XCTAssertTrue(
      result.waitForExistence(timeout: 20),
      "Expected a result for step 3.\nTree was:\n\(app.debugDescription)")
    result.tap()

    require(app, "pane.chat", "Expected the result to open the pane's chat", timeout: 20)
    requireOnScreen(app, turnBeginning: "Step 3:", "The chat did not open at the matched turn")
    require(
      app, "pane.chat.jumpToLatest",
      "The chat opened at an early turn, so the way back to the newest turn must show")
  }

  /// On iPad a result on another pane of the open host is a pane switch inside the scene, and
  /// the switch asks the chat for the newest turn. When the page already holds the turn the
  /// reveal arrives in the same update, and the switch must not undo it. The sidebar marks the
  /// open result, and only while its pane is open.
  @MainActor
  func testOnIPadAResultOnAnotherPaneOfTheOpenHostOpensAtItsTurnAndIsMarked() throws {
    try XCTSkipUnless(
      UIDevice.current.userInterfaceIdiom == .pad,
      "Only the iPad keeps the results beside the pane, and switches panes inside one scene")
    XCUIDevice.shared.orientation = .portrait
    let app = launchPaged()
    connect(app, to: "workbox")
    waitForBothBlockedPanes(app)

    // Step 20 is in the first page, two screens from the end.
    search(app, for: "Step 20: the guard")
    let result = resultRow(app, pane: "needs a decision", saying: "Step 20: the guard")
    XCTAssertTrue(
      result.waitForExistence(timeout: 20),
      "Expected a result for step 20.\nTree was:\n\(app.debugDescription)")
    result.tap()
    require(app, "pane.chat", "Expected the result to open the pane's chat", timeout: 20)
    requireOnScreen(app, turnBeginning: "Step 20:", "The first open did not reach the turn")
    XCTAssertTrue(result.isSelected, "The sidebar does not mark the open result")

    // Another pane of the same host, through the scene's own switcher. The mark goes with it.
    require(app, "terminal.panes", "Expected the panes button").tap()
    let tile = app.buttons.matching(identifier: "terminal.sheet.pane")
      .matching(NSPredicate(format: "label BEGINSWITH %@", "terminal wiring")).firstMatch
    XCTAssertTrue(
      tile.waitForExistence(timeout: 10),
      "Expected a tile for 'terminal wiring'.\nTree was:\n\(app.debugDescription)")
    tile.tap()
    requireGone(
      app, app.buttons.matching(identifier: "terminal.sheet.pane").firstMatch,
      "Expected choosing a pane to dismiss the sheet")
    let unmarked = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "isSelected == false"), object: result)
    XCTAssertEqual(
      XCTWaiter().wait(for: [unmarked], timeout: 10), .completed,
      "The sidebar still marks a result whose pane is no longer open")

    // Back through the result: the page on screen for that pane holds the turn.
    result.tap()
    requireOnScreen(
      app, turnBeginning: "Step 20:",
      "The pane switch's jump to the newest turn undid the reveal")
    require(
      app, "pane.chat.jumpToLatest", "The reveal left the chat at the end, so nothing shows")
    XCTAssertTrue(result.isSelected, "The sidebar does not mark the result opened again")
  }

  // MARK: - Helpers

  /// One seeded host serving the 90-turn conversation at a host's speed.
  @MainActor
  private func launchPaged() -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += [
      "-uiTesting", "-uiTestingSeedHost", "-uiTestingConnected", "-uiTestingPagedTranscript",
      "-uiTestingSlowTranscript",
    ]
    app.launch()
    return app
  }

  @MainActor
  private func search(_ app: XCUIApplication, for text: String) {
    let field = app.searchFields.firstMatch
    XCTAssertTrue(
      field.waitForExistence(timeout: 10),
      "Expected the host list's search field.\nTree was:\n\(app.debugDescription)")
    field.tap()
    field.typeText(text)
    submit(app, field)
  }

  @MainActor
  private func resultRow(_ app: XCUIApplication, pane: String, saying text: String)
    -> XCUIElement
  {
    app.buttons.matching(identifier: "search.result")
      .matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", pane, text))
      .firstMatch
  }

  /// Waits for the chat's turn whose label starts with `prefix` to exist and be hittable.
  /// Existence first: a collection view cell is briefly absent while it is rebuilt, and
  /// `isHittable` on an absent element raises.
  ///
  /// Inside the conversation only. On iPad the sidebar's search field holds the same words and
  /// is on screen, so an app-wide query passes with the chat at its end.
  @MainActor
  private func requireOnScreen(
    _ app: XCUIApplication, turnBeginning prefix: String, _ message: String,
    timeout: TimeInterval = 20
  ) {
    let turn = app.collectionViews.matching(identifier: "pane.chat").firstMatch
      .descendants(matching: .any)
      .matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline && !(turn.exists && turn.isHittable) {
      usleep(200_000)
    }
    XCTAssertTrue(
      turn.exists && turn.isHittable,
      "\(message). '\(prefix)' exists: \(turn.exists).\nTree was:\n\(app.debugDescription)")
  }

  @MainActor
  private func requireGone(
    _ app: XCUIApplication, _ element: XCUIElement, _ message: String,
    timeout: TimeInterval = 15
  ) {
    let gone = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "exists == false"), object: element)
    XCTAssertEqual(
      XCTWaiter().wait(for: [gone], timeout: timeout), .completed,
      "\(message)\nTree was:\n\(app.debugDescription)")
  }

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
