import XCTest

// THROWAWAY (#196 look). Delete before the PR.
final class ZZLiveActivityAnswerLookUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = true
  }

  @MainActor
  private func shot(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  @MainActor
  private func dumpSpringboard(_ springboard: XCUIApplication, _ name: String) {
    let attachment = XCTAttachment(string: springboard.debugDescription)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  @MainActor
  private func expandIsland(_ springboard: XCUIApplication) {
    springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
      .withOffset(CGVector(dx: 0, dy: 30))
      .press(forDuration: 1.2)
    sleep(2)
  }

  @MainActor
  private func launch(_ extra: [String]) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments += [
      "-uiTesting", "-uiTestingSeedHost", "-uiTestingConnected", "-uiTestingOneBlocked",
      "-uiTestingLiveActivity", "-uiTestingSlowTranscript",
    ] + extra
    app.launch()
    let row = app.descendants(matching: .any).matching(identifier: "hosts.row").firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 15))
    row.tap()
    XCTAssertTrue(
      app.descendants(matching: .any).matching(identifier: "connect.connected").firstMatch
        .waitForExistence(timeout: 20))
    // The prompt read lands after the card: slow transcript plus the reads.
    sleep(6)
    return app
  }

  @MainActor
  private func capture(_ prefix: String, extra: [String]) {
    for appearance in [XCUIDevice.Appearance.dark, .light] {
      XCUIDevice.shared.appearance = appearance
      let app = launch(extra)
      let name = "\(prefix)-\(appearance == .dark ? "dark" : "light")"
      shot("\(name)-0-app")
      XCUIDevice.shared.press(.home)
      sleep(2)
      shot("\(name)-1-compact")
      let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
      expandIsland(springboard)
      shot("\(name)-2-expanded")
      dumpSpringboard(springboard, "\(name)-tree")
      app.terminate()
    }
    XCUIDevice.shared.appearance = .light
  }

  @MainActor
  func testPermissionPromptIsland() {
    capture("permission", extra: ["-uiTestingPendingTranscript"])
  }

  @MainActor
  func testQuestionIsland() {
    capture("question", extra: ["-uiTestingMultiQuestionTranscript"])
  }

  /// A real tap on the expanded island's Approve, through SpringBoard.
  @MainActor
  func testApproveFromTheIsland() {
    XCUIDevice.shared.appearance = .dark
    let app = launch(["-uiTestingPendingTranscript"])
    XCUIDevice.shared.press(.home)
    sleep(2)
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    expandIsland(springboard)
    shot("tap-0-expanded")
    dumpSpringboard(springboard, "tap-tree")
    let approve = springboard.buttons["Approve"].firstMatch
    if approve.waitForExistence(timeout: 5) {
      approve.tap()
    } else {
      XCTFail("No Approve button in SpringBoard's tree")
    }
    let front = app.wait(for: .runningForeground, timeout: 15)
    XCTAssertTrue(front, "the app did not come to the front")
    sleep(4)
    shot("tap-1-after")
    let approved = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS 'Approved'")).firstMatch
    XCTAssertTrue(approved.waitForExistence(timeout: 15), "no Approved in the app")
    shot("tap-2-approved")
    let tree = XCTAttachment(string: app.debugDescription)
    tree.name = "tap-app-tree"
    tree.lifetime = .keepAlways
    add(tree)
    XCUIDevice.shared.appearance = .light
  }
}
