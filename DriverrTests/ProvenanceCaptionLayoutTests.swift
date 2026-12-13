import DriverrCore
import SwiftUI
import Testing
import UIKit

@testable import Driverr

/// The chat's provenance caption must never cut a word. It ends with the file's age, the one
/// fact on the row that says whether the session is still alive.
///
/// The row draws `TranscriptHeader.caption` where it fits, `shortCaption` where only that fits,
/// and `shortCaption` cut in the middle only where neither does. `ProvenanceRow` reports which
/// of the three drew. This tier cannot read the rendered string back, so a test also compares
/// the drawn caption's width with the width its string takes when nothing clamps it: as wide
/// as that, it rendered whole. `theProbeCanSeeATruncation` shows the comparison can also come
/// out the other way.
///
/// Without a count, the whole caption fits on the 402 pt phone, which leaves it 341 pt; the
/// scope phrases in `TranscriptHeader.caption` are sized against that. With a count, the phone
/// and the Duo draw the short caption. It measures the real `ProvenanceRow`, because the
/// subject is that row's candidates and their `.lineLimit(1)`.
///
/// `.serialized`: see `ChatGlassLayoutTests`.
@MainActor
@Suite("Chat provenance caption", .serialized)
struct ProvenanceCaptionLayoutTests {
  /// The widest caption the app can produce for a six-character agent name: the matched
  /// variant, which carries the longest scope phrase, with the longest age phrase.
  private func widestHeader(contextUsage: ContextUsage? = nil) -> TranscriptHeader {
    TranscriptHeader(
      agentName: "Claude",
      source: TranscriptSource(
        file: TranscriptFile(
          path: "/Users/x/.claude/projects/-x-driverr/3f8c1d20-0000-4000-8000-000000000002.jsonl",
          sizeInBytes: 541_536,
          age: 0
        ),
        provenance: .matchedByDirectory,
        directory: "/Users/x/Dev/projects/driverr"
      ),
      contextUsage: contextUsage
    )
  }

  /// A herdr-core Claude's caption, which carries the other scope phrase of that length.
  private func recordHeader() -> TranscriptHeader {
    TranscriptHeader(
      agentName: "Claude",
      source: TranscriptSource(
        file: TranscriptFile(path: "/x/s.jsonl", sizeInBytes: 1, age: 0),
        provenance: .reportedByHerdr(sessionID: "s"),
        directory: "/x"
      ),
      session: AgentSession(
        agent: "claude", kind: "id", value: "s", source: AgentSession.claudeRecordSource)
    )
  }

  /// What the row drew for its caption.
  private struct Drawn {
    var frame = CGRect.zero
    var variant: ProvenanceRow.CaptionVariant?
  }

  /// The caption's frame and variant when the row is laid out at `width`.
  private func caption(at width: CGFloat, header: TranscriptHeader? = nil) -> Drawn {
    var drawn = Drawn()
    let window = HostedProbe.window(
      ProvenanceRow(
        header: header ?? widestHeader(),
        onCaptionFrame: { drawn = Drawn(frame: $0, variant: $1) }
      ),
      size: CGSize(width: width, height: HostedProbe.phone.height)
    )
    withExtendedLifetime(window) {}
    return drawn
  }

  /// The caption's and the context count's frames when the row carries a count.
  private func frames(
    at width: CGFloat, usage: ContextUsage, typeSize: DynamicTypeSize = .large,
    gitStatus: GitStatus? = nil
  ) -> (caption: Drawn, count: CGRect) {
    var caption = Drawn()
    var count = CGRect.zero
    let window = HostedProbe.window(
      ProvenanceRow(
        header: widestHeader(contextUsage: usage),
        gitStatus: gitStatus,
        onCaptionFrame: { caption = Drawn(frame: $0, variant: $1) },
        onCountFrame: { count = $0 }
      )
      .environment(\.dynamicTypeSize, typeSize),
      size: CGSize(width: width, height: HostedProbe.phone.height)
    )
    withExtendedLifetime(window) {}
    return (caption, count)
  }

  /// The width `text` takes in the caption's font when nothing clamps it.
  private func intrinsicWidth(of text: String) -> CGFloat {
    var frame = CGRect.zero
    let window = HostedProbe.window(
      Text(text).font(.caption).lineLimit(1).fixedSize().measuredFrame { frame = $0 },
      size: CGSize(width: Self.unclamped, height: HostedProbe.phone.height)
    )
    withExtendedLifetime(window) {}
    return frame.width
  }

