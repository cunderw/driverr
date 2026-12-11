import Foundation
import Testing

@testable import DriverrCore

/// Every sentence "Which agents need me?" can say, and where "Open Needs You" goes.
@Suite("Needs You answer")
struct NeedsYouAnswerTests {
  private let now = Date(timeIntervalSince1970: 2_000_000)
  private let workbox = DriverrCore.Host(
    id: UUID(uuidString: "11111111-0000-0000-0000-000000000001")!,
    name: "workbox", hostname: "10.0.0.1", username: "carson")
  private let edge = DriverrCore.Host(
    id: UUID(uuidString: "22222222-0000-0000-0000-000000000002")!,
    name: "edge-01", hostname: "10.0.0.2", username: "root")

  private func pane(
    _ id: String, agent: String? = "Claude", title: String = "needs a decision",
    workspace: String? = "driverr", tab: String? = "app"
  ) -> NeedsYouSnapshot.BlockedPane {
    .init(paneID: id, title: title, agentName: agent, workspace: workspace, tab: tab)
  }

  private func entry(
    _ host: DriverrCore.Host, _ panes: [NeedsYouSnapshot.BlockedPane] = [],
    minutesAgo: Double = 4
  ) -> NeedsYouSnapshot.HostEntry {
    .init(hostID: host.id, observedAt: now.addingTimeInterval(-minutesAgo * 60), blockedPanes: panes)
  }

  private func spoken(_ entries: [NeedsYouSnapshot.HostEntry], hosts: [DriverrCore.Host]) -> String {
    NeedsYouAnswer.spoken(snapshot: NeedsYouSnapshot(hosts: entries), hosts: hosts, now: now)
  }

  // MARK: - Nothing to report

  @Test("no hosts is one sentence")
  func noHosts() {
    #expect(spoken([], hosts: []) == "You have no hosts in Driverr.")
  }

  @Test("hosts with no entry yet is one sentence")
  func neverChecked() {
    #expect(spoken([], hosts: [workbox]) == "Driverr has not checked your agents yet.")
  }

  @Test("nothing blocked is one sentence with the age")
  func nothingBlocked() {
    #expect(
      spoken([entry(workbox), entry(edge)], hosts: [workbox, edge])
        == "No agents need you, as of 4 minutes ago.")
  }

  @Test("nothing blocked with differing ages gives each host's age")
  func nothingBlockedDifferingAges() {
    #expect(
      spoken([entry(workbox), entry(edge, minutesAgo: 120)], hosts: [workbox, edge])
        == "No agents need you, as of 2 hours ago on edge-01 and 4 minutes ago on workbox.")
  }

  @Test("nothing blocked names the checked hosts when another host was never checked")
  func nothingBlockedSomeUnchecked() {
    #expect(
      spoken([entry(workbox)], hosts: [workbox, edge])
        == "No agents need you on workbox, as of 4 minutes ago.")
  }

  // MARK: - Blocked panes

  @Test("one pane names its agent, workspace, tab and host, with the age")
  func onePane() {
    #expect(
      spoken([entry(workbox, [pane("w1:p2")]), entry(edge)], hosts: [workbox, edge])
        == "One agent needs you, as of 4 minutes ago: "
        + "Claude in workspace driverr, tab app, on workbox.")
  }

  @Test("several panes on several hosts are each named, with per-host ages when they differ")
  func severalPanes() {
    let entries = [
      entry(workbox, [pane("w1:p2"), pane("w2:p1", agent: "Codex", workspace: "api", tab: "1")]),
      entry(edge, [pane("w1:p1", agent: nil, title: "deploy")], minutesAgo: 0.5),
    ]
    #expect(
      spoken(entries, hosts: [workbox, edge])
        == "3 agents need you, as of just now on edge-01 and 4 minutes ago on workbox: "
        + "deploy in workspace driverr, tab app, on edge-01; "
        + "Claude in workspace driverr, tab app, on workbox; "
        + "and Codex in workspace api, tab 1, on workbox.")
  }

  @Test("a pane whose labels the tree did not have is named by its host alone")
  func aPaneWithNoLabels() {
    #expect(
      spoken([entry(workbox, [pane("p", workspace: nil, tab: nil)])], hosts: [workbox])
        == "One agent needs you, as of 4 minutes ago: Claude on workbox.")
  }

  @Test("the spoken answer never reads the location separator aloud")
  func noSeparatorCharacter() {
    let text = spoken([entry(workbox, [pane("a"), pane("b")])], hosts: [workbox])
    #expect(!text.contains("›"))
  }

  // MARK: - Edge cases

  @Test("a deleted host's entry is left out")
  func aDeletedHostIsLeftOut() {
    #expect(
      spoken([entry(workbox), entry(edge, [pane("w1:p2")])], hosts: [workbox])
        == "No agents need you, as of 4 minutes ago.")
    #expect(spoken([entry(edge, [pane("w1:p2")])], hosts: [workbox])
      == "Driverr has not checked your agents yet.")
  }

  @Test("an entry from ahead of the phone's clock reads as just now")
  func clockSkew() {
    #expect(
      spoken([entry(workbox, minutesAgo: -5)], hosts: [workbox])
        == "No agents need you, as of just now.")
  }

  @Test("a host with no name is spoken as its address")
  func anUnnamedHostUsesItsDisplayName() {
    let unnamed = DriverrCore.Host(name: " ", hostname: "10.0.0.3", username: "pi")
    #expect(
      spoken([entry(unnamed, [pane("p", workspace: nil, tab: nil)])], hosts: [unnamed])
        == "One agent needs you, as of 4 minutes ago: Claude on pi@10.0.0.3.")
  }

  // MARK: - Where Open Needs You goes

  @Test("blocked panes on exactly one host open that host")
  func oneBlockedHostOpensIt() {
    let snapshot = NeedsYouSnapshot(hosts: [entry(workbox, [pane("a"), pane("b")]), entry(edge)])
    #expect(NeedsYouAnswer.openTarget(snapshot: snapshot, hosts: [workbox, edge]) == .host(workbox.id))
  }

  @Test("blocked panes on two hosts open the host list")
  func twoBlockedHostsOpenTheList() {
    let snapshot = NeedsYouSnapshot(hosts: [entry(workbox, [pane("a")]), entry(edge, [pane("b")])])
    #expect(NeedsYouAnswer.openTarget(snapshot: snapshot, hosts: [workbox, edge]) == .hostList)
  }

  @Test("nothing blocked, or no snapshot, opens the host list")
  func nothingBlockedOpensTheList() {
    #expect(
      NeedsYouAnswer.openTarget(snapshot: NeedsYouSnapshot(hosts: [entry(workbox)]), hosts: [workbox])
        == .hostList)
    #expect(NeedsYouAnswer.openTarget(snapshot: .empty, hosts: [workbox]) == .hostList)
  }

  @Test("a deleted host's blocked panes do not count")
  func aDeletedHostDoesNotOpen() {
    let snapshot = NeedsYouSnapshot(hosts: [entry(workbox, [pane("a")]), entry(edge, [pane("b")])])
    #expect(NeedsYouAnswer.openTarget(snapshot: snapshot, hosts: [workbox]) == .host(workbox.id))
  }
}
