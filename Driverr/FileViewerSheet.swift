import DriverrCore
import Observation
import SwiftUI

/// A file the chat asked to show: which pane's computer holds it, where, and the edit to
/// find in it.
struct FileViewRequest: Identifiable, Equatable {
  let id = UUID()
  /// The pane whose computer the file is on. `ConnectionModel.commandRunner(forPane:)` picks
  /// the runner from it.
  let paneID: String
  /// The path to read: absolute, or `~/…`. See `FileReference.resolve(path:paneDirectory:)`.
  let path: String
  /// The path the sheet's title shows, as the chat's cards show it.
  let shownPath: String
  /// The edit whose lines the viewer scrolls to and marks, or `nil` to open at the top.
  let edit: FileEdit?
  /// The lines a link in a message named, scrolled to and marked when there is no edit.
  var lines: ClosedRange<Int>? = nil
}

/// The file viewer's read: loading, then the excerpt or the reason there is none.
///
/// What the excerpt holds and where the edit is (`FileExcerpt`) is decided in `DriverrCore`
/// and tested there. This model only runs the read and keeps its outcome.
@MainActor
@Observable
final class FileViewerModel {
  enum State: Equatable {
    case loading
    case loaded(FileExcerpt)
    case failed(AppError)
  }

  let request: FileViewRequest
  let hostName: String
  private(set) var state: State = .loading

  @ObservationIgnored private let runner: @MainActor () -> CommandRunner?

  init(request: FileViewRequest, hostName: String, runner: @escaping @MainActor () -> CommandRunner?) {
    self.request = request
    self.hostName = hostName
    self.runner = runner
  }

  /// The lines to scroll to and mark, numbered from 1, or `nil`: the lines the edit wrote,
  /// or with no edit the lines a link named, cut to the file.
  var focus: ClosedRange<Int>? {
    guard case .loaded(let excerpt) = state else { return nil }
    if let edit = request.edit { return excerpt.editedLines(for: edit) }
    return request.lines.flatMap(excerpt.focus(forLines:))
  }

  /// Whether the focus is a link's lines rather than an edit's, which the marked rows do not
  /// speak as edited.
  var isLineTarget: Bool { request.edit == nil && request.lines != nil }

  /// The notice over the lines, or `nil`. See `FileViewerCopy.notice(for:edit:lines:)`.
  var notice: String? {
    guard case .loaded(let excerpt) = state else { return nil }
    return FileViewerCopy.notice(for: excerpt, edit: request.edit, lines: request.lines)
  }

  /// Reads the file, once. A read the sheet cancelled by closing is not recorded.
  func load() async {
    if case .loaded = state { return }
    guard let run = runner() else {
      state = .failed(.notConnected(host: hostName))
      return
    }
    state = .loading
    do {
      let excerpt = try await FileExcerpt.read(request.path, run: run)
      if Task.isCancelled { return }
      state = .loaded(excerpt)
    } catch {
      if Task.isCancelled { return }
      state = .failed(
        (error as? AppError) ?? .fileUnavailable(path: request.path, reason: .unreadable))
    }
  }
}

/// A file on the pane's computer, read-only, with line numbers, in the terminal's face.
///
/// Opened from an edit card, a diff in an agent's message, a tool call row that names a file,
/// or a path in a message. It scrolls to the edit's lines, or the path's, and marks them with
/// a faint accent band. A cut, a
/// binary file and a failure are said inline, never in an alert.
struct FileViewerSheet: View {
  @State private var model: FileViewerModel
  let settings: TerminalSettings
  let onDone: () -> Void

  @Environment(\.themeAccent) private var themeAccent

  init(
    request: FileViewRequest,
    hostName: String,
    runner: @escaping @MainActor () -> CommandRunner?,
    settings: TerminalSettings,
    onDone: @escaping () -> Void
  ) {
    _model = State(initialValue: FileViewerModel(request: request, hostName: hostName, runner: runner))
    self.settings = settings
    self.onDone = onDone
  }

  /// For a hosted test, which drives its own model.
  init(model: FileViewerModel, settings: TerminalSettings, onDone: @escaping () -> Void = {}) {
    _model = State(initialValue: model)
    self.settings = settings
    self.onDone = onDone
  }

  var body: some View {
    NavigationStack {
      content
        .navigationTitle(fileName)
        .navigationSubtitle(model.request.shownPath)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button(FileViewerCopy.done, action: onDone)
              // A text button on the toolbar glass (CLAUDE.md, Style).
              .tint(Color.primary)
              .accessibilityIdentifier("file.viewer.done")
          }
        }
    }
    // Keyed on the request, so a dismissal cancels the read.
    .task(id: model.request.id) { await model.load() }
  }

  private var fileName: String {
    let name = model.request.shownPath.split(separator: "/").last.map(String.init)
    return name ?? model.request.shownPath
  }

  @ViewBuilder
  private var content: some View {
    switch model.state {
    case .loading:
      ProgressView(FileViewerCopy.loading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .failed(let error):
      failure(error)
    case .loaded(let excerpt):
      if excerpt.isBinary {
        message(FileViewerCopy.binary(size: excerpt.size), systemImage: "doc.questionmark")
      } else if excerpt.lines.isEmpty {
        message(FileViewerCopy.empty, systemImage: "doc")
      } else {
        VStack(spacing: 0) {
          if let notice = model.notice {
            noticeBar(notice)
          }
          FileLinesView(
            lines: excerpt.lines,
            focus: model.focus,
            focusValue: model.isLineTarget ? "" : FileViewerCopy.editedLine,
            font: terminalFont,
            highlight: themeAccent.opacity(0.16)
          )
        }
      }
    }
  }

  private func noticeBar(_ text: String) -> some View {
    VStack(spacing: 0) {
      Label(text, systemImage: "info.circle")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityIdentifier("file.viewer.notice")
      Divider()
    }
  }

  private func message(_ problem: FileViewerCopy.Problem, systemImage: String) -> some View {
    ContentUnavailableView {
      Label(problem.title, systemImage: systemImage)
        .accessibilityIdentifier("file.viewer.notice")
    } description: {
      Text(problem.detail)
    }
  }

  private func failure(_ error: AppError) -> some View {
    let problem = FileViewerCopy.problem(for: error)
    return ContentUnavailableView {
      Label(problem.title, systemImage: "exclamationmark.triangle")
        .accessibilityIdentifier("file.viewer.error")
    } description: {
      Text(problem.detail)
    } actions: {
      if error.isRetryable {
        Button(FileViewerCopy.retry) {
          Task { await model.load() }
        }
        .accessibilityIdentifier("file.viewer.retry")
      }
    }
  }

  /// The settings' terminal face at the settings' size, as `PaneScreenView` builds it.
  private var terminalFont: Font {
    if let name = settings.font.systemFontName {
      return .custom(name, fixedSize: settings.fontSize)
    }
    return .system(size: settings.fontSize, design: .monospaced)
  }
}

