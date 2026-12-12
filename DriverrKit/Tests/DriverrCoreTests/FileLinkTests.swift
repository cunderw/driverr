import Foundation
import Testing

@testable import DriverrCore

@Suite("A path an agent's message names")
struct FileLinkTests {
  @Test(
    "a span shaped like a path is a link, with its line or lines",
    arguments: [
      ("src/pool.rs", "src/pool.rs", nil),
      ("src/pool.rs:70", "src/pool.rs", 70...70),
      ("src/pool.rs:70:5", "src/pool.rs", 70...70),
      ("src/pool.rs:70-80", "src/pool.rs", 70...80),
      ("src/pool.rs:80-70", "src/pool.rs", 80...80),
      ("src/pool.rs:0", "src/pool.rs", nil),
      ("./a/b.rs", "./a/b.rs", nil),
      ("./b.rs", "./b.rs", nil),
      ("../x/y.ts", "../x/y.ts", nil),
      ("x/y.d.ts", "x/y.d.ts", nil),
      ("/usr/bin/env", "/usr/bin/env", nil),
      ("~/.zshrc", "~/.zshrc", nil),
      ("~/notes", "~/notes", nil),
      (".github/workflows/tests.yml", ".github/workflows/tests.yml", nil),
      ("Driverr.xcodeproj/project.xcproj", "Driverr.xcodeproj/project.xcproj", nil),
      ("a/.env", "a/.env", nil),
      ("  src/pool.rs:12  ", "src/pool.rs", 12...12),
    ] as [(String, String, ClosedRange<Int>?)])
  func detected(code: String, path: String, lines: ClosedRange<Int>?) {
    #expect(FileLink.detect(inCode: code) == FileLink(path: path, lines: lines))
  }

  @Test(
    "trailing punctuation is not part of the path",
    arguments: ["src/pool.rs.", "src/pool.rs,", "src/pool.rs:", "src/pool.rs)", "src/pool.rs).", "src/pool.rs;"])
  func punctuation(code: String) {
    #expect(FileLink.detect(inCode: code) == FileLink(path: "src/pool.rs"))
  }

  @Test("punctuation after a line suffix is dropped too")
  func punctuationAfterLine() {
    #expect(FileLink.detect(inCode: "src/pool.rs:70.") == FileLink(path: "src/pool.rs", lines: 70...70))
    #expect(FileLink.detect(inCode: "src/pool.rs:70:") == FileLink(path: "src/pool.rs", lines: 70...70))
  }

  @Test(
    "a span that is not shaped like a path is not a link",
    arguments: [
      "README.md", "model.load", "self.width", "v1.2", "feat/200-file-viewer", "origin/main",
      "https://x/y.md", "mailto:a@b", "file:/x/y.rs", "a b/c.rs", "-flag/x.rs", "@scope/pkg.js",
      "*.swift", "src/*.rs", "src/", "/", "~", "~user/x.rs", "", "   ", "a/v1.2", "src/pool.rs:abc",
      "src/pool.rs:70:x", "x/$HOME.rs", "x/a.rs#L70", "a/..", "..", ".",
    ])
  func notDetected(code: String) {
    #expect(FileLink.detect(inCode: code) == nil)
  }

  @Test(
    "an absolute path needs a second slash or an extension, so a slash command is not a link",
    arguments: ["/help", "/clear", "/login", "/compact."])
  func slashCommands(code: String) {
    #expect(FileLink.detect(inCode: code) == nil)
  }

  @Test(
    "an absolute path with a second slash or an extension still links",
    arguments: ["/usr/bin/env", "/etc/hosts", "/notes.md", "/api/users"])
  func absoluteStillLinks(code: String) {
    #expect(FileLink.detect(inCode: code) == FileLink(path: code))
  }

