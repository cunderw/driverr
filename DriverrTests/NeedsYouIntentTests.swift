import DriverrCore
import DriverrHerdr
import DriverrSSH
import Foundation
import Testing

@testable import Driverr

/// The Needs You intents, from the built artifact down to the store they read.
///
/// Each `perform()` is one call into `NeedsYouIntentActions`, which these tests run with
/// in-memory stores and a fresh presenter. `perform()` itself resolves `@Dependency` from the
/// host app, which runs the live environment. Only the read-only intent is run that way, to
/// prove `DriverrApp.init` registered what it reads. `OpenNeedsYouIntent.perform()` would move
/// the host app's screen, so it is not run; it reads the same dependency type.
@MainActor
@Suite("Needs You intents")
struct NeedsYouIntentTests {
  private let now = Date(timeIntervalSince1970: 2_000_000)
  private let workbox = DriverrCore.Host(name: "workbox", hostname: "10.1.0.9", username: "carson")
  private let edge = DriverrCore.Host(name: "edge-01", hostname: "10.1.0.99", username: "root")

  private func blockedPane(_ id: String) -> NeedsYouSnapshot.BlockedPane {
    .init(paneID: id, title: "needs a decision", agentName: "Claude", workspace: "driverr", tab: "app")
  }

  private func snapshots(
    _ entries: [NeedsYouSnapshot.HostEntry]
  ) -> InMemoryNeedsYouSnapshotStore {
    InMemoryNeedsYouSnapshotStore(seeded: NeedsYouSnapshot(hosts: entries))
  }

  // MARK: - The built artifact

