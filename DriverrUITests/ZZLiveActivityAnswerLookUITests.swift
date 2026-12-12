import XCTest

// THROWAWAY (#196 look r2). Delete before the push.
final class ZZLiveActivityAnswerLookUITests: XCTestCase {
  @MainActor
  func testPermissionDark() {
    XCUIDevice.shared.appearance = .dark
    let app = XCUIApplication()
    app.launchArguments += [
      "-uiTesting", "-uiTestingSeedHost", "-uiTestingConnected", "-uiTestingOneBlocked",
      "-uiTestingLiveActivity", "-uiTestingSlowTranscript", "-uiTestingPendingTranscript",
    ]
    app.launch()
    let row = app.descendants(matching: .any).matching(identifier: "hosts.row").firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 15))
    row.tap()
    XCTAssertTrue(
      app.descendants(matching: .any).matching(identifier: "connect.connected").firstMatch
        .waitForExistence(timeout: 20))
    sleep(6)
    XCUIDevice.shared.press(.home)
    sleep(2)
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
      .withOffset(CGVector(dx: 0, dy: 30))
      .press(forDuration: 1.2)
    sleep(2)
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = "expanded"
    shot.lifetime = .keepAlways
    add(shot)
    let tree = XCTAttachment(string: springboard.debugDescription)
    tree.name = "tree"
    tree.lifetime = .keepAlways
    add(tree)
    app.terminate()
    XCUIDevice.shared.appearance = .light
  }
}
