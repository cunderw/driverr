import AppIntents
import DriverrCore
import Foundation

/// What the Needs You intents read, registered once with `AppDependencyManager` in
/// `DriverrApp.init`.
///
/// One concrete type rather than three registrations, because `@Dependency` resolves by
/// static type. Built from the launch's own `AppEnvironment`, never from
/// `AppEnvironment.forLaunch` again, which would build a second environment with its own
/// stores.
struct NeedsYouIntentDependencies: Sendable {
  let snapshots: any NeedsYouSnapshotStore
  let hosts: any HostStore
  let presenter: TerminalPresenter
}

/// What the intents do, over explicit stores and a presenter, so `DriverrTests` runs it
/// with in-memory stores and a fresh presenter. `perform()` is one call into here.
///
/// Neither function connects to a host or sends anything to one. Answering an agent stays
/// with the Live Activity and the notifications.
enum NeedsYouIntentActions {
  /// The spoken answer from the last known state. Throws only when the host list cannot be
  /// read, so a failed read is never spoken as "no hosts".
  static func answer(
    snapshots: any NeedsYouSnapshotStore, hosts: any HostStore, now: Date
  ) async throws -> String {
    NeedsYouAnswer.spoken(
      snapshot: await snapshots.snapshot(), hosts: try await hosts.hosts(), now: now)
  }

  /// Asks `presenter` for the Needs You target, through the pending slot, so a request that
  /// arrives before `ContentView` configures the presenter is still honoured.
  @MainActor
  static func open(
    snapshots: any NeedsYouSnapshotStore, hosts: any HostStore, presenter: TerminalPresenter
  ) async throws {
    let target = NeedsYouAnswer.openTarget(
      snapshot: await snapshots.snapshot(), hosts: try await hosts.hosts())
    presenter.requestNeedsYou(target)
  }
}

/// "Which agents need me?": the blocked panes, from the last state Driverr saw.
///
/// Background only, so Siri answers without opening the app. Opening it is "Open Needs You",
/// its own shortcut.
struct WhichAgentsNeedMeIntent: AppIntent {
  static let title: LocalizedStringResource = "Which Agents Need Me"
  static let description = IntentDescription(
    "Says which agents are waiting for you, from the last state Driverr saw.")
  static let supportedModes: IntentModes = [.background]

  @Dependency private var dependencies: NeedsYouIntentDependencies

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let text = try await NeedsYouIntentActions.answer(
      snapshots: dependencies.snapshots, hosts: dependencies.hosts, now: .now)
    return .result(value: text, dialog: IntentDialog(stringLiteral: text))
  }
}

/// "Open Needs You": the app, on the one blocked host's screen or on the host list.
struct OpenNeedsYouIntent: AppIntent {
  static let title: LocalizedStringResource = "Open Needs You"
  static let description = IntentDescription("Opens Driverr on the agents that need you.")
  static let supportedModes: IntentModes = [.foreground(.immediate)]

  @Dependency private var dependencies: NeedsYouIntentDependencies

  @MainActor
  func perform() async throws -> some IntentResult {
    try await NeedsYouIntentActions.open(
      snapshots: dependencies.snapshots, hosts: dependencies.hosts,
      presenter: dependencies.presenter)
    return .result()
  }
}

/// Siri, Spotlight, the Shortcuts app and the Action Button. Every phrase names the app, as
/// App Shortcuts require.
struct DriverrShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: WhichAgentsNeedMeIntent(),
      phrases: [
        "Which agents need me in \(.applicationName)",
        "Ask \(.applicationName) which agents need me",
      ],
      shortTitle: "Which Agents Need Me",
      systemImageName: "exclamationmark.bubble")
    AppShortcut(
      intent: OpenNeedsYouIntent(),
      phrases: [
        "Open Needs You in \(.applicationName)",
        "Show what needs me in \(.applicationName)",
      ],
      shortTitle: "Open Needs You",
      systemImageName: "tray.full")
  }
}