  /// The project is hand-authored, so nothing but the built app proves that App Intents
  /// metadata extraction runs for the app target. Siri, Spotlight and the Shortcuts app read
  /// this file, not the Swift source. `DriverrTests` is app-hosted, so `Bundle.main` is
  /// Driverr.app.
  @Test("the built app carries both intents and their phrases, each naming the app")
  func theMetadataShips() throws {
    let root = try #require(
      Bundle.main.url(forResource: "Metadata", withExtension: "appintents"),
      "Driverr.app has no Metadata.appintents")
    let data = try Data(contentsOf: root.appendingPathComponent("extract.actionsdata"))
    let metadata = try #require(
      try JSONSerialization.jsonObject(with: data) as? [String: Any],
      "extract.actionsdata is not a JSON object")

    let actions = try #require(metadata["actions"] as? [String: Any])
    #expect(Set(actions.keys).isSuperset(of: ["WhichAgentsNeedMeIntent", "OpenNeedsYouIntent"]))

    let shortcuts = try #require(metadata["autoShortcuts"] as? [[String: Any]])
    let phrases = Dictionary(
      uniqueKeysWithValues: shortcuts.compactMap { shortcut -> (String, [String])? in
        guard let id = shortcut["actionIdentifier"] as? String,
          let templates = shortcut["phraseTemplates"] as? [[String: Any]]
        else { return nil }
        return (id, templates.compactMap { $0["key"] as? String })
      })
    #expect(
      phrases["WhichAgentsNeedMeIntent"]?.contains("Which agents need me in ${applicationName}")
        == true)
    #expect(phrases["OpenNeedsYouIntent"]?.contains("Open Needs You in ${applicationName}") == true)
    for phrase in phrases.values.flatMap({ $0 }) {
      #expect(phrase.contains("${applicationName}"), "'\(phrase)' does not name the app")
    }
  }

  // MARK: - Which agents need me

  /// An unregistered dependency fails only when Siri runs the intent, on a device. The host
  /// app's stores are live, so only the sentence's existence is asserted, not its words.
  @Test("the intent resolves what DriverrApp registered and answers")
  func theIntentResolvesItsDependency() async throws {
    let text = try await WhichAgentsNeedMeIntent()(donate: false)
    #expect(!text.isEmpty)
  }

  @Test("the answer reads the snapshot store and the host store")
  func theAnswerReadsBothStores() async throws {
    let text = try await NeedsYouIntentActions.answer(
      snapshots: snapshots([
        .init(hostID: workbox.id, observedAt: now.addingTimeInterval(-240), blockedPanes: [blockedPane("w1:p2")])
      ]),
      hosts: InMemoryHostStore(seeded: [workbox]),
      now: now)
    #expect(
      text == "One agent needs you, as of 4 minutes ago: Claude in workspace driverr, tab app, on workbox.")
  }

  @Test("with no hosts the answer says so, whatever the snapshot holds")
  func noHosts() async throws {
    let text = try await NeedsYouIntentActions.answer(
      snapshots: snapshots([.init(hostID: workbox.id, observedAt: now, blockedPanes: [])]),
      hosts: InMemoryHostStore(seeded: []),
      now: now)
    #expect(text == "You have no hosts in Driverr.")
  }

  // MARK: - Open Needs You

  @Test("one blocked host asks the presenter for that host's screen")
  func oneBlockedHostAsksForIt() async throws {
    let presenter = TerminalPresenter()
    try await NeedsYouIntentActions.open(
      snapshots: snapshots([
        .init(hostID: workbox.id, observedAt: now, blockedPanes: [blockedPane("w1:p2")]),
        .init(hostID: edge.id, observedAt: now, blockedPanes: []),
      ]),
      hosts: InMemoryHostStore(seeded: [workbox, edge]),
      presenter: presenter)
    #expect(presenter.pendingOpen == .init(needsYou: .host(workbox.id)))
  }

  @Test("blocked panes on two hosts ask the presenter for the host list")
  func twoBlockedHostsAskForTheList() async throws {
    let presenter = TerminalPresenter()
    try await NeedsYouIntentActions.open(
      snapshots: snapshots([
        .init(hostID: workbox.id, observedAt: now, blockedPanes: [blockedPane("w1:p2")]),
        .init(hostID: edge.id, observedAt: now, blockedPanes: [blockedPane("w1:p1")]),
      ]),
      hosts: InMemoryHostStore(seeded: [workbox, edge]),
      presenter: presenter)
    #expect(presenter.pendingOpen == .init(needsYou: .hostList))
  }

  // MARK: - Writing the snapshot

  private func observation(hasReadTree: Bool = true) -> HostActivityObservation {
    HostActivityObservation(
      hostID: workbox.id, hostName: workbox.name, isConnected: true,
      blockedPanes: [
        Pane(
          id: "w1:p2", tabID: "w1:t1", workspaceID: "w1", title: "needs a decision",
          agent: Agent(name: "Claude", status: .blocked))
      ],
      counts: AgentStatusCounts(blocked: 1), observedAt: now,
      blockedPaneLabels: ["w1:p2": .init(workspace: "driverr", tab: "app")],
      hasReadTree: hasReadTree)
  }

  /// The recorder writes before it forwards and asks nothing of the driver, so the snapshot
  /// is kept with Live Activities off. Off is pushed to the wrapped driver first, as
  /// `ContentView` and `BackgroundRefreshRunner` push it.
  @Test("a pass through the recording driver writes the snapshot, with Live Activities off too")
  func thePassIsRecorded() async {
    let store = InMemoryNeedsYouSnapshotStore()
    let driver = RecordingBlockedPaneActivityDriver(
      wrapping: SilentBlockedPaneActivityDriver(), into: store)
    await driver.preferencesChanged(LiveActivityPreferences(isEnabled: false))

    await driver.observed([observation()], scope: .everyConnectedHost, canRequest: true)

    let entry = await store.snapshot().entry(forHost: workbox.id)
    #expect(entry?.blockedPanes == [blockedPane("w1:p2")])
    #expect(entry?.observedAt == now)
  }

  @Test("the launch environment's recorder writes the store the intents read")
  func theEnvironmentSharesOneStore() async throws {
    let environment = AppEnvironment.ephemeral
    await environment.blockedPaneActivities.observed(
      [observation()], scope: .everyConnectedHost, canRequest: true)
    #expect(await environment.needsYou.snapshot().entry(forHost: workbox.id) != nil)
  }

  /// Just after connect the tree is empty because nothing has been read. The registry says
  /// so, and the snapshot keeps its last known state rather than "nothing blocked".
  @Test("the registry reports whether each session has read a tree, and the blocked panes' labels")
  func theRegistryReportsAReadTree() async throws {
    var environment = AppEnvironment.ephemeral
    environment.knownHostsStore = InMemoryKnownHostsStore(
      seeded: [workbox.hostname: FakeSSHTransport.defaultHostKey])
    environment.makeHerdrControl = { _ in FakeControl(tree: FakeControl.seededTree) }
    let registry = ConnectionRegistry(notifications: NotificationCenter())
    let model = registry.model(for: workbox, environment: environment)

    #expect(registry.liveActivityObservations().first?.hasReadTree == false)

    await model.connect(password: "hunter2", persistence: .promptEveryTime)
    await model.session?.refresh()
    let seen = try #require(registry.liveActivityObservations().first)
    #expect(seen.hasReadTree)
    #expect(seen.blockedPaneLabels["w1:p2"] == .init(workspace: "driverr", tab: "app"))
  }
}
