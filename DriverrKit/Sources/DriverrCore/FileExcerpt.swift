import Foundation

/// The path a chat names, made into one the host can open.
///
/// An agent's call names its file absolute, as `~/…`, or relative to the folder it runs in.
/// A relative path is read against the pane's directory. With no directory it is not
/// resolved at all: the exec shell starts in the login account's home, and a file read
/// from there would be some other file with the same name.
public enum FileReference {
  /// `path` as the host can open it: absolute, or `~/…`. `nil` for an empty path, and for a
  /// relative path with no directory to read it against.
  ///
  /// `paneDirectory` may be absolute or `~/…`, as herdr reports it. Its trailing slashes are
  /// trimmed, and each leading `./` of `path` is stripped.
  public static func resolve(path: String, paneDirectory: String?) -> String? {
    guard !path.isEmpty else { return nil }
    if path.hasPrefix("/") || path == "~" || path.hasPrefix("~/") { return path }
    guard let paneDirectory, isRooted(paneDirectory) else { return nil }
    var relative = Substring(path)
    while relative.hasPrefix("./") { relative = relative.dropFirst(2) }
    guard !relative.isEmpty else { return nil }
    var base = Substring(paneDirectory)
    while base.count > 1, base.hasSuffix("/") { base.removeLast() }
    return base == "/" ? "/" + relative : base + "/" + relative
  }

  private static func isRooted(_ directory: String) -> Bool {
    directory.hasPrefix("/") || directory == "~" || directory.hasPrefix("~/")
  }
}

/// The start of one text file on a host, for the read-only file viewer the chat opens.
///
/// `command(for:)` builds one shell command, run over an exec channel, and `parse(_:path:)`
/// reads its output. The two live together so the output shape has one owner.
///
/// **The host decides everything about the bytes.** `CommandResult` decodes output as lossy
/// UTF-8, so a NUL or a cut character cannot be seen reliably from here. The script checks
/// the path, reports its size, and says whether its start holds a NUL byte. Only then does it
/// print the text, at most `byteLimit` bytes of it.
///
/// The output is a marker line, the file's size, `text` or `binary`, and the text. The parse
/// starts at the marker, because an rc file can print before the command does.
public struct FileExcerpt: Hashable, Sendable {
  /// The most bytes of a file the viewer reads. Each line is a row on the phone, and on a
  /// slow link this much arrives in a few seconds. About 6,000 lines of code.
  public static let byteLimit = 262_144
  /// How much of the file's start is searched for a NUL byte, as `git` and `grep` do.
  static let binaryProbeBytes = 8000

  /// The columns between tab stops. 4, not a terminal's 8: it is what Xcode and most code
  /// editors show, and on a phone each column of indent costs a column of code.
  public static let tabWidth = 4

  /// `line` with each tab replaced by the spaces to the next tab stop, so the viewer draws
  /// what it measures. A tab drawn as itself goes to a stop the text system picks, and a
  /// line's width could not be read from its length.
  public static func expandingTabs(_ line: String) -> String {
    guard line.contains("\t") else { return line }
    var shown = ""
    var column = 0
    for character in line {
      if character == "\t" {
        let spaces = tabWidth - column % tabWidth
        shown += String(repeating: " ", count: spaces)
        column += spaces
      } else {
        shown.append(character)
        column += 1
      }
    }
    return shown
  }

  /// The path as it was asked for.
  public let path: String
  /// The file's lines, without line ends. A cut file has no partial last line. Empty for an
  /// empty or binary file.
  public let lines: [String]
  /// The whole file's size in bytes, as the host counted it.
  public let size: Int
  /// The file's start holds a NUL byte, so no text was read.
  public let isBinary: Bool

  public init(path: String, lines: [String], size: Int, isBinary: Bool) {
    self.path = path
    self.lines = lines
    self.size = size
    self.isBinary = isBinary
  }

  /// The file is larger than `byteLimit`, so `lines` holds only its start.
  public var isTruncated: Bool { !isBinary && size > Self.byteLimit }

  /// The line that opens the output, on a line of its own. It shares no text with
  /// `DirectoryListing.marker`, because `FakeDirectoryHost` claims any command holding that.
  static let marker = "driverr-file-excerpt"

