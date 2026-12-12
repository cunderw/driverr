import XCTest

/// Opening a run of tool calls.
///
/// What an opened run says is `ToolRunOpeningTests`. This class covers that a tap opens the
/// row, and that opening one does not move the reader, asserted from both ends of the scroll
/// range.
///
/// A run opened above the visible region cannot be driven, because the tap puts the row on
/// screen. The reader's place is held against a turn rather than an offset, so it survives
/// a size change wherever it lands; `OpenToolRuns` covers its half in `swift test`.
///
/// Relaunches per test: connecting records a trust decision and leaves a pane scene open.
@MainActor
final class PaneToolRunUITests: XCTestCase {
  override func setUp() {
    super.setUp()
    continueAfterFailure = false
  }

  // MARK: - Finding things

  private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: identifier).firstMatch
  }

  /// The nth call row of one identified run, or a query that matches nothing.
  ///
  /// Numbered rather than counted, because `descendants(matching: .any)` also matches what
  /// a row publishes under itself.
  private func call(_ app: XCUIApplication, runID: String, _ index: Int) -> XCUIElement {
    element(app, "pane.chat.turn.tools.\(runID).call.\(index)")
  }

  @discardableResult
  private func require(
    _ app: XCUIApplication,
    _ identifier: String,
    _ message: String,
    timeout: TimeInterval = 10,
    file: StaticString = #filePath,
    line: UInt = #line
  ) -> XCUIElement {
    let match = element(app, identifier)
    XCTAssertTrue(
      match.waitForExistence(timeout: timeout),
      "\(message)\nLooked for '\(identifier)'. Tree was:\n\(app.debugDescription)",
      file: file,
      line: line
    )
    return match
  }

  /// Waits for absence. XCUITest sees a hierarchy mid-transition, so a single
  /// `XCTAssertFalse(exists)` passes or fails on timing.
  private func requireGone(
    _ app: XCUIApplication,
    _ identifier: String,
    _ message: String,
    timeout: TimeInterval = 5,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    let match = element(app, identifier)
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

  /// One of the two runs in the fixture, by what its row says.
  private func runRow(_ app: XCUIApplication, saying prefix: String) -> XCUIElement {
    app.descendants(matching: .any)
      .matching(
        NSPredicate(
          format: "identifier == %@ AND label BEGINSWITH %@", "pane.chat.turn.tools", prefix
        )
      )
      .firstMatch
  }

  // MARK: - Getting to a chat with two runs in it

  private func connectedHost() -> XCUIApplication {
    XCUIDevice.shared.orientation = .portrait
    // Two runs and more turns than fit on a phone, so opening a run could move the reader.
    // Seeded, because this class is not about connecting.
    let app = connectedHostApp(["-uiTestingBusyTranscript"])
    require(app, "session.workspace", "Expected the session tree")
    return app
  }

  /// Taps the pane's tree row, not its Needs-you row.
  ///
  /// The Needs-you row opens with the keyboard up. The scroll view runs under the composer,
  /// so `chat.swipeDown()` then starts its drag on the composer and the conversation never
  /// moves. No label fallback, which only `schema sync` in a collapsed workspace needs.
  private func tapPane(_ app: XCUIApplication, titled title: String) {
    treePaneRow(app, titled: title).tap()
  }

  /// The chat, with the conversation in it.
  private func openChat(_ app: XCUIApplication) -> XCUIElement {
    tapPane(app, titled: "needs a decision")
    let chat = require(app, "pane.chat", "Expected the pane to open on its chat")
    require(app, "pane.chat.turn.assistant", "Expected the conversation to have rendered")
    return chat
  }

  /// Scrolls until `row` is on screen and can actually be tapped.
  ///
  /// `swipeDown` walks back up the conversation. The chat opens at its newest turn, so every
  /// run in the fixture is at or above the start.
  private func scrollBackTo(
    _ row: XCUIElement,
    in chat: XCUIElement,
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    // Slow, short swipes. A full-velocity swipe can carry a one-line row straight past the
    // viewport.
    for _ in 0..<16 where !(row.exists && row.isHittable) {
      chat.swipeDown(velocity: .slow)
    }
    XCTAssertTrue(
      row.exists && row.isHittable,
      "Never reached the run row by scrolling back through the conversation.",
      file: file,
      line: line
    )
  }

  /// The rows whose position is the reader's place, for a run about to be opened.
  ///
  /// Always the run's own row, since nothing above it changes size when it opens. Also the
  /// turn above it when that turn is built; an unbuilt turn's `.zero` frame would prove
  /// nothing.
  private func placeAnchors(
    _ app: XCUIApplication,
    run: XCUIElement
  ) -> [(String, XCUIElement)] {
    var anchors = [("the run's own row", run)]
    let above = element(app, "pane.chat.turn.human")
    if above.exists, above.frame.height > 0, above.frame.minY < run.frame.minY {
      anchors.append(("the turn above it", above))
    }
    return anchors
  }

  /// Compares the anchors' top edges before and after a run opens, to a point of tolerance.
  private func assertUnmoved(
    _ named: [(String, XCUIElement)],
    _ before: [CGRect],
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    for (index, (name, element)) in named.enumerated() {
      XCTAssertEqual(
        element.frame.minY,
        before[index].minY,
        accuracy: 1,
        "Opening the run moved \(name): it was at \(before[index]) and is now at "
          + "\(element.frame). Opening a run must not cost the reader their place.",
        file: file,
        line: line
      )
    }
  }

  // MARK: - What opening a run shows

  /// The forty-call run, opened from where the chat starts. Closed, it names three calls and
  /// counts thirty-seven. Open, it names six and counts thirty-four, and the tapped row has
  /// not moved.
  func testOpeningTheLongRunNamesSixCallsCountsTheRestAndKeepsThePlace() {
    let app = connectedHost()
    let chat = openChat(app)

    let run = runRow(app, saying: "40 tool calls")
    let runID = "3f8c1d20-0000-4000-8000-000000000002-4"
    scrollBackTo(run, in: chat)
    // Closed names the last three calls (`ToolRun.closedLimit`).
    require(app, "pane.chat.turn.tools.\(runID).call.2", "A closed run names its last three calls")
    XCTAssertEqual(
      (0..<3).map { call(app, runID: runID, $0).label },
      ["Grep, open_session", "Read, pool.rs", "Edit, session.rs"],
      "The three most recent calls, spoken as name and target.\nTree was:\n\(app.debugDescription)"
    )
    requireGone(
      app, "pane.chat.turn.tools.\(runID).call.3", "Three is the whole of what a closed run names")
    XCTAssertEqual(
      require(app, "pane.chat.turn.tools.\(runID).more", "Expected the rest to be counted closed")
        .label,
      "+37 more",
      "A closed run counts what it did not name.\nTree was:\n\(app.debugDescription)"
    )
    requireGone(
      app, "pane.chat.turn.tools.\(runID).earlier",
      "The opened run's sentence belongs to the opened run"
    )
    let closedShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    closedShot.name = "tool-run-closed"
    closedShot.lifetime = .keepAlways
    add(closedShot)

    let anchors = placeAnchors(app, run: run)
    let before = anchors.map { $0.1.frame }
    run.tap()

    let earlier = require(
      app, "pane.chat.turn.tools.\(runID).earlier", "Expected the rest to be counted")
    XCTAssertEqual(
      earlier.label,
      "…and 34 earlier calls, same kinds.",
      "The opened run must count what it did not name.\nTree was:\n\(app.debugDescription)"
    )
    // Name and target, in the order the agent made them.
    require(app, "pane.chat.turn.tools.\(runID).call.5", "Expected six calls to be named")
    XCTAssertEqual(
      (0..<6).map { call(app, runID: runID, $0).label },
      // `TranscriptParser` reduces a `file_path` to its last component to fit the row.
      [
        "Read, session.rs",
        "Edit, pool.rs",
        "Bash, cargo test",
        "Grep, open_session",
        "Read, pool.rs",
        "Edit, session.rs",
      ],
      "The six most recent calls, spoken as name and target.\nTree was:\n\(app.debugDescription)"
    )
    requireGone(
      app, "pane.chat.turn.tools.\(runID).call.6", "Six is the whole of what an open run names")
    requireGone(
      app, "pane.chat.turn.tools.\(runID).more", "The closed count belongs to the closed run")
    let openedShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    openedShot.name = "tool-run-opened"
    openedShot.lifetime = .keepAlways
    add(openedShot)

    assertUnmoved(anchors, before)

    // Closing returns the row to its three calls and its count.
    run.tap()
    requireGone(
      app, "pane.chat.turn.tools.\(runID).call.3", "Closing a run puts the other three away")
    requireGone(
      app, "pane.chat.turn.tools.\(runID).earlier", "…and the sentence that counted the rest")
    require(app, "pane.chat.turn.tools.\(runID).more", "…and the closed count comes back")
    XCTAssertEqual(
      run.label,
      "40 tool calls.",
      "A closed run must not announce the tally that only its opened header draws.\nTree was:\n\(app.debugDescription)"
    )
  }

  /// A run of three opens to exactly three rows and no remainder line, which a hard-coded
  /// `suffix(6)` with a sentence under it would fail.
  ///
  /// Driven from back up the conversation, with content off screen below as well as above,
  /// the other end of the scroll range.
  func testAShortRunOpensToItsActualLengthAndKeepsThePlaceHigherUp() {
    let app = connectedHost()
    let chat = openChat(app)

    let run = runRow(app, saying: "3 tool calls")
    let runID = "3f8c1d20-0000-4000-8000-000000000002-1"
    scrollBackTo(run, in: chat)
    // Closed, a run of three already shows all three and counts nothing.
    require(app, "pane.chat.turn.tools.\(runID).call.2", "A closed run of three names all three")
    requireGone(
      app, "pane.chat.turn.tools.\(runID).more",
      "A closed run that named the whole run has nothing left to count"
    )

    let anchors = placeAnchors(app, run: run)
    let before = anchors.map { $0.1.frame }
    run.tap()

    require(app, "pane.chat.turn.tools.\(runID).call.2", "Expected all three calls to be named")
    XCTAssertEqual(
      (0..<3).map { call(app, runID: runID, $0).label },
      ["Read, Cargo.toml", "Read, mod.rs", "Grep, open_session"],
      "Every call in a short run is named.\nTree was:\n\(app.debugDescription)"
    )
    requireGone(
      app, "pane.chat.turn.tools.\(runID).call.3", "A run of three opens to exactly three rows")
    requireGone(
      app,
      "pane.chat.turn.tools.\(runID).earlier",
      "A run that opened to all of itself has nothing left to count"
    )
    // The kinds tally cannot be seen here. The header is one element with
    // `children: .ignore`, so the tally publishes nothing. `ToolRunOpeningTests` covers it.

    assertUnmoved(anchors, before)
  }

  // MARK: - What an open run survives

  /// An open run stays open across a switch to Terminal and back. The switch tears the chat
  /// down, because it is a plain `if` in `TerminalScreen.paneSurfaces`, so the state lives
  /// on `PaneTranscriptModel`, cached on the connection.
  func testAnOpenRunIsStillOpenAfterSwitchingToTheTerminalAndBack() {
    let app = connectedHost()
    let chat = openChat(app)

    let run = runRow(app, saying: "40 tool calls")
    let runID = "3f8c1d20-0000-4000-8000-000000000002-4"
    scrollBackTo(run, in: chat)
    run.tap()
    // The fourth row, because a closed run already names three.
    require(app, "pane.chat.turn.tools.\(runID).call.3", "Expected the run to have opened")

    require(app, "pane.surface.terminal", "Expected the Show Terminal toggle").tap()
    require(app, "terminal.view", "Expected the terminal after switching to it")
    require(app, "pane.surface.chat", "Expected the Show Chat toggle").tap()

    require(
      app,
      "pane.chat.turn.tools.\(runID).call.3",
      "A run the reader opened must still be open after a look at the terminal"
    )
  }

  // MARK: - File edits as diffs

  /// Each edit call's diff card shows under its run while the run is closed, a pending
  /// edit's card shows beside its prompt, and a long `Write` starts collapsed and opens on
  /// `Show All`.
  ///
  /// The lines and the collapse are `FileEditDiffTests`. This covers the wiring: that the
  /// parse reaches the card, and that the toggle reaches `shown.expanded` and back.
  func testEditCallsDrawDiffsAndALongWriteExpandsOnShowAll() {
    XCUIDevice.shared.orientation = .portrait
    let app = connectedHostApp(["-uiTestingEditTranscript", "-uiTestingSlowTranscript"])
    require(app, "session.workspace", "Expected the session tree")
    let chat = openChat(app)
    let session = "3f8c1d20-0000-4000-8000-000000000002"
    let finished = "pane.chat.turn.tools.\(session)-1"

    // The pending edit, at rest beside its prompt.
    let pending = require(
      app, "pane.chat.turn.tools.\(session)-3.edit.0", "Expected the pending Edit's diff")
    XCTAssertEqual(
      pending.label, "Diff of /Users/dev/dev/driverr/docs/index.md, 1 line added, 0 lines removed",
      "The pending card names its file and its change.\nTree was:\n\(app.debugDescription)")

    // The long Write, collapsed, with its control.
    let write = require(app, "\(finished).edit.3", "Expected the Write's diff")
    let expand = require(app, "\(finished).edit.3.expand", "Expected the long Write to offer Show All")
    scrollBackTo(expand, in: chat)
    XCTAssertEqual(expand.label, "Show All")
    XCTAssertEqual(
      write.value as? String, "Showing 12 of 40 lines",
      "A collapsed card says it is cut.\nTree was:\n\(app.debugDescription)")
    let collapsedHeight = write.frame.height

    expand.tap()
    let expanded = expectation(
      for: NSPredicate(format: "label == %@", "Show Less"), evaluatedWith: expand)
    wait(for: [expanded], timeout: 5)
    XCTAssertGreaterThan(
      write.frame.height, collapsedHeight * 2,
      "Show All must draw the rest of the Write's 40 lines, not only relabel the button")
    XCTAssertEqual(
      write.value as? String ?? "", "",
      "An expanded card under the cap is whole and says nothing about a cut.\nTree was:\n\(app.debugDescription)")

    // The Edit and the MultiEdit, above, while the run itself stays closed.
    let multi = element(app, "\(finished).edit.2")
    scrollBackTo(multi, in: chat)
    XCTAssertEqual(
      multi.label, "Diff of /Users/dev/dev/driverr/src/config.rs, 3 lines added, 2 lines removed",
      "The MultiEdit's card counts both of its edits.\nTree was:\n\(app.debugDescription)")
    let edit = element(app, "\(finished).edit.1")
    scrollBackTo(edit, in: chat)
    XCTAssertEqual(
      edit.label, "Diff of /Users/dev/dev/driverr/src/pool.rs, 2 lines added, 2 lines removed",
      "The Edit's card counts its change.\nTree was:\n\(app.debugDescription)")
    requireGone(app, "\(finished).edit.1.expand", "A short card offers nothing to expand")
    requireGone(app, "\(finished).edit.0", "The Read in the run draws no card")
    requireGone(
      app, "\(finished).call.3", "The cards show while the run stays closed, three rows named")
  }

  /// A tap on an edit's card opens its file read-only at the edit, and a tap on a call row
  /// that names a file opens that file. Both through the scene's sheet at the window's root.
  ///
  /// The wiring only: what is read, where the edit is and what the viewer says are
  /// `FileExcerptTests` and `FileViewerModelTests`, and where the lines rest is
  /// `FileViewerLayoutTests`. The reads are slow, as on a real link, so the sheet is up before
  /// its lines.
  func testAnEditCardOpensItsFileAtTheEdit() {
    XCUIDevice.shared.orientation = .portrait
    let app = connectedHostApp([
      "-uiTestingEditTranscript", "-uiTestingSlowTranscript", "-uiTestingSlowFileRead",
    ])
    require(app, "session.workspace", "Expected the session tree")
    let chat = openChat(app)
    let session = "3f8c1d20-0000-4000-8000-000000000002"

    // The pending edit has not reached `docs/index.md`, so the viewer finds its old line.
    let pending = require(
      app, "pane.chat.turn.tools.\(session)-3.edit.0", "Expected the pending Edit's diff")
    pending.tap()
    let done = require(app, "file.viewer.done", "A tap on the edit card must open the file viewer")
    let located = require(app, "file.viewer.line.3", "Expected the file's lines to arrive")
    XCTAssertTrue(located.isHittable, "The edited line must be on screen.\nTree was:\n\(app.debugDescription)")
    XCTAssertEqual(located.value as? String, "edited", "The edited line is marked")
    done.tap()
    requireGone(app, "file.viewer.done", "Done must close the viewer")

    // The finished run's newest calls, closed: Edit, MultiEdit, Write. The Edit's row opens
    // `pool.rs`, scrolled down to the edit at line 69.
    let row = call(app, runID: "\(session)-1", 0)
    scrollBackTo(row, in: chat)
    row.tap()
    require(app, "file.viewer.done", "A tap on a call row that names a file must open it")
    let edited = require(app, "file.viewer.line.69", "Expected pool.rs to open at its edit")
    XCTAssertTrue(edited.isHittable, "The viewer must scroll to the edit.\nTree was:\n\(app.debugDescription)")
    element(app, "file.viewer.done").tap()
    requireGone(app, "file.viewer.done", "Done must close the viewer")
  }

  /// A path in an agent's message opens its file at its line, and a path to a file that is not
  /// there opens the viewer on "File Not Found".
  ///
  /// The wiring only: which spans are paths, the URL and the line cut are `FileLinkTests` and
  /// `FileExcerptTests`, and where the line rests is `FileViewerLayoutTests`. A UI test, because
  /// only a real tap shows that a link run inside a chat cell reaches the turn's `openURL`, and
  /// that the root's sheet then comes up. The link is found by its words: SwiftUI publishes it
  /// as a `Link` under the turn's one combined element.
  func testAPathInAMessageOpensItsFileAtTheLine() {
    XCUIDevice.shared.orientation = .portrait
    let app = connectedHostApp([
      "-uiTestingEditTranscript", "-uiTestingSlowTranscript", "-uiTestingSlowFileRead",
    ])
    require(app, "session.workspace", "Expected the session tree")
    let chat = openChat(app)

    let path = pathLink(app, "src/pool.rs:70")
    XCTAssertTrue(
      path.waitForExistence(timeout: 10),
      "Expected the message's path to be a link.\nTree was:\n\(app.debugDescription)")
    scrollBackTo(path, in: chat)
    path.tap()
    let done = require(app, "file.viewer.done", "A tap on a path in a message must open the file viewer")
    let line = require(app, "file.viewer.line.70", "Expected pool.rs to open at line 70")
    XCTAssertTrue(line.isHittable, "The viewer must scroll to the line.\nTree was:\n\(app.debugDescription)")
    XCTAssertNotEqual(line.value as? String, "edited", "A linked line is not an edit")
    done.tap()
    requireGone(app, "file.viewer.done", "Done must close the viewer")

    let missing = pathLink(app, "docs/gone.md")
    scrollBackTo(missing, in: chat)
    missing.tap()
    require(app, "file.viewer.error", "A path to a file that is not there must say so")
    element(app, "file.viewer.done").tap()
    requireGone(app, "file.viewer.done", "Done must close the viewer")
  }

  /// A path link in the chat, by its words.
  private func pathLink(_ app: XCUIApplication, _ words: String) -> XCUIElement {
    app.links.matching(NSPredicate(format: "label == %@", words)).firstMatch
  }
}