  /// The string a variant draws for `header`.
  private func text(of variant: ProvenanceRow.CaptionVariant?, for header: TranscriptHeader)
    -> String
  {
    variant == .full ? header.caption : header.shortCaption
  }

  /// The widest count the formatter writes below a million: three digits and a unit.
  private static let widestCount = ContextUsage(
    inputTokens: 0, cacheCreationTokens: 0, cacheReadTokens: 999_999
  )

  /// Wide enough that nothing clamps the caption, so it reports what it wants to be.
  private static let unclamped: CGFloat = 2000

  /// The iPhone Duo's outer display is 466 pt, and its bar column takes the right edge, so the
  /// chat's column is 382 pt: in the Duo tour's chat capture the separator under the Chat and
  /// Terminal picker ends at x 1146 px (3x), and the composer card sits 16 pt inside it.
  private static let duoColumn: CGFloat = 382

  /// Without a context count. See `theCountSurvives` for the Claude case.
  @Test("the whole caption renders at 402 pt without a context count, age included")
  func theCaptionSurvivesOnThePhone() {
    expectTheCaptionIsWhole(at: HostedProbe.phone.width, on: "phone")
  }

  /// The caption wording is shared by every device, so the pad is pinned too.
  @Test("the whole caption renders at 1032 pt without a context count, age included")
  func theCaptionSurvivesOnThePad() {
    expectTheCaptionIsWhole(at: HostedProbe.pad.width, on: "pad")
  }

  @Test("Claude's record fits on the phone too")
  func theRecordCaptionSurvivesOnThePhone() {
    let drawn = caption(at: HostedProbe.phone.width, header: recordHeader())
    let wanted = intrinsicWidth(of: recordHeader().caption)
    #expect(drawn.variant == .full)
    #expect(wanted > 0)
    #expect(drawn.frame.width >= wanted - 0.5)
  }

