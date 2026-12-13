import DriverrCore
import SwiftUI
import UIKit

/// The caption line at the top of the transcript, saying where the conversation came from,
/// and under it the pane directory's git state when there is one. The raw evidence is a
/// long-press away.
///
/// **It never presents a guess as a fact.** The matched variant says it guessed from the
/// pane's directory, the exact variant drops the guess, and a picked file credits the pick.
///
/// A pure function of the header. `PaneChatView.provenanceHeader(source:)` rebuilds the
/// header on a timer so the age advances.
///
/// Its own type so `HostedProbe` can lay out the row's real modifiers.
struct ProvenanceRow: View {
  let header: TranscriptHeader
  /// The pane directory's git state, on a second caption line. `nil` draws no line.
  var gitStatus: GitStatus? = nil

  /// Where a hosted layout test reads the caption's resolved frame and which variant drew.
  ///
  /// The in-app form of `HostedProbe`'s `measuredFrame(into:)`, which lives in the test
  /// target. It reports through a `background(GeometryReader)` that takes no part in layout,
  /// and installs nothing when `nil`.
  var onCaptionFrame: (@MainActor (CGRect, CaptionVariant) -> Void)?

  /// The gutter between this row's ink and the edge of the chat's column.
  ///
  /// The chat passes 0: the row is the conversation's first cell, and its section carries the
  /// gutter, as the turns' sections do. The default is the phone's gutter, for a row drawn
  /// outside the conversation, as the layout tests draw it.
  var horizontalInset: CGFloat = ProvenanceRow.horizontalPadding

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      captionLine
      if let gitStatus {
        GitStatusLabel(
          status: gitStatus, glyphGap: Self.glyphGap, glyphColumnWidth: Self.glyphColumnWidth,
          onTextFrame: onGitTextFrame)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    // Capped at AX1. Above it the fixed-size count takes the row and the caption loses both
    // the agent's name and the age.
    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    .padding(.horizontal, horizontalInset)
    .padding(.top, 8)
    .padding(.bottom, 4)
    .frame(maxWidth: .infinity, alignment: .leading)
    // No material band and no divider: a caption line or two needs no chrome.
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityLabel)
    // The count is this element's value; see `TranscriptHeader.accessibilityValue`.
    .accessibilityValue(header.accessibilityValue ?? "")
    .accessibilityRemoveTraits(.isSelected)
    .accessibilityIdentifier("pane.chat.header")
    // The session id, directory and filename the caption leaves out, with Copy.
    .contextMenu {
      Text(header.detail)
      // The count's full breakdown. Not copied: Copy is for the evidence naming the file.
      if let usage = header.contextUsage {
        Text(usage.breakdown)
      }
      Button {
        UIPasteboard.general.string = header.detail
      } label: {
        Label("Copy", systemImage: "doc.on.doc")
      }
      .accessibilityIdentifier("pane.chat.header.copy")
    }
  }

  /// The caption's sentence, then the git state's, so the branch is heard after where the
  /// conversation came from.
  private var accessibilityLabel: String {
    guard let gitStatus else { return header.accessibilityLabel }
    return header.accessibilityLabel + ", " + gitStatus.accessibilityLabel
  }

  /// The glyph, the caption and the context count.
  private var captionLine: some View {
    HStack(spacing: Self.glyphGap) {
      // Hidden, because `checkmark.circle` adds an implicit "Selected" label and trait, and
      // the row says its own sentence.
      // In one column with the git line's glyph, so the two lines' text starts at one x.
      GlyphColumn(width: Self.glyphColumnWidth) {
        Image(systemName: header.isExact ? "checkmark.circle.fill" : "doc.text")
          .font(.caption)
          .foregroundStyle(header.isExact ? Color.green : Color.secondary)
      }
      .accessibilityHidden(true)
      // The whole caption where it fits, then the short one, which drops a segment and keeps
      // the age. Cutting a word reads as a bug, so neither of those may truncate: each is
      // `fixedSize`, or `ViewThatFits` would see every candidate fit.
      ViewThatFits(in: .horizontal) {
        caption(header.caption, .full)
          .fixedSize(horizontal: true, vertical: false)
        caption(header.shortCaption, .short)
          .fixedSize(horizontal: true, vertical: false)
        // Only where even the short caption cannot fit, such as at AX1 on a phone with a
        // count. `.middle`, not `.tail`: the age is the last segment and must survive.
        caption(header.shortCaption, .elided)
          .truncationMode(.middle)
      }
      // Takes the free width itself, not via a `Spacer`, so the count sits one `glyphGap`
      // from the caption.
      .frame(maxWidth: .infinity, alignment: .leading)
      // The context count, on the same line to save height. `fixedSize`, so the caption
      // gives way first.
      if let usage = header.contextUsage {
        Text(usage.compact)
          .font(.caption)
          .monospacedDigit()
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .fixedSize()
          .background(countMeasurement)
      }
    }
  }

  /// Which of `ViewThatFits`'s candidates drew the caption.
  enum CaptionVariant: Equatable {
    /// `TranscriptHeader.caption`, whole.
    case full
    /// `TranscriptHeader.shortCaption`, whole.
    case short
    /// `TranscriptHeader.shortCaption`, cut in the middle: the row had room for neither.
    case elided
  }

  private func caption(_ text: String, _ variant: CaptionVariant) -> some View {
    Text(text)
      .font(.caption)
      .foregroundStyle(.secondary)
      .lineLimit(1)
      .background(captionMeasurement(variant))
  }

  /// Installed on every candidate, and only the one `ViewThatFits` draws appears, so the
  /// report names the variant on screen with its own frame.
  @ViewBuilder private func captionMeasurement(_ variant: CaptionVariant) -> some View {
    if let onCaptionFrame {
      GeometryReader { proxy in
        Color.clear.onAppear { onCaptionFrame(proxy.frame(in: .global), variant) }
      }
    }
  }

  /// Where a hosted layout test reads the git line's text frame. Same contract as
  /// `onCaptionFrame`.
  var onGitTextFrame: (@MainActor (CGRect) -> Void)?

  /// Where a hosted layout test reads the context count's frame. Same contract as
  /// `onCaptionFrame`.
  var onCountFrame: (@MainActor (CGRect) -> Void)?

  @ViewBuilder private var countMeasurement: some View {
    if let onCountFrame {
      GeometryReader { proxy in
        Color.clear.onAppear { onCountFrame(proxy.frame(in: .global)) }
      }
    }
  }

  /// The inset the row shares with the rest of the chat's column wherever the column's cap does
  /// not bind. See `horizontalInset`.
  static let horizontalPadding: CGFloat = 16
  /// Between the glyph and the caption.
  static let glyphGap: CGFloat = 8
  /// The glyph column at the default text size: the width of the widest of the row's glyphs,
  /// `checkmark.circle.fill` at 14 pt (measured: `doc.text` 12.7, the branch 11).
  /// `ProvenanceCaptionLayoutTests` measures each glyph against it.
  static let glyphColumnWidth: CGFloat = 14
}
