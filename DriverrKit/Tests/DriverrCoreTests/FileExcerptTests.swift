import Foundation
import Testing

@testable import DriverrCore

@Suite("Resolving a path the chat names")
struct FileReferenceTests {
  @Test(
    "an absolute path and a home path stay as they are",
    arguments: ["/srv/app/main.rs", "~", "~/notes.md"])
  func rooted(path: String) {
    #expect(FileReference.resolve(path: path, paneDirectory: "/elsewhere") == path)
    #expect(FileReference.resolve(path: path, paneDirectory: nil) == path)
  }

  @Test("a relative path is read against an absolute pane directory")
  func underAbsolute() {
    #expect(FileReference.resolve(path: "src/pool.rs", paneDirectory: "/srv/app") == "/srv/app/src/pool.rs")
  }

  @Test("a relative path is read against a home pane directory")
  func underHome() {
    #expect(
      FileReference.resolve(path: "src/pool.rs", paneDirectory: "~/dev/driverr") == "~/dev/driverr/src/pool.rs")
    #expect(FileReference.resolve(path: "notes.md", paneDirectory: "~") == "~/notes.md")
  }

  @Test("trailing slashes on the directory and a leading ./ on the path are dropped")
  func tidied() {
    #expect(FileReference.resolve(path: "./src/a.rs", paneDirectory: "/srv/app/") == "/srv/app/src/a.rs")
    #expect(FileReference.resolve(path: "././a.rs", paneDirectory: "/srv//") == "/srv/a.rs")
    #expect(FileReference.resolve(path: "a.rs", paneDirectory: "/") == "/a.rs")
  }

  @Test("with no usable directory, a relative path is not resolved")
  func unresolved() {
    #expect(FileReference.resolve(path: "src/pool.rs", paneDirectory: nil) == nil)
    #expect(FileReference.resolve(path: "src/pool.rs", paneDirectory: "") == nil)
    #expect(FileReference.resolve(path: "src/pool.rs", paneDirectory: "relative/dir") == nil)
    #expect(FileReference.resolve(path: "", paneDirectory: "/srv") == nil)
    #expect(FileReference.resolve(path: "./", paneDirectory: "/srv") == nil)
  }
}

@Suite("FileExcerpt")
struct FileExcerptTests {
  private static let marker = "driverr-file-excerpt"

  /// The command the exec channel hands the login shell, for a file argument already quoted.
  private static func expected(_ argument: String) -> String {
    let script =
      "f=\(argument); "
      + "if [ ! -e \"$f\" ]; then exit 3; fi; "
      + "if [ -d \"$f\" ]; then exit 4; fi; "
      + "if [ ! -f \"$f\" ]; then exit 6; fi; "
      + "if [ ! -r \"$f\" ]; then exit 5; fi; "
      + "printf '\\n%s\\n' \(marker); "
      + "wc -c < \"$f\"; "
      + "n=$(head -c 8000 -- \"$f\" | LC_ALL=C tr -dc '\\000' | wc -c); "
      + "if [ $n -gt 0 ]; then echo binary; else echo text; head -c 262144 -- \"$f\"; fi"
    return "sh -c " + HookInstallCommands.loginShellQuoted(script)
  }

  private static func output(
    _ body: String, size: Int? = nil, kind: String = "text", noise: String = "", status: Int = 0
  ) -> CommandResult {
    let size = size ?? body.utf8.count
    return CommandResult(
      standardOutput: noise + "\n" + marker + "\n" + "  \(size)\n" + kind + "\n" + body,
      standardError: "", exitStatus: status)
  }

  // MARK: Command and quoting

  @Test("the marker shares no text with the folder listing's")
  func markers() {
    #expect(!FileExcerpt.marker.contains(DirectoryListing.marker))
    #expect(!DirectoryListing.marker.contains(FileExcerpt.marker))
  }

