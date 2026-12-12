#if os(iOS)
import AppIntents
import Foundation
import os

/// The Live Activity's Approve or Deny.
///
/// Here, not in the app target, because the widget draws the button and must name the type,
/// and the app runs it: a `LiveActivityIntent` performs in the app's process. Both bundles
/// list it through `DriverrCoreIntents`.
///
/// It only asks the app to open the pane and answer. The send and its re-check are
/// `ConnectionModel.answerPrompt`, the path a notification's action takes, so the two
/// surfaces cannot disagree. No `Link` and no `driverr://` route: any app can open a URL,
/// and a URL that sends `y` would let it approve a command.
///
/// Foreground only. A background send could not ask for a password or show a changed host
/// key, and the reader would not see the call they approved.
public struct AnswerPermissionPromptIntent: LiveActivityIntent {
  public static let title: LocalizedStringResource = "Answer a Permission Prompt"
  public static let description = IntentDescription(
    "Approves or denies the permission prompt a Driverr Live Activity shows.")
  public static let supportedModes: IntentModes = [.foreground(.immediate)]
  public static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
  /// Not offered in Shortcuts or Spotlight. It answers one card's prompt and nothing else.
  public static let isDiscoverable = false

  /// The app only. Both bundles link `DriverrCore` and list the intent, and the system may
  /// otherwise run it in either. The widget's process has no `handler`.
  @available(iOS 27.0, *)
  public static var allowedExecutionTargets: IntentExecutionTargets { .main }

  @Parameter(title: "Host") public var hostID: String?
  @Parameter(title: "Pane") public var paneID: String?
  @Parameter(title: "Pane Witness") public var paneWitness: String?
  @Parameter(title: "Prompt Witness") public var promptWitness: String?
  @Parameter(title: "Answer") public var answer: String?

  public init() {}

  public init(_ request: PermissionPromptAnswerRequest) {
    hostID = request.hostID.uuidString
    paneID = request.paneID
    paneWitness = request.card.paneWitness
    promptWitness = request.card.promptWitness
    answer = request.answer.rawValue
  }

  /// What the app does with an answer. Set in `DriverrApp.init`, before any intent can run.
  @MainActor public static var handler: (@MainActor (PermissionPromptAnswerRequest) -> Void)?

  @MainActor
  public func perform() async throws -> some IntentResult {
    // Before iOS 27 nothing keeps the system from running this in the widget's process,
    // where `DriverrApp` never ran. Fail there rather than answer nothing in silence.
    guard let handler = Self.handler else {
      Self.log.error("AnswerPermissionPromptIntent ran in a process with no handler")
      throw AnswerPermissionPromptIntentError.notInTheApp
    }
    // A request this build cannot read does nothing, as an unknown URL does.
    if let request = PermissionPromptAnswerRequest(
      hostID: hostID, paneID: paneID, paneWitness: paneWitness, promptWitness: promptWitness,
      answer: answer)
    {
      handler(request)
    }
    return .result()
  }

  private static let log = Logger(subsystem: "com.cunderw.driverr", category: "LiveActivity")
}

/// Why `AnswerPermissionPromptIntent` did not answer.
public enum AnswerPermissionPromptIntentError: Error, CustomLocalizedStringResourceConvertible {
  /// It ran outside the app, where nothing can open the pane.
  case notInTheApp

  public var localizedStringResource: LocalizedStringResource {
    "Open Driverr to answer this prompt."
  }
}

/// The App Intents that `DriverrCore` declares, for the app and the widget to include.
public struct DriverrCoreIntents: AppIntentsPackage {}
#endif
