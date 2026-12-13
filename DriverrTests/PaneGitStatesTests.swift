import DriverrCore
import DriverrHerdr
import DriverrSSH
import DriverrTranscript
import Foundation
import Observation
import Testing

@testable import Driverr

/// The git state store on its own: which panes it reads, how often, and what it keeps. The
/// parse is `GitStatusTests` in the kit.
@MainActor
@Suite("PaneGitStates", .timeLimit(.minutes(1)))
struct PaneGitStatesTests {
  private static let repository = GitStatus(
    head: .branch("main"), upstream: "origin/main", ahead: 2, behind: 0, hasChanges: true)
  private static let fake = FakeGitHost(repositories: ["~/dev/driverr": repository, "~/dev/tower": repository])

  private static func agentPane(_ id: String, _ directory: String?, isMirror: Bool = false) -> Pane {
    Pane(
      id: id, tabID: "t", workspaceID: "w", title: id,
      agent: Agent(name: "Claude", kind: "claude", status: .working),
      directory: directory, isMirror: isMirror)
  }

  private static func shellPane(_ id: String, _ directory: String) -> Pane {
    Pane(id: id, tabID: "t", workspaceID: "w", title: id, directory: directory)
  }

  /// Every command a store sent, in order, and a way to hold the replies until released.
  @MainActor
  final class Recorder {
    var commands: [String] = []
    var isHolding = false
    var held: [CheckedContinuation<Void, Never>] = []
    let arrived = Waker()

    /// A runner that records `command` and answers from `fake`, after a release when holding.
    func runner(answering fake: FakeGitHost) -> CommandRunner {
      { [self] command in
        await self.record(command)
        return fake.answer(command) ?? CommandResult(standardOutput: "", standardError: "", exitStatus: 1)
      }
    }

    private func record(_ command: String) async {
      commands.append(command)
      arrived.signal()
      guard isHolding else { return }
      await withCheckedContinuation { held.append($0) }
    }

    /// Releases every held reply, and holds no more. The flag is cleared inside the same
    /// main-actor turn that resumes, so no reply can slip between the two.
    func release() {
      isHolding = false
      let resuming = held
      held.removeAll()
      for continuation in resuming { continuation.resume() }
    }

    func waitForCommands(_ count: Int) async {
      while commands.count < count, !Task.isCancelled {
        await arrived.next(after: arrived.generation)
      }
    }
  }

  @Test("panes in one directory on one computer are asked once, and a shell, a mirror and a pane with no directory not at all")
  func dedupesAndSkips() async {
    let recorder = Recorder()
    let run = recorder.runner(answering: Self.fake)
    let store = PaneGitStates { _ in run }
    let panes = [
      Self.agentPane("w1:p1", "~/dev/driverr"),
      Self.agentPane("w1:p2", "~/dev/driverr"),
      Self.shellPane("w1:p3", "~/dev/tower"),
      Self.agentPane("w1:p4", "~/dev/tower", isMirror: true),
      Self.agentPane("w1:p5", nil),
    ]

    await store.refresh(panes: panes)

    #expect(recorder.commands == [GitStatus.command(for: "~/dev/driverr")])
    #expect(store.status(for: panes[0]) == Self.repository)
    #expect(store.status(for: panes[1]) == Self.repository)
    // A shell in a read directory still shows nothing: the line is for agent panes.
    #expect(store.status(for: Self.shellPane("w1:p6", "~/dev/driverr")) == nil)
  }

  @Test("the same directory on a machine a core added is a different repository, read through that pane's runner")
  func machineIsPartOfTheKey() async {
    let recorder = Recorder()
    let run = recorder.runner(answering: Self.fake)
    var asked: [String] = []
    let store = PaneGitStates { pane in
      asked.append(pane.id)
      return run
    }

    await store.refresh(panes: [Self.agentPane("w1:p1", "~/dev/driverr"), Self.agentPane("core:box/t7", "~/dev/driverr")])

    #expect(recorder.commands.count == 2)
    #expect(asked == ["w1:p1", "core:box/t7"])
  }

  @Test("reads asked for during a pass make exactly one trailing pass, with the newest panes")
  func oneTrailingPass() async {
    let recorder = Recorder()
    recorder.isHolding = true
    let run = recorder.runner(answering: Self.fake)
    let store = PaneGitStates { _ in run }

    let first = Task { await store.refresh(panes: [Self.agentPane("w1:p1", "~/dev/driverr")]) }
    await recorder.waitForCommands(1)
    // Two more reads land while the first pass is held. Both return at once.
    await store.refresh(panes: [Self.agentPane("w1:p1", "~/dev/wiki")])
    await store.refresh(panes: [Self.agentPane("w1:p1", "~/dev/tower")])
    #expect(recorder.commands.count == 1)

    recorder.release()
    await first.value

    #expect(
      recorder.commands == [GitStatus.command(for: "~/dev/driverr"), GitStatus.command(for: "~/dev/tower")])
    // The trailing pass forgot the first pass's directory.
    #expect(store.statuses.keys.map(\.directory) == ["~/dev/tower"])
  }

  /// A switch a closure reads when it runs: whether the runner lookup finds a link, or whether
  /// the app is in front. A class, so the closure reads the current value.
  @MainActor
  final class Reachable {
    var isOn = true
  }

  @Test("a directory that fails, or has no runner, shows nothing, and a pass keeps nothing stale")
  func failuresAreNil() async {
    let recorder = Recorder()
    let run = recorder.runner(answering: Self.fake)
    let reachable = Reachable()
    let store = PaneGitStates { _ in reachable.isOn ? run : nil }
    let pane = Self.agentPane("w1:p1", "~/dev/driverr")

    await store.refresh(panes: [pane, Self.agentPane("w1:p2", "~/wiki")])
    #expect(store.status(for: pane) == Self.repository)
    #expect(store.status(for: Self.agentPane("w1:p2", "~/wiki")) == nil)

    reachable.isOn = false
    await store.refresh(panes: [pane])
    #expect(store.status(for: pane) == nil)
  }
}

