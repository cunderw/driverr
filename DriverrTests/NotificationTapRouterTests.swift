import DriverrCore
import Foundation
import Testing
import UserNotifications

@testable import Driverr

/// What a notification tap asks the presenter for.
///
/// Driven through `route(userInfo:)`, because `UNNotificationResponse` has no public
/// initialiser. The delegate only hands the dictionary over. `LaunchUITests` drives the same
/// `requestOpen` and `drainPendingOpen` route through `-uiTestingOpen`.
@MainActor
@Suite("NotificationTapRouter")
struct NotificationTapRouterTests {
  private let hostID = UUID()

  private func router(_ presenter: TerminalPresenter) -> NotificationTapRouter {
    NotificationTapRouter(presenter: presenter)
  }

  @Test("a tap asks the presenter for the pane the card names")
  func aTapRequestsThePane() {
    let presenter = TerminalPresenter()
    let router = router(presenter)

    router.route(userInfo: [
      NotificationTapRouter.hostIDKey: hostID.uuidString,
      NotificationTapRouter.paneIDKey: "w1:p2",
    ])

    #expect(presenter.pendingOpen == .init(hostID: hostID, paneID: "w1:p2"))
  }

  @Test("a tap on a tmux pane's card asks for that pane")
  func aTapRequestsATmuxPane() {
    let presenter = TerminalPresenter()

    router(presenter).route(userInfo: [
      NotificationTapRouter.hostIDKey: hostID.uuidString,
      NotificationTapRouter.paneIDKey: "tmux:%3",
    ])

    #expect(presenter.pendingOpen == .init(hostID: hostID, paneID: "tmux:%3"))
  }

  @Test("a card with no ids in it is a no-op")
  func anEmptyUserInfoDoesNothing() {
    let presenter = TerminalPresenter()

    router(presenter).route(userInfo: [:])

    #expect(presenter.pendingOpen == nil)
  }

  @Test("a card naming a host but no pane is a no-op")
  func aMissingPaneDoesNothing() {
    let presenter = TerminalPresenter()

    router(presenter).route(userInfo: [NotificationTapRouter.hostIDKey: hostID.uuidString])

    #expect(presenter.pendingOpen == nil)
  }

  @Test("a card whose host id is not a UUID is a no-op")
  func aMalformedHostIDDoesNothing() {
    let presenter = TerminalPresenter()

    router(presenter).route(userInfo: [
      NotificationTapRouter.hostIDKey: "workbox",
      NotificationTapRouter.paneIDKey: "w1:p2",
    ])

    #expect(presenter.pendingOpen == nil)
  }

  @Test("a card with an empty pane id opens nothing rather than the host's shell")
  func anEmptyPaneIDDoesNothing() {
    // `requestOpen(hostID:paneID: nil)` means the plain shell, which a card about a blocked
    // agent did not ask for.
    let presenter = TerminalPresenter()

    router(presenter).route(userInfo: [
      NotificationTapRouter.hostIDKey: hostID.uuidString,
      NotificationTapRouter.paneIDKey: "",
    ])

    #expect(presenter.pendingOpen == nil)
  }

  // MARK: - Actions

  private let card = PermissionPromptCard(paneWitness: "term_w1p2", promptWitness: "toolu_1_0")

  /// What `BlockedPaneNotifier` posts for a pane the chat would answer with Approve and Deny.
  private var permissionCard: [String: String] {
    [
      NotificationTapRouter.hostIDKey: hostID.uuidString,
      NotificationTapRouter.paneIDKey: "w1:p2",
      NotificationTapRouter.paneWitnessKey: card.paneWitness,
      NotificationTapRouter.promptWitnessKey: card.promptWitness,
    ]
  }

