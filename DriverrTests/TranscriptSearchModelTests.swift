import DriverrCore
import DriverrHerdr
import DriverrTranscript
import Foundation
import Testing

@testable import Driverr

/// Which panes the transcript search covers, how it names what it could not reach, and that a
/// new submit cancels the old one. The hosts are `FakeTranscriptHost`s and runners that fail,
/// so every command goes through `TranscriptReader` as a host's would.
@MainActor
@Suite("Transcript search model", .timeLimit(.minutes(1)))
struct TranscriptSearchModelTests {
  private static let sessionID = "3f8c1d20-0000-4000-8000-000000000002"
  private static let workbox = UUID(uuidString: "00000000-0000-0000-0000-00000000A001")!
  private static let beta = UUID(uuidString: "00000000-0000-0000-0000-00000000A002")!

  private static let conversation = FakeTranscriptHost(
    sessionID: sessionID,
    turns: [
      .init(speaker: .human, text: "make the connection pool async", secondsAgo: 900),
      .init(speaker: .assistant, text: "The connection pool is async now.", secondsAgo: 600),
    ]
  )

  /// Two sessions written in the last minute: a pane with no reported id is ambiguous.
  private static let twoLive = FakeTranscriptHost(
    sessions: [
      .init(sessionID: "a", turns: [.init(speaker: .human, text: "connection pool", secondsAgo: 5)]),
      .init(sessionID: "b", turns: [.init(speaker: .human, text: "connection pool", secondsAgo: 9)]),
    ])

  private static func pane(
    _ id: String, agent: String? = "claude", session: String? = sessionID,
    directory: String = "~/dev/driverr"
  ) -> Pane {
    Pane(
      id: id, tabID: "t", workspaceID: "w", title: "pane \(id)",
      agent: agent.map { kind in
        Agent(
          name: kind.capitalized, kind: kind, status: .idle,
          session: session.map { AgentSession(agent: kind, kind: "id", value: $0) })
      },
      directory: directory)
  }

  /// A runner that refuses every command, as a dropped link does.
  private static let refusing: CommandRunner = { _ in
    throw AppError.channelFailed(reason: "The link to the host went away.")
  }

  private static func input(
    _ id: UUID, _ name: String, panes: [Pane], reader: @escaping @MainActor (Pane) -> TranscriptReader
  ) -> TranscriptSearchModel.Input {
    TranscriptSearchModel.Input(
      id: id, name: name, panes: panes, reader: reader, known: { _ in (nil, nil) })
  }

  private static func results(_ model: TranscriptSearchModel) throws -> TranscriptSearchResults {
    guard case .done(_, let results) = model.phase else {
      Issue.record("Expected a finished search, got \(model.phase)")
      throw CancellationError()
    }
    return results
  }

  @Test("a pane with no agent, or an agent with no reader, is not searched and not counted")
  func panesWithNothingToSearchAreLeftOut() async throws {
    let model = TranscriptSearchModel()
    let reader = TranscriptReader(run: Self.conversation.run)
    model.submit(
      "connection pool",
      hosts: [
        Self.input(
          Self.workbox, "workbox",
          panes: [Self.pane("shell", agent: nil), Self.pane("gem", agent: "gemini"), Self.pane("p2")],
          reader: { _ in reader })
      ],
      unconnectedHosts: 0)
    await model.running?.value

    let results = try Self.results(model)
    #expect(results.hits.map(\.paneID) == ["p2", "p2"])
    #expect(results.skippedPanes == 0)
    #expect(results.failures.isEmpty)
    #expect(results.footer == nil)
    // Newest first: the agent's answer, then the person's request.
    #expect(results.hits.map(\.match.snippet.text).first == "The connection pool is async now.")
    #expect(results.hits.first?.hostName == "workbox")
    #expect(results.hits.first?.location == "~/dev/driverr")
  }

