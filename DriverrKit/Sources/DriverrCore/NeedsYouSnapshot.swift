import Foundation

/// The blocked panes per host, as the last pass over each host saw them, kept so Siri can
/// answer without a connection.
///
/// The standing Live Activity card cannot answer: it names one pane, carries no workspace or
/// tab, is absent when Live Activities are off, and ends when the last host drops. So every
/// pass that feeds the card also feeds this snapshot, and the snapshot outlives the process.
public struct NeedsYouSnapshot: Codable, Equatable, Sendable {
  /// One host, as its last read tree showed it.
  public struct HostEntry: Codable, Equatable, Sendable {
    public let hostID: UUID
    /// When the pass that wrote this entry read the tree. The answer gives its age.
    public let observedAt: Date
    /// In tree order. Empty means the host was read and nothing was blocked.
    public let blockedPanes: [BlockedPane]

    public init(hostID: UUID, observedAt: Date, blockedPanes: [BlockedPane]) {
      self.hostID = hostID
      self.observedAt = observedAt
      self.blockedPanes = blockedPanes
    }
  }

  /// One blocked pane, with the labels the answer speaks.
  ///
  /// The workspace and the tab stay separate, because `SessionTree.location(of:)` joins them
  /// with "›", and a spoken answer must not read that character aloud.
  public struct BlockedPane: Codable, Equatable, Sendable {
    public let paneID: String
    public let title: String
    public let agentName: String?
    public let workspace: String?
    public let tab: String?

    public init(
      paneID: String, title: String, agentName: String?, workspace: String?, tab: String?
    ) {
      self.paneID = paneID
      self.title = title
      self.agentName = agentName
      self.workspace = workspace
      self.tab = tab
    }
  }

  /// One entry per host, in no particular order. The answer sorts.
  public let hosts: [HostEntry]

  public init(hosts: [HostEntry]) {
    self.hosts = hosts
  }

  public static let empty = NeedsYouSnapshot(hosts: [])

  public func entry(forHost hostID: UUID) -> HostEntry? {
    hosts.first { $0.hostID == hostID }
  }

  /// How much newer a pass must be before a timestamp alone is worth a write.
  ///
  /// The foreground poll runs every three seconds, and a write per poll would rewrite
  /// `UserDefaults` for a clock. The answer speaks ages in whole minutes, so a minute is the
  /// most it can be behind.
  public static let refreshFloor: TimeInterval = 60

  /// The snapshot after `observations`, or `nil` when nothing is worth a write.
  ///
  /// - An observed host that is connected and has read a tree replaces its entry.
  /// - Every other entry stays as last known: a disconnected host, a host no pass looked at,
  ///   and a host whose session has not read a tree yet. That last one is the state just after
  ///   connect, whose empty tree would otherwise say "nothing blocked".
  /// - `nil` when no replacement changes a pane and none is `refreshFloor` newer than the
  ///   entry it replaces.
  public static func merging(
    _ observations: [HostActivityObservation], into snapshot: NeedsYouSnapshot
  ) -> NeedsYouSnapshot? {
    var entries = snapshot.hosts
    var changed = false
    for seen in observations where seen.isConnected && seen.hasReadTree {
      let entry = HostEntry(
        hostID: seen.hostID,
        observedAt: seen.observedAt,
        blockedPanes: seen.blockedPanes.map { pane in
          let labels = seen.blockedPaneLabels[pane.id]
          return BlockedPane(
            paneID: pane.id, title: pane.title, agentName: pane.agent?.name,
            workspace: labels?.workspace, tab: labels?.tab)
        })
      if let index = entries.firstIndex(where: { $0.hostID == seen.hostID }) {
        let old = entries[index]
        if old.blockedPanes != entry.blockedPanes
          || entry.observedAt.timeIntervalSince(old.observedAt) >= refreshFloor
        {
          changed = true
        }
        entries[index] = entry
      } else {
        entries.append(entry)
        changed = true
      }
    }
    return changed ? NeedsYouSnapshot(hosts: entries) : nil
  }
}

/// Where the snapshot is kept, so it outlives the process.
///
/// One value rather than one key per host, because a pass reads every entry to decide whether
/// to write, and the answer reads them all.
public protocol NeedsYouSnapshotStore: Sendable {
  func snapshot() async -> NeedsYouSnapshot
  func setSnapshot(_ snapshot: NeedsYouSnapshot) async

  /// Merges `observations` into the stored snapshot and writes it if `merging` says so.
  ///
  /// One call, so a conforming actor does the read and the write with no suspension between
  /// them. The callers fire from unstructured tasks, and two passes must not interleave.
  func record(_ observations: [HostActivityObservation]) async
}

#if DEBUG
/// A non-persistent `NeedsYouSnapshotStore` for tests, previews and UI runs.
public actor InMemoryNeedsYouSnapshotStore: NeedsYouSnapshotStore {
  private var stored: NeedsYouSnapshot

  public init(seeded: NeedsYouSnapshot = .empty) {
    stored = seeded
  }

  public func snapshot() async -> NeedsYouSnapshot { stored }

  public func setSnapshot(_ snapshot: NeedsYouSnapshot) async {
    stored = snapshot
  }

  public func record(_ observations: [HostActivityObservation]) async {
    guard let merged = NeedsYouSnapshot.merging(observations, into: stored) else { return }
    stored = merged
  }
}
#endif
