import AppIntents
import DriverrCore

/// "Which agents need me?": the blocked panes, from the last state Driverr saw.
struct WhichAgentsNeedMeIntent: AppIntent {
  static let title: LocalizedStringResource = "Which Agents Need Me"
  static let supportedModes: IntentModes = [.background]

  func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
    let text = "stub"
    return .result(value: text, dialog: IntentDialog(stringLiteral: text))
  }
}

/// "Open Needs You": the app, on the screen that lists the blocked panes.
struct OpenNeedsYouIntent: AppIntent {
  static let title: LocalizedStringResource = "Open Needs You"
  static let supportedModes: IntentModes = [.foreground(.immediate)]

  func perform() async throws -> some IntentResult {
    .result()
  }
}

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