  /// The exit statuses the script uses for each reason a path cannot be shown.
  enum Exit {
    static let missing = 3
    static let folder = 4
    static let unreadable = 5
    static let notRegularFile = 6
  }

  /// The shell command that reads `path`, which is absolute or `~/…`.
  ///
  /// The checks run in order: missing, then a folder, then not a regular file (`head` on a
  /// FIFO would wait forever), then not readable. The marker is printed after a line break,
  /// so a banner with no final newline does not glue onto it. `wc -c` reads from standard
  /// input, so it prints no file name. `tr` runs under `LC_ALL=C`: under a UTF-8 locale BSD
  /// `tr` stops at the first byte that is not UTF-8, counts no NUL, and a binary file reads
  /// as text. `FileExcerptShellTests` runs the script under a UTF-8 locale.
  public static func command(for path: String) -> String {
    let script =
      "f=\(DirectoryListing.cdArgument(path)); "
      + "if [ ! -e \"$f\" ]; then exit \(Exit.missing); fi; "
      + "if [ -d \"$f\" ]; then exit \(Exit.folder); fi; "
      + "if [ ! -f \"$f\" ]; then exit \(Exit.notRegularFile); fi; "
      + "if [ ! -r \"$f\" ]; then exit \(Exit.unreadable); fi; "
      + "printf '\\n%s\\n' \(marker); "
      + "wc -c < \"$f\"; "
      + "n=$(head -c \(binaryProbeBytes) -- \"$f\" | LC_ALL=C tr -dc '\\000' | wc -c); "
      + "if [ $n -gt 0 ]; then echo binary; else echo text; head -c \(byteLimit) -- \"$f\"; fi"
    return LoginShell.posix(script)
  }

  /// Reads `path` through `run`: `command(for:)`, sent once, then `parse(_:path:)`.
  ///
  /// `run` must hand the command to the login shell as it is. The command already carries its
  /// own `sh -c`.
  ///
  /// - Throws: `AppError.fileUnavailable`, and whatever `run` throws.
  public static func read(_ path: String, run: CommandRunner) async throws -> FileExcerpt {
    try parse(try await run(command(for: path)), path: path)
  }

  /// Reads the output of `command(for:)`.
  ///
  /// - Throws: `AppError.fileUnavailable`, with the reason the script's exit status gives.
  ///   An output with no marker, size and kind, or any other failed status, is `unreadable`.
  public static func parse(_ result: CommandResult, path: String) throws -> FileExcerpt {
    switch result.exitStatus {
    case Exit.missing: throw AppError.fileUnavailable(path: path, reason: .missing)
    case Exit.folder: throw AppError.fileUnavailable(path: path, reason: .folder)
    case Exit.notRegularFile: throw AppError.fileUnavailable(path: path, reason: .notRegularFile)
    case Exit.unreadable: throw AppError.fileUnavailable(path: path, reason: .unreadable)
    default: break
    }
    let unreadable = AppError.fileUnavailable(path: path, reason: .unreadable)
    guard result.succeeded else { throw unreadable }
    // Scalars, not Characters: "\r\n" is one Character.
    let all = Array(result.standardOutput.unicodeScalars)
    guard let found = all.firstRange(of: Array("\n\(marker)\n".unicodeScalars)) else { throw unreadable }
    var rest = all[found.upperBound...]
    guard let sizeLine = nextLine(&rest),
      let size = Int(sizeLine.trimmingCharacters(in: .whitespaces)),
      let kind = nextLine(&rest)
    else { throw unreadable }
    switch kind {
    case "binary":
      return FileExcerpt(path: path, lines: [], size: size, isBinary: true)
    case "text":
      var text = rest
      if size > byteLimit {
        if let lastBreak = text.lastIndex(of: "\n") {
          // Drops the partial last line, and with it a character the cut split in two.
          text = text[...lastBreak]
        } else {
          // One long line: keep it, less the replacement a split character decoded to.
          while text.last == "\u{FFFD}" { text.removeLast() }
        }
      }
      let content = String(String.UnicodeScalarView(text))
      return FileExcerpt(path: path, lines: FileEdit.fileLines(content), size: size, isBinary: false)
    default:
      throw unreadable
    }
  }

