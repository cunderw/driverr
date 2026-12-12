import DriverrCore
import Foundation

/// Whether the user has been asked about notifications yet, and what they said.
///
/// Plain cases so only one file needs `UserNotifications`. `.provisional` and `.ephemeral`
/// map to `.authorized`, because the only question here is whether a card may be posted.
enum NotificationAuthorization: Equatable, Sendable {
  case notDetermined
  case authorized
  case denied
}

/// Posting and withdrawing local notifications, as plain values.
///
/// `DriverrTests` substitutes a fake. The real `UNUserNotificationCenter` would raise a system
/// permission alert over the app in a test. `AppEnvironment.ephemeral` wires a notifier that
/// does nothing.
protocol NotificationScheduling: Sendable {
  func authorizationStatus() async -> NotificationAuthorization
  /// Asks the system to show the permission alert, and reports the answer.
  ///
  /// The notifier ignores the return value and re-reads the status, because a request made
  /// in the background may be answered long after this returns. If the answer has not arrived,
  /// the status is still `.notDetermined` and the next newly blocked pane asks again.
  @discardableResult func requestAuthorization() async -> Bool
  /// Posts a card at once. `categoryID` names the actions it offers, or `nil` for none.
  func post(
    id: String, title: String, body: String, userInfo: [String: String], categoryID: String?
  ) async
  /// Adds a card that fires at `notification.trigger`. An existing request with the same id
  /// is replaced, which is what makes a second schedule of one reminder harmless.
  func schedule(_ notification: TimedNotification) async
  /// The request waiting under `id`, or `nil` when none is. Delivered cards are not pending.
  func pendingNotification(id: String) async -> PendingNotification?
  func withdraw(ids: [String]) async
}

/// A card set to fire later, as plain values.
struct TimedNotification: Equatable, Sendable {
  let id: String
  let title: String
  let body: String
  let userInfo: [String: String]
  /// Carries its own `timeZone`; see `LimitResetReminder.trigger`.
  let trigger: DateComponents
  /// The category whose actions the card offers, or `nil` for none.
  let categoryID: String?
}

/// What the system holds for a scheduled card: when it fires, which actions it offers and
/// which pane it names.
struct PendingNotification: Equatable, Sendable {
  let fireDate: Date?
  let categoryID: String?
  /// The card's `userInfo`, as strings. See `NotificationTapRouter`.
  let userInfo: [String: String]
}

/// Turns one host's polls into notifications about panes that have gone blocked.
///
/// The rule is `DriverrCore.BlockedPaneAlerts`. This part handles permission, the card's
/// strings and the identifiers used to withdraw it. One per host, held by `ConnectionModel`.
@MainActor
final class BlockedPaneNotifier {
  private let host: DriverrCore.Host
  private let center: any NotificationScheduling
  private let store: any AnnouncedPaneStore
  private var alerts = BlockedPaneAlerts()
  /// Whether a permission request is in flight, so polls do not stack up one request per
  /// tick behind an unanswered alert.
  private var isRequestingAuthorization = false
  /// How many polls have arrived, which stamps each one in arrival order.
  private var arrivals = 0
  /// The stamp of the newest poll folded in so far. See `sessionChanged`.
  private var lastApplied = 0

  /// Reads what the chat would offer for a pane about to be announced, so its card can carry
  /// Approve and Deny. `nil`, or a `nil` answer, posts the card with no actions. The owner
  /// sets it, because the reads go through its connection.
  var promptCard: (@MainActor (Pane) async -> PermissionPromptCard?)?

  /// How long one pass may spend on `promptCard` reads, for every pane together. A pane still
  /// unread when it runs out is posted plain, with no actions.
  ///
  /// One budget for the pass, not one per pane, because the reads come after the announced
  /// set is written and before the cards and the Live Activity update go out. A background
  /// refresh has about thirty seconds in all, and a handshake can take most of them; a pane
  /// that missed its card then would never get one. Five seconds covers a transcript and a
  /// screen read for a few panes on a working link, and leaves the rest of the run alone.
  private let promptReadBudget: Duration

  init(
    host: DriverrCore.Host, center: any NotificationScheduling, store: any AnnouncedPaneStore,
    promptReadBudget: Duration = .seconds(5)
  ) {
    self.host = host
    self.promptReadBudget = promptReadBudget
    self.center = center
    self.store = store
  }

  // MARK: - Carrying the announced set across processes

  /// Whether `alerts` has been given the set the last process left behind.
  private var hasRestored = false

  /// The one read of the store, shared by however many polls arrive during it.
  private var restore: Task<Set<String>, Never>?

  /// Loads the announced set, once, before the first tree is folded in.
  ///
  /// Without this, a background refresh, which launches the app cold, would treat every
  /// blocked pane as newly blocked and alert again on every run. A cold foreground launch has
  /// the same problem.
  ///
  /// Polls that arrive during the load await one task, and only the first applies it, so a
  /// later one cannot write a stale set over a fold that already happened.
  ///
  /// Those waiters resume in no guaranteed order (newest-first and oldest-first have both
  /// been seen). `sessionChanged` stamps each poll on arrival and drops one older than the
  /// last it applied.
  private func restoreAnnouncedIfNeeded() async {
    guard !hasRestored else { return }
    let task = restore ?? Task { [store, host] in await store.announcedPanes(forHost: host.id) }
    restore = task
    let stored = await task.value
    guard !hasRestored else { return }
    hasRestored = true
    alerts = BlockedPaneAlerts(announced: stored)
  }

