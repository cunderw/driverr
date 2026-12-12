import DriverrCore
import Foundation
import Testing

@testable import DriverrTranscript

/// `TranscriptCommands.searchCommand`, run by real shells and the system `awk` against
/// session files written to a scratch directory, and read back through
/// `TranscriptReader.search`.
///
/// The records are hand-built in the key order real files write: Claude opens with
/// `parentUuid`, `isSidechain` and `message`, and carries `cwd` and `gitBranch` on every
/// line; Codex writes `type` before `id` in an item and in a block. Every uuid, path and
/// string is synthesised.
@Suite("Transcript search command")
struct TranscriptSearchCommandTests {
  // MARK: - Records

  private static func quoted(_ text: String) -> String {
    var out = ""
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\"": out += "\\\""
      case "\\": out += "\\\\"
      case "\n": out += "\\n"
      case "\t": out += "\\t"
      default: out.unicodeScalars.append(scalar)
      }
    }
    return out
  }

  private static func envelope(
    type: String, uuid: String, message: String, extra: String = "", at: String
  ) -> String {
    #"{"parentUuid":"p-\#(uuid)","isSidechain":false,"message":\#(message),"#
      + #""type":"\#(type)","uuid":"\#(uuid)","timestamp":"\#(at)",\#(extra)"#
      + #""cwd":"/Users/x/dev/driverr","gitBranch":"connection-pool","sessionId":"s-1"}"#
  }

  static func human(_ text: String, uuid: String, at: String = "2026-12-01T10:00:00.000Z", extra: String = "")
    -> String
  {
    envelope(
      type: "user", uuid: uuid, message: #"{"role":"user","content":"\#(quoted(text))"}"#,
      extra: extra, at: at)
  }

  static func humanBlocks(_ text: String, uuid: String, at: String = "2026-12-01T10:00:00.000Z")
    -> String
  {
    envelope(
      type: "user", uuid: uuid,
      message: #"{"role":"user","content":[{"type":"text","text":"\#(quoted(text))"}]}"#, at: at)
  }

  static func assistant(
    _ text: String, uuid: String, at: String = "2026-12-01T10:01:00.000Z", extra: String = ""
  ) -> String {
    envelope(
      type: "assistant", uuid: uuid,
      message: #"{"model":"claude-opus-5","id":"msg_1","type":"message","role":"assistant","#
        + #""content":[{"type":"text","text":"\#(quoted(text))"}]}"#,
      extra: extra, at: at)
  }

  static func thinking(_ text: String, uuid: String) -> String {
    envelope(
      type: "assistant", uuid: uuid,
      message: #"{"role":"assistant","content":[{"type":"thinking","thinking":"\#(quoted(text))","#
        + #""signature":"sig"}]}"#,
      at: "2026-12-01T10:02:00.000Z")
  }

  static func toolUse(command: String, uuid: String) -> String {
    envelope(
      type: "assistant", uuid: uuid,
      message: #"{"role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"Bash","#
        + #""input":{"command":"\#(quoted(command))","text":"\#(quoted(command))"}}]}"#,
      at: "2026-12-01T10:03:00.000Z")
  }

  static func toolResult(_ output: String, uuid: String) -> String {
    envelope(
      type: "user", uuid: uuid,
      message: #"{"role":"user","content":[{"tool_use_id":"toolu_1","type":"tool_result","#
        + #""content":"\#(quoted(output))"}]}"#,
      extra: #""toolUseResult":{"stdout":"\#(quoted(output))"},"#,
      at: "2026-12-01T10:04:00.000Z")
  }

  static func codexUser(_ text: String, id: String) -> String {
    #"{"timestamp":"2026-12-02T09:00:00.000Z","ordinal":3,"type":"event_msg","payload":{"#
      + #""type":"item_completed","thread_id":"t-1","turn_id":"tu-1","item":{"type":"UserMessage","#
      + #""id":"\#(id)","client_id":"c-1","content":[{"type":"text","text":"\#(quoted(text))","#
      + #""text_elements":[]}]},"cwd":"/Users/x/dev/driverr"}}"#
  }

  /// The model-input copy of a person's message, which a real rollout writes beside the
  /// `item_completed` event. Its metadata carries `"type":"user"`, the Claude user record's
  /// marker, so it is the line a Claude branch would take.
  static func codexResponseItem(_ text: String) -> String {
    #"{"timestamp":"2026-12-02T09:00:01.000Z","type":"response_item","payload":{"#
      + #""type":"message","role":"user","content":[{"type":"input_text","#
      + #""text":"\#(quoted(text))"}],"content_item_metadata":[{"provenance":{"type":"user"}}]}}"#
  }

  static func codexAgent(_ text: String, id: String) -> String {
    #"{"timestamp":"2026-12-02T09:01:00.000Z","ordinal":4,"type":"event_msg","payload":{"#
      + #""type":"item_completed","thread_id":"t-1","turn_id":"tu-1","item":{"type":"AgentMessage","#
      + #""id":"\#(id)","content":[{"type":"Text","text":"\#(quoted(text))"}],"#
      + #""phase":"final"}}}"#
  }

  // MARK: - Running it

  private struct Scratch {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("driverr-search-\(UUID().uuidString)")

    func file(_ name: String, _ lines: [String]) throws -> TranscriptFile {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let url = directory.appendingPathComponent(name)
      try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: false, encoding: .utf8)
      return TranscriptFile(path: url.path, sizeInBytes: 0, age: nil)
    }

    func missing(_ name: String) -> TranscriptFile {
      TranscriptFile(path: directory.appendingPathComponent(name).path, sizeInBytes: 0, age: nil)
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
  }

  /// A reader whose runner hands the command to `shell -c`, as the exec channel does.
  private static func reader(shell: String = "/bin/sh") -> TranscriptReader {
    TranscriptReader(run: { command in try await run(command, shell: shell) })
  }

  private static func run(_ command: String, shell: String = "/bin/sh") async throws
    -> CommandResult
  {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: shell)
      process.arguments = ["-c", command]
      process.environment = ["PATH": "/usr/bin:/bin"]
      let output = Pipe()
      let error = Pipe()
      process.standardOutput = output
      process.standardError = error
      // Waits on the termination handler, so no cooperative thread blocks (CLAUDE.md).
      // The answers here are far under a pipe's buffer.
      let status: Int32 = try await withCheckedThrowingContinuation { continuation in
        process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
        do { try process.run() } catch { continuation.resume(throwing: error) }
      }
      return CommandResult(
        standardOutput: String(
          decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
        standardError: String(
          decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
        exitStatus: Int(status))
  }

  private static func search(
    _ text: String, in files: [TranscriptFile], shell: String = "/bin/sh"
  ) async throws -> TranscriptSearchAnswer {
    try await reader(shell: shell).search(try #require(TranscriptSearchQuery(text)), in: files)
  }

  // MARK: - What counts

  @Test("a match in the envelope only (cwd, branch) finds nothing")
  func theEnvelopeIsNeverSearched() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let file = try scratch.file("a.jsonl", [Self.human("hello there", uuid: "u-1")])
    let answer = try await Self.search("driverr", in: [file])
    #expect(answer.looked == [0])
    #expect(answer.matches.isEmpty)
    #expect(try await Self.search("connection-pool", in: [file]).matches.isEmpty)
  }

  @Test("tool input, thinking and tool results find nothing")
  func toolsAndThinkingAreNeverSearched() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let file = try scratch.file(
      "a.jsonl",
      [
        Self.toolUse(command: "grep zebrafish", uuid: "u-1"),
        Self.thinking("maybe zebrafish", uuid: "u-2"),
        Self.toolResult("zebrafish found", uuid: "u-3"),
      ])
    let answer = try await Self.search("zebrafish", in: [file])
    #expect(answer.looked == [0])
    #expect(answer.matches.isEmpty)
  }

  @Test("injected and sidechain records find nothing")
  func metaAndSidechainAreNeverSearched() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let meta = Self.human("zebrafish caveat", uuid: "u-1", extra: #""isMeta":true,"#)
    let side = Self.assistant("zebrafish report", uuid: "u-2")
      .replacingOccurrences(of: #""isSidechain":false"#, with: #""isSidechain":true"#)
    let file = try scratch.file("a.jsonl", [meta, side])
    #expect(try await Self.search("zebrafish", in: [file]).matches.isEmpty)
  }

  @Test("a compacted summary finds nothing and is not counted")
  func aCompactedSummaryIsNeverSearched() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let summary = Self.human(
      "This session continues: the zebrafish tank was cleaned.", uuid: "u-1",
      extra: #""isCompactSummary":true,"#)
    let after = Self.assistant("zebrafish fed", uuid: "a-1")
    let file = try scratch.file("a.jsonl", [Self.human("check the zebrafish", uuid: "u-0"), summary, after])
    let matches = try await Self.search("zebrafish", in: [file]).matches
    #expect(matches.map(\.recordID) == ["u-0", "a-1"])
    #expect(matches.first?.speechRecordsAfter == 1, "the summary is not speech")
  }

  @Test("a person's words and the agent's words are found, with the records after each")
  func claudeSpeechIsFound() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let file = try scratch.file(
      "a.jsonl",
      [
        Self.human("make the Connection Pool async", uuid: "u-1", at: "2026-12-01T10:00:00.000Z"),
        Self.toolUse(command: "cargo test", uuid: "u-2"),
        Self.assistant("The connection pool is async now.", uuid: "u-3"),
        Self.humanBlocks("thanks", uuid: "u-4"),
      ])
    let answer = try await Self.search("connection pool", in: [file])
    #expect(answer.matches.map(\.recordID) == ["u-1", "u-3"])
    // Four speech records: the person, the tool call, the answer, the person again.
    #expect(answer.matches.map(\.speechRecordsAfter) == [3, 1])
    let first = try #require(answer.matches.first)
    #expect(first.snippet.text == "make the Connection Pool async")
    #expect(!first.snippet.isCutBefore && !first.snippet.isCutAfter)
    let expected = try Date.ISO8601FormatStyle(includingFractionalSeconds: true)
      .parse("2026-12-01T10:00:00.000Z")
    #expect(first.timestamp == expected)
  }

  /// The reveal's first ask (`TranscriptReach.firstAsk`) relies on every turn after a match
  /// coming from at least one record the program counts. This pins that against the real
  /// program and the real parser: thinking-only and `tool_use`-only records are counted and
  /// make one turn or none, tool results are not counted, and one record with a text block and
  /// a tool call makes two turns.
  @Test("the reveal's first ask holds the matched turn, counted by the program and parsed")
  func theFirstAskHoldsTheMatchedTurn() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let textAndTool = Self.envelope(
      type: "assistant", uuid: "a-5",
      message: #"{"role":"assistant","content":[{"type":"text","text":"checking"},"#
        + #"{"type":"tool_use","id":"toolu_2","name":"Bash","input":{"command":"ls"}}]}"#,
      at: "2026-12-01T10:05:00.000Z")
    let lines = [
      Self.human("find the walrus here", uuid: "h-1"),
      Self.thinking("where is it", uuid: "a-1"),
      Self.toolUse(command: "grep", uuid: "a-2"),
      Self.toolResult("nothing", uuid: "r-1"),
      Self.toolUse(command: "rg", uuid: "a-3"),
      Self.toolResult("nothing", uuid: "r-2"),
      Self.assistant("done", uuid: "a-4"),
      Self.human("next", uuid: "h-2"),
      textAndTool,
      Self.assistant("all set", uuid: "a-6"),
    ]
    let file = try scratch.file("a.jsonl", lines)
    let match = try #require(try await Self.search("walrus", in: [file]).matches.first)
    #expect(match.speechRecordsAfter == 7)

    let turns = TranscriptParser.page(from: lines.joined(separator: "\n") + "\n").turns
    let id = try #require(TranscriptReach.turn(matching: match.recordID, in: turns))
    let index = try #require(turns.firstIndex { $0.id == id })
    // The matched turn and every turn after it: the tail a page must hold.
    let needed = turns.count - index
    #expect(needed == 7, "the person, one run, done, next, checking, its run, all set")
    #expect(
      needed
        <= TranscriptReach.firstAsk(
          speechRecordsAfter: match.speechRecordsAfter, agent: .claude, holding: 0))
  }

  @Test("a text block in a person's record is found")
  func aHumanTextBlockIsFound() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let file = try scratch.file("a.jsonl", [Self.humanBlocks("look at the zebrafish", uuid: "u-9")])
    #expect(try await Self.search("zebrafish", in: [file]).matches.map(\.recordID) == ["u-9"])
  }

  @Test("Codex's people and agents are found by item id")
  func codexSpeechIsFound() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let file = try scratch.file(
      "rollout.jsonl",
      [
        Self.codexUser("rebuild the wiki index", id: "01a0-user"),
        Self.codexResponseItem("rebuild the wiki index"),
        Self.codexAgent("The wiki INDEX is rebuilt.", id: "01a0-agent"),
      ])
    let answer = try await Self.search("wiki index", in: [file])
    // The response item is neither a match nor a record after one.
    #expect(answer.matches.count == 2)
    #expect(answer.matches.map(\.recordID) == ["01a0-user", "01a0-agent"])
    #expect(answer.matches.map(\.speechRecordsAfter) == [1, 0])
  }

  @Test("a query with a quote and a backslash is found as written")
  func quotesAndBackslashesAreFound() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let file = try scratch.file(
      "a.jsonl",
      [
        Self.human(#"run "make" in C:\dev\pool please"#, uuid: "u-1"),
        Self.human("make in C dev pool", uuid: "u-2"),
        Self.human("pass --force-pool here", uuid: "u-3"),
      ])
    let quote = try await Self.search(#""make" in"#, in: [file])
    #expect(quote.matches.map(\.recordID) == ["u-1"])
    #expect(quote.matches.first?.snippet.text == #"run "make" in C:\dev\pool please"#)
    let backslash = try await Self.search(#"C:\dev"#, in: [file])
    #expect(backslash.matches.map(\.recordID) == ["u-1"])
    // A query that opens with `-` is a pattern, not an option to `grep`, which would fail
    // and find nothing.
    let dash = try await Self.search("--force-pool", in: [file])
    #expect(dash.matches.map(\.recordID) == ["u-3"])
  }

  @Test("a file that is gone is reported missing, and the others are still searched")
  func aMissingFileIsReported() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let gone = scratch.missing("gone.jsonl")
    let here = try scratch.file("here.jsonl", [Self.human("the zebrafish tank", uuid: "u-1")])
    let answer = try await Self.search("zebrafish", in: [gone, here])
    #expect(answer.missing == [0])
    #expect(answer.looked == [1])
    #expect(answer.matches.map(\.fileIndex) == [1])
  }

  @Test("a file reports only its newest matches, with the records after each")
  func matchesAreCappedToTheNewest() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let cap = TranscriptCommands.searchMatchesPerFile
    let lines = (0..<(cap + 5)).map { Self.human("zebrafish \($0)", uuid: "u-\($0)") }
    let file = try scratch.file("a.jsonl", lines)
    let answer = try await Self.search("zebrafish", in: [file])
    #expect(answer.matches.count == cap)
    #expect(answer.matches.first?.recordID == "u-5")
    #expect(answer.matches.last?.recordID == "u-\(cap + 4)")
    #expect(answer.matches.first?.speechRecordsAfter == cap - 1)
    #expect(answer.matches.last?.speechRecordsAfter == 0)
  }

  @Test("a long string is cut around the match on escape boundaries")
  func longStringsAreCutAroundTheMatch() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    // Quotes, newlines and two-byte letters on both sides of the match, so a byte cut lands
    // near an escape or inside a UTF-8 sequence.
    let side = String(repeating: "a \"q\" é\n", count: 40)
    let file = try scratch.file("a.jsonl", [Self.human(side + "zebrafish" + side, uuid: "u-1")])
    let match = try #require(try await Self.search("zebrafish", in: [file]).matches.first)
    #expect(match.snippet.isCutBefore)
    #expect(match.snippet.isCutAfter)
    #expect(match.snippet.text.contains("zebrafish"))
    #expect(!match.snippet.text.contains("\u{FFFD}"))
    #expect(!match.snippet.text.contains("\\"))
    #expect(match.snippet.text.utf8.count < 260)
  }

  @Test("the command runs the same in every shell the exec channel can land in")
  func everyShellAgrees() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let file = try scratch.file(
      "a.jsonl",
      [
        Self.human("make the connection pool async", uuid: "u-1"),
        Self.assistant("The connection pool is async.", uuid: "u-2"),
      ])
    let gone = scratch.missing("gone.jsonl")
    for shell in ["/bin/zsh", "/bin/sh", "/bin/bash", "/bin/dash"] {
      let answer = try await Self.search("connection pool", in: [file, gone], shell: shell)
      #expect(answer.matches.map(\.recordID) == ["u-1", "u-2"], "\(shell)")
      #expect(answer.missing == [1], "\(shell)")
    }
  }

  // MARK: - The fixture host's copy

  /// `FakeTranscriptHost` ports `searchProgram` to Swift so UI tests get real answers. Both
  /// run here over one file holding every kind of line above, and must print the same lines.
  @Test(
    "the fixture host answers as the real program does",
    arguments: ["connection pool", "wiki index", "zebrafish", "--force-pool", #""make" in"#,
      "pool"])
  func theFixtureHostMatchesTheProgram(text: String) async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let side = String(repeating: "a \"q\" é\n", count: 40)
    let lines = [
      Self.human("make the Connection Pool async", uuid: "u-1"),
      Self.humanBlocks("and the connection pool tests", uuid: "u-2"),
      Self.thinking("the connection pool is shared", uuid: "a-0"),
      Self.toolUse(command: "grep connection pool", uuid: "a-1"),
      Self.toolResult("connection pool: 3 hits", uuid: "u-3"),
      Self.assistant("The connection pool is async now.", uuid: "a-2"),
      Self.human("connection pool meta", uuid: "u-4", extra: #""isMeta":true,"#),
      Self.human("connection pool summary", uuid: "u-7", extra: #""isCompactSummary":true,"#),
      Self.assistant("connection pool aside", uuid: "a-3", extra: #""isSidechain":true,"#),
      Self.human(#"run "make" in C:\dev\pool, pass --force-pool here"#, uuid: "u-5"),
      Self.human(side + "zebrafish" + side, uuid: "u-6"),
      Self.codexUser("rebuild the wiki index", id: "01a0-user"),
      Self.codexResponseItem("rebuild the wiki index"),
      Self.codexAgent("The wiki INDEX is rebuilt, and the pool too.", id: "01a0-agent"),
    ]
    let file = try scratch.file("a.jsonl", lines)
    let query = try #require(TranscriptSearchQuery(text))

    let command = try #require(
      TranscriptCommands.searchCommand(query: query.jsonEscaped, paths: [file.path]))
    let real = try await Self.run(command).standardOutput
      .split(separator: "\n").map(String.init).filter { !$0.hasPrefix("!") }
    let fake = FakeTranscriptHost.searchLines(
      lines, index: 0, folded: Array(TranscriptSearchQuery.folded(query.jsonEscaped).utf8))

    #expect(!real.isEmpty, "the fixture has no line for \(text)")
    #expect(fake == real)
  }

  @Test("no files, no round trip")
  func noFilesNoCommand() {
    #expect(TranscriptCommands.searchCommand(query: "abc", paths: []) == nil)
  }
}
