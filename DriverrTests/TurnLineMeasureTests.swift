import DriverrCore
import Foundation
import Testing
import UIKit

@testable import Driverr

/// A bounded turn draws each paragraph at most at its measured line count, so a count that
/// is short cuts the paragraph with no Show all. Inline code draws monospaced and bold draws
/// bold, both wider than the body face, and must be measured that way.
@MainActor
@Suite("Turn line measure")
struct TurnLineMeasureTests {
  private static let body = UIFont.preferredFont(forTextStyle: .body)

  /// The lines `text` takes when every character is drawn in `font`.
  private static func lines(_ text: String, in font: UIFont, width: CGFloat) -> Int {
    let height = (text as NSString).boundingRect(
      with: CGSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
    ).height
    return max(1, Int((height / font.lineHeight).rounded()))
  }

  @Test("inline code is measured in the monospaced face it draws in")
  func codeIsMonospaced() {
    let path = "src/connection/pool/acquire_with_timeout.rs:70"
    let text = TranscriptMarkdown.inline("`\(path)` `\(path)` `\(path)` `\(path)`")
    let spaced = Array(repeating: path, count: 4).joined(separator: " ")
    let mono = UIFont.monospacedSystemFont(ofSize: Self.body.pointSize, weight: .regular)
    let width: CGFloat = 361
    // The fixture must be one the body face would under-count.
    #expect(Self.lines(spaced, in: mono, width: width) > Self.lines(spaced, in: Self.body, width: width))
    #expect(TurnLineMeasure.lines(of: text, width: width) == Self.lines(spaced, in: mono, width: width))
  }

  @Test("bold is measured bold, and plain prose is unchanged")
  func boldAndPlain() throws {
    let words = Array(repeating: "Wide wording measured", count: 40).joined(separator: " ")
    let width: CGFloat = 361
    let bold = UIFont(
      descriptor: try #require(Self.body.fontDescriptor.withSymbolicTraits(.traitBold)), size: 0)
    // The fixture must be one the body face would under-count when bold.
    #expect(Self.lines(words, in: bold, width: width) > Self.lines(words, in: Self.body, width: width))
    #expect(
      TurnLineMeasure.lines(of: TranscriptMarkdown.inline(words), width: width)
        == Self.lines(words, in: Self.body, width: width))
    #expect(
      TurnLineMeasure.lines(of: TranscriptMarkdown.inline("**\(words)**"), width: width)
        == Self.lines(words, in: bold, width: width))
  }
}