/// The connection's half: git runs only while a screen holds live updates, so a background
/// pass never runs it on the user's machines.
@MainActor
@Suite("A connection reads git state only while a screen holds live updates", .timeLimit(.minutes(1)))
struct ConnectionGitStatesTests {
  private let workbox = DriverrCore.Host(name: "workbox", hostname: "10.1.0.9", username: "carson")

  /// Every git command the host runner was sent. An actor, because the runner is `@Sendable`.
  actor GitCommandLog {
    private(set) var count = 0
    func record() { count += 1 }
  }

  /// The shared `waitUntil` in `TestWaker.swift`, on a private waker. Keep the
  /// `Task.isCancelled` check; see `Waker`.
  private func waitUntil(
    _ condition: @MainActor () -> Bool,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    let waker = Waker()
    while true {
      let seen = waker.generation
      var satisfied = false
      withObservationTracking {
        satisfied = condition()
      } onChange: {
        waker.signalFromAnywhere()
      }
      if satisfied { return }
      await waker.next(after: seen)
      if Task.isCancelled {
        Issue.record(
          "waitUntil was cancelled before its condition ever held",
          sourceLocation: sourceLocation
        )
        return
      }
    }
  }

  /// A connected model whose host runner answers git from a fake and counts each git command.
  private func connectedModel(log: GitCommandLog) async throws -> ConnectionModel {
    let fake = FakeGitHost(repositories: [
      "~/dev/driverr": GitStatus(head: .branch("main"), hasChanges: true)
    ])
    var environment = AppEnvironment.ephemeral
    environment.knownHostsStore = InMemoryKnownHostsStore(
      seeded: [workbox.hostname: FakeSSHTransport.defaultHostKey]
    )
    environment.makeTransport = { FakeSSHTransport() }
    let control = FakeControl(tree: FakeControl.seededTree)
    environment.makeHerdrControl = { _ in control }
    environment.makeTranscriptReader = { _ in
      TranscriptReader(run: { _ in CommandResult(standardOutput: "", standardError: "", exitStatus: 1) })
    }
    environment.makeHostCommandRunner = { _ in
      { command in
        guard let answer = fake.answer(command) else {
          return CommandResult(standardOutput: "", standardError: "", exitStatus: 1)
        }
        await log.record()
        return answer
      }
    }

    let model = ConnectionModel(host: workbox, environment: environment)
    await model.connect(password: "hunter2", persistence: .promptEveryTime)
    #expect(model.phase == .connected)
    return model
  }

  @Test("a read with no live holder runs no git, and a live read fills the store from the host's runner")
  func onlyWhileLive() async throws {
    let log = GitCommandLog()
    let model = try await connectedModel(log: log)
    let session = try #require(model.session)
    let gitStates = try #require(model.gitStates)

    // A read nobody holds, as a background pass makes. A negative needs a window: a pass the
    // read started would run git on the pool within it. The live half below proves the same
    // runner does record.
    await session.refresh()
    #expect(session.hasReadATree)
    #expect(!session.isLive)
    try await Task.sleep(for: .milliseconds(500))
    #expect(await log.count == 0)
    #expect(gitStates.statuses.isEmpty)

    session.startLiveUpdates()
    defer { session.stopLiveUpdates() }
    let pane = try #require(FakeControl.seededTree.pane(id: "w1:p1"))
    await waitUntil { gitStates.status(for: pane) != nil }
    #expect(gitStates.status(for: pane)?.head == .branch("main"))
    #expect(await log.count > 0)
  }

  /// A hold outlives backgrounding, and Continue in Background polls through the foreground
  /// model, so a held session in the background must still run no git.
  @Test("a held session runs no git while the app is not in front, and does once it is")
  func notWhileInTheBackground() async throws {
    let log = GitCommandLog()
    let model = try await connectedModel(log: log)
    let session = try #require(model.session)
    let gitStates = try #require(model.gitStates)
    let isActive = PaneGitStatesTests.Reachable()
    isActive.isOn = false
    model.isAppActive = { isActive.isOn }

    // The hold's first read lands while the app is away.
    session.startLiveUpdates()
    defer { session.stopLiveUpdates() }
    await waitUntil {
      if case .loaded = session.state { true } else { false }
    }
    #expect(session.isLive)
    try await Task.sleep(for: .milliseconds(500))
    #expect(await log.count == 0)
    #expect(gitStates.statuses.isEmpty)

    // Back in front, the next read runs git through the same runner.
    isActive.isOn = true
    await session.refresh()
    let pane = try #require(FakeControl.seededTree.pane(id: "w1:p1"))
    await waitUntil { gitStates.status(for: pane) != nil }
    #expect(await log.count > 0)
  }
}
