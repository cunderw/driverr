import DriverrCore
import SwiftUI

/// What the host list shows in place of its hosts while a transcript search is up.
///
/// **Its own `List`, with no selection.** The host list's `List(selection:)` turns a tap into
/// a selection value, and a row there would select a host. Each result is a `Button` that
/// calls `onOpen`, and the screen that owns the presentation opens the pane. No row presents
/// a sheet or an alert (CLAUDE.md, "Never present from inside a presentation").
///
/// **The open result is marked on iPad** (`openHitID`), where the results stay beside the pane
/// in the detail column. The host list marks its selection through `List(selection:)`, which
/// these rows cannot use, so the row draws the fill and carries `.isSelected` itself.
///
/// Identifiers: `search.result` on each match (its label holds the pane, the host and the
/// snippet), `search.failedHost` on each host that did not answer, `search.footer` on the
/// line that counts what was not searched, `search.progress` while the search runs.
struct TranscriptSearchResultsView: View {
  let phase: TranscriptSearchModel.Phase
  /// The result the detail column shows, or `nil`. See `ContentView.openSearchHitID`.
  var openHitID: TranscriptSearchHit.ID? = nil
  let onOpen: (TranscriptSearchHit) -> Void

  var body: some View {
    switch phase {
    case .idle:
      EmptyView()
    case .tooShort:
      ContentUnavailableView {
        Label("Keep Typing", systemImage: "magnifyingglass")
      } description: {
        Text(TranscriptSearchCopy.tooShort)
      }
    case .searching:
      ProgressView(TranscriptSearchCopy.searching)
        .accessibilityIdentifier("search.progress")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .done(let query, let results):
      List {
        if !results.failures.isEmpty {
          Section {
            ForEach(results.failures) { failure in
              FailedHostRow(failure: failure)
            }
          }
        }
        Section {
          ForEach(results.hits) { hit in
            Button {
              onOpen(hit)
            } label: {
              ResultRow(hit: hit, query: query)
            }
            .accessibilityIdentifier("search.result")
            .accessibilityAddTraits(hit.id == openHitID ? .isSelected : [])
            .listRowBackground(hit.id == openHitID ? openRowFill : nil)
          }
        } footer: {
          // On the `Text`, never the `Section`, whose identifier would rename every row.
          if let footer = results.footer {
            Text(footer)
              .accessibilityIdentifier("search.footer")
          }
        }
      }
      // Also under a failed host's row: "could not search beta" alone does not say that the
      // hosts that answered had nothing.
      .overlay {
        if results.hits.isEmpty {
          ContentUnavailableView.search(text: query.text)
        }
      }
    }
  }

  /// The open result's fill: a neutral system fill rather than the accent, because the rows'
  /// text is drawn in the label colours and keeps them. Rounded, as a sidebar selection is.
  private var openRowFill: some View {
    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(uiColor: .systemFill))
  }
}

/// One match: the pane, where it is, when it was said, and the words around the match with
/// the match in bold.
private struct ResultRow: View {
  let hit: TranscriptSearchHit
  let query: TranscriptSearchQuery
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    // At accessibility sizes one line holds a few characters, so the title and the time
    // stack, and nothing is held to one line.
    let isLarge = typeSize.isAccessibilitySize
    VStack(alignment: .leading, spacing: 4) {
      let header = isLarge
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
      header {
        // The fixed vertical size, because a stacked layout's title is still offered one
        // line's height and truncated without it.
        Text(verbatim: hit.paneTitle)
          .font(.headline)
          .lineLimit(isLarge ? nil : 1)
          .fixedSize(horizontal: false, vertical: isLarge)
        if !isLarge { Spacer(minLength: 0) }
        if let at = hit.match.timestamp {
          // The Needs You row's compact form (`4m`, `now`). Formatted once, not a live
          // `Text(_:style:)`, which redraws every second and keeps XCUITest from ever seeing
          // the app idle.
          Text(verbatim: WaitedFor.short(since: at, asOf: Date()))
            .font(.footnote)
            .foregroundStyle(Color.secondary)
            .lineLimit(isLarge ? nil : 1)
        }
      }
      // `Color.primary` and `Color.secondary`, flat, because `.primary` blends toward the
      // button's tint.
      .foregroundStyle(Color.primary)
      Text(verbatim: hit.location.isEmpty ? hit.hostName : "\(hit.hostName) · \(hit.location)")
        .font(.subheadline)
        .foregroundStyle(Color.secondary)
        .lineLimit(isLarge ? nil : 1)
        .truncationMode(.middle)
      Text(snippet)
        .font(.subheadline)
        .foregroundStyle(Color.primary)
        .lineLimit(3)
    }
    .padding(.vertical, 2)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      [hit.paneTitle, hit.hostName, hit.location, hit.match.snippet.text]
        .filter { !$0.isEmpty }.joined(separator: ", "))
  }

  /// The snippet with an ellipsis at each cut end and the match in bold.
  private var snippet: AttributedString {
    let words = hit.match.snippet
    var text = AttributedString(words.text)
    if let range = words.rangeOfMatch(for: query),
      let lower = AttributedString.Index(range.lowerBound, within: text),
      let upper = AttributedString.Index(range.upperBound, within: text)
    {
      text[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
    }
    if words.isCutBefore { text = AttributedString("…") + text }
    if words.isCutAfter { text += AttributedString("…") }
    return text
  }
}

/// A host, or a machine a core added, whose search did not answer.
private struct FailedHostRow: View {
  let failure: TranscriptSearchFailure

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        Text(verbatim: TranscriptSearchCopy.failed(failure))
        Text(verbatim: failure.reason)
          .font(.footnote)
          .foregroundStyle(Color.secondary)
      }
    } icon: {
      Image(systemName: "exclamationmark.triangle")
        .foregroundStyle(.orange)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("search.failedHost")
  }
}
