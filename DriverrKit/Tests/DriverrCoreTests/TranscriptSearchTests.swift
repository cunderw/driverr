import DriverrCore
import Foundation
import Testing

/// The transcript search's query rules, its reading of the host's answer, and its ordering.
struct TranscriptSearchTests {
  private static func query(_ text: String) throws -> TranscriptSearchQuery {
    try #require(TranscriptSearchQuery(text))
  }

  // MARK: - The query

  @Test("a query under three characters, after trimming, starts no search")
  func shortQueriesAreRefused() {
    #expect(TranscriptSearchQuery("ab") == nil)
    #expect(TranscriptSearchQuery("  ab \n") == nil)
    #expect(TranscriptSearchQuery("   ") == nil)
    #expect(TranscriptSearchQuery(" abc ")?.text == "abc")
  }

  @Test("the query reaches the host escaped as a JSON string body")
  func theQueryIsEscapedForAJSONStringBody() throws {
    #expect(try Self.query(#"say "hi""#).jsonEscaped == #"say \"hi\""#)
    #expect(try Self.query(#"C:\dev"#).jsonEscaped == #"C:\\dev"#)
    #expect(try Self.query("a\tb c").jsonEscaped == #"a\tb c"#)
    #expect(try Self.query("a\u{1B}[0m").jsonEscaped == #"a\u001b[0m"#)
    // Non-ASCII is written as itself, as Node and serde write it.
    #expect(try Self.query("café au lait").jsonEscaped == "café au lait")
  }

  @Test("case folds ASCII only, as awk's tolower does under LC_ALL=C")
  func caseFoldsASCIIOnly() throws {
    #expect(TranscriptSearchQuery.folded("Pool ÉCLAIR") == "pool Éclair")
    #expect(try Self.query("POOL").isFound(in: "the connection pool"))
    #expect(try !Self.query("éclair").isFound(in: "ÉCLAIR"))
  }

  // MARK: - Reading the answer

  @Test("markers and matches are read; anything else is dropped")
  func theAnswerIsRead() throws {
    let query = try Self.query("pool")
    let output = """
      !0\tlooked
      0\tuuid-1\t2026-12-01T10:00:00.123Z\t4\t1\t0\tmake the connection pool async
      !1\tmissing
      zsh: no such file
      0\tbroken line
      !2\tsomething
      """
    let answer = TranscriptSearchAnswer.parse(output, query: query)
    #expect(answer.looked == [0])
    #expect(answer.missing == [1])
    let match = try #require(answer.matches.first)
    #expect(answer.matches.count == 1)
    #expect(match.fileIndex == 0)
    #expect(match.recordID == "uuid-1")
    #expect(match.speechRecordsAfter == 4)
    #expect(match.snippet.text == "make the connection pool async")
    #expect(match.snippet.isCutBefore)
    #expect(!match.snippet.isCutAfter)
    let expected = try Date.ISO8601FormatStyle(includingFractionalSeconds: true)
      .parse("2026-12-01T10:00:00.123Z")
    #expect(match.timestamp == expected)
  }

