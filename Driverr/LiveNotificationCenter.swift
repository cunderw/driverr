import DriverrCore
import Foundation
import UserNotifications

/// `UNUserNotificationCenter`, behind `NotificationScheduling`.
///
/// The only place in the app that posts to the system's notification centre, so the silent
/// conformance below is a complete guarantee.
struct LiveNotificationCenter: NotificationScheduling {
  private var center: UNUserNotificationCenter { .current() }

  func authorizationStatus() async -> NotificationAuthorization {
    switch await center.notificationSettings().authorizationStatus {
    case .authorized, .provisional, .ephemeral: .authorized
    case .denied: .denied
    case .notDetermined: .notDetermined
    // An unknown status means do not post. A missed card is recoverable; an unwanted one is not.
    @unknown default: .denied
    }
  }

  @discardableResult
  func requestAuthorization() async -> Bool {
    // No badge: an icon count would mean nothing across several hosts.
    (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
  }

  func post(
    id: String, title: String, body: String, userInfo: [String: String], categoryID: String?
  ) async {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    content.userInfo = userInfo
    content.categoryIdentifier = categoryID ?? ""
    // `trigger: nil` posts at once. The poll has already seen the transition.
    let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
    try? await center.add(request)
  }

  func schedule(_ notification: TimedNotification) async {
    let content = UNMutableNotificationContent()
    content.title = notification.title
    content.body = notification.body
    content.sound = .default
    content.userInfo = notification.userInfo
    content.categoryIdentifier = notification.categoryID ?? ""
    let trigger = UNCalendarNotificationTrigger(dateMatching: notification.trigger, repeats: false)
    let request = UNNotificationRequest(
      identifier: notification.id, content: content, trigger: trigger)
    try? await center.add(request)
  }

  func pendingNotification(id: String) async -> PendingNotification? {
    guard let request = await center.pendingNotificationRequests().first(where: { $0.identifier == id })
    else { return nil }
    let category = request.content.categoryIdentifier
    return PendingNotification(
      fireDate: (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
      categoryID: category.isEmpty ? nil : category,
      userInfo: NotificationTapRouter.strings(in: request.content.userInfo))
  }

  /// The categories whose actions a card can offer. Set once at launch, before any card that
  /// names one can be delivered.
  ///
  /// **One call for every category.** `setNotificationCategories` replaces the whole set, so
  /// a second call for one category would take the other's actions away.
  static func registerCategories() {
    UNUserNotificationCenter.current().setNotificationCategories(categories)
  }

  /// Every category Driverr registers. A value, so `DriverrTests` can read the actions back.
  ///
  /// Every action is `.foreground`: it opens the app, which connects and then sends. Nothing
  /// is sent from the background. A foreground action also asks for the phone to be unlocked.
  static var categories: Set<UNNotificationCategory> {
    let proceed = UNNotificationAction(
      identifier: LimitResetReminder.continueActionID,
      title: LimitResetReminder.continueActionTitle,
      options: [.foreground])
    let resume = UNNotificationCategory(
      identifier: LimitResetReminder.continueCategoryID, actions: [proceed],
      intentIdentifiers: [])
    // Approve and Deny, the chat chips' own words. The re-check at send time decides whether
    // either goes; see `PermissionPromptCard.verdict(for:pane:transcript:screen:)`.
    let answers = PermissionAnswer.allCases.map { answer in
      UNNotificationAction(
        identifier: answer.actionID,
        title: answer.title,
        options: answer == .deny ? [.foreground, .destructive] : [.foreground])
    }
    let permission = UNNotificationCategory(
      identifier: PermissionPromptCard.categoryID, actions: answers, intentIdentifiers: [])
    return [resume, permission]
  }

  func withdraw(ids: [String]) async {
    // Delivered is a card on screen; pending is one added but not shown yet.
    center.removeDeliveredNotifications(withIdentifiers: ids)
    center.removePendingNotificationRequests(withIdentifiers: ids)
  }
}

#if DEBUG
/// A notifier that reaches nothing, for every launch that is not the real app.
///
/// If a `-uiTesting` launch reached `LiveNotificationCenter`, the first blocked pane would
/// raise a system permission alert over the app, and UI tests would fail on elements behind
/// it. It reports `.denied`, so `BlockedPaneNotifier` never reaches the permission path.
///
/// `-uiTestingNotificationsAuthorized` makes it report `.authorized` instead, so the stop
/// notice offers the reset alert's Continue. It still delivers nothing and asks for nothing.
struct SilentNotificationCenter: NotificationScheduling {
  var status: NotificationAuthorization = .denied
  func authorizationStatus() async -> NotificationAuthorization { status }
  @discardableResult func requestAuthorization() async -> Bool { false }
  func post(
    id: String, title: String, body: String, userInfo: [String: String], categoryID: String?
  ) async {}
  func schedule(_ notification: TimedNotification) async {}
  func pendingNotification(id: String) async -> PendingNotification? { nil }
  func withdraw(ids: [String]) async {}
}
#endif
