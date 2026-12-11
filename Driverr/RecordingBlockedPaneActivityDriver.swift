import DriverrCore
import Foundation

/// Writes each pass into the `NeedsYouSnapshotStore`, then hands it to the Live Activity
/// driver.
///
/// The one place the snapshot is written. All three feeds already go through `observed`: the
/// registry's gather, `BackgroundRefreshRunner` and `BackgroundWatchRunner`. It records before
/// it forwards and whatever the driver does with the pass, so the snapshot is kept when Live
/// Activities are off and the driver ends the card or draws nothing.
@MainActor
final class RecordingBlockedPaneActivityDriver: BlockedPaneActivityDriving {
  /// The Live Activity driver every call goes on to. Only tests read it.
  let wrapped: any BlockedPaneActivityDriving
  private let snapshots: any NeedsYouSnapshotStore

  /// `nonisolated`, because `AppEnvironment.live` is built outside the main actor.
  nonisolated init(
    wrapping wrapped: any BlockedPaneActivityDriving, into snapshots: any NeedsYouSnapshotStore
  ) {
    self.wrapped = wrapped
    self.snapshots = snapshots
  }

  func observed(
    _ observations: [HostActivityObservation], scope: ObservationScope, canRequest: Bool
  ) async {
    await snapshots.record(observations)
    await wrapped.observed(observations, scope: scope, canRequest: canRequest)
  }

  func notePaneWasOpened(hostID: UUID, paneID: String) async {
    await wrapped.notePaneWasOpened(hostID: hostID, paneID: paneID)
  }

  func coreIDs(coveringHost hostID: UUID) -> Set<String> {
    wrapped.coreIDs(coveringHost: hostID)
  }

  func preferencesChanged(_ preferences: LiveActivityPreferences) async {
    await wrapped.preferencesChanged(preferences)
  }
}