  /// Lays out a row without a context count; `theCountSurvives` measures the row with one.
  private func expectTheCaptionIsWhole(at width: CGFloat, on device: String) {
    let drawn = caption(at: width)
    let wanted = intrinsicWidth(of: widestHeader().caption)

    #expect(
      drawn.variant == .full,
      """
      The \(device) at \(width) pt draws the \(String(describing: drawn.variant)) caption \
      without a count. It has the room for the whole one, so either the scope phrase in \
      `TranscriptHeader.caption` grew again, or the row stopped leaving the caption its 16 pt \
      inset and \(ProvenanceRow.glyphGap) pt glyph gap.
      """
    )
    #expect(
      drawn.frame.width >= wanted - 0.5,
      """
      The provenance caption resolves to \(drawn.frame.width) pt on the \(device) at \(width) pt, \
      against the \(wanted) pt it takes when nothing clamps it, so \
      \(wanted - drawn.frame.width) pt of it is elided.
      """
    )

    let inset = ProvenanceRow.horizontalPadding
    #expect(
      drawn.frame.maxX <= width - inset + 0.5,
      """
      The caption runs to x \(drawn.frame.maxX) on the \(device) at \(width) pt, past the \
      \(width - inset) pt the row's own \(inset) pt inset leaves it.
      """
    )
  }

  /// Without this, a probe that measured the wrong view would pass every whole-caption test.
  /// At 150 pt not even the short caption fits, so only the last candidate is left.
  @Test("the probe can see a truncation when there is one")
  func theProbeCanSeeATruncation() {
    let squeezed = caption(at: 150)
    let wanted = intrinsicWidth(of: widestHeader().shortCaption)

    #expect(squeezed.variant == .elided)
    #expect(
      squeezed.frame.width > 0 && squeezed.frame.width < wanted - 0.5,
      """
      The caption reports \(squeezed.frame.width) pt in a 150 pt window, against the \
      \(wanted) pt the short caption takes unclamped, so it is not being clamped at all — this \
      probe cannot tell a truncated caption from a whole one, and every other assertion in \
      this suite passes vacuously.
      """
    )
  }

  /// The Duo's outer display cut "reported" to "rep…" before the short caption existed.
  @Test("at the Duo's 382 pt column with a count, a whole caption draws, age included")
  func theCaptionIsWholeOnTheDuoWithACount() {
    expectAWholeCaptionBesideTheCount(at: Self.duoColumn, on: "Duo")
  }

  /// The phone has no room for the whole caption beside a count either, and draws the short one.
  @Test("at 402 pt with a count, a whole caption draws, age included")
  func theCaptionIsWholeOnThePhoneWithACount() {
    expectAWholeCaptionBesideTheCount(at: HostedProbe.phone.width, on: "phone")
  }

  private func expectAWholeCaptionBesideTheCount(at width: CGFloat, on device: String) {
    let header = widestHeader(contextUsage: Self.widestCount)
    let (drawn, count) = frames(at: width, usage: Self.widestCount)
    let string = text(of: drawn.variant, for: header)
    let wanted = intrinsicWidth(of: string)
    print(
      "[provenance caption] \(device) \(width) pt with a count: \(String(describing: drawn.variant)) "
        + "\"\(string)\", \(drawn.frame.width) of \(wanted) pt")

    #expect(
      drawn.variant == .full || drawn.variant == .short,
      """
      The \(device) at \(width) pt draws the \(String(describing: drawn.variant)) caption beside \
      a count, which cuts a word. `shortCaption` must fit here.
      """
    )
    #expect(
      wanted > 0 && drawn.frame.width >= wanted - 0.5,
      """
      "\(string)" resolves to \(drawn.frame.width) pt on the \(device), against the \(wanted) pt \
      it takes unclamped, so it is elided.
      """
    )
    #expect(string.hasSuffix(TranscriptAge.phrase(for: 0)), "\"\(string)\" lost its age.")
    #expect(
      drawn.frame.maxX <= count.minX - ProvenanceRow.glyphGap + 0.5,
      """
      The caption ends at x \(drawn.frame.maxX) and the count starts at \(count.minX) on the \
      \(device): they collide.
      """
    )
  }

  /// The count is `fixedSize`, so the caption gives way. What the caption keeps is printed,
  /// because that trade is a design judgement.
  @Test("the context count renders whole beside the caption on the phone and the pad")
  func theCountSurvives() {
    for (device, width) in [
      ("Duo", Self.duoColumn), ("phone", HostedProbe.phone.width), ("pad", HostedProbe.pad.width),
    ] {
      let clamped = frames(at: width, usage: Self.widestCount)
      let wanted = frames(at: Self.unclamped, usage: Self.widestCount)
      print(
        """
        [provenance count] \(device) \(width) pt: count \(clamped.count.width) pt \
        at x \(clamped.count.minX), \
        caption \(String(describing: clamped.caption.variant)) \(clamped.caption.frame.width) pt
        """
      )

      #expect(clamped.count.width > 0, "The \(device) row drew no count at all.")
      #expect(
        clamped.count.width >= wanted.count.width - 0.5,
        """
        The count resolves to \(clamped.count.width) pt on the \(device), against the \
        \(wanted.count.width) pt it takes unclamped, so it is being truncated. It must not be.
        """
      )
      let inset = ProvenanceRow.horizontalPadding
      #expect(
        clamped.count.maxX <= width - inset + 0.5,
        "The count runs to x \(clamped.count.maxX), past the row's \(inset) pt inset."
      )
      #expect(
        clamped.caption.frame.maxX <= clamped.count.minX - ProvenanceRow.glyphGap + 0.5,
        """
        The caption ends at x \(clamped.caption.frame.maxX) and the count starts at \
        \(clamped.count.minX) on the \(device): they collide.
        """
      )
    }
  }

  /// The pad has the room, so a count there costs the caption nothing.
  @Test("the caption stays whole on the pad with a count beside it")
  func theCaptionStaysWholeOnThePadWithACount() {
    let clamped = frames(at: HostedProbe.pad.width, usage: Self.widestCount)
    let wanted = intrinsicWidth(of: widestHeader().caption)
    #expect(clamped.caption.variant == .full)
    #expect(
      clamped.caption.frame.width >= wanted - 0.5,
      "The pad elides \(wanted - clamped.caption.frame.width) pt of the caption beside a count."
    )
  }

  /// Above AX1 the row stops growing. Uncapped, the `fixedSize` count took 185 pt of the phone's
  /// row at AX3 and left the caption drawing "Clau…ago".
  @Test("the row lays out at AX3 and AX5 exactly as at AX1")
  func theRowIsCappedAtAX1() {
    let width = HostedProbe.phone.width
    let ax1 = frames(at: width, usage: Self.widestCount, typeSize: .accessibility1)
    for size in [DynamicTypeSize.accessibility3, .accessibility5] {
      let larger = frames(at: width, usage: Self.widestCount, typeSize: size)
      print(
        "[provenance count AX] \(size): count \(larger.count.width) pt, "
          + "caption \(String(describing: larger.caption.variant)) "
          + "\(larger.caption.frame.width) pt")
      #expect(
        abs(larger.count.width - ax1.count.width) < 0.5
          && abs(larger.caption.frame.width - ax1.caption.frame.width) < 0.5
          && larger.caption.variant == ax1.caption.variant,
        """
        At \(size) the count is \(larger.count.width) pt and the caption \
        \(larger.caption.frame.width) pt, against \(ax1.count.width) and \
        \(ax1.caption.frame.width) at AX1: the row is not capped.
        """
      )
    }
  }

  /// The git state is a line of its own, so the longest branch changes nothing on the caption's
  /// line: not its variant, not its width, not the count beside it.
  @Test("a long branch on the second line leaves the caption line as it was, at AX1 and AX3")
  func theGitLineLeavesTheCaptionAlone() {
    let branch = GitStatus(
      head: .branch("feat/201-show-the-git-branch-and-state-of-every-agent-pane-in-its-row"),
      upstream: "origin/feat/201", ahead: 12, behind: 3, hasChanges: true)
    let width = HostedProbe.phone.width
    for size in [DynamicTypeSize.large, .accessibility1, .accessibility3] {
      let without = frames(at: width, usage: Self.widestCount, typeSize: size)
      let with = frames(at: width, usage: Self.widestCount, typeSize: size, gitStatus: branch)
      #expect(
        with.caption.variant == without.caption.variant
          && abs(with.caption.frame.width - without.caption.frame.width) < 0.5
          && abs(with.count.minX - without.count.minX) < 0.5,
        """
        At \(size) the git line moved the caption line: \(String(describing: with.caption.variant)) \
        \(with.caption.frame.width) pt, count at \(with.count.minX), against \
        \(String(describing: without.caption.variant)) \(without.caption.frame.width) pt and \
        \(without.count.minX) without it.
        """
      )
    }
  }

  /// The caption's text and the git line's text start at one x whichever glyph the caption
  /// draws, because both glyphs sit in one column. 1 px is a third of a point on these screens.
  @Test("the caption and the git line start their text at one x, for the matched and the exact variant")
  func theGitTextStartsWhereTheCaptionDoes() {
    let branch = GitStatus(head: .branch("main"), upstream: "origin/main", ahead: 2, behind: 0, hasChanges: true)
    let onePixel: CGFloat = 1.0 / 3.0
    for (name, header) in [("matched", widestHeader()), ("exact", recordHeader())] {
      for size in [DynamicTypeSize.large, .accessibility1, .accessibility3] {
        var caption = CGRect.zero
        var git = CGRect.zero
        let window = HostedProbe.window(
          ProvenanceRow(
            header: header,
            gitStatus: branch,
            onCaptionFrame: { frame, _ in caption = frame },
            onGitTextFrame: { git = $0 }
          )
          .environment(\.dynamicTypeSize, size),
          size: CGSize(width: HostedProbe.phone.width, height: HostedProbe.phone.height)
        )
        withExtendedLifetime(window) {}
        #expect(caption.width > 0 && git.width > 0, "\(name) at \(size): a line did not lay out.")
        #expect(
          abs(caption.minX - git.minX) <= onePixel,
          "\(name) at \(size): the caption starts at x \(caption.minX) and the git text at \(git.minX).")
      }
    }
  }

  /// The column is sized for the widest glyph, so no glyph spills out of it into the gap.
  @Test("every glyph the row draws fits the glyph column")
  func everyGlyphFitsTheColumn() {
    var widths: [String: CGFloat] = [:]
    let window = HostedProbe.window(
      VStack {
        ForEach(["doc.text", "checkmark.circle.fill"], id: \.self) { name in
          Image(systemName: name).font(.caption).fixedSize().measuredFrame { widths[name] = $0.width }
        }
        Image(systemName: "arrow.triangle.branch").imageScale(.small).font(.caption).fixedSize()
          .measuredFrame { widths["arrow.triangle.branch"] = $0.width }
      },
      size: CGSize(width: HostedProbe.phone.width, height: HostedProbe.phone.height)
    )
    withExtendedLifetime(window) {}
    print("[provenance glyphs] \(widths.sorted { $0.key < $1.key })")
    #expect(widths.count == 3)
    for (name, width) in widths {
      #expect(
        width > 0 && width <= ProvenanceRow.glyphColumnWidth + 0.01,
        "\(name) is \(width) pt wide; the column is \(ProvenanceRow.glyphColumnWidth) pt.")
    }
  }
}