  /// Folds one poll's tree in and does whatever it asks for.
  ///
  /// Permission is asked at the first newly blocked pane, never at launch. A request made in
  /// the background may not show its alert until the app is next in front. The status then
  /// stays `.notDetermined` and the next blocked pane asks again, with no second code path.
  ///
  /// `.denied` is final and silent. The app already shows a Needs-you count on every screen.
  func sessionChanged(to tree: SessionTree, isAppActive: Bool) async {
    // Stamped before the first `await`, so the stamp is the order polls arrived in.
    arrivals += 1
    let stamp = arrivals
    await restoreAnnouncedIfNeeded()
    // Polls queued behind the restore resume in no guaranteed order (both seen). Each carries
    // the whole tree, so an older one has nothing a newer one has not already said, and
    // applying it after would withdraw the newer one's card. Compared with the last applied
    // stamp, not the last issued, so a poll is only ever dropped for one that has already run.
    guard stamp > lastApplied else { return }
    lastApplied = stamp
    let outcome = alerts.update(to: tree, isAppActive: isAppActive)
    // Written before the cards go out. Dying after the write costs one missed notification.
    // Dying after posting but before the write would re-alert every blocked pane on every
    // refresh.
    await store.setAnnouncedPanes(alerts.announced, forHost: host.id)

    // Withdrawals first and unconditionally. A question answered elsewhere removes the card
    // even if permission was never granted, and withdrawing an unposted id is a no-op.
    if !outcome.clear.isEmpty {
      await center.withdraw(ids: outcome.clear.map(notificationID))
    }

    guard !outcome.newlyBlocked.isEmpty else { return }

    switch await center.authorizationStatus() {
    case .denied:
      return
    case .notDetermined:
      guard !isRequestingAuthorization else { return }
      isRequestingAuthorization = true
      await center.requestAuthorization()
      isRequestingAuthorization = false
      // Re-read, and post for this event if the answer was yes, so the first blocked pane
      // after install is not lost. An alert that could not present leaves `.notDetermined`,
      // so this returns and the next blocked pane asks again.
      guard await center.authorizationStatus() == .authorized else { return }
    case .authorized:
      break
    }

    // Only panes the rule still holds as blocked. A poll during any `await` above runs
    // `update` again, and a pane answered in the meantime would otherwise get a card that
    // nothing withdraws.
    let readsEnd = ContinuousClock.now + promptReadBudget
    for pane in outcome.announce where alerts.announced.contains(pane.id) {
      let card = await promptCard(for: pane, before: readsEnd)
      // Again after the read, for the same reason: a poll during it can answer the pane.
      guard alerts.announced.contains(pane.id) else { continue }
      var userInfo = [
        NotificationTapRouter.hostIDKey: host.id.uuidString,
        NotificationTapRouter.paneIDKey: pane.id,
      ]
      // What the answer re-checks at send time. See `NotificationTapRouter.route(action:…)`.
      if let card {
        userInfo[NotificationTapRouter.paneWitnessKey] = card.paneWitness
        userInfo[NotificationTapRouter.promptWitnessKey] = card.promptWitness
      }
      await center.post(
        id: notificationID(for: pane.id),
        title: pane.title,
        // The title says which conversation and the host says which machine.
        body: "\(host.name) needs you",
        userInfo: userInfo,
        categoryID: PermissionPromptCard.notificationCategoryID(for: card)
      )
    }
  }

  /// `promptCard`'s answer for `pane`, or `nil` once `end` has passed. The read is left to
  /// finish on its own: nothing under it checks cancellation, and its answer is dropped.
  private func promptCard(for pane: Pane, before end: ContinuousClock.Instant) async
    -> PermissionPromptCard?
  {
    guard let promptCard else { return nil }
    let left = end - ContinuousClock.now
    guard left > .zero else { return nil }
    return await withCheckedContinuation { continuation in
      let race = PromptReadRace(continuation)
      Task { @MainActor in race.settle(await promptCard(pane)) }
      race.deadline = Task { @MainActor in
        try? await Task.sleep(for: left)
        guard !Task.isCancelled else { return }
        race.settle(nil)
      }
    }
  }

  private func notificationID(for paneID: String) -> String {
    BlockedPaneAlerts.notificationID(hostID: host.id, paneID: paneID)
  }
}

/// A prompt read and the pass's deadline, resolved once with the read's card or `nil`. The
/// shape of `ConnectionModel`'s `SetUpRace`, which is private to that file.
@MainActor
private final class PromptReadRace {
  private var continuation: CheckedContinuation<PermissionPromptCard?, Never>?
  var deadline: Task<Void, Never>?

  init(_ continuation: CheckedContinuation<PermissionPromptCard?, Never>) {
    self.continuation = continuation
  }

  func settle(_ card: PermissionPromptCard?) {
    guard let continuation else { return }
    self.continuation = nil
    deadline?.cancel()
    deadline = nil
    continuation.resume(returning: card)
  }
}
