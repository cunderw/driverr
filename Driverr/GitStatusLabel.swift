import DriverrCore
import SwiftUI

/// One pane's git state on one caption line: a branch glyph, the branch, a mark for
/// uncommitted changes, and arrows for the distance from the upstream.
///
/// The pane rows on the host screen and in the iPad sidebar draw it under the subtitle, and the
/// chat's provenance row draws it under its caption. Secondary throughout: it is a hint, not a
/// status, and the agent's badge keeps the colour.
///
/// One accessibility element that says the state in words, because the mark and the arrows
/// read as symbols.
struct GitStatusLabel: View {
  let status: GitStatus
  /// Between the glyph and the text. The provenance row passes its own, so the glyph sits in
  /// its caption's glyph column.
  var glyphGap: CGFloat = 4

  var body: some View {
    HStack(spacing: glyphGap) {
      Image(systemName: "arrow.triangle.branch")
        .imageScale(.small)
      HStack(spacing: 6) {
        // The name gives way first, from the middle, so a long branch keeps its start and end.
        Text(status.headText + (status.hasChanges ? Self.changedMark : ""))
          .lineLimit(1)
          .truncationMode(.middle)
        if let sync = status.syncText {
          Text(sync)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
        }
      }
    }
    .font(.caption)
    .foregroundStyle(.secondary)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(status.accessibilityLabel)
  }

  /// After the branch's name when anything is uncommitted, as a shell prompt marks it.
  static let changedMark = "*"
}

#if DEBUG
  #Preview("Git status") {
    VStack(alignment: .leading, spacing: 8) {
      GitStatusLabel(
        status: GitStatus(
          head: .branch("main"), upstream: "origin/main", ahead: 2, behind: 0, hasChanges: true))
      GitStatusLabel(
        status: GitStatus(
          head: .branch("feat/201-pane-git-state-with-a-very-long-branch-name"),
          upstream: "origin/feat/201", ahead: 1, behind: 3, hasChanges: false))
      GitStatusLabel(status: GitStatus(head: .detached(oid: "a1b2c3d4e5f6"), hasChanges: false))
    }
    .padding()
  }
#endif
