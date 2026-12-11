import Foundation

/// What "Which agents need me?" says, and where "Open Needs You" goes, from a
/// `NeedsYouSnapshot` alone.
///
/// Pure, so `swift test` pins every sentence. No connection is made and nothing is sent:
/// the answer is the last known state, and it says how old that state is.
public enum NeedsYouAnswer {
  /// Where "Open Needs You" lands.
  public enum OpenTarget: Equatable, Sendable {
    /// The one host with blocked panes. Its screen lists them first, under Needs You.
    case host(UUID)
    /// The host list: nothing is blocked, or blocked panes are on more than one host.
    case hostList
  }

  /// The spoken answer.
  ///
  /// - Parameters:
  ///   - hosts: the hosts in the store now. An entry for a deleted host is left out, and the
  ///     host's `displayName` is the name spoken.
  ///   - now: the clock, so every age is testable. A `now` before an entry's time reads as
  ///     "just now", as `WaitedFor` clamps it.
  public static func spoken(snapshot: NeedsYouSnapshot, hosts: [Host], now: Date) -> String {
    guard !hosts.isEmpty else { return "You have no hosts in Driverr." }
    let checked = checkedHosts(snapshot: snapshot, hosts: hosts)
    guard !checked.isEmpty else { return "Driverr has not checked your agents yet." }

    let age = ageClause(checked, now: now)
    let blocked = checked.flatMap { host, entry in
      entry.blockedPanes.map { describe($0, on: host) }
    }
    guard !blocked.isEmpty else {
      // Only the hosts checked, when some were not, so "no agents" claims nothing unseen.
      let scope =
        checked.count == hosts.count
        ? "" : " on " + joined(checked.map(\.host.displayName), last: " or ")
      return "No agents need you\(scope), \(age)."
    }
    let count = blocked.count == 1 ? "One agent needs you" : "\(blocked.count) agents need you"
    return "\(count), \(age): \(joined(blocked, separator: "; ", last: "; and "))."
  }

  /// Where "Open Needs You" goes. Only hosts still in the store count.
  public static func openTarget(snapshot: NeedsYouSnapshot, hosts: [Host]) -> OpenTarget {
    let blockedHosts = checkedHosts(snapshot: snapshot, hosts: hosts)
      .filter { !$0.entry.blockedPanes.isEmpty }
    guard blockedHosts.count == 1, let only = blockedHosts.first else { return .hostList }
    return .host(only.host.id)
  }

  // MARK: - Pieces

  /// The hosts in the store that have an entry, sorted by spoken name, then id.
  private static func checkedHosts(
    snapshot: NeedsYouSnapshot, hosts: [Host]
  ) -> [(host: Host, entry: NeedsYouSnapshot.HostEntry)] {
    hosts
      .compactMap { host in snapshot.entry(forHost: host.id).map { (host, $0) } }
      .sorted { lhs, rhs in
        lhs.host.displayName == rhs.host.displayName
          ? lhs.host.id.uuidString < rhs.host.id.uuidString
          : lhs.host.displayName < rhs.host.displayName
      }
  }

  /// "Claude in workspace api, tab tests, on workbox". The agent's name, or the pane's title
  /// when no agent is named. Labels the tree did not have are left out.
  private static func describe(_ pane: NeedsYouSnapshot.BlockedPane, on host: Host) -> String {
    let name = pane.agentName ?? pane.title
    let labels = [pane.workspace.map { "in workspace \($0)" }, pane.tab.map { "tab \($0)" }]
      .compactMap { $0 }
    guard !labels.isEmpty else { return "\(name) on \(host.displayName)" }
    return "\(name) \(labels.joined(separator: ", ")), on \(host.displayName)"
  }

  /// "as of 4 minutes ago" when every checked host's age reads the same, and
  /// "as of 4 minutes ago on workbox and 2 hours ago on edge-01" when they differ.
  private static func ageClause(
    _ checked: [(host: Host, entry: NeedsYouSnapshot.HostEntry)], now: Date
  ) -> String {
    let ages = checked.map { age(since: $0.entry.observedAt, now: now) }
    if Set(ages).count == 1, let only = ages.first { return "as of \(only)" }
    let perHost = zip(checked, ages).map { "\($1) on \($0.host.displayName)" }
    return "as of " + joined(perHost, last: " and ")
  }

  /// "just now" or "4 minutes ago".
  private static func age(since date: Date, now: Date) -> String {
    let waited = WaitedFor.spoken(since: date, asOf: now)
    return waited == "just now" ? waited : "\(waited) ago"
  }

  /// "a", "a and b", "a, b and c": `separator` between items and `last` before the final one.
  private static func joined(
    _ items: [String], separator: String = ", ", last: String
  ) -> String {
    guard items.count > 1, let final = items.last else { return items.first ?? "" }
    return items.dropLast().joined(separator: separator) + last + final
  }
}
