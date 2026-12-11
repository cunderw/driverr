import DriverrCore
import Foundation

/// Persists the blocked panes per host, so "Which agents need me?" can answer from a cold
/// launch with no connection.
///
/// `UserDefaults`, for `UserDefaultsAnnouncedPaneStore`'s reasons: nothing here is secret, and
/// Siri can ask on a locked phone, where a Keychain read can fail. One key, because every
/// write reads every entry first.
actor UserDefaultsNeedsYouSnapshotStore: NeedsYouSnapshotStore {
  private let defaults: UserDefaults

  /// Takes a suite name, not an instance; see `UserDefaultsHostStore.init(suiteName:)`.
  init(suiteName: String? = nil) {
    defaults = suiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
  }

  /// Namespaced, because `UserDefaults.standard` is shared with the other stores.
  private static let key = "com.cunderw.driverr.needsYouSnapshot"

  /// An absent or undecodable value reads as empty, which the answer speaks as "not checked
  /// yet" rather than as "nothing blocked".
  func snapshot() async -> NeedsYouSnapshot {
    read()
  }

  func setSnapshot(_ snapshot: NeedsYouSnapshot) async {
    write(snapshot)
  }

  /// The read and the write with no suspension between them, so two passes cannot interleave.
  func record(_ observations: [HostActivityObservation]) async {
    guard let merged = NeedsYouSnapshot.merging(observations, into: read()) else { return }
    write(merged)
  }

  private func read() -> NeedsYouSnapshot {
    guard let data = defaults.data(forKey: Self.key),
      let snapshot = try? JSONDecoder().decode(NeedsYouSnapshot.self, from: data)
    else { return .empty }
    return snapshot
  }

  private func write(_ snapshot: NeedsYouSnapshot) {
    guard let data = try? JSONEncoder().encode(snapshot) else { return }
    defaults.set(data, forKey: Self.key)
  }
}
