import DriverrCore
import SwiftUI
import Testing
import UIKit

@testable import Driverr

/// The file viewer opens at the edit: the lines it wrote are inside the visible part of the
/// scroll view, not at the top of a file that starts 60 lines earlier.
///
/// The real `FileViewerSheet`, in its own `NavigationStack`, over the UI suite's own
/// `fileFixture`, on the phone and the iPad.
///
/// The read finishes before the view is hosted, because a synchronous test body cannot drain
/// the main actor (`HostedProbeMainActorTests`). That is still the cold open the device sees:
/// `FileLinesView` is built only once the lines are there, so in both cases its rows and its
/// scroll target arrive in its first layout.
@MainActor
@Suite("File viewer layout", .serialized)
struct FileViewerLayoutTests {
  /// The `Edit` the UI suite's edit fixture made to `pool.rs`.
  private static let edit = FileEdit(
    filePath: "/Users/dev/dev/driverr/src/pool.rs",
    change: .replacements([
      .init(
        old: "    pub fn acquire(&self) -> Connection {\n        self.wait_for_slot()\n    }",
        new: "    pub async fn acquire(&self) -> Connection {\n        self.wait_for_slot().await\n    }")
    ]))

  private func scrollViews(in view: UIView) -> [UIScrollView] {
    ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews(in:))
  }

  private func pump(until condition: () -> Bool, budget: Int = 200) {
    for _ in 0..<budget {
      if condition() { return }
      RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
  }

  @Test("the edited lines are on screen once the file loads", arguments: [false, true])
  func theEditIsOnScreen(isPad: Bool) async throws {
    let fixture = AppEnvironment.fileFixture
    let model = FileViewerModel(
      request: FileViewRequest(
        paneID: "w1:p2", path: Self.edit.filePath, shownPath: "src/pool.rs", edit: Self.edit),
      hostName: "box",
      runner: { { command in try #require(fixture.answer(command)) } })
    await model.load()
    let focus = try #require(model.focus, "The fixture's edit was not found: \(model.state)")
    // Far enough down that opening at the top would not show it.
    #expect(focus == 69...71)
    guard case .loaded(let excerpt) = model.state else { return }
    let longest = excerpt.lines.max { $0.count < $1.count } ?? ""
    expectOnScreen(
      model: model, focus: focus, lineCount: excerpt.lines.count, longest: longest, isPad: isPad)
  }

  /// A link to a line in a message opens there, as an edit does.
  @Test("a linked line is on screen once the file loads", arguments: [false, true])
  func aLinkedLineIsOnScreen(isPad: Bool) async throws {
    let fixture = AppEnvironment.fileFixture
    let model = FileViewerModel(
      request: FileViewRequest(
        paneID: "w1:p2", path: Self.edit.filePath, shownPath: "src/pool.rs", edit: nil, lines: 100...100),
      hostName: "box",
      runner: { { command in try #require(fixture.answer(command)) } })
    await model.load()
    let focus = try #require(model.focus, "The linked line was not focused: \(model.state)")
    #expect(focus == 100...100)
    guard case .loaded(let excerpt) = model.state else { return }
    let longest = excerpt.lines.max { $0.count < $1.count } ?? ""
    expectOnScreen(
      model: model, focus: focus, lineCount: excerpt.lines.count, longest: longest, isPad: isPad)
  }

  /// A tab draws to a tab stop, so a line with deep tabs can be the widest while having fewer
  /// characters than a line of spaces. Its end must still scroll into view.
  ///
  /// Ten tabs then 40 letters: 50 characters, but 80 columns at a tab width of 4. The
  /// widest line of spaces is 60 characters. The tab line is line 200 of 300, far below
  /// the rows the lazy stack builds at the top, so only the measured width can account
  /// for it.
  @Test("a tab-indented line is as wide as it is drawn")
  func aTabIndentedLineScrollsIntoView() async throws {
    let path = "/Users/dev/tabs.go"
    let tabbed = String(repeating: "\t", count: 10) + String(repeating: "b", count: 40)
    var lines = Array(repeating: String(repeating: "a", count: 60), count: 299)
    lines.insert(tabbed, at: 199)
    let host = FakeFileHost(home: "/Users/dev", files: [path: lines.joined(separator: "\n") + "\n"])
    let model = FileViewerModel(
      request: FileViewRequest(paneID: "w1:p2", path: path, shownPath: "tabs.go", edit: nil),
      hostName: "box",
      runner: { { command in try #require(host.answer(command)) } })
    await model.load()
    guard case .loaded = model.state else {
      Issue.record("The file did not load: \(model.state)")
      return
    }
    // The tab line as it should draw: 40 columns of indent, then its letters.
    expectWideEnough(model: model, for: String(repeating: " ", count: 40) + String(repeating: "b", count: 40))
  }

  private func expectWideEnough(model: FileViewerModel, for drawn: String) {
    let window = HostedProbe.window(FileViewerSheet(model: model, settings: .default), size: HostedProbe.phone)
    defer { withExtendedLifetime(window) {} }
    let settings = TerminalSettings.default
    let face =
      settings.font.systemFontName.flatMap { UIFont(name: $0, size: settings.fontSize) }
      ?? .monospacedSystemFont(ofSize: settings.fontSize, weight: .regular)
    let drawnWidth = (drawn as NSString).size(withAttributes: [.font: face]).width
    func lines() -> UIScrollView? {
      scrollViews(in: window).max { $0.contentSize.width < $1.contentSize.width }
    }
    // Waits for the width; the assertion below is the verdict either way.
    pump(until: { (lines()?.contentSize.width ?? 0) >= drawnWidth })
    let width = lines()?.contentSize.width ?? 0
    #expect(width >= drawnWidth, "The content is \(width) pt wide; the tab line draws \(drawnWidth) pt.")
  }

  /// The synchronous half: `RunLoop` cannot be pumped from an `async` context.
  private func expectOnScreen(
    model: FileViewerModel, focus: ClosedRange<Int>, lineCount: Int, longest: String, isPad: Bool
  ) {
    let window = HostedProbe.window(
      FileViewerSheet(model: model, settings: .default), size: isPad ? HostedProbe.pad : HostedProbe.phone)
    defer { withExtendedLifetime(window) {} }
    // The lines' scroll view is the one with more content than room.
    func lines() -> UIScrollView? {
      scrollViews(in: window).max { $0.contentSize.height < $1.contentSize.height }
    }
    pump(until: { (lines()?.contentOffset.y ?? 0) > 0 })
    // And settled: two reads a few turns apart agree.
    var last = CGFloat.nan
    pump(until: {
      let now = lines()?.contentOffset.y ?? 0
      defer { last = now }
      return now == last
    })
    guard let scroll = lines() else {
      Issue.record("No scroll view under the file viewer.")
      return
    }
    // Every row is one line of one face, so the rows share one height. The stack's 8 pt
    // padding is at both ends.
    let rowHeight = (scroll.contentSize.height - 16) / CGFloat(lineCount)
    let focusTop = 8 + CGFloat(focus.lowerBound - 1) * rowHeight
    let focusBottom = 8 + CGFloat(focus.upperBound) * rowHeight
    let visibleTop = scroll.contentOffset.y + scroll.adjustedContentInset.top
    let visibleBottom = scroll.contentOffset.y + scroll.bounds.height - scroll.adjustedContentInset.bottom
    let facts =
      "offset \(scroll.contentOffset.y), content \(scroll.contentSize.height), bounds \(scroll.bounds.height), "
      + "insets \(scroll.adjustedContentInset), row \(rowHeight), focus \(focusTop)...\(focusBottom)"
    #expect(focusTop >= visibleTop, "The first edited line is above the visible part. \(facts)")
    #expect(focusBottom <= visibleBottom, "The last edited line is below the visible part. \(facts)")
    // Leading, so a long line does not move the view sideways.
    #expect(scroll.contentOffset.x <= -scroll.adjustedContentInset.left + 0.5, "Scrolled sideways. \(facts)")
    // Wide enough to scroll the longest line into view. A lazy stack sizes to the rows it has
    // built, so a width taken from the rows near the edit stops a sideways scroll short.
    let settings = TerminalSettings.default
    let face =
      settings.font.systemFontName.flatMap { UIFont(name: $0, size: settings.fontSize) }
      ?? .monospacedSystemFont(ofSize: settings.fontSize, weight: .regular)
    let longestWidth = (longest as NSString).size(withAttributes: [.font: face]).width
    #expect(
      scroll.contentSize.width >= longestWidth,
      "The content is \(scroll.contentSize.width) pt wide; the longest line alone is \(longestWidth) pt. \(facts)")
  }
}