  @Test("the UI fixture: Claude's and Codex's panes are each searched in their own file")
  func theSeededFixture() async throws {
    let reader = TranscriptReader(run: AppEnvironment.seededTranscript.run)
    let hosts = [
      Self.input(
        Self.workbox, "workbox", panes: FakeControl.seededTree.allPanes, reader: { _ in reader })
    ]

    let claude = TranscriptSearchModel()
    claude.submit("connection pool", hosts: hosts, unconnectedHosts: 0)
    await claude.running?.value
    let claudeResults = try Self.results(claude)
    #expect(Set(claudeResults.hits.map(\.paneID)) == ["w1:p1", "w1:p2"])
    #expect(claudeResults.skippedPanes == 0)
    #expect(claudeResults.footer == nil)

    let codex = TranscriptSearchModel()
    codex.submit("search index", hosts: hosts, unconnectedHosts: 0)
    await codex.running?.value
    let codexResults = try Self.results(codex)
    #expect(codexResults.hits.map(\.paneID) == ["w3:p1", "w3:p1"])
    #expect(codexResults.hits.first?.location == "~/wiki")
  }

  @Test("an ambiguous pane is counted in the footer, not searched")
  func anAmbiguousPaneIsCounted() async throws {
    let model = TranscriptSearchModel()
    let reader = TranscriptReader(run: Self.twoLive.run)
    model.submit(
      "connection pool",
      hosts: [Self.input(Self.workbox, "workbox", panes: [Self.pane("p1", session: nil)], reader: { _ in reader })],
      unconnectedHosts: 1)
    await model.running?.value

    let results = try Self.results(model)
    #expect(results.hits.isEmpty)
    #expect(results.skippedPanes == 1)
    #expect(results.footer == "1 pane not searched. 1 host not connected.")
  }

  @Test("a host whose search fails is named as its own row, and the others still answer")
  func aFailingHostIsNamed() async throws {
    let model = TranscriptSearchModel()
    let good = TranscriptReader(run: Self.conversation.run)
    // The resolve works and the search command is refused, the case `-uiTestingSearchFails`
    // draws.
    let failing = TranscriptReader(run: { command in
      if command.contains(TranscriptReader.searchCommandMarker) {
        throw AppError.channelFailed(reason: "The link to the host went away.")
      }
      return try await Self.conversation.run(command)
    })
    model.submit(
      "connection pool",
      hosts: [
        Self.input(Self.workbox, "workbox", panes: [Self.pane("p2")], reader: { _ in good }),
        Self.input(Self.beta, "beta", panes: [Self.pane("p2")], reader: { _ in failing }),
      ],
      unconnectedHosts: 0)
    await model.running?.value

    let results = try Self.results(model)
    #expect(Set(results.hits.map(\.hostName)) == ["workbox"])
    #expect(results.failures.map(\.name) == ["beta"])
    #expect(results.failures.first?.machine == nil)
    #expect(results.failures.first.map(TranscriptSearchCopy.failed) == "Could not search beta")
  }

  @Test("a machine a core added that fails is named with its host; the host's own panes answer")
  func anAddedMachineFailureIsNamed() async throws {
    let model = TranscriptSearchModel()
    let own = TranscriptReader(run: Self.conversation.run)
    let studio = TranscriptReader(run: Self.refusing, machine: "studio")
    let onStudio = Pane(
      id: "core:studio/t1", tabID: "t", workspaceID: "w", title: "far",
      agent: Agent(name: "Claude", kind: "claude", status: .idle, machine: "studio"),
      directory: "~/dev/driverr")
    model.submit(
      "connection pool",
      hosts: [
        Self.input(
          Self.workbox, "workbox", panes: [Self.pane("core:t1"), onStudio],
          reader: { CorePaneID.machine(of: $0.id) == nil ? own : studio })
      ],
      unconnectedHosts: 0)
    await model.running?.value

    let results = try Self.results(model)
    #expect(Set(results.hits.map(\.paneID)) == ["core:t1"])
    // A machine that does not answer resolves `agentOnAddedMachine` rather than throwing, so
    // its pane is counted, as the chat would show it.
    #expect(results.skippedPanes == 1)
    #expect(results.failures.isEmpty)
  }