  @Test("a snippet is decoded: quote, backslash, tab, newline and non-ASCII")
  func theSnippetIsDecoded() throws {
    let query = try Self.query(#"say "hi""#)
    let line = "0\tid\t?\t0\t0\t0\t"
      + #"then say \"hi\" to C:\\dev\tnow\nnext \u00e9t\u00e9 \ud83d\ude00"#
    let answer = TranscriptSearchAnswer.parse(line, query: query)
    let match = try #require(answer.matches.first)
    // Every run of whitespace shows as one space.
    #expect(match.snippet.text == #"then say "hi" to C:\dev now next été 😀"#)
    #expect(match.timestamp == nil)
  }

  @Test("a broken escape or surrogate at a cut edge is trimmed, not shown")
  func brokenEdgesAreTrimmed() {
    // A cut escape at the end: `\u00` with too few digits, and a lone backslash.
    #expect(
      TranscriptSearchAnswer.decodedSnippet(#"pool time \u00"#, isCutBefore: false, isCutAfter: true)
        == "pool time ")
    #expect(
      TranscriptSearchAnswer.decodedSnippet(#"pool time \"#, isCutBefore: false, isCutAfter: true)
        == "pool time ")
    // A high surrogate with its low half cut off, and a low half whose high half was cut.
    #expect(
      TranscriptSearchAnswer.decodedSnippet(#"pool \ud83d"#, isCutBefore: false, isCutAfter: true)
        == "pool ")
    #expect(
      TranscriptSearchAnswer.decodedSnippet(#"\ude00 pool"#, isCutBefore: true, isCutAfter: false)
        == " pool")
    // A UTF-8 sequence the host's byte cut split, which arrives as U+FFFD.
    #expect(
      TranscriptSearchAnswer.decodedSnippet("\u{FFFD}\u{FFFD}t\u{E9} pool \u{FFFD}", isCutBefore: true, isCutAfter: true)
        == "t\u{E9} pool ")
    // Not at a cut edge, a replacement character is the text's own and stays.
    #expect(
      TranscriptSearchAnswer.decodedSnippet("\u{FFFD} pool", isCutBefore: false, isCutAfter: false)
        == "\u{FFFD} pool")
  }

  @Test("a match whose decoded snippet does not hold the query is dropped")
  func aMatchInsideAnEscapeIsDropped() throws {
    // The host found `nfoo` in the escaped `\nfoo`, which decodes to a newline and `foo`.
    let query = try Self.query("nfoo")
    let answer = TranscriptSearchAnswer.parse(#"0"# + "\tid\t?\t0\t0\t0\t" + #"bar\nfoo"#, query: query)
    #expect(answer.matches.isEmpty)
  }

  @Test("the match's range in the snippet is found under the fold")
  func theMatchRangeIsFound() throws {
    let snippet = TranscriptSearchSnippet(
      text: "Café: the Connection Pool", isCutBefore: false, isCutAfter: false)
    let range = try #require(snippet.rangeOfMatch(for: try Self.query("connection pool")))
    #expect(snippet.text[range] == "Connection Pool")
  }

  // MARK: - Ordering

  private static func hit(_ id: String, host: String = "workbox", at seconds: TimeInterval?)
    -> TranscriptSearchHit
  {
    TranscriptSearchHit(
      hostID: UUID(), hostName: host, paneID: "w1:p1", paneTitle: "pane", location: "~/dev",
      filePath: "/x/s.jsonl",
      match: TranscriptSearchMatch(
        fileIndex: 0, recordID: id,
        timestamp: seconds.map { Date(timeIntervalSince1970: $0) }, speechRecordsAfter: 0,
        snippet: TranscriptSearchSnippet(text: "x", isCutBefore: false, isCutAfter: false)))
  }

  @Test("hits merge newest first across hosts; no time goes last, in the order given")
  func hitsMergeNewestFirst() {
    let merged = TranscriptSearchResults.merged([
      Self.hit("a", at: 100),
      Self.hit("none-1", at: nil),
      Self.hit("b", host: "beta", at: 300),
      Self.hit("c", at: 200),
      Self.hit("none-2", host: "beta", at: nil),
      Self.hit("d", at: 200),
    ])
    #expect(merged.map(\.match.recordID) == ["b", "c", "d", "a", "none-1", "none-2"])
  }

  @Test("the footer names skipped panes and hosts not connected, and nothing when complete")
  func theFooterNamesWhatWasNotSearched() {
    #expect(TranscriptSearchCopy.footer(skippedPanes: 0, unconnectedHosts: 0) == nil)
    #expect(
      TranscriptSearchCopy.footer(skippedPanes: 1, unconnectedHosts: 0) == "1 pane not searched.")
    #expect(
      TranscriptSearchCopy.footer(skippedPanes: 2, unconnectedHosts: 1)
        == "2 panes not searched. 1 host not connected.")
  }

  @Test("a failure on an added machine is named with its host")
  func aMachineFailureIsNamedWithItsHost() {
    let host = TranscriptSearchFailure(
      hostID: UUID(), hostName: "workbox", machine: nil, reason: "gone")
    let machine = TranscriptSearchFailure(
      hostID: UUID(), hostName: "workbox", machine: "studio", reason: "gone")
    #expect(TranscriptSearchCopy.failed(host) == "Could not search workbox")
    #expect(TranscriptSearchCopy.failed(machine) == "Could not search studio on workbox")
  }

  // MARK: - Reaching a match

  private static func turn(_ id: String, at seconds: TimeInterval? = nil) -> TranscriptTurn {
    TranscriptTurn(
      id: id, speech: .human("x"), at: seconds.map { Date(timeIntervalSince1970: $0) })
  }

  private static func page(
    _ turns: [TranscriptTurn], reachesStart: Bool = false, stoppedShort: Bool = false
  ) -> Transcript {
    Transcript(
      turns: turns,
      window: TranscriptWindow(
        bytesFetched: 100, bytesRead: 100, fileSizeInBytes: 10_000, records: turns.count,
        reachesStartOfFile: reachesStart, stoppedShort: stoppedShort))
  }

  @Test("a record's first turn is found by its id or its first numbered turn, never a prefix")
  func theMatchedTurnIsTheRecordsFirst() {
    let turns = [Self.turn("u10"), Self.turn("u1#1"), Self.turn("u1#2"), Self.turn("u2")]
    #expect(TranscriptReach.turn(matching: "u1", in: turns) == "u1#1")
    #expect(TranscriptReach.turn(matching: "u2", in: turns) == "u2")
    #expect(TranscriptReach.turn(matching: "u10", in: turns) == "u10")
    #expect(TranscriptReach.turn(matching: "u", in: turns) == nil)
    #expect(TranscriptReach.turn(matching: "u3", in: turns) == nil)
  }

  @Test("the first ask is the count plus two for Claude and twice it plus two for Codex")
  func theFirstAskFollowsWhatTheCountCounts() {
    #expect(TranscriptReach.firstAsk(speechRecordsAfter: 30, agent: .claude, holding: 6) == 32)
    #expect(TranscriptReach.firstAsk(speechRecordsAfter: 30, agent: .codex, holding: 6) == 62)
    // Never less than the page already holds, and never past the cap from a count.
    #expect(TranscriptReach.firstAsk(speechRecordsAfter: 0, agent: .claude, holding: 20) == 20)
    #expect(
      TranscriptReach.firstAsk(speechRecordsAfter: 5_000, agent: .claude, holding: 6)
        == TranscriptReach.turnCap)
    #expect(TranscriptReach.firstAsk(speechRecordsAfter: 0, agent: .claude, holding: 500) == 500)
  }

  @Test("a page that holds the turn is found, whatever else is true of it")
  func aHeldTurnIsFound() {
    let held = Self.page([Self.turn("a"), Self.turn("b")], stoppedShort: true)
    #expect(
      TranscriptReach.step(
        page: held, asked: TranscriptReach.turnCap, previousTurnCount: 2, recordID: "a",
        recordedAt: nil) == .found("a"))
  }

  @Test("a page that misses the turn doubles, up to the cap")
  func aMissWidens() {
    let short = Self.page([Self.turn("y", at: 500), Self.turn("z", at: 600)])
    #expect(
      TranscriptReach.step(
        page: short, asked: 20, previousTurnCount: nil, recordID: "a", recordedAt: Date(timeIntervalSince1970: 100))
        == .widen(to: 40))
    #expect(
      TranscriptReach.step(
        page: short, asked: 300, previousTurnCount: 1, recordID: "a", recordedAt: Date(timeIntervalSince1970: 100))
        == .widen(to: TranscriptReach.turnCap))
  }

  @Test("the reach stops at the cap, at a page that stopped short and at a page that gained nothing")
  func theReachStopsOutOfReach() {
    let short = Self.page([Self.turn("y"), Self.turn("z")])
    #expect(
      TranscriptReach.step(
        page: short, asked: TranscriptReach.turnCap, previousTurnCount: 1, recordID: "a",
        recordedAt: nil) == .outOfReach)
    #expect(
      TranscriptReach.step(
        page: Self.page([Self.turn("y"), Self.turn("z")], stoppedShort: true), asked: 20,
        previousTurnCount: nil, recordID: "a", recordedAt: nil) == .outOfReach)
    #expect(
      TranscriptReach.step(
        page: short, asked: 40, previousTurnCount: 2, recordID: "a", recordedAt: nil)
        == .outOfReach)
  }

  /// A compacted summary or injected text is searched as a person's words and drawn as
  /// nothing. Widening to the cap for it would spend pages and then say "further back", which
  /// is false.
  @Test("a page that covers the record and holds no turn of it stops as not a turn")
  func aRecordWithNoTurnStops() {
    #expect(
      TranscriptReach.step(
        page: Self.page([Self.turn("y")], reachesStart: true), asked: 20,
        previousTurnCount: nil, recordID: "a", recordedAt: nil) == .notATurn)
    // The oldest turn is older than the record, so the record is inside the page.
    #expect(
      TranscriptReach.step(
        page: Self.page([Self.turn("y", at: 50), Self.turn("z", at: 600)]), asked: 20,
        previousTurnCount: nil, recordID: "a", recordedAt: Date(timeIntervalSince1970: 100)) == .notATurn)
  }

  @Test("a record that made no turn sits before the turn written next")
  func aRecordWithNoTurnOpensAtTheTurnAfterIt() {
    let turns = [Self.turn("y", at: 50), Self.turn("z", at: 600), Self.turn("w", at: 900)]
    #expect(TranscriptReach.turn(at: Date(timeIntervalSince1970: 100), in: turns) == "z")
    #expect(TranscriptReach.turn(at: Date(timeIntervalSince1970: 600), in: turns) == "z")
    #expect(TranscriptReach.turn(at: Date(timeIntervalSince1970: 1000), in: turns) == nil)
  }

  @Test("the revealed turn shows every occurrence of the query in bold, as searched")
  func theQueryIsBoldInTheTurn() throws {
    let query = try #require(TranscriptSearchQuery("the  GUARD"))
    let text = AttributedString("The guard moved; the Guard held. guarded")
    let bold = query.emphasized(text).runs
      .filter { $0.inlinePresentationIntent == .stronglyEmphasized }
      .map { String(query.emphasized(text)[$0.range].characters) }
    #expect(bold == ["The guard", "the Guard"])
    #expect(query.emphasized(AttributedString("nothing here")) == AttributedString("nothing here"))
  }

  @Test("a match inside a code span keeps its code face and its link, and adds bold")
  func emphasisKeepsCodeAndLink() throws {
    let query = try #require(TranscriptSearchQuery("pool"))
    let text = TranscriptMarkdown.inline("Open `src/pool.rs:70` and *the pool*.")
    let out = query.emphasized(text)
    #expect(String(out.characters) == String(text.characters))
    let matched = out.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
    #expect(matched.map { String(out[$0.range].characters) } == ["pool", "pool"])
    // The match in the path: still code, still linked.
    let inPath = try #require(matched.first)
    #expect(inPath.inlinePresentationIntent?.contains(.code) == true)
    #expect(inPath.link != nil)
    // The match in the italic words keeps its italic.
    #expect(matched.last?.inlinePresentationIntent?.contains(.emphasized) == true)
    // The link still spans the whole path, matched part and all.
    let linked = out.runs.filter { $0.link != nil }.map { String(out[$0.range].characters) }.joined()
    #expect(linked == "src/pool.rs:70")
    // The rest of the path is code and not bold.
    let rest = try #require(out.runs.first { String(out[$0.range].characters) == "src/" })
    #expect(rest.inlinePresentationIntent == .code)
  }
}