  /// The text up to the next `\n`, and `scalars` moved past it. `nil` with no `\n` left.
  private static func nextLine(_ scalars: inout ArraySlice<Unicode.Scalar>) -> String? {
    guard let end = scalars.firstIndex(of: "\n") else { return nil }
    let line = String(String.UnicodeScalarView(scalars[..<end]))
    scalars = scalars[scalars.index(after: end)...]
    return line
  }

  // MARK: - Where the edit is

  /// The lines, numbered from 1, that `edit`'s first replacement wrote, or `nil`.
  ///
  /// The replacement's `new` text is looked for first, as one run of consecutive lines. When
  /// that is not found, its `old` text is: an edit still waiting on its prompt, or one that
  /// failed, has not reached the file. A `Write` is the whole file, so it has no place to
  /// show, and is `nil`. A match past the end of a cut file is not found.
  ///
  /// An edit's text need not start or end at a line break. Its first line matches the end of
  /// a file line, its last line the start of one, and a one-line text anywhere in a line.
  public func editedLines(for edit: FileEdit) -> ClosedRange<Int>? {
    guard case .replacements(let replacements) = edit.change, let first = replacements.first
    else { return nil }
    return locate(FileEdit.fileLines(first.new)) ?? locate(FileEdit.fileLines(first.old))
  }

  /// The lines a link asked for, cut to the lines that were read, or `nil` when the first of
  /// them is past the end of what was read.
  public func focus(forLines wanted: ClosedRange<Int>) -> ClosedRange<Int>? {
    guard wanted.lowerBound <= lines.count else { return nil }
    return max(1, wanted.lowerBound)...min(wanted.upperBound, lines.count)
  }

  private func locate(_ needle: [String]) -> ClosedRange<Int>? {
    // An empty text (a deletion's `new`) matches anywhere, which says nothing.
    guard !needle.isEmpty, needle.contains(where: { !$0.isEmpty }), needle.count <= lines.count
    else { return nil }
    for start in 0...(lines.count - needle.count) where matches(needle, at: start) {
      return (start + 1)...(start + needle.count)
    }
    return nil
  }

  private func matches(_ needle: [String], at start: Int) -> Bool {
    if needle.count == 1 { return lines[start].contains(needle[0]) }
    for (offset, wanted) in needle.enumerated() {
      let line = lines[start + offset]
      switch offset {
      case 0: if !line.hasSuffix(wanted) { return false }
      case needle.count - 1: if !line.hasPrefix(wanted) { return false }
      default: if line != wanted { return false }
      }
    }
    return true
  }
}

/// Every sentence the file viewer shows.
public enum FileViewerCopy {
  public static let done = "Done"
  /// The spoken action on a card or a row that opens its file.
  public static let openFile = "Open File"
  public static let retry = "Try Again"
  public static let loading = "Reading the file…"

  /// The notice over a cut file.
  public static func truncated(size: Int) -> String {
    "Showing the first \(PaneAttachmentCopy.size(FileExcerpt.byteLimit)) of "
      + "\(PaneAttachmentCopy.size(size))."
  }

  /// The notice when an edit was asked for and its lines are not in what was read.
  public static let editNotFound =
    "The edited lines were not found in the file. It may have changed since."

  /// The notice for a cut file whose edit was not found in the part that was read.
  public static func truncatedEditNotFound(size: Int) -> String {
    truncated(size: size) + " The edited lines are not in that part."
  }

  /// A problem's short title and its sentence, drawn as a `ContentUnavailableView`'s label
  /// and description. The sentence names no path: the sheet's subtitle already does.
  public struct Problem: Hashable, Sendable {
    public let title: String
    public let detail: String
  }

  /// What the viewer says when the file could not be read.
  public static func problem(for error: AppError) -> Problem {
    guard case let .fileUnavailable(_, reason) = error else {
      return Problem(title: cannotRead, detail: error.errorDescription ?? "")
    }
    switch reason {
    case .missing:
      return Problem(title: "File Not Found", detail: "The agent may have moved or deleted it.")
    case .folder:
      return Problem(title: "Not a File", detail: "This path is a folder.")
    case .notRegularFile:
      return Problem(
        title: "Not a Regular File",
        detail: "Driverr reads only regular files, not devices, pipes or sockets.")
    case .unreadable:
      return Problem(title: cannotRead, detail: "Check that you can read it on this host.")
    }
  }

