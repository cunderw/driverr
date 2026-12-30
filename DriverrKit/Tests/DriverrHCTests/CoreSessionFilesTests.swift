import DriverrCore
import DriverrHerdr
import Foundation
import Testing

@testable import DriverrHC

/// Through `CoreControl.snapshot`, because what matters is the session on the pane. A record is
/// read again when an event says a terminal's may have moved, so the later reads here follow one.
@Suite("Core session files", .timeLimit(.minutes(1)))
struct CoreSessionFilesTests {
  private static let home = "/home/my user"

  private func control(
    _ stream: FakeCoreStream,
    home: String? = Self.home,
    deadline: Duration = .seconds(30),
    retryAfter: Duration = CoreSessionFiles.defaultRetryAfter
  ) -> CoreControl {
    CoreControl(
      binaryPath: "hc", home: home, callDeadline: deadline, directoryRetryAfter: retryAfter,
      open: { _ in stream })
  }

  private func path(_ pid: Int) -> String {
    "\(Self.home)/.claude/sessions/\(pid).json"
  }

  private func record(pid: Int, id: String) -> FakeCoreStream.Reply {
    Self.file(#"{"pid":\#(pid),"sessionId":"\#(id)","cwd":"/elsewhere","kind":"interactive"}"#)
  }

  /// A `file.read` answer around `text`, as a real core 0.1.14 wrote one.
  private static func file(_ text: String) -> FakeCoreStream.Reply {
    let escaped = text.replacingOccurrences(of: "\"", with: "\\\"")
    return .result(#"{"first":1,"last":1,"lines":1,"text":"\#(escaped)\n"}"#)
  }

  private func claude(_ address: String, pid: Int) -> String {
    #"""
    {"address":"\#(address)","cwd":"/srv","foreground":{"argv":["claude"],"cwd":"/srv",
    "name":"2.1.314","pid":\#(pid)},"status":{"app":"claude-code","state":"working"}}
    """#
  }

  private func stream(_ terminals: String...) -> FakeCoreStream {
    let stream = FakeCoreStream()
    stream.replies["events.subscribe"] = .result(FakeCoreStream.subscribed(terminals))
    return stream
  }

  private let working =
    #"{"records":{},"reported":true,"status":{"app":"claude-code","state":"working"}}"#

  /// Raises a status on `t1` and waits for what it causes to land. Reads go one at a time, so
  /// the second having started says the first has finished.
  private func raiseStatus(on stream: FakeCoreStream) async throws {
    let reads = stream.readPaths.count
    stream.event("status", on: "t1", working)
    try await waitUntil("the read") { stream.readPaths.count >= reads + 1 }
    let held = stream.files
    stream.files = held.mapValues { _ in .silent }
    stream.event("status", on: "t1", working)
    try await waitUntil("the read after it") { stream.readPaths.count >= reads + 2 }
    stream.files = held
  }

  private func sessions(_ tree: SessionTree) -> [String: String?] {
    Dictionary(
      uniqueKeysWithValues: tree.allPanes.map { ($0.id, $0.agent?.session?.identifier) })
  }

  @Test("two Claudes in one folder each get their own session")
  func twoInOneFolder() async throws {
    let stream = stream(claude("t1", pid: 101), claude("t2", pid: 102))
    stream.files = [
      path(101): record(pid: 101, id: "first"),
      path(102): record(pid: 102, id: "second"),
    ]
    let tree = try await control(stream).snapshot()

    #expect(tree.pane(id: "core:t1")?.directory == tree.pane(id: "core:t2")?.directory)
    #expect(sessions(tree) == ["core:t1": "first", "core:t2": "second"])
    #expect(
      tree.pane(id: "core:t1")?.agent?.session
        == AgentSession(agent: "claude", kind: "id", value: "first", source: "claude:sessions"))
  }

  /// The mapper's word for it has to be the one `TranscriptHeader` looks for.
  @Test("a chat on a session read here credits Claude's record")
  func caption() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.files = [path(101): record(pid: 101, id: "first")]
    let pane = try await control(stream).snapshot().pane(id: "core:t1")
    let source = TranscriptSource(
      file: TranscriptFile(path: "/x/first.jsonl", sizeInBytes: 1, age: nil),
      provenance: .reportedByHerdr(sessionID: "first"),
      directory: "/srv"
    )
    let header = TranscriptHeader(
      agentName: "Claude", source: source, session: pane?.agent?.session)
    #expect(header.caption == "Claude session · from Claude's record")
  }

  /// `.key` files sit beside the records, so anything broader than one exact name would read
  /// a stranger's.
  @Test("only a Claude is read for, and only its one exact file")
  func oneExactFile() async throws {
    let shell = #"{"address":"t3","foreground":{"argv":["zsh"],"pid":103}}"#
    let quietClaude = #"{"address":"t4","foreground":{"argv":["claude"],"pid":104}}"#
    let codex = #"""
      {"address":"t5","foreground":{"argv":["codex"],"pid":105},
      "status":{"app":"codex","state":"idle"}}
      """#
    let noPID = #"{"address":"t6","status":{"app":"claude-code","state":"idle"}}"#
    let stream = stream(claude("t1", pid: 101), shell, quietClaude, codex, noPID)
    stream.files = [path(101): record(pid: 101, id: "first")]
    _ = try await control(stream).snapshot()
    #expect(stream.readPaths == [path(101)])
  }

  /// The machine's own record, because its pid means nothing in this host's
  /// `~/.claude/sessions`. A relative path, because `file.read` with `on` starts at that
  /// machine's home, and this host's `home` is not that machine's.
  @Test("a Claude on an added machine is read on that machine, from its home")
  func addedMachine() async throws {
    let stream = stream(claude("t1", pid: 101), claude("box/t1", pid: 106))
    stream.files = [
      path(101): record(pid: 101, id: "here"),
      ".claude/sessions/106.json": record(pid: 106, id: "there"),
    ]
    let tree = try await control(stream).snapshot()

    #expect(sessions(tree) == ["core:t1": "here", "core:box/t1": "there"])
    #expect(Set(stream.readPaths) == [path(101), ".claude/sessions/106.json"])
    let ons = try stream.params(of: "file.read").map {
      ($0["path"] as? String, $0["on"] as? String)
    }
    #expect(ons.contains { $0 == (path(101), nil) })
    #expect(ons.contains { $0 == (".claude/sessions/106.json", "box") })
  }

  @Test("a Claude on an added machine is read for even with no home here")
  func addedMachineWithNoHome() async throws {
    let stream = stream(claude("t1", pid: 101), claude("box/t1", pid: 106))
    stream.files = [".claude/sessions/106.json": record(pid: 106, id: "there")]
    let tree = try await control(stream, home: nil).snapshot()
    #expect(sessions(tree) == ["core:t1": nil, "core:box/t1": "there"])
    #expect(stream.readPaths == [".claude/sessions/106.json"])
  }

  // MARK: - CLAUDE_CONFIG_DIR

  /// What the core's `machine.exec` says the configuration directory is, by machine.
  private func answers(_ directories: [String?: String]) -> @Sendable (String, String?) async -> FakeCoreStream.Reply {
    { _, on in
      directories[on].map { .result(FakeCoreStream.executed(stdout: $0 + "\n")) }
        ?? .error("no exec")
    }
  }

  private func execs(_ stream: FakeCoreStream) throws -> [(line: String, on: String?)] {
    try stream.params(of: "machine.exec").map { ($0["line"] as? String ?? "", $0["on"] as? String) }
  }

  @Test("a configuration directory the core's computer names is where the records are read")
  func configDirectoryHere() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.exec = answers([nil: "/cfg"])
    stream.files = [
      "/cfg/sessions/101.json": record(pid: 101, id: "moved"),
      path(101): record(pid: 101, id: "home"),
    ]
    let tree = try await control(stream).snapshot()

    #expect(sessions(tree) == ["core:t1": "moved"])
    #expect(stream.readPaths == ["/cfg/sessions/101.json"])
    let asked = try execs(stream)
    #expect(asked.count == 1)
    #expect(asked.first?.on == nil)
    #expect(asked.first.flatMap { LoginShell.script(of: $0.line) }?.contains("CLAUDE_CONFIG_DIR:-$HOME/.claude") == true)
  }

  @Test("a directory that cannot be learned falls back to the home's .claude")
  func configDirectoryUnknown() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.exec = answers([:])
    stream.files = [path(101): record(pid: 101, id: "home")]
    #expect(sessions(try await control(stream).snapshot()) == ["core:t1": "home"])
    #expect(stream.readPaths == [path(101)])
  }

  /// A banner ahead of the answer is ordinary, and a relative answer is not a directory.
  @Test("the last line is the directory, and it has to be absolute")
  func configDirectoryShape() async throws {
    let banner = stream(claude("t1", pid: 101))
    banner.exec = { _, _ in .result(FakeCoreStream.executed(stdout: "Welcome\n/cfg\n")) }
    banner.files = ["/cfg/sessions/101.json": record(pid: 101, id: "moved")]
    #expect(sessions(try await control(banner).snapshot()) == ["core:t1": "moved"])

    let relative = stream(claude("t1", pid: 101))
    relative.exec = { _, _ in .result(FakeCoreStream.executed(stdout: "cfg\n")) }
    relative.files = [path(101): record(pid: 101, id: "home")]
    #expect(sessions(try await control(relative).snapshot()) == ["core:t1": "home"])
  }

  /// Its `$HOME` and its variable are its own, not the core's computer's.
  @Test("a machine's own directory is asked of that machine, and read there")
  func configDirectoryOnAMachine() async throws {
    let stream = stream(claude("t1", pid: 101), claude("box/t1", pid: 106))
    stream.exec = answers([nil: "/cfg", "box": "/m/cfg"])
    stream.files = [
      "/cfg/sessions/101.json": record(pid: 101, id: "here"),
      "/m/cfg/sessions/106.json": record(pid: 106, id: "there"),
    ]
    let tree = try await control(stream).snapshot()

    #expect(sessions(tree) == ["core:t1": "here", "core:box/t1": "there"])
    let reads = try stream.params(of: "file.read").map { ($0["path"] as? String, $0["on"] as? String) }
    #expect(reads.contains { $0 == ("/m/cfg/sessions/106.json", "box") })
    #expect(reads.contains { $0 == ("/cfg/sessions/101.json", nil) })
    #expect(Set(try execs(stream).map(\.on)) == [nil, "box"])
  }

  @Test("a machine with no answer is read from its home, as before")
  func configDirectoryUnknownOnAMachine() async throws {
    let stream = stream(claude("box/t1", pid: 106))
    stream.exec = answers([:])
    stream.files = [".claude/sessions/106.json": record(pid: 106, id: "there")]
    #expect(sessions(try await control(stream, home: nil).snapshot()) == ["core:box/t1": "there"])
  }

  @Test("the directory is asked once for each place, not on every read")
  func configDirectoryIsCached() async throws {
    let stream = stream(claude("t1", pid: 101), claude("box/t1", pid: 106))
    stream.exec = answers([nil: "/cfg", "box": "/m/cfg"])
    stream.files = [
      "/cfg/sessions/101.json": record(pid: 101, id: "here"),
      "/m/cfg/sessions/106.json": record(pid: 106, id: "there"),
    ]
    let control = control(stream)
    _ = try await control.snapshot()
    try await raiseStatus(on: stream)
    #expect(try execs(stream).count == 2)
  }

  /// A place that never answers holds up its own terminals only: they wait out the call's
  /// deadline, and nobody else's read waits behind that.
  @Test("a place that never answers does not delay a healthy place's read")
  func configDirectoryNeverAnswers() async throws {
    let stream = stream(claude("t1", pid: 101), claude("box/t1", pid: 106))
    stream.exec = { _, on in
      on == "box" ? .silent : .result(FakeCoreStream.executed(stdout: "/cfg\n"))
    }
    stream.files = ["/cfg/sessions/101.json": record(pid: 101, id: "moved")]
    // The deadline is far past the wait below, so the healthy read cannot have been waiting for it.
    let control = control(stream, deadline: .seconds(20))
    let snapshot = Task { try await control.snapshot() }
    defer { snapshot.cancel() }

    let read = (try? await waitUntil("the healthy read", within: .seconds(5)) {
      stream.readPaths.contains("/cfg/sessions/101.json")
    }) != nil
    #expect(read, "the read waited for a place that has not answered")
  }

  /// The terminals read side by side, so the second asks while the first's answer is on its way.
  @Test("terminals that read together on one place share one question")
  func configDirectoryIsAskedOnceAtATime() async throws {
    let stream = stream(claude("t1", pid: 101), claude("t2", pid: 102))
    stream.exec = { _, _ in
      try? await Task.sleep(for: .milliseconds(200))
      return .result(FakeCoreStream.executed(stdout: "/cfg\n"))
    }
    stream.files = [
      "/cfg/sessions/101.json": record(pid: 101, id: "first"),
      "/cfg/sessions/102.json": record(pid: 102, id: "second"),
    ]
    let tree = try await control(stream).snapshot()
    #expect(sessions(tree) == ["core:t1": "first", "core:t2": "second"])
    #expect(try execs(stream).count == 1)
  }

  /// With no home here, a core that names a directory is still read.
  @Test("a terminal on the core is read from a named directory even with no home")
  func configDirectoryWithNoHome() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.exec = answers([nil: "/cfg"])
    stream.files = ["/cfg/sessions/101.json": record(pid: 101, id: "moved")]
    let tree = try await control(stream, home: nil).snapshot()
    #expect(sessions(tree) == ["core:t1": "moved"])
    #expect(stream.readPaths == ["/cfg/sessions/101.json"])
  }

  /// Every read cycle would ask a place that is down otherwise, and each ask costs the call's
  /// deadline.
  @Test("a place that failed is not asked again within the retry window")
  func configDirectoryFailureWaits() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.exec = answers([:])
    stream.files = [path(101): record(pid: 101, id: "home")]
    let control = control(stream)
    _ = try await control.snapshot()
    try await raiseStatus(on: stream)
    #expect(sessions(try await control.snapshot()) == ["core:t1": "home"])
    #expect(try execs(stream).count == 1)
  }

  @Test("a place that failed is asked again once the retry window has passed")
  func configDirectoryRetries() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.exec = answers([:])
    stream.files = [
      path(101): record(pid: 101, id: "home"),
      "/cfg/sessions/101.json": record(pid: 101, id: "moved"),
    ]
    let control = control(stream, retryAfter: .zero)
    #expect(sessions(try await control.snapshot()) == ["core:t1": "home"])

    stream.exec = answers([nil: "/cfg"])
    stream.event("status", on: "t1", working)
    _ = try await tree(of: control) { sessions($0) == ["core:t1": "moved"] }
    #expect(try execs(stream).count == 2)
  }

  @Test("the record of a status with no app is read too")
  func noApp() async throws {
    let stream = stream(
      #"{"address":"t1","foreground":{"argv":["claude"],"pid":101},"status":{"state":"idle"}}"#)
    stream.files = [path(101): record(pid: 101, id: "first")]
    #expect(sessions(try await control(stream).snapshot()) == ["core:t1": "first"])
  }

  @Test("with no home nothing is read, and the terminal has no session")
  func noHome() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.files = [path(101): record(pid: 101, id: "first")]
    let tree = try await control(stream, home: nil).snapshot()
    #expect(sessions(tree) == ["core:t1": nil])
    #expect(!stream.methods.contains("file.read"))
  }

  /// Everything a record can be wrong in. Each leaves the pane to the reader's directory match.
  private static let failures: [FakeCoreStream.Reply] = [
    .error("no file"),
    file("not json"),
    file(#"{"pid":101}"#),
    file(#"{"pid":"101","sessionId":"x"}"#),
    file(#"{"pid":999,"sessionId":"someone-else"}"#),
    file(#"{"pid":101,"sessionId":""}"#),
    file(#"{"pid":101,"sessionId":"a/b"}"#),
    file(#"{"pid":101,"sessionId":" padded "}"#),
    .result(#"{"unexpected":true}"#),
  ]

  @Test("a record that cannot be used leaves no session", arguments: Self.failures)
  func unusableRecord(failure: FakeCoreStream.Reply) async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.files = [path(101): failure]
    #expect(sessions(try await control(stream).snapshot()) == ["core:t1": nil])
  }

  @Test("no record at all leaves no session, and the snapshot stands")
  func missingRecord() async throws {
    let tree = try await control(stream(claude("t1", pid: 101))).snapshot()
    #expect(sessions(tree) == ["core:t1": nil])
  }

  @Test("a later failure keeps the id", arguments: Self.failures)
  func failureKeepsTheID(failure: FakeCoreStream.Reply) async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.files = [path(101): record(pid: 101, id: "first")]
    let control = control(stream)
    #expect(sessions(try await control.snapshot()) == ["core:t1": "first"])

    stream.files = [path(101): failure]
    try await raiseStatus(on: stream)
    #expect(sessions(try await control.snapshot()) == ["core:t1": "first"])
  }

  /// Claude running something in the foreground: the pid is not Claude's and there is no
  /// record, for as long as that runs.
  @Test("a foreground child keeps the id")
  func foregroundChild() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.files = [path(101): record(pid: 101, id: "first")]
    let control = control(stream)
    _ = try await control.snapshot()

    stream.event("foreground", on: "t1", #"{"argv":["sleep"],"cwd":"/srv","pid":500}"#)
    try await waitUntil("the child's read") { stream.readPaths.last == path(500) }
    try await raiseStatus(on: stream)
    #expect(sessions(try await control.snapshot()) == ["core:t1": "first"])
  }

  @Test("a pid that changes reads the new one's record, and only for that terminal")
  func onlyTheChanged() async throws {
    let stream = stream(claude("t1", pid: 101), claude("t2", pid: 102))
    stream.files = [
      path(101): record(pid: 101, id: "first"),
      path(102): record(pid: 102, id: "second"),
      path(500): record(pid: 500, id: "new"),
    ]
    let control = control(stream)
    _ = try await control.snapshot()
    let readsAtStart = stream.readPaths.count

    stream.event("foreground", on: "t1", #"{"argv":["claude"],"cwd":"/srv","pid":500}"#)
    let tree = try await tree(of: control) { sessions($0)["core:t1"] == "new" }
    #expect(sessions(tree) == ["core:t1": "new", "core:t2": "second"])
    #expect(Array(stream.readPaths[readsAtStart...]) == [path(500)])
  }

  /// Claude Code rewrites the file for these and says nothing else that carries the id.
  @Test("a foreground that only changes its name or folder reads nothing")
  func samePID() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.files = [path(101): record(pid: 101, id: "first")]
    let control = control(stream)
    _ = try await control.snapshot()
    let readsAtStart = stream.readPaths.count

    stream.event("foreground", on: "t1", #"{"argv":["claude"],"cwd":"/elsewhere","pid":101}"#)
    _ = try await tree(of: control) { $0.pane(id: "core:t1")?.directory == "/elsewhere" }
    #expect(stream.readPaths.count == readsAtStart)
  }

  @Test("a call that never answers costs the deadline, not the snapshot or the id")
  func silentRecord() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.files = [path(101): record(pid: 101, id: "first")]
    let control = control(stream, deadline: .milliseconds(500))
    _ = try await control.snapshot()

    stream.files = [path(101): .silent]
    try await raiseStatus(on: stream)
    #expect(sessions(try await control.snapshot()) == ["core:t1": "first"])
  }

  @Test("/clear lands on the status it raises")
  func newID() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.files = [path(101): record(pid: 101, id: "before")]
    let control = control(stream)
    _ = try await control.snapshot()

    stream.files = [path(101): record(pid: 101, id: "after")]
    stream.event("status", on: "t1", working)
    _ = try await tree(of: control) { sessions($0) == ["core:t1": "after"] }
  }

  @Test("a terminal that stops being Claude forgets its id")
  func stopsBeingClaude() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.files = [path(101): record(pid: 101, id: "first")]
    let control = control(stream)
    _ = try await control.snapshot()

    stream.event("status", on: "t1", #"{"records":{},"reported":true,"status":null}"#)
    stream.event("foreground", on: "t1", #"{"argv":["zsh"],"pid":200}"#)
    _ = try await tree(of: control) { sessions($0) == ["core:t1": nil] }

    // Back, with no record yet: the old id is another process's.
    stream.event("foreground", on: "t1", #"{"argv":["claude"],"pid":300}"#)
    stream.event("status", on: "t1", working)
    try await waitUntil("the read") { stream.readPaths.last == path(300) }
    try await raiseStatus(on: stream)
    #expect(sessions(try await control.snapshot()) == ["core:t1": nil])
  }

  @Test("a terminal that leaves forgets its id")
  func leaves() async throws {
    let stream = stream(claude("t1", pid: 101))
    stream.files = [path(101): record(pid: 101, id: "first")]
    let control = control(stream)
    _ = try await control.snapshot()

    stream.event("removed", on: "t1")
    _ = try await tree(of: control) { $0.allPanes.isEmpty }

    // One line, as an event has to be.
    let record = claude("t1", pid: 300).replacingOccurrences(of: "\n", with: "")
    stream.event("created", on: "t1", record)
    try await waitUntil("the read") { stream.readPaths.last == path(300) }
    try await raiseStatus(on: stream)
    #expect(sessions(try await control.snapshot()) == ["core:t1": nil])
  }
}
