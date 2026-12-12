import AppIntents
import DriverrCore
import SwiftUI
import UserNotifications

@main
struct DriverrApp: App {
  /// Resolved once at launch: the real Keychain, or an in-memory store for a UI test.
  private let environment: AppEnvironment

  /// Owned here so the app has exactly one. A model rebuilt by a view's body would give the
  /// settings screen and the terminal two objects that do not see each other's changes.
  @State private var settingsModel: SettingsModel

  /// The per-host Start/Stop, owned here for the reason `settingsModel` is.
  @State private var liveActivityPreferences: LiveActivityPreferencesModel

  /// The composer's saved prompts, owned here for the reason `settingsModel` is.
  @State private var savedPrompts: SavedPromptsModel

  /// Turns a notification tap into an open pane.
  ///
  /// Held for the app's lifetime because `UNUserNotificationCenter.delegate` is `weak`.
  private let notificationTaps: NotificationTapRouter?

  /// What a `BGAppRefreshTask` runs when the system launches Driverr in the background.
  /// Held for the app's lifetime because the handler registered in `init` captures it.
  private let backgroundRefresh: BackgroundRefreshRunner?

  /// Continue in Background: the one run, and the state both surfaces read.
  ///
  /// Built on every launch, including a UI run, because the pane menu and the host screen
  /// read it. A UI run stays safe because `AppEnvironment.ephemeral` supplies
  /// `SilentBackgroundWatchScheduler`.
  @State private var backgroundWatch: BackgroundWatchRunner

  init() {
    let environment = AppEnvironment.forLaunch
    self.environment = environment
    let settings = SettingsModel(
      store: environment.settingsStore,
      // From the environment, so a test can pass a store that never writes to the shared
      // container.
      widgetTheme: environment.widgetTheme)
    _settingsModel = State(initialValue: settings)
    // Set from `init`, before any scene is built, so the first pane opened already follows
    // Open Panes In. The model lives as long as the app.
    TerminalPresenter.shared.firstSurface = { settings.settings.panesOpenOn }
    _liveActivityPreferences = State(
      initialValue: LiveActivityPreferencesModel(store: environment.liveActivityPreferences))
    _savedPrompts = State(initialValue: SavedPromptsModel(store: environment.savedPrompts))
    let watch = BackgroundWatchRunner(environment: environment)
    _backgroundWatch = State(initialValue: watch)

    // Set from `init`, before any body runs, so a tap that cold-launches the app is delivered.
    // Not set under `-uiTesting`, where nothing can post a notification.
    if AppEnvironment.isUITesting {
      notificationTaps = nil
    } else {
      let router = NotificationTapRouter(presenter: TerminalPresenter.shared)
      notificationTaps = router
      UNUserNotificationCenter.current().delegate = router
      // The reset alert's Continue and a permission prompt's Approve and Deny, registered
      // before a card that offers them can arrive.
      LiveNotificationCenter.registerCategories()
    }

    // Registered from `init` because `BGTaskScheduler` requires every handler before launch
    // finishes. A task with no handler is never launched, silently. Skipped under
    // `-uiTesting`, as a second guard beside the silent scheduler.
    if AppEnvironment.isUITesting {
      backgroundRefresh = nil
    } else {
      let runner = BackgroundRefreshRunner(environment: environment)
      backgroundRefresh = runner
      environment.backgroundRefresh.register { await runner.run() }
    }

    // Continued-processing registrations are exempt from that rule, but registering here
    // costs nothing. This runs under `-uiTesting` too, because only the scheduler's `submit`
    // must stay silent. `debug.backgroundWatch.register` reports the answer.
    watch.register()

    // What the Needs You intents read. From `init`, because the system can run an intent
    // right after a background launch with no scene and no `ContentView`. From this launch's
    // `environment`, so the intents read the store the recording driver writes.
    let needsYou = NeedsYouIntentDependencies(
      snapshots: environment.needsYou,
      hosts: environment.hostStore,
      presenter: TerminalPresenter.shared)
    AppDependencyManager.shared.add(dependency: needsYou)

    // The Live Activity's Approve and Deny, on the path a notification's action takes. From
    // `init` for the reason the dependency above is: the intent can run right after launch.
    AnswerPermissionPromptIntent.handler = { request in
      LiveActivityAnswerRouter.route(request, to: TerminalPresenter.shared)
    }

    #if DEBUG
    // `-uiTestingOpen <paneID>` is requested from `init`, before any body runs, so
    // `LaunchUITests` drives the same pre-configure route a notification tap takes. The seed
    // host has a fixed UUID, so no store read is needed.
    if let paneID = AppEnvironment.launchPaneID {
      TerminalPresenter.shared.requestOpen(
        hostID: DriverrCore.Host.uiTestSeed.id,
        paneID: paneID
      )
    }

    // `-uiTestingOpenURL <url>`, for the same reason: a Live Activity tap cold-launches the
    // app. It goes through the same `ActivityURLRouter` as `onOpenURL` below.
    if let url = AppEnvironment.launchOpenURL {
      ActivityURLRouter.route(url: url, to: TerminalPresenter.shared)
    }

    // `-uiTestingOpenNeedsYou <host|list>`, for the same reason: Siri can cold-launch the app.
    // The same request `OpenNeedsYouIntent` makes.
    if let target = AppEnvironment.launchNeedsYouTarget {
      TerminalPresenter.shared.requestNeedsYou(target)
    }
    #endif
  }

  var body: some Scene {
    WindowGroup {
      ContentView()
        #if DEBUG
        .blockedPaneActivityCapture(settings: settingsModel)
        .blockedPaneActivityProbe()
        .backgroundWatchProbe(runner: backgroundWatch)
        #endif
        .environment(\.appEnvironment, environment)
        .environment(\.settingsModel, settingsModel)
        .environment(\.liveActivityPreferences, liveActivityPreferences)
        .environment(\.savedPrompts, savedPrompts)
        .environment(\.backgroundWatch, backgroundWatch)
        // The theme's ANSI 4 drives the app accent. Set here because an environment value
        // does not reach a sheet attached above it, and every sheet is attached below
        // `ContentView`'s own modifiers.
        .themeAccent(from: settingsModel)
        // A Live Activity tap arrives as a URL, because the widget runs in another process.
        // `BlockedPaneActivityRoute` defines both ends.
        .onOpenURL { ActivityURLRouter.route(url: $0, to: TerminalPresenter.shared) }
        .task { await settingsModel.load() }
        .task { await savedPrompts.load() }
    }
    // The pane scene's keys, listed in the iPadOS menu bar.
    .commands { PaneCommands() }
  }
}
