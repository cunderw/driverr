import AppIntents
import DriverrCore

/// Routes the Live Activity's Approve or Deny to `TerminalPresenter`.
///
/// The same request a notification's action makes (`NotificationTapRouter.route(action:…)`):
/// open the pane, and once connected answer it if fresh reads still show the card's prompt.
/// `requestOpen` only records it, so a cold launch from the card is honoured.
enum LiveActivityAnswerRouter {
  @MainActor
  static func route(_ request: PermissionPromptAnswerRequest, to presenter: TerminalPresenter) {
    presenter.requestOpen(
      hostID: request.hostID,
      intent: .paneAnswering(request.paneID, card: request.card, answer: request.answer))
  }
}

/// Puts `DriverrCore`'s intents in the app's App Intents metadata, so the system can run the
/// Live Activity's `AnswerPermissionPromptIntent` here.
struct DriverrAppIntents: AppIntentsPackage {
  static var includedPackages: [any AppIntentsPackage.Type] { [DriverrCoreIntents.self] }
}