  /// The title for a read that failed for any reason but a named one.
  public static let cannotRead = "Cannot Read File"

  /// What the viewer says instead of a binary file's bytes.
  public static func binary(size: Int) -> Problem {
    Problem(
      title: "Not a Text File",
      detail: "\(PaneAttachmentCopy.size(size)). Driverr shows text files only.")
  }

  /// An empty file, which has no lines to draw.
  public static let empty = Problem(title: "Empty File", detail: "This file has no lines to show.")

  /// The notice's spoken words for a line the edit wrote, after the line's own text.
  public static let editedLine = "edited"

  /// The notice over the lines, or `nil` for none: the cut, an edit that was asked for and
  /// not found, and a link's line past what was read. A `Write` has no place to find, so it
  /// adds nothing. An edit wins over lines.
  public static func notice(
    for excerpt: FileExcerpt, edit: FileEdit?, lines: ClosedRange<Int>? = nil
  ) -> String? {
    guard !excerpt.isBinary else { return nil }
    if edit == nil, let lines, excerpt.focus(forLines: lines) == nil {
      let line = lines.lowerBound
      return excerpt.isTruncated
        ? truncated(size: excerpt.size) + " Line \(line) is past the part shown."
        : "Line \(line) is past the end of the file."
    }
    let notFound: Bool
    if let edit, case .replacements = edit.change {
      notFound = excerpt.editedLines(for: edit) == nil
    } else {
      notFound = false
    }
    switch (excerpt.isTruncated, notFound) {
    case (true, true): return truncatedEditNotFound(size: excerpt.size)
    case (true, false): return truncated(size: excerpt.size)
    case (false, true): return editNotFound
    case (false, false): return nil
    }
  }

  /// The spoken action on a turn for one file its words link to: `Open pool.rs, line 70`.
  /// The file is named by its path when another of `links` is a different file with the same
  /// name: `Open src/pool.rs` and `Open lib/pool.rs`.
  public static func openLink(_ link: FileLink, among links: [FileLink] = []) -> String {
    let path = link.normalizedPath
    let shortName = fileName(path)
    let collides = links.contains { $0.normalizedPath != path && fileName($0.normalizedPath) == shortName }
    let name = collides ? path : shortName
    guard let lines = link.lines else { return "Open \(name)" }
    return lines.count == 1
      ? "Open \(name), line \(lines.lowerBound)"
      : "Open \(name), lines \(lines.lowerBound) to \(lines.upperBound)"
  }

  private static func fileName(_ path: String) -> String {
    path.split(separator: "/").last.map(String.init) ?? path
  }

  /// A line's spoken label: its number and its text.
  public static func lineLabel(_ number: Int, _ text: String) -> String {
    text.trimmingCharacters(in: .whitespaces).isEmpty ? "Line \(number), blank" : "Line \(number), \(text)"
  }
}

extension FileEdit {
  /// A unified diff's first hunk as one replacement, so the viewer can find where a patch in
  /// an agent's message landed. `old` is the hunk's context and removed lines, `new` its
  /// context and added lines. `nil` for a diff with no file or no hunk lines.
  public init?(firstHunkOf diff: TranscriptDiff) {
    guard let path = diff.filePath else { return nil }
    var old: [String] = []
    var new: [String] = []
    var inHunk = false
    lines: for line in diff.lines {
      switch line {
      case .hunk:
        // The second hunk ends the first.
        if inHunk { break lines }
        inHunk = true
        continue
      case .context(let text) where inHunk:
        old.append(text)
        new.append(text)
      case .removal(let text) where inHunk: old.append(text)
      case .addition(let text) where inHunk: new.append(text)
      default: continue
      }
    }
    guard !old.isEmpty || !new.isEmpty else { return nil }
    self.init(
      filePath: path,
      change: .replacements([
        .init(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"))
      ]))
  }
}
