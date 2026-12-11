import Foundation
import Testing

@testable import DriverrCore

@Suite("Needs You snapshot")
struct NeedsYouSnapshotTests {
  private let now = Date(timeIntervalSince1970: 2_000_000)
  private let workbox = UUID(uuidString: "11111111-0000-0000-0000-000000000001")!
  private let edge = UUID(uuidString: "22222222-0000-0000-0000-000000000002")!

  private func blocked(_ id: String, agent: String? = "Claude") -> Pane {
    Pane(
      id: id, tabID: "t1", workspaceID: "w1", title: "needs a decision",
      agent: agent.map { Agent(name: $0, status: .blocked) })
  }

  private func seen(
    _ hostID: UUID,
    connected: Bool = true,
    hasReadTree: Bool = true,
    panes: [Pane] = [],
    labels: [String: HostActivityObservation.PaneLabels] = [:],
    at offset: TimeInterval = 0
  ) -> HostActivityObservation {
    HostActivityObservation(
      hostID: hostID, hostName: "host", isConnected: connected, blockedPanes: panes,
      counts: AgentStatusCounts(blocked: panes.count), observedAt: now.addingTimeInterval(offset),
      blockedPaneLabels: labels, hasReadTree: hasReadTree)
  }

  private func entry(
    _ hostID: UUID, panes: [NeedsYouSnapshot.BlockedPane] = [], at offset: TimeInterval = 0
  ) -> NeedsYouSnapshot.HostEntry {
    NeedsYouSnapshot.HostEntry(
      hostID: hostID, observedAt: now.addingTimeInterval(offset), blockedPanes: panes)
  }

  @Test("a connected host that has read a tree gets an entry with its panes and labels")
  func aReadHostIsWritten() throws {
    let merged = try #require(
      NeedsYouSnapshot.merging(
        [
          seen(
            workbox, panes: [blocked("w1:p2")],
            labels: ["w1:p2": .init(workspace: "driverr", tab: "app")])
        ],
        into: .empty))
    #expect(
      merged.hosts == [
        entry(
          workbox,
          panes: [
            .init(
              paneID: "w1:p2", title: "needs a decision", agentName: "Claude",
              workspace: "driverr", tab: "app")
          ])
      ])
  }

  @Test("a host whose session has not read a tree writes nothing, and keeps its last entry")
  func anUnreadTreeIsNotNothingBlocked() {
    #expect(NeedsYouSnapshot.merging([seen(workbox, hasReadTree: false)], into: .empty) == nil)

    let earlier = NeedsYouSnapshot(hosts: [entry(workbox, at: -600)])
    #expect(
      NeedsYouSnapshot.merging([seen(workbox, hasReadTree: false)], into: earlier) == nil,
      "an empty tree just after connect overwrote the last known state")
  }

  @Test("a disconnected host keeps its last known entry")
  func aDisconnectedHostIsKept() {
    let earlier = NeedsYouSnapshot(
      hosts: [entry(workbox, panes: [.init(paneID: "p", title: "t", agentName: nil, workspace: nil, tab: nil)], at: -600)])
    #expect(NeedsYouSnapshot.merging([seen(workbox, connected: false)], into: earlier) == nil)
  }

  @Test("a host no pass looked at keeps its entry beside the one that was replaced")
  func anUnobservedHostIsKept() throws {
    let earlier = NeedsYouSnapshot(hosts: [entry(workbox, at: -600), entry(edge, at: -600)])
    let merged = try #require(
      NeedsYouSnapshot.merging([seen(workbox, panes: [blocked("w1:p2")])], into: earlier))
    #expect(merged.entry(forHost: edge) == entry(edge, at: -600))
    #expect(merged.entry(forHost: workbox)?.blockedPanes.map(\.paneID) == ["w1:p2"])
    #expect(merged.entry(forHost: workbox)?.observedAt == now)
  }

  @Test("an unchanged host inside the refresh floor writes nothing")
  func theThreeSecondPollDoesNotWrite() {
    let earlier = NeedsYouSnapshot(hosts: [entry(workbox, at: -3)])
    #expect(NeedsYouSnapshot.merging([seen(workbox)], into: earlier) == nil)
  }

  @Test("an unchanged host past the refresh floor writes, so the age stays current")
  func anOldEntryIsRefreshed() throws {
    let earlier = NeedsYouSnapshot(hosts: [entry(workbox, at: -NeedsYouSnapshot.refreshFloor)])
    let merged = try #require(NeedsYouSnapshot.merging([seen(workbox)], into: earlier))
    #expect(merged.entry(forHost: workbox)?.observedAt == now)
  }

  @Test("a changed pane inside the refresh floor writes at once")
  func aChangeWritesAtOnce() throws {
    let earlier = NeedsYouSnapshot(hosts: [entry(workbox, at: -3)])
    let merged = try #require(
      NeedsYouSnapshot.merging([seen(workbox, panes: [blocked("w1:p2")])], into: earlier))
    #expect(merged.entry(forHost: workbox)?.blockedPanes.count == 1)
  }

  @Test("the snapshot survives a round trip through JSON")
  func codableRoundTrip() throws {
    let snapshot = NeedsYouSnapshot(
      hosts: [
        entry(
          workbox,
          panes: [
            .init(
              paneID: "w1:p2", title: "needs a decision", agentName: nil, workspace: "driverr",
              tab: "app")
          ])
      ])
    let decoded = try JSONDecoder().decode(
      NeedsYouSnapshot.self, from: JSONEncoder().encode(snapshot))
    #expect(decoded == snapshot)
  }

  @Test("labels come from the tree's workspace and tab, kept apart")
  func labelsAreReadFromTheTree() {
    let pane = Pane(
      id: "w1:p2", tabID: "w1:t1", workspaceID: "w1", title: "x",
      agent: Agent(name: "Claude", status: .blocked))
    let tree = SessionTree(workspaces: [
      Workspace(
        id: "w1", number: 1, label: "driverr",
        tabs: [Tab(id: "w1:t1", workspaceID: "w1", number: 1, label: "app", panes: [pane])])
    ])
    #expect(
      HostActivityObservation.blockedPaneLabels(in: tree)
        == ["w1:p2": .init(workspace: "driverr", tab: "app")])
  }

  @Test("the in-memory store merges and keeps the result")
  func theInMemoryStoreRecords() async {
    let store = InMemoryNeedsYouSnapshotStore()
    await store.record([seen(workbox, panes: [blocked("w1:p2")])])
    #expect(await store.snapshot().entry(forHost: workbox)?.blockedPanes.count == 1)
  }
}