  @Test("Approve and Deny ask for the pane and the answer, with the card's witnesses",
    arguments: PermissionAnswer.allCases)
  func anAnswerRequestsThePaneAndTheAnswer(_ answer: PermissionAnswer) {
    let presenter = TerminalPresenter()

    NotificationTapRouter.route(
      action: answer.actionID, userInfo: permissionCard, to: presenter)

    #expect(
      presenter.pendingOpen
        == .init(hostID: hostID, intent: .paneAnswering("w1:p2", card: card, answer: answer)))
  }

  @Test("a plain tap on a permission card only opens the pane")
  func aPlainTapOnAPermissionCardOnlyOpens() {
    let presenter = TerminalPresenter()

    NotificationTapRouter.route(
      action: UNNotificationDefaultActionIdentifier, userInfo: permissionCard, to: presenter)

    #expect(presenter.pendingOpen == .init(hostID: hostID, paneID: "w1:p2"))
  }

  @Test("an answer from a card missing a witness only opens the pane",
    arguments: [NotificationTapRouter.paneWitnessKey, NotificationTapRouter.promptWitnessKey])
  func anAnswerWithoutAWitnessOnlyOpens(_ missing: String) {
    let presenter = TerminalPresenter()
    var userInfo = permissionCard
    userInfo[missing] = nil

    NotificationTapRouter.route(
      action: PermissionAnswer.approve.actionID, userInfo: userInfo, to: presenter)

    #expect(presenter.pendingOpen == .init(hostID: hostID, paneID: "w1:p2"))
  }

  /// The reset alert's Continue goes on as before beside the new actions.
  @Test("Continue still asks for the pane and the word")
  func continueIsUnchanged() {
    let presenter = TerminalPresenter()

    NotificationTapRouter.route(
      action: LimitResetReminder.continueActionID,
      userInfo: [
        NotificationTapRouter.hostIDKey: hostID.uuidString,
        NotificationTapRouter.paneIDKey: "w1:p2",
        NotificationTapRouter.paneWitnessKey: "term_w1p2",
      ],
      to: presenter)

    #expect(
      presenter.pendingOpen
        == .init(
          hostID: hostID,
          intent: .paneSending(
            "w1:p2", witness: "term_w1p2", text: LimitResetReminder.continueText)))
  }
}

/// The categories registered at launch, read back as values. `setNotificationCategories`
/// replaces the whole set, so both live in one call.
@Suite("Notification categories")
struct NotificationCategoryTests {
  private func category(_ id: String) throws -> UNNotificationCategory {
    try #require(LiveNotificationCenter.categories.first { $0.identifier == id })
  }

  @Test("Continue and the permission prompt are registered together")
  func bothCategoriesAreRegistered() {
    #expect(
      Set(LiveNotificationCenter.categories.map(\.identifier))
        == [LimitResetReminder.continueCategoryID, PermissionPromptCard.categoryID])
  }

  @Test("Continue keeps its one foreground action")
  func continueIsUnchanged() throws {
    let actions = try category(LimitResetReminder.continueCategoryID).actions
    #expect(actions.map(\.identifier) == [LimitResetReminder.continueActionID])
    #expect(actions.map(\.title) == [LimitResetReminder.continueActionTitle])
    #expect(actions.first?.options == [.foreground])
  }

  /// Foreground, so the app opens, connects and re-checks before it sends, and the phone asks
  /// to be unlocked first.
  @Test("the permission prompt offers Approve, then a destructive Deny, both in the foreground")
  func permissionActions() throws {
    let actions = try category(PermissionPromptCard.categoryID).actions
    #expect(actions.map(\.identifier) == PermissionAnswer.allCases.map(\.actionID))
    #expect(actions.map(\.title) == [PaneComposerCopy.approve, PaneComposerCopy.deny])
    #expect(actions.first?.options == [.foreground])
    #expect(actions.last?.options == [.foreground, .destructive])
  }

  /// What the simulator's notification centre holds. The test host is the app, launched
  /// without `-uiTesting`, so `DriverrApp.init` registered the set before any test ran. A
  /// read needs no notification permission.
  @Test("the app registered both categories with the system at launch")
  func theSystemHoldsBothCategories() async {
    let registered = await UNUserNotificationCenter.current().notificationCategories()
    #expect(
      Set(registered.map(\.identifier))
        == [LimitResetReminder.continueCategoryID, PermissionPromptCard.categoryID])
    let permission = registered.first { $0.identifier == PermissionPromptCard.categoryID }
    #expect(permission?.actions.map(\.identifier) == PermissionAnswer.allCases.map(\.actionID))
  }
}