/// The file's lines, each with its number, scrolling both ways and never wrapping.
///
/// **`ScrollPosition`, not a `ScrollViewReader`.** The lines arrive after the sheet is up,
/// so this is a cold open: the lazy stack has built only the rows near its top, and a proxy
/// finds no target there. A position resolves its target as the content arrives.
struct FileLinesView: View {
  /// The lines as drawn: tabs expanded (`FileExcerpt.expandingTabs`), so a line's length in
  /// characters is its width in columns and the longest line is the widest.
  let lines: [String]
  /// The lines to scroll to and mark, numbered from 1.
  let focus: ClosedRange<Int>?
  /// What a marked row speaks after its label: `edited` for an edit, nothing for a link's
  /// line, whose label already names it.
  let focusValue: String
  let font: Font
  let highlight: Color

  init(lines: [String], focus: ClosedRange<Int>?, focusValue: String, font: Font, highlight: Color) {
    self.lines = lines.map(FileExcerpt.expandingTabs)
    self.focus = focus
    self.focusValue = focusValue
    self.font = font
    self.highlight = highlight
  }

  /// Where the first edited line rests: a quarter of the way down, so the lines above it
  /// show it in its place. At the leading edge, so a long line does not move the view
  /// sideways.
  ///
  /// A fraction, not a line count above the focus, because a position aligns to the scroll
  /// view's frame, which runs under the navigation bar: a target at the top edge rested
  /// behind the bar's glass. Near the file's start the scroll stops at the top.
  static let focusAnchor = UnitPoint(x: 0, y: 0.25)

  @State private var position = ScrollPosition(idType: Int.self)
  /// The visible width, so a short line's band still reaches the right edge.
  @State private var viewportWidth: CGFloat = 0
  /// The longest line's row, measured once from a hidden copy.
  ///
  /// **Every row is this wide, not `maxWidth: .infinity`.** A lazy stack takes the width of
  /// the rows it has built, which near the edit are short: the content stopped 25 pt past
  /// the screen and a long line could not be scrolled into view. The longest line is picked
  /// by character count, which is its width in a monospaced face once tabs are expanded.
  /// A wide character (CJK, most emoji) takes two columns and counts as one, so a line of
  /// them can still be clipped.
  @State private var longestRowWidth: CGFloat = 0

  var body: some View {
    let digits = String(lines.count).count
    let rowWidth = max(viewportWidth, longestRowWidth)
    ScrollView([.vertical, .horizontal]) {
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(lines.indices, id: \.self) { index in
          row(number: index + 1, text: lines[index], digits: digits, width: rowWidth)
            .id(index + 1)
        }
      }
      .scrollTargetLayout()
      .padding(.vertical, 8)
    }
    .scrollPosition($position)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewportWidth = $0 }
    .background(alignment: .topLeading) {
      rowContent(
        number: lines.count, text: lines.max { $0.count < $1.count } ?? "", digits: digits
      )
      .hidden()
      .accessibilityHidden(true)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { longestRowWidth = $0 }
    }
    .onAppear {
      guard let focus else { return }
      // Unwrapped: an Optional id compiles and matches nothing.
      position.scrollTo(id: focus.lowerBound, anchor: Self.focusAnchor)
    }
  }

  private func row(number: Int, text: String, digits: Int, width: CGFloat) -> some View {
    let isFocused = focus?.contains(number) == true
    return rowContent(number: number, text: text, digits: digits)
      .frame(minWidth: width, alignment: .leading)
      .background(isFocused ? highlight : Color.clear)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(FileViewerCopy.lineLabel(number, text))
      .accessibilityValue(isFocused ? focusValue : "")
      .accessibilityIdentifier("file.viewer.line.\(number)")
  }

  /// A row at its own width: the number, the line, the margins.
  private func rowContent(number: Int, text: String, digits: Int) -> some View {
    let shownNumber = String(repeating: " ", count: max(0, digits - String(number).count)) + String(number)
    return HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(shownNumber)
        .foregroundStyle(.secondary)
      // A blank line still takes a line's height.
      Text(text.isEmpty ? " " : text)
        .foregroundStyle(.primary)
    }
    .font(font)
    .lineLimit(1)
    .fixedSize(horizontal: true, vertical: false)
    // 16, the notice's and the bar's margin, so the gutter lines up with both.
    .padding(.horizontal, 16)
    .padding(.vertical, 1)
  }
}