  @Test(
    "a path in parentheses loses both, and an unpaired parenthesis is not a path",
    arguments: [
      ("(src/pool.rs)", "src/pool.rs" as String?),
      ("(src/pool.rs:70).", "src/pool.rs"),
      ("app/(auth)/login/page.tsx", "app/(auth)/login/page.tsx"),
      ("foo/bar.baz()", nil),
      ("(src/pool.rs", nil),
      ("src/pool).rs", nil),
    ])
  func parentheses(code: String, path: String?) {
    #expect(FileLink.detect(inCode: code)?.path == path)
  }

  @Test(
    "the URL carries the path untouched, and reads back",
    arguments: [
      FileLink(path: "src/pool.rs"),
      FileLink(path: "src/pool.rs", lines: 70...70),
      FileLink(path: "src/pool.rs", lines: 70...80),
      FileLink(path: "~/docs/naïve café.md", lines: 3...3),
      FileLink(path: "a/b&c=d?e#f%20g+h.rs", lines: 1...2),
    ])
  func roundTrip(link: FileLink) throws {
    let url = link.url
    #expect(url.scheme == FileLink.scheme)
    #expect(FileLink(url: url) == link)
    // And through the string a link attribute may be carried as.
    #expect(FileLink(url: try #require(URL(string: url.absoluteString))) == link)
  }

  @Test(
    "any other URL is not a file link",
    arguments: [
      "https://example.com/src/pool.rs", "driverr://open?path=x", "mailto:a@b", "src/pool.rs",
      "x-driverr-file:open", "x-driverr-file:open?line=3", "x-driverr-file:other?path=a/b.rs",
    ])
  func otherURLs(string: String) throws {
    #expect(FileLink(url: try #require(URL(string: string))) == nil)
  }

  @Test("a bad line in the URL opens at the top")
  func badLineInURL() throws {
    let url = try #require(URL(string: "x-driverr-file:open?path=a/b.rs&line=0"))
    #expect(FileLink(url: url) == FileLink(path: "a/b.rs"))
    let backwards = try #require(URL(string: "x-driverr-file:open?path=a/b.rs&line=9&end=3"))
    #expect(FileLink(url: backwards) == FileLink(path: "a/b.rs", lines: 9...9))
  }

  @Test(
    "a markdown link whose target is a path on this host is a file link",
    arguments: [
      ("src/pool.rs#L70-L80", "src/pool.rs", 70...80),
      ("src/pool.rs#L70", "src/pool.rs", 70...70),
      ("src/pool.rs", "src/pool.rs", nil),
      ("/srv/app/main.rs#L3", "/srv/app/main.rs", 3...3),
      // Encoded, as the markdown parser hands it over.
      ("docs/na%C3%AFve%20caf%C3%A9.md", "docs/naïve café.md", nil),
      ("src/pool.rs#intro", "src/pool.rs", nil),
      ("src/pool.rs:70", "src/pool.rs", 70...70),
      ("src/pool.rs:70-80", "src/pool.rs", 70...80),
      ("src/pool.rs:70#L3", "src/pool.rs:70", 3...3),
    ] as [(String, String, ClosedRange<Int>?)])
  func markdownTarget(target: String, path: String, lines: ClosedRange<Int>?) throws {
    let url = try #require(URL(string: target))
    #expect(FileLink.fromMarkdownTarget(url) == FileLink(path: path, lines: lines))
  }

  @Test(
    "a markdown link to anywhere else is left alone",
    arguments: ["https://example.com/a.md", "mailto:a@b", "#section", "//host/a.md", "driverr://x"])
  func markdownElsewhere(target: String) throws {
    #expect(FileLink.fromMarkdownTarget(try #require(URL(string: target))) == nil)
  }

  @Test("two links to files with one name are named by their paths")
  func spokenCollision() {
    let links = [
      FileLink(path: "src/pool.rs"), FileLink(path: "lib/pool.rs", lines: 3...3), FileLink(path: "src/a.rs"),
    ]
    #expect(FileViewerCopy.openLink(links[0], among: links) == "Open src/pool.rs")
    #expect(FileViewerCopy.openLink(links[1], among: links) == "Open lib/pool.rs, line 3")
    #expect(FileViewerCopy.openLink(links[2], among: links) == "Open a.rs")
    // The same file at two lines keeps its short name.
    let lines = [FileLink(path: "./src/a.rs", lines: 1...1), FileLink(path: "src/a.rs", lines: 9...9)]
    #expect(FileViewerCopy.openLink(lines[0], among: lines) == "Open a.rs, line 1")
  }

