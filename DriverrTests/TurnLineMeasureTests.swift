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
    let bold = UIFont(
      descriptor: try #require(Self.body.fontDescriptor.withSymbolicTraits(.traitBold)), size: 0)
    // A width at which the body face would under-count the bold text, found rather than
    // guessed, because bold is only a little wider.
    let width = try #require(
      stride(from: CGFloat(200), through: 400, by: 1).first {
        Self.lines(words, in: bold, width: $0) > Self.lines(words, in: Self.body, width: $0)
      }, "No width wraps the bold text onto more lines than the body text")
    #expect(
      TurnLineMeasure.lines(of: TranscriptMarkdown.inline(words), width: width)
        == Self.lines(words, in: Self.body, width: width))
    #expect(
      TurnLineMeasure.lines(of: TranscriptMarkdown.inline("**\(words)**"), width: width)
        == Self.lines(words, in: bold, width: width))
  }

  @Test("a heading is measured in its own face and line height")
  func headingFace() throws {
    let words = Array(repeating: "Heading words measured", count: 6).joined(separator: " ")
    let title3 = UIFont.preferredFont(forTextStyle: .title3)
    let bold = UIFont.systemFont(ofSize: title3.pointSize, weight: .bold)
    // A width at which the body face would under-count the heading.
    let width = try #require(
      stride(from: CGFloat(200), through: 400, by: 1).first {
        Self.lines(words, in: bold, width: $0) > Self.lines(words, in: Self.body, width: $0)
      }, "No width wraps the heading onto more lines than the body text")
    #expect(
      TurnLineMeasure.lines(
        of: TranscriptMarkdown.inline(words), width: width, font: TurnLineMeasure.headingFont(level: 1))
        == Self.lines(words, in: bold, width: width))
  }
}
