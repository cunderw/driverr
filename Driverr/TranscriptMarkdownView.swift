import DriverrCore
import SwiftUI
import UIKit

/// An assistant turn's markdown, drawn. The view half of `TranscriptMarkdown.blocks(from:)`.
///
/// **A stack of blocks, not one styled `AttributedString`.** An attributed string cannot
/// scroll a code block sideways or give each diff line its own background, so code wrapped
/// mid-token and patches wrapped into walls of `+` and `-`.
///
/// What the markdown is (the split, the diff parse, the line budget) is decided in
/// `DriverrCore` and tested there. This file decides only how each block looks.
///
/// Semantic colours, never a hex. The chat is app chrome, not the themed terminal, so
/// system green, red and fills work in light and dark.
struct TranscriptMarkdownView: View {
  /// The turn's blocks and inline strings, parsed when the page settled, so this body
  /// parses nothing. `TranscriptTurnRender`'s fallbacks let a preview draw.
  let render: TranscriptTurnRender
  /// One line allowance per block, or `nil` to draw every block whole. A block allowed no
  /// lines is not drawn; see `TranscriptMarkdown.allowances(forLineCounts:budget:)`.
  var allowances: [Int]?
  /// The width the turn is drawn at, so code and diff rows reach the card's edge. `0`
  /// before the first layout, which draws ragged for one frame.
  var contentWidth: CGFloat = 0
  /// What a tap on a diff opens, or `nil` for a diff whose file cannot be opened. `nil` as a
  /// whole where there is no file viewer.
  var openDiff: ((TranscriptDiff) -> (() -> Void)?)? = nil
  /// The search query to draw in bold in the prose, headings and list items, or `nil`. Code
  /// and diffs are left as they are.
  var emphasis: TranscriptSearchQuery? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(render.blocks.enumerated()), id: \.offset) { index, block in
        let allowance = allowances.map { index < $0.count ? $0[index] : 0 }
        if (allowance ?? 1) > 0 {
          view(for: block, lineLimit: allowance)
            // Extra space above a heading, except the first block, where the card's top
            // inset already opens the gap.
            .padding(.top, block.isHeading && index > 0 ? 6 : 0)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private func view(for block: TranscriptMarkdown.Block, lineLimit: Int?) -> some View {
    switch block {
    case .paragraph(let raw):
      Text(emphasized(render.inline(raw)))
        .font(.body)
        .lineLimit(lineLimit)
        .frame(maxWidth: .infinity, alignment: .leading)
    case .heading(let title, let level):
      Text(emphasized(render.inline(title)))
        .font(Self.headingFont(level: level))
        .lineLimit(lineLimit)
        .frame(maxWidth: .infinity, alignment: .leading)
    case .list(let items, let isOrdered):
      listView(items, isOrdered: isOrdered, lineLimit: lineLimit)
    case .code(let code, _):
      TranscriptCodeBlock(code: code, lineLimit: lineLimit, contentWidth: contentWidth)
    case .diff(let diff):
      TranscriptDiffCard(
        diff: diff, lineLimit: lineLimit, contentWidth: contentWidth, onOpen: openDiff?(diff))
    }
  }

  /// A list, as rows of marker plus text.
  ///
  /// **Not `Text("• " + item)`**, whose wrapped lines run back under the marker. The marker's
  /// own column hangs the indent.
  @ViewBuilder
  private func listView(
    _ items: [TranscriptMarkdown.ListItem], isOrdered: Bool, lineLimit: Int?
  ) -> some View {
    let shown = lineLimit.map { Array(items.prefix($0)) } ?? items
    VStack(alignment: .leading, spacing: 4) {
      ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          // Drawn from `item.number`, not `isOrdered`: a nested bullet inside an ordered run
          // has no number and gets a bullet, not another "1.".
          Text(item.number.map { "\($0)." } ?? "•")
            .font(.body)
            .foregroundStyle(.secondary)
            // A fixed column, so every item's text lines up, two-digit numbers included.
            .frame(minWidth: 18, alignment: .trailing)
          Text(emphasized(render.inline(item.text)))
            .font(.body)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, CGFloat(min(item.depth, 4)) * 16)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// The text as drawn: a path link underlined, so colour is not its only signal, then the
  /// search query in bold. Underline, not weight, because bold is the search's mark. A web
  /// link is left as it is.
  private func emphasized(_ text: AttributedString) -> AttributedString {
    let linked = text.transformingAttributes(
      AttributeScopes.FoundationAttributes.LinkAttribute.self,
      AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute.self
    ) { link, underline in
      if link.value.flatMap(FileLink.init(url:)) != nil { underline.value = .single }
    }
    return emphasis.map { $0.emphasized(linked) } ?? linked
  }

  /// `TurnLineMeasure.headingFont(level:)` measures in the same faces; change both together.
  private static func headingFont(level: Int) -> Font {
    switch level {
    case 1: .title3.weight(.bold)
    case 2: .headline
    default: .subheadline.weight(.semibold)
    }
  }
}

// MARK: - A fenced code block

/// A fenced block, monospaced and **scrolling sideways rather than wrapping**. Wrapping
/// breaks identifiers and indentation, shrinking fails at accessibility sizes, and clipping
/// loses line ends.
private struct TranscriptCodeBlock: View {
  let code: String
  let lineLimit: Int?
  let contentWidth: CGFloat

  var body: some View {
    ScrollView(.horizontal) {
      Text(code)
        .font(.system(.caption, design: .monospaced))
        .lineLimit(lineLimit)
        .textSelection(.enabled)
        // Ideal width, so nothing wraps. Vertical is left free so `lineLimit` can cut.
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        // At least the card's width, so short lines sit on a full block.
        .frame(minWidth: contentWidth, alignment: .leading)
    }
    // A block narrower than the card does not bounce.
    .scrollBounceBehavior(.basedOnSize)
    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }
}

// MARK: - A unified diff

/// A unified diff, drawn as one.
///
/// **The stripes are a layer behind the scrolling text**, so they stay full width. A
/// background on each row would end with its characters. Both stacks draw one fixed-height
/// row per line from the same array, so they stay aligned.
///
/// Colour is never the only signal. Each changed line keeps its `+` or `−` in a gutter,
/// and the card speaks as one sentence (`TranscriptDiff.accessibilityLabel`).
///
/// Drawn by an assistant turn's markdown and by `ToolEditCards`, under a run of tool calls.
struct TranscriptDiffCard: View {
  let diff: TranscriptDiff
  let lineLimit: Int?
  let contentWidth: CGFloat
  /// The lines to draw, for an edit card, which draws `FileEdit.shownLines(isExpanded:)`.
  /// `nil` on the markdown path, which draws `diff.body` cut to `lineLimit`.
  var lines: [TranscriptDiff.Line]? = nil
  /// Spoken after the label, such as how much of a cut card is drawn. Empty for none.
  var spokenValue: String = ""
  /// The path the header shows, when it differs from the patch's own, as an edit card's
  /// does (`FileEdit.displayPath`). The spoken label keeps `diff.filePath`.
  var shownPath: String? = nil
  /// Opens the diff's file in the file viewer, or `nil` where it cannot be opened. With an
  /// action the whole card is the tap target, and its header carries an open glyph.
  var onOpen: (() -> Void)? = nil

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let lines = shownLines
    VStack(alignment: .leading, spacing: 0) {
      header
      ZStack(alignment: .topLeading) {
        VStack(spacing: 0) {
          ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            stripe(for: line)
              .frame(height: rowHeight)
              .frame(maxWidth: .infinity)
          }
        }
        ScrollView(.horizontal) {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
              row(for: line)
            }
          }
        }
        .scrollBounceBehavior(.basedOnSize)
      }
      // The lines stop growing at accessibility2, by the owner's choice: past it a phone
      // shows a dozen characters of each line. The header and Show All are not capped.
      .dynamicTypeSize(...Self.largestLineSize)
    }
    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(diff.accessibilityLabel)
    .accessibilityValue(spokenValue)
    // After the element is made, so the spoken action is the card's own.
    .modifier(OpensOnTap(action: onOpen))
  }

  /// The file the patch is about, and how much changed.
  ///
  /// At an accessibility text size the header stacks the path above the count and wraps it.
  /// On one line the path cut to "/Us….md", and under a closed run an edit card's header is
  /// the only place that names the file.
  @ViewBuilder
  private var header: some View {
    if dynamicTypeSize.isAccessibilitySize {
      headerBand(
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            headerIcon
            headerPath
              .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            openGlyph
          }
          headerSummary
        })
    } else {
      headerBand(
        HStack(spacing: 8) {
          headerIcon
          headerPath
            .lineLimit(1)
            // A path's head and tail identify it.
            .truncationMode(.middle)
          Spacer(minLength: 0)
          headerSummary
          openGlyph
        })
    }
  }

  /// Says the card opens its file. Nothing for a card that does not.
  @ViewBuilder
  private var openGlyph: some View {
    if onOpen != nil {
      Image(systemName: "doc.text.magnifyingglass")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }

  private var headerIcon: some View {
    Image(systemName: "plusminus")
      .font(.caption2)
      .foregroundStyle(.secondary)
  }

  private var headerPath: some View {
    Text(shownPath ?? diff.filePath ?? TranscriptChatCopy.diffWithNoFile)
      .font(.caption.weight(.semibold))
  }

  private var headerSummary: some View {
    // `.primary`: `.secondary` on the header's fill read 3.02:1 in light.
    Text(diff.changeSummary)
      .font(.caption2.monospaced())
      .foregroundStyle(.primary)
  }

  /// The header's band, one line or stacked.
  private func headerBand(_ content: some View) -> some View {
    content
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color(.quaternarySystemFill))
  }

  private var shownLines: [TranscriptDiff.Line] {
    if let lines { return lines }
    guard let lineLimit else { return diff.body }
    // One line of the budget is the header, which is always drawn.
    return Array(diff.body.prefix(max(0, lineLimit - 1)))
  }

  @ViewBuilder
  private func stripe(for line: TranscriptDiff.Line) -> some View {
    switch line {
    case .addition: Color.green.opacity(0.18)
    case .removal: Color.red.opacity(0.18)
    case .hunk: Color(.quaternarySystemFill)
    case .context, .meta: Color.clear
    }
  }

  private func row(for line: TranscriptDiff.Line) -> some View {
    HStack(spacing: 0) {
      Text(marker(for: line))
        .font(font)
        .foregroundStyle(markerTint(for: line))
        .frame(width: markerWidth, alignment: .center)
      Text(line.text)
        .font(font)
        .foregroundStyle(textTint(for: line))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .textSelection(.enabled)
      // **No `Spacer`.** In a horizontal scroll it would make the row infinitely wide. The
      // frame below left-aligns a short row.
    }
    .padding(.trailing, 10)
    .frame(height: rowHeight)
    .frame(minWidth: contentWidth, alignment: .leading)
  }

  private func marker(for line: TranscriptDiff.Line) -> String {
    switch line {
    case .addition: "+"
    case .removal: "−"
    case .hunk, .meta, .context: " "
    }
  }

  private func markerTint(for line: TranscriptDiff.Line) -> Color {
    // `.primary` for every case. The stripe carries the colour and the glyph the shape. A
    // green `+` on the green stripe failed contrast, and `.secondary` read 2.9:1 on both
    // stripes in light.
    .primary
  }

  private func textTint(for line: TranscriptDiff.Line) -> Color {
    switch line {
    // Full-strength ink, because green text on a green stripe fails contrast.
    // A hunk line too, which on an edit card is "Edit 2 of 3": `.secondary` on its fill read
    // 3.02:1 in light.
    case .addition, .removal, .context, .hunk: .primary
    case .meta: .secondary
    }
  }

  private var font: Font { .system(.caption, design: .monospaced) }

  /// A square gutter, so every line's text starts at the same x at any text size.
  private var markerWidth: CGFloat { rowHeight }

  /// The largest size the lines are drawn at. See `body`.
  private static let largestLineSize = DynamicTypeSize.accessibility2

  /// One row's height, from the rows' font at the rows' capped size, so it grows with text
  /// size and stops where the lines do. Both stacks in `body` use it, or the stripes drift
  /// from their lines.
  private var rowHeight: CGFloat {
    let size = min(dynamicTypeSize, Self.largestLineSize)
    let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
    return (UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: traits).lineHeight + 4)
      .rounded()
  }
}

/// A tap anywhere on a diff card opens its file, and a spoken action does the same. Nothing
/// at all without an action, so a card that opens nothing takes no gesture.
///
/// A gesture, not a `Button`: the card holds a sideways `ScrollView`, and its spoken label and
/// identifier must stay the card's own, which a `Button` would merge.
private struct OpensOnTap: ViewModifier {
  let action: (() -> Void)?

  func body(content: Content) -> some View {
    if let action {
      content
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityAction(named: FileViewerCopy.openFile, action)
    } else {
      content
    }
  }
}