  @Test("the spoken action names the file and its line")
  func spoken() {
    #expect(FileViewerCopy.openLink(FileLink(path: "src/pool.rs", lines: 70...70)) == "Open pool.rs, line 70")
    #expect(
      FileViewerCopy.openLink(FileLink(path: "src/pool.rs", lines: 70...80)) == "Open pool.rs, lines 70 to 80")
    #expect(FileViewerCopy.openLink(FileLink(path: "~/.zshrc")) == "Open .zshrc")
  }
}

@Suite("Links in an agent's inline markdown")
struct TranscriptMarkdownFileLinkTests {
  private static func links(in text: AttributedString) -> [(String, URL)] {
    text.runs.compactMap { run in run.link.map { (String(text[run.range].characters), $0) } }
  }

  @Test("a code span shaped like a path gets a link, and nothing else changes")
  func codeSpan() throws {
    let raw = "See `src/pool.rs:70` and `model.load` in **bold**."
    let parsed = TranscriptMarkdown.inline(raw)
    #expect(String(parsed.characters) == "See src/pool.rs:70 and model.load in bold.")
    let found = Self.links(in: parsed)
    #expect(found.count == 1)
    #expect(found.first?.0 == "src/pool.rs:70")
    #expect(found.first.flatMap { FileLink(url: $0.1) } == FileLink(path: "src/pool.rs", lines: 70...70))
    // Still code: the link is added, not swapped for the face.
    let linked = try #require(parsed.runs.first { $0.link != nil })
    #expect(linked.inlinePresentationIntent?.contains(.code) == true)
  }

  @Test("a path in prose is not a link")
  func prose() {
    #expect(Self.links(in: TranscriptMarkdown.inline("Edited src/pool.rs:70 today.")).isEmpty)
  }

  @Test("a code span inside a web link keeps that link")
  func insideAWebLink() throws {
    let parsed = TranscriptMarkdown.inline("[`src/pool.rs`](https://example.com/pool)")
    let found = Self.links(in: parsed)
    #expect(found.map(\.1) == [try #require(URL(string: "https://example.com/pool"))])
  }

  @Test("a markdown link to a path on the host becomes a file link")
  func markdownLink() {
    let parsed = TranscriptMarkdown.inline("Read [the pool](src/pool.rs#L70-L80) first.")
    let found = Self.links(in: parsed)
    #expect(found.map(\.0) == ["the pool"])
    #expect(found.first.flatMap { FileLink(url: $0.1) } == FileLink(path: "src/pool.rs", lines: 70...80))
  }

  @Test("a file written with and without ./ is listed once")
  func renderNormalises() {
    let text = "`./src/a.rs` and `src/a.rs`, then `././src/a.rs:4` and `src/a.rs:4`."
    let render = TranscriptTurnRender(text: text, blocks: TranscriptMarkdown.blocks(from: text))
    #expect(render.fileLinks == [FileLink(path: "./src/a.rs"), FileLink(path: "././src/a.rs", lines: 4...4)])
  }

  @Test("a turn's render lists its file links once each, in reading order")
  func renderLists() {
    let text = """
      # `docs/a.md`

      `src/pool.rs:70` then `src/b.rs`, and `src/pool.rs:70` again.

      - `src/c.rs:3`
      """
    let render = TranscriptTurnRender(text: text, blocks: TranscriptMarkdown.blocks(from: text))
    #expect(
      render.fileLinks == [
        FileLink(path: "docs/a.md"),
        FileLink(path: "src/pool.rs", lines: 70...70),
        FileLink(path: "src/b.rs"),
        FileLink(path: "src/c.rs", lines: 3...3),
      ])
  }
}
