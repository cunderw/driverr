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