  @Test("a plain path is assigned unquoted, and the whole script runs under `sh -c`")
  func plainPath() {
    #expect(FileExcerpt.command(for: "/srv/app/main.rs") == Self.expected("/srv/app/main.rs"))
  }

  @Test(
    "a space, a quote or a backslash is single-quoted, and a plain word stays bare even with a leading dash",
    arguments: [
      ("/srv/my app/a.rs", "'/srv/my app/a.rs'"),
      ("/srv/it's.rs", #"'/srv/it'\''s.rs'"#),
      (#"/srv/a\b.rs"#, #"'/srv/a\b.rs'"#),
      ("-rf", "-rf"),
    ])
  func quoting(path: String, argument: String) {
    #expect(FileExcerpt.command(for: path) == Self.expected(argument))
  }

  @Test("a home path reads from \"$HOME\", which a quoted ~ would not expand")
  func home() {
    #expect(FileExcerpt.command(for: "~/dev/a.rs") == Self.expected(#""$HOME"/dev/a.rs"#))
    #expect(FileExcerpt.command(for: "~/my dir/a.rs") == Self.expected(#""$HOME"/'my dir/a.rs'"#))
  }

  // MARK: Parse

  @Test("a banner before the marker is skipped")
  func banner() throws {
    let excerpt = try FileExcerpt.parse(Self.output("a\nb\n", noise: "Welcome!"), path: "/a")
    #expect(excerpt.lines == ["a", "b"])
    #expect(excerpt.size == 4)
    #expect(!excerpt.isTruncated)
    #expect(!excerpt.isBinary)
    #expect(excerpt.path == "/a")
  }

  @Test("a CRLF file's lines carry no carriage return")
  func crlf() throws {
    #expect(try FileExcerpt.parse(Self.output("a\r\nb\r\n"), path: "/a").lines == ["a", "b"])
  }

  @Test("a file over the limit drops its partial last line")
  func truncated() throws {
    let excerpt = try FileExcerpt.parse(Self.output("one\ntwo\nthr", size: 900_000), path: "/a")
    #expect(excerpt.lines == ["one", "two"])
    #expect(excerpt.isTruncated)
    #expect(excerpt.size == 900_000)
  }

  @Test("a cut that splits a character drops it with its line")
  func splitCharacter() throws {
    // `é` is two bytes; `head -c` kept one, and the exec channel decoded it as U+FFFD.
    let excerpt = try FileExcerpt.parse(Self.output("one\ncaf\u{FFFD}", size: 900_000), path: "/a")
    #expect(excerpt.lines == ["one"])
  }

  @Test("a cut file with no line break keeps its text, less a split character")
  func oneLongLine() throws {
    let excerpt = try FileExcerpt.parse(Self.output("abc\u{FFFD}", size: 900_000), path: "/a")
    #expect(excerpt.lines == ["abc"])
    #expect(excerpt.isTruncated)
  }

  @Test("a file under the limit keeps a replacement character it really holds")
  func wholeFileKeepsItsText() throws {
    #expect(try FileExcerpt.parse(Self.output("caf\u{FFFD}"), path: "/a").lines == ["caf\u{FFFD}"])
  }

  @Test("an empty file has no lines")
  func empty() throws {
    let excerpt = try FileExcerpt.parse(Self.output(""), path: "/a")
    #expect(excerpt.lines.isEmpty)
    #expect(excerpt.size == 0)
  }

  @Test("a binary file has no lines and keeps its size")
  func binary() throws {
    let excerpt = try FileExcerpt.parse(Self.output("", size: 4096, kind: "binary"), path: "/a")
    #expect(excerpt.isBinary)
    #expect(!excerpt.isTruncated)
    #expect(excerpt.lines.isEmpty)
    #expect(excerpt.size == 4096)
  }

  @Test(
    "each exit status names its reason",
    arguments: [
      (3, FileUnavailableReason.missing), (4, .folder), (5, .unreadable), (6, .notRegularFile),
    ])
  func exits(status: Int, reason: FileUnavailableReason) {
    let result = CommandResult(standardOutput: "", standardError: "", exitStatus: status)
    #expect(throws: AppError.fileUnavailable(path: "~/a", reason: reason)) {
      try FileExcerpt.parse(result, path: "~/a")
    }
  }

  @Test("no marker, an unknown kind or another failed status cannot be read")
  func unreadable() {
    let error = AppError.fileUnavailable(path: "/a", reason: .unreadable)
    #expect(throws: error) {
      try FileExcerpt.parse(CommandResult(standardOutput: "hello", standardError: "", exitStatus: 0), path: "/a")
    }
    #expect(throws: error) { try FileExcerpt.parse(Self.output("x", kind: "weird"), path: "/a") }
    #expect(throws: error) { try FileExcerpt.parse(Self.output("x", status: 1), path: "/a") }
    #expect(throws: error) {
      try FileExcerpt.parse(
        CommandResult(standardOutput: "\n\(Self.marker)\nnot-a-number\ntext\n", standardError: "", exitStatus: 0),
        path: "/a")
    }
  }

  @Test("read sends the command once and passes the runner's error through")
  func read() async throws {
    let sent = Sent()
    let excerpt = try await FileExcerpt.read("/a") { command in
      await sent.add(command)
      return Self.output("x\n")
    }
    #expect(excerpt.lines == ["x"])
    #expect(await sent.commands == [FileExcerpt.command(for: "/a")])

    await #expect(throws: AppError.notConnected(host: "box")) {
      try await FileExcerpt.read("/a") { _ in throw AppError.notConnected(host: "box") }
    }
  }

  private actor Sent {
    var commands: [String] = []
    func add(_ command: String) { commands.append(command) }
  }

  // MARK: Where the edit is

  private static let pool = FileExcerpt(
    path: "/pool.rs",
    lines: [
      "struct Pool;",
      "impl Pool {",
      "    pub async fn acquire(&self) -> Connection {",
      "        self.wait_for_slot().await",
      "    }",
      "}",
    ],
    size: 120, isBinary: false)

  private static func edit(old: String, new: String) -> FileEdit {
    FileEdit(filePath: "/pool.rs", change: .replacements([.init(old: old, new: new)]))
  }

  @Test("an applied edit is found by its new text, over several lines")
  func newFound() {
    let edit = Self.edit(
      old: "pub fn acquire(&self) -> Connection {\n        self.wait_for_slot()",
      new: "pub async fn acquire(&self) -> Connection {\n        self.wait_for_slot().await")
    #expect(Self.pool.editedLines(for: edit) == 3...4)
  }

  @Test("an edit that has not reached the file is found by its old text")
  func oldFound() {
    let edit = Self.edit(old: "impl Pool {", new: "impl Pool for Shared {")
    #expect(Self.pool.editedLines(for: edit) == 2...2)
  }

  @Test("a one-line edit is found anywhere in its line")
  func inLine() {
    #expect(Self.pool.editedLines(for: Self.edit(old: "x", new: "wait_for_slot()")) == 4...4)
  }

  @Test("a middle line must match whole")
  func middleLineWhole() {
    let edit = Self.edit(old: "", new: "impl Pool {\n    pub async fn\n        self")
    #expect(Self.pool.editedLines(for: edit) == nil)
  }

  @Test("a Write, a deletion, no match and a match past a cut have no place")
  func noPlace() {
    #expect(Self.pool.editedLines(for: FileEdit(filePath: "/pool.rs", change: .write("x"))) == nil)
    #expect(Self.pool.editedLines(for: Self.edit(old: "gone", new: "")) == nil)
    #expect(Self.pool.editedLines(for: Self.edit(old: "nope", new: "nada")) == nil)
    let cut = FileExcerpt(path: "/pool.rs", lines: Array(Self.pool.lines.prefix(2)), size: 900_000, isBinary: false)
    #expect(cut.editedLines(for: Self.edit(old: "x", new: "wait_for_slot()")) == nil)
  }

  @Test("a line a link names is focused, its range cut to the file's end")
  func lineFocus() {
    #expect(Self.pool.focus(forLines: 3...3) == 3...3)
    #expect(Self.pool.focus(forLines: 2...4) == 2...4)
    #expect(Self.pool.focus(forLines: 5...40) == 5...6)
    #expect(Self.pool.focus(forLines: 6...6) == 6...6)
  }

  @Test("a line past the end, or past the part a cut file shows, focuses nothing")
  func linePastTheEnd() {
    #expect(Self.pool.focus(forLines: 7...7) == nil)
    #expect(Self.pool.focus(forLines: 70...80) == nil)
    let empty = FileExcerpt(path: "/e", lines: [], size: 0, isBinary: false)
    #expect(empty.focus(forLines: 1...1) == nil)
  }

  // MARK: Words

  @Test("a cut file says how much of it is shown")
  func truncatedNotice() {
    #expect(FileViewerCopy.truncated(size: 1_300_000) == "Showing the first 262 KB of 1.3 MB.")
  }

  @Test("the notice names the cut and an edit that was not found, and nothing else")
  func notices() {
    let found = Self.edit(old: "x", new: "wait_for_slot()")
    let lost = Self.edit(old: "nope", new: "nada")
    let write = FileEdit(filePath: "/pool.rs", change: .write("x"))
    #expect(FileViewerCopy.notice(for: Self.pool, edit: nil) == nil)
    #expect(FileViewerCopy.notice(for: Self.pool, edit: found) == nil)
    #expect(FileViewerCopy.notice(for: Self.pool, edit: write) == nil)
    #expect(FileViewerCopy.notice(for: Self.pool, edit: lost) == FileViewerCopy.editNotFound)
    let cut = FileExcerpt(path: "/a", lines: Self.pool.lines, size: 1_300_000, isBinary: false)
    #expect(FileViewerCopy.notice(for: cut, edit: nil) == "Showing the first 262 KB of 1.3 MB.")
    #expect(
      FileViewerCopy.notice(for: cut, edit: lost)
        == "Showing the first 262 KB of 1.3 MB. The edited lines are not in that part.")
    let binary = FileExcerpt(path: "/a", lines: [], size: 1_300_000, isBinary: true)
    #expect(FileViewerCopy.notice(for: binary, edit: lost) == nil)
  }

  @Test("the notice says when a link's line is past the end, or past the part shown")
  func lineNotices() {
    #expect(FileViewerCopy.notice(for: Self.pool, edit: nil, lines: 3...3) == nil)
    #expect(FileViewerCopy.notice(for: Self.pool, edit: nil, lines: 5...40) == nil)
    #expect(
      FileViewerCopy.notice(for: Self.pool, edit: nil, lines: 70...80) == "Line 70 is past the end of the file.")
    let cut = FileExcerpt(path: "/a", lines: Self.pool.lines, size: 1_300_000, isBinary: false)
    #expect(FileViewerCopy.notice(for: cut, edit: nil, lines: 3...3) == "Showing the first 262 KB of 1.3 MB.")
    #expect(
      FileViewerCopy.notice(for: cut, edit: nil, lines: 70...70)
        == "Showing the first 262 KB of 1.3 MB. Line 70 is past the part shown.")
    let binary = FileExcerpt(path: "/a", lines: [], size: 10, isBinary: true)
    #expect(FileViewerCopy.notice(for: binary, edit: nil, lines: 70...70) == nil)
  }

  @Test("a line speaks its number and its text, and a blank line says so")
  func lineLabel() {
    #expect(FileViewerCopy.lineLabel(3, "fn main() {") == "Line 3, fn main() {")
    #expect(FileViewerCopy.lineLabel(4, "   ") == "Line 4, blank")
  }

  @Test("a patch's first hunk becomes one replacement the viewer can find")
  func firstHunk() throws {
    let diff = TranscriptDiff(
      filePath: "src/pool.rs",
      lines: [
        .meta("--- a/src/pool.rs"), .meta("+++ b/src/pool.rs"), .hunk("@@ -1,3 +1,3 @@"),
        .context("impl Pool {"), .removal("    pub fn acquire(&self) -> Connection {"),
        .addition("    pub async fn acquire(&self) -> Connection {"), .context("        self"),
        .hunk("@@ -9,1 +9,1 @@"), .addition("later"),
      ])
    let edit = try #require(FileEdit(firstHunkOf: diff))
    #expect(edit.filePath == "src/pool.rs")
    #expect(
      edit.change
        == .replacements([
          .init(
            old: "impl Pool {\n    pub fn acquire(&self) -> Connection {\n        self",
            new: "impl Pool {\n    pub async fn acquire(&self) -> Connection {\n        self")
        ]))
    #expect(Self.pool.editedLines(for: edit) == 2...4)
    #expect(FileEdit(firstHunkOf: TranscriptDiff(filePath: nil, lines: diff.lines)) == nil)
    #expect(FileEdit(firstHunkOf: TranscriptDiff(filePath: "a", lines: [.hunk("@@ -1 +1 @@")])) == nil)
  }

  @Test(
    "a tab expands to the next stop four columns apart",
    arguments: [
      ("\tx", "    x"),
      ("ab\tc", "ab  c"),
      ("abcd\te", "abcd    e"),
      ("\t\tx", "        x"),
      ("a\t\tb", "a       b"),
      ("no tabs", "no tabs"),
      ("", ""),
    ])
  func tabs(line: String, shown: String) {
    #expect(FileExcerpt.expandingTabs(line) == shown)
  }

  @Test("a binary file says it is not shown, with its size")
  func binaryNotice() {
    let problem = FileViewerCopy.binary(size: 4096)
    #expect(problem.title == "Not a Text File")
    #expect(problem.detail == "4.1 KB. Driverr shows text files only.")
  }

  @Test(
    "each reason has a short title and a sentence that names no path",
    arguments: [
      (FileUnavailableReason.missing, "File Not Found", "The agent may have moved or deleted it."),
      (.folder, "Not a File", "This path is a folder."),
      (.notRegularFile, "Not a Regular File", "Driverr reads only regular files, not devices, pipes or sockets."),
      (.unreadable, "Cannot Read File", "Check that you can read it on this host."),
    ])
  func problems(reason: FileUnavailableReason, title: String, detail: String) {
    let path = "/Users/dev/dev/driverr/docs/index.md"
    let problem = FileViewerCopy.problem(for: .fileUnavailable(path: path, reason: reason))
    #expect(problem == FileViewerCopy.Problem(title: title, detail: detail))
    #expect(!problem.detail.contains("index.md"))
  }

  @Test("any other error keeps its own sentence under the generic title")
  func otherProblem() {
    let error = AppError.notConnected(host: "devbox")
    let problem = FileViewerCopy.problem(for: error)
    #expect(problem.title == FileViewerCopy.cannotRead)
    #expect(problem.detail == error.errorDescription)
  }

  @Test(
    "each reason a file cannot be shown has its own sentence",
    arguments: [
      (FileUnavailableReason.missing, "~/a.rs is not on this host. The agent may have moved or deleted it."),
      (.folder, "~/a.rs is a folder, not a file."),
      (.notRegularFile, "~/a.rs is not a regular file, so Driverr does not read it."),
      (.unreadable, "Could not read ~/a.rs on this host. Check that you can read it."),
    ])
  func reasons(reason: FileUnavailableReason, sentence: String) {
    let error = AppError.fileUnavailable(path: "~/a.rs", reason: reason)
    #expect(error.errorDescription == sentence)
    // An agent can create the file, or finish writing it, at any time.
    #expect(error.isRetryable)
  }
}