  @Test("a machine whose resolve works and whose search fails is a named row")
  func anAddedMachineSearchFailureIsNamed() async throws {
    let model = TranscriptSearchModel()
    let studio = TranscriptReader(
      run: { command in
        if command.contains(TranscriptReader.searchCommandMarker) {
          throw AppError.channelFailed(reason: "studio stopped answering.")
        }
        return try await Self.conversation.run(command)
      },
      machine: "studio")
    let onStudio = Pane(
      id: "core:studio/t1", tabID: "t", workspaceID: "w", title: "far",
      agent: Agent(
        name: "Claude", kind: "claude", status: .idle,
        session: AgentSession(agent: "claude", kind: "id", value: Self.sessionID), machine: "studio"),
      directory: "~/dev/driverr")
    model.submit(
      "connection pool",
      hosts: [Self.input(Self.workbox, "workbox", panes: [onStudio], reader: { _ in studio })],
      unconnectedHosts: 0)
    await model.running?.value

    let results = try Self.results(model)
    #expect(results.hits.isEmpty)
    #expect(results.failures.map(\.name) == ["studio on workbox"])
  }

  @Test("an open chat's file is searched as it is, with no resolve")
  func anOpenChatsFileIsUsed() async throws {
    let model = TranscriptSearchModel()
    let listings = Listings()
    let reader = TranscriptReader(run: { command in
      if command.contains("date +%s") { await listings.count() }
      return try await Self.conversation.run(command)
    })
    let file = TranscriptFile(
      path: "/home/carson/.claude/projects/-home-carson-dev-driverr/\(Self.sessionID).jsonl",
      sizeInBytes: 0, age: nil)
    model.submit(
      "connection pool",
      hosts: [
        TranscriptSearchModel.Input(
          id: Self.workbox, name: "workbox", panes: [Self.pane("p2")], reader: { _ in reader },
          known: { _ in (file, nil) })
      ],
      unconnectedHosts: 0)
    await model.running?.value

    #expect(try Self.results(model).hits.count == 2)
    #expect(await listings.seen == 0)
  }

  @Test("a new submit cancels the search in flight, which then writes nothing")
  func aNewSubmitCancelsTheOld() async throws {
    let model = TranscriptSearchModel()
    let cancellations = Cancellations()
    let slow = TranscriptReader(run: { command in
      if command.contains("zebrafish") { try await cancellations.sleep() }
      return try await Self.conversation.run(command)
    })
    let hosts = [Self.input(Self.workbox, "workbox", panes: [Self.pane("p2")], reader: { _ in slow })]
    model.submit("zebrafish", hosts: hosts, unconnectedHosts: 0)
    let first = try #require(model.running)

    model.submit("connection pool", hosts: hosts, unconnectedHosts: 0)
    await first.value
    await model.running?.value

    guard case .done(let query, let results) = model.phase else {
      Issue.record("Expected the second search's results, got \(model.phase)")
      return
    }
    #expect(query.text == "connection pool")
    #expect(results.hits.count == 2)
    #expect(results.failures.isEmpty)
    #expect(await cancellations.seen == 1, "the first search's command ran on")
  }

  @Test("clearing cancels the search and returns to idle; a short query sends nothing")
  func clearingAndShortQueries() async throws {
    let model = TranscriptSearchModel()
    let cancellations = Cancellations()
    let slow = TranscriptReader(run: { command in
      try await cancellations.sleep()
      return try await Self.conversation.run(command)
    })
    let hosts = [Self.input(Self.workbox, "workbox", panes: [Self.pane("p2")], reader: { _ in slow })]
    model.submit("connection pool", hosts: hosts, unconnectedHosts: 0)
    let first = try #require(model.running)
    model.clear()
    await first.value
    #expect(model.phase == .idle)
    #expect(await cancellations.seen == 1, "the cleared search's command ran on")

    model.submit("po", hosts: hosts, unconnectedHosts: 0)
    #expect(model.phase == .tooShort)
  }
}

/// How many listing commands a runner saw: each resolve starts with one.
private actor Listings {
  private(set) var seen = 0
  func count() { seen += 1 }
}

/// A runner's wait that only a cancellation ends early, and how many it saw.
///
/// The wait outlasts nothing a test waits for: without a cancel the late answer is dropped
/// by the model's generation check, so only this count proves the cancel reached the host
/// command.
private actor Cancellations {
  private(set) var seen = 0

  func sleep() async throws {
    do {
      try await Task.sleep(for: .seconds(30))
    } catch {
      seen += 1
      throw error
    }
  }
}
