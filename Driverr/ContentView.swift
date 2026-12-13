import DriverrCore
import DriverrHerdr
import DriverrTerm
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The composer's way into Photos, attached at `ContentView`'s root.
///
/// Not in `PaneComposerBar`: `PhotosPicker` presents, and on iPad the bar is inside the split
/// view's detail column, where nothing may present. The bar sets a flag on the scene, and
/// this presents.
///
/// A `ViewModifier` because the same modifiers inline made `ContentView.body` too slow to
/// type-check. It reads no `@Environment` of its own; the presenter is passed in. See
/// CLAUDE.md, "Two environment rules".
private struct ComposerPhotosPicker: ViewModifier {
  let presenter: TerminalPresenter
  @Binding var item: PhotosPickerItem?

  func body(content: Content) -> some View {
    content
      .photosPicker(
        isPresented: Binding(
          get: { presenter.request?.scene.isShowingPhotoPicker ?? false },
          set: { isShowing in
            guard !isShowing else { return }
            presenter.request?.scene.hidePhotoPicker()
          }
        ),
        selection: $item,
        matching: .images
      )
      // Cleared before the load. Otherwise picking the same asset again is not a change and
      // the picker does nothing.
      .onChange(of: item) { _, picked in
        guard let picked, let scene = presenter.request?.scene else { return }
        item = nil
        Task {
          guard let data = try? await picked.loadTransferable(type: Data.self) else { return }
          scene.attachPickedImage(data)
        }
      }
  }
}

/// The composer's way into Files, attached at `ContentView`'s root beside
/// `ComposerPhotosPicker`, for the same reasons: the document picker presents, and the bar
/// may be in a column where nothing may present. The presenter is passed in.
private struct ComposerFileImporter: ViewModifier {
  let presenter: TerminalPresenter

  func body(content: Content) -> some View {
    content
      .fileImporter(
        isPresented: Binding(
          get: { presenter.request?.scene.isShowingFileImporter ?? false },
          set: { isShowing in
            guard !isShowing else { return }
            presenter.request?.scene.hideFileImporter()
          }
        ),
        // `.data`, so any file and no folder. A package such as a `.pages` document is not
        // data and is not offered.
        allowedContentTypes: [.data],
        allowsMultipleSelection: false
      ) { result in
        // A failure here is the picker's own and says nothing a reader can act on, so it
        // closes like a cancel.
        guard case .success(let urls) = result, let url = urls.first,
          let scene = presenter.request?.scene
        else { return }
        scene.attachPickedFile(url: url)
      }
  }
}

/// Which host the form is for. `host == nil` is a new one. A type rather than an optional
/// `Host`, because "adding" and "not showing the form" are different states.
private struct HostFormRequest: Identifiable {
  let host: DriverrCore.Host?
  var id: String { host?.id.uuidString ?? "new" }
}

/// Which host the hook install sheet is for, and how it was opened.
private struct HookSheetRequest: Identifiable {
  let hostID: DriverrCore.Host.ID
  let hostName: String
  let integration: AgentIntegration
  let source: HookInstallSource
  var id: String { "\(hostID.uuidString).\(integration.agent)" }
}

/// Which host the key install sheet is for.
private struct KeySheetRequest: Identifiable {
  let host: DriverrCore.Host
  var id: DriverrCore.Host.ID { host.id }
}

/// Which host the New Agent sheet is for, and the folders its panes were in when it opened.
private struct NewAgentRequest: Identifiable {
  let host: DriverrCore.Host
  let recentFolders: [String]
  var id: DriverrCore.Host.ID { host.id }
}

/// Which host the port preview is for.
private struct PortPreviewRequest: Identifiable {
  let host: DriverrCore.Host
  var id: DriverrCore.Host.ID { host.id }
}

/// The host list, and the way into everything else.
struct ContentView: View {
  @Environment(\.appEnvironment) private var environment
  @Environment(\.scenePhase) private var scenePhase
  /// Read here only to tell the Live Activity driver whether it may draw at all. See
  /// `BlockedPaneActivityDriving.preferencesChanged`.
  @Environment(\.settingsModel) private var settingsModel
  /// The per-host half of that answer. Pushed down with the global switch as one value,
  /// because the reconciler needs both.
  @Environment(\.liveActivityPreferences) private var liveActivityPreferences
  /// The window's horizontal size class, which decides where a pane scene is drawn. Read at
  /// the split view's root, because its columns get their own traits. See
  /// `TerminalSceneRoute`.
  @Environment(\.horizontalSizeClass) private var sizeClass

  @State private var model: HostListModel?
  @State private var isShowingKeys = false
  /// The window's leading safe-area inset, read on the split view. See `isSidebarCollapsed`.
  @State private var windowLeadingInset: Double?
  /// The detail column's leading safe-area inset. See `isSidebarCollapsed`.
  @State private var detailLeadingInset: Double?
  /// The host form, when it is up, and which host it is for.
  ///
  /// `.sheet(item:)`, not `.sheet(isPresented:)` beside a separate value: with `isPresented`
  /// the content can read the value before the button has written it, and Edit opened a
  /// blank Add Host form (`testEditFromTheHostScreenOpensTheForm`).
  @State private var hostForm: HostFormRequest?
  /// The app's one presenter. A notification tap calls `TerminalPresenter.shared` from outside
  /// the view tree, so it has to be this object for the request to be drained here.
  @State private var terminalPresenter = TerminalPresenter.shared
  /// Every host's connection, for the life of the process. See `ConnectionRegistry`.
  @State private var connections = ConnectionRegistry()
  /// The host list's transcript search. See `hostListScreen`.
  @State private var transcriptSearch = TranscriptSearchModel()
  @State private var transcriptQuery = ""
  /// The search result opened last, for the iPad sidebar's mark. See `openSearchHitID`.
  @State private var openedSearchHit: TranscriptSearchHit?
  @State private var isShowingSettings = false
  /// The host a delete gesture has asked about, not yet confirmed. At the root, because the
  /// confirmation is presented here and must outlive the row it removes.
  @State private var hostPendingDeletion: DriverrCore.Host?
  /// The hook install sheet opened from a menu. The connect-time offer is read from the
  /// registry instead, like the trust prompt.
  @State private var hookSheet: HookSheetRequest?
  /// The key install sheet, opened from the host screen.
  @State private var keySheet: KeySheetRequest?
  /// The New Agent sheet, opened from the host screen.
  @State private var newAgentSheet: NewAgentRequest?
  /// The port preview, opened from the host screen.
  @State private var portPreviewSheet: PortPreviewRequest?
  /// The last port the preview opened, offered next time. Not a setting: it only fills the
  /// field.
  @AppStorage("portPreview.lastPort") private var lastPreviewPort = PortEntry.defaultPort
  /// The hook sheet on screen now, however it was opened. The dismiss setter reads it,
  /// because a waiting trust prompt makes `pendingHookOffer` return `nil`.
  @State private var shownHookSheet: HookSheetRequest?
  /// Which host the detail column shows when no pane scene is up. The sidebar's selection
  /// is derived from it and the open scene; see `derivedSidebarSelection`.
  ///
  /// A value, not a `NavigationLink` destination, so the chosen host survives the list
  /// rebuilding under it while the tree polls.
  ///
  /// Persisted across launches in `UserDefaults`, not `@SceneStorage`: iOS discards scene
  /// state on a force-quit, which is when a restored selection matters. Multi-window is off,
  /// so per-scene storage buys nothing.
  @State private var selectedHostID: DriverrCore.Host.ID?
  /// Whether `selectedHostID` came from the user's own row tap. Only then may the host
  /// screen's connect offer the hooks. Written by the two tap setters, cleared by `.onChange`.
  @State private var hostPick = HostPick()
  /// Which hosts, workspaces and tabs the iPad sidebar's pane tree has open. In memory only,
  /// so a reconnect keeps it and a relaunch starts fresh. Apart from `SessionModel`'s own
  /// expanded workspaces, so the sidebar and the host screen fold separately.
  @State private var sidebarDisclosure = SidebarDisclosure()
  /// Whether this launch has already applied its starting selection. `.task` runs once per
  /// appearance, and a second restore would override the user's later choice.
  @State private var didApplyLaunchSelection = false
  /// Keeps the app running for a moment after it leaves the screen.
  @State private var backgroundAssertion = BackgroundAssertion()

  /// What the Photos picker last handed back. Cleared as soon as the change handler has it,
  /// so picking the same photo twice is still a change.
  @State private var pickedImageItem: PhotosPickerItem?

  /// The sidebar's width, scaled by the reader's text size.
  ///
  /// `@ScaledMetric` scales `SidebarColumnWidth.base` like body text.
  /// `SidebarColumnWidth.ideal(scaledBase:)` then clamps it, in `DriverrCore`, where it is
  /// tested. Unclamped, 320 pt reaches about 900 at the largest size.
  @ScaledMetric(relativeTo: .body) private var scaledSidebarBase = SidebarColumnWidth.base

  /// How far the list's own disclosure chevrons reach past a row's content edge, so the host
  /// row's chevron can share their column. Measured on Driverr iPad: 2.5 pt at the default
  /// size and 8 pt at AX3, which is the glyph's own growth, so it scales with the footnote.
  @ScaledMetric(relativeTo: .footnote) private var disclosureOverhang: CGFloat = 2.5

  var body: some View {
    // The phone authors its own `NavigationStack` and the iPad keeps the split view (CLAUDE.md).
    // The root changes type across the size-class boundary, so a rotation rebuilds both
    // containers. `ContentView`'s `@State` survives, and so does the scene, which
    // `TerminalPresenter.beginPresentation` owns. The list's scroll offset does not.
    Group {
      if sizeClass == .regular {
        splitView
      } else {
        phoneStack
      }
    }
    // Settings and Keys are presented from the root, not the sidebar. On iPad the sidebar can
    // be a popover, and a sheet presented from inside it never appears.
    .sheet(isPresented: $isShowingSettings) {
      SettingsView()
    }
    .sheet(isPresented: $isShowingKeys) {
      KeyManagementView()
    }
    // The host form, for all five things that open it: the toolbar's plus, the empty state,
    // the row's swipe and context-menu Edit, and `HostDetailView.onEdit`. At the root for the
    // reason Settings is.
    //
    // `isRegularWidth` is resolved here from the window, because an iPad form sheet reports
    // compact from inside itself.
    .sheet(item: $hostForm) { request in
      AddHostView(existing: request.host, isRegularWidth: sizeClass == .regular) { host in
        Task { await model?.save(host) }
      }
    }
    // The first-contact trust prompt, for whichever connection is waiting. The question
    // belongs to the connection (`ConnectionModel.prompt`), which outlives any screen, so the
    // root asks the registry and answers on that model. It can appear over any screen,
    // because nothing else can resume the suspended handshake.
    //
    // The binding is read-only: `answer(_:)` clears `pending`, which is the only thing that
    // may take this sheet down.
    .sheet(
      item: Binding(get: { connections.pendingHostKeyPrompt() }, set: { _ in })
    ) { pending in
      HostKeyPromptView(
        hostname: pending.request.hostname,
        key: pending.request.key,
        isRegularWidth: sizeClass == .regular
      ) { trusted in
        pending.model.prompt.answer(trusted)
      }
    }
    // Driverr's hooks, offered on connect or requested from a menu. At the root for the trust
    // prompt's reason. A menu request wins over an offer, and the offer waits while anything
    // else is up. A swipe down records it as asked, not declined (`hookOfferDismissed`).
    .sheet(
      item: Binding(
        get: { hookSheet ?? pendingHookOffer },
        set: { request in
          guard request == nil else { return }
          let shown = shownHookSheet
          shownHookSheet = nil
          if hookSheet != nil {
            hookSheet = nil
          } else if let shown, shown.source == .offer,
            let model = connections.existingModel(for: shown.hostID)
          {
            model.clearHookOffer()
            Task { await model.hookOfferDismissed(shown.integration) }
          }
        }
      )
    ) { request in
      HookInstallSheet(
        model: HookInstallModel(
          hostID: request.hostID,
          hostName: request.hostName,
          integration: request.integration,
          store: environment.hookOffers,
          runners: { [connections] in connections.existingModel(for: request.hostID)?.hookRunners() }
        ),
        source: request.source,
        isRegularWidth: sizeClass == .regular
      )
      .onAppear { shownHookSheet = request }
    }
    // Install a Key, at the root because its entry is in the iPad's detail column. It counts
    // in `hasRootPresentation` and holds back the hook offer.
    .sheet(item: $keySheet) { request in
      if let model {
        KeyInstallSheet(
          model: KeyInstallModel(
            hostID: request.host.id,
            hostName: request.host.displayName,
            identityStore: environment.identityStore,
            hosts: model,
            credentials: environment.passwordCredentials,
            runner: { [connections] in connections.existingModel(for: request.host.id)?.hostCommandRunner() },
            checkLogin: { [environment] identity in
              await KeyLoginCheck.run(host: request.host, identity: identity, environment: environment)
            }
          ),
          isRegularWidth: sizeClass == .regular
        )
      }
    }
    // New Agent, at the root for Install a Key's reason. It counts in `hasRootPresentation` and
    // holds back the hook offer. The model carries everything, so no environment value has to
    // reach across the presentation.
    .sheet(item: $newAgentSheet) { request in
      NewAgentSheet(
        model: NewAgentModel(
          hostName: request.host.displayName,
          recentFolders: request.recentFolders,
          start: { [connections] launch in
            guard let session = connections.existingModel(for: request.host.id)?.session else {
              throw AppError.notConnected(host: request.host.displayName)
            }
            return try await session.startAgent(launch)
          },
          open: { openStartedAgent($0, on: request.host) },
          runner: { [connections] in connections.existingModel(for: request.host.id)?.hostCommandRunner() }
        ),
        isRegularWidth: sizeClass == .regular
      )
    }
    // The port preview, at the root for Install a Key's reason. It counts in
    // `hasRootPresentation` and holds back the hook offer. The forward is opened through the
    // registry on each open, because a reconnect replaces the host's connection.
    .sheet(item: $portPreviewSheet) { request in
      PortPreviewSheet(
        model: PortPreviewModel(
          hostName: request.host.displayName,
          port: lastPreviewPort,
          openForward: { [connections] port in
            guard let model = connections.existingModel(for: request.host.id) else {
              throw AppError.notConnected(host: request.host.displayName)
            }
            return try await model.openPortForward(port: port)
          },
          remember: { lastPreviewPort = $0 }
        ),
        connectionPhase: { [connections] in connections.existingModel(for: request.host.id)?.phase },
        isRegularWidth: sizeClass == .regular
      )
    }
    // Deleting a host asks first and says what else goes. At the root, because the row is
    // gone by the time it is confirmed.
    //
    // An `alert`, not a `confirmationDialog`: from here an action sheet has no source rect,
    // falls back to a popover, and a popover drops the Cancel action. Anchoring it in the
    // sidebar would be presenting from a popover on iPad.
    .alert(
      hostPendingDeletion.map { "Delete \($0.displayName)?" } ?? "Delete this host?",
      isPresented: Binding(
        get: { hostPendingDeletion != nil },
        set: { if !$0 { hostPendingDeletion = nil } }
      ),
      presenting: hostPendingDeletion
    ) { host in
      Button("Delete Host", role: .destructive) {
        hostPendingDeletion = nil
        delete(host)
      }
      .accessibilityIdentifier("hosts.confirmDelete")
      // Identified, because `app.buttons["Cancel"]` matches an identifier, not a label.
      Button("Cancel", role: .cancel) { hostPendingDeletion = nil }
        .accessibilityIdentifier("hosts.cancelDelete")
    } message: { host in
      // Another saved host with this hostname keeps the shared key, so promise only what
      // `HostListModel.delete` will do.
      if (model?.hosts ?? []).sharesHostname(with: host) {
        Text("Driverr will also remove its saved password from this device.")
      } else {
        Text(
          "Driverr will also forget \(host.hostname)’s host key and remove its saved "
            + "password from this device."
        )
      }
    }
    .environment(\.terminalPresenter, terminalPresenter)
    .environment(\.connectionRegistry, connections)
    // The pane scene's two sheets, attached here for both routes. See `TerminalSceneSheets`.
    .terminalSceneSheets(
      scene: terminalPresenter.request?.scene,
      route: terminalRoute,
      // Passed in, not read from the environment. See `TerminalSceneSheets`.
      connections: connections,
      presenter: terminalPresenter
    )
    // The composer's Photos picker. See `ComposerPhotosPicker`.
    .modifier(
      ComposerPhotosPicker(presenter: terminalPresenter, item: $pickedImageItem)
    )
    // And its Files picker. See `ComposerFileImporter`.
    .modifier(ComposerFileImporter(presenter: terminalPresenter))
    // The App Store rating request. See `ReviewRequestDelivery`.
    .modifier(ReviewRequestDelivery(connections: connections))
    // Returning to the foreground is when Driverr learns what backgrounding cost: a link that
    // died while suspended announced nothing. Nothing is torn down on the way out, because a
    // short suspension usually leaves the connection alive.
    .onChange(of: scenePhase) { _, phase in
      // The notification rule's gate: a pane that blocks while someone is looking is not a
      // notification. `.inactive` counts as away.
      connections.isAppActive = phase == .active
      switch phase {
      case .active:
        backgroundAssertion.end()
        Task { await connections.probeConnections() }
      case .background:
        backgroundAssertion.begin()
        // The assertion buys under 30 seconds; this requests a check in fifteen minutes. Also
        // submitted from each run, but a fresh install needs its first request from here.
        environment.backgroundRefresh.schedule()
      default:
        break
      }
    }
    // Persist the selection here, not at each setter, so no route can skip it.
    .onChange(of: selectedHostID) { _, id in
      rememberSelection(id)
      hostPick.selectionChanged(to: id)
    }
    // A change of the open pane reveals its row: the switcher, a Needs-you row, a URL or a
    // sub-agent can open a pane the sidebar has folded away. A fold the reader makes
    // afterwards can hide the highlight until the next change. `initial`, for a pane opened
    // at launch.
    .onChange(of: sidebarReveal, initial: true) { _, target in
      reveal(target)
    }
    // A request that arrives while the app is running. The launch case is drained by the
    // `.task` below. Not before the launch restore has run: a host-list request drained first
    // would be undone when the restore put the stored host back, so the `.task` drains it.
    //
    // `.onChange` with an unstructured `Task`, not `.task(id:)`: `drainPendingOpen` clears the
    // slot before it awaits `open`, so under `.task(id:)` it would change its own id and
    // SwiftUI would cancel it mid-handshake with the request already consumed.
    .onChange(of: terminalPresenter.pendingOpen) { _, pending in
      guard pending != nil, didApplyLaunchSelection else { return }
      Task { await terminalPresenter.drainPendingOpen() }
    }
    // The switch must reach the driver even with nothing connected, because the card is on
    // the Lock Screen. `DriverrApp` loads the stored settings, so the first value here is the
    // stored one.
    .onChange(of: settingsModel.settings.liveActivities) { _, enabled in
      liveActivityPreferences.setEnabled(enabled)
      pushLiveActivityPreferences()
    }
    // A per-host Start or Stop. The driver holds one value, so a Stop reaches a card that is
    // already up, as the global switch does.
    .onChange(of: liveActivityPreferences.preferences.hostOverrides) { _, _ in
      pushLiveActivityPreferences()
    }
    .task {
      if model == nil {
        model = HostListModel(
          store: environment.hostStore,
          // A deletion takes the host's trusted key and Keychain password too. See
          // `HostListModel.delete`.
          knownHosts: environment.knownHostsStore,
          credentials: environment.passwordCredentials,
          // And its resume record.
          lastPanes: environment.lastPanes,
          // And its hook offer record.
          hookOffers: environment.hookOffers,
          // And the panes it was already alerted about.
          announcedPanes: environment.announcedPanes
        )
      }
      // What `TerminalPresenter.open(hostID:paneID:)` resolves an id against. Here because
      // `\.appEnvironment` cannot be read before a body has run.
      terminalPresenter.configure(
        hostStore: environment.hostStore,
        connections: connections,
        environment: environment,
        select: { selectedHostID = $0 }
      )
      await model?.load()

      // The launch value. `.onChange` fires only on a transition, so a stored `off` loaded
      // before this ran would never reach the driver and a stale card would stand.
      await liveActivityPreferences.load()
      liveActivityPreferences.setEnabled(settingsModel.settings.liveActivities)
      await environment.blockedPaneActivities
        .preferencesChanged(liveActivityPreferences.preferences)

      // Where an authoritative pass lands. Set here because the registry cannot read
      // `\.appEnvironment`.
      connections.onLiveActivityInputChanged = { observations, canRequest in
        Task {
          await environment.blockedPaneActivities.observed(
            observations, scope: .everyConnectedHost, canRequest: canRequest)
        }
      }
      // One pass on launch, before anything connects. A card outlives its process, so a build
      // killed while connected leaves one standing. With no models yet, the reconciler ends it.
      connections.pushLiveActivityObservations()

      // An `if`, not an early `return`, so the drain below always runs. The restore must run
      // once (see `didApplyLaunchSelection`), but a request made earlier waits on the drain.
      if !didApplyLaunchSelection {
        didApplyLaunchSelection = true
        applyRestoredSelection()
      }

      // Anything requested before `configure` ran, such as `-uiTestingOpen` or a notification
      // tap. Last, because the handshake it may start takes seconds, and a drain before
      // `load()` would hold the host list at its spinner.
      await terminalPresenter.drainPendingOpen()
    }
    // ⌘W with no pane scene up. See `RootKeyActions`.
    .focusedSceneValue(
      \.rootKeyActions,
      RootKeyActions(
        hasSelectedHost: selectedHostID != nil,
        isPresenting: hasRootPresentation,
        leaveHost: { selectedHostID = nil }
      )
    )
  }

  /// Whether a sheet or alert attached at this root is up.
  ///
  /// The Pane menu is scene-wide, so it would act on the pane from behind any of these.
  /// `TerminalScreen` uses this to disable it. The scene's own sheets are not counted.
  private var hasRootPresentation: Bool {
    isShowingSettings || isShowingKeys || hostForm != nil || hostPendingDeletion != nil
      || connections.pendingHostKeyPrompt() != nil || hookSheet != nil
      || pendingHookOffer != nil || keySheet != nil || newAgentSheet != nil
      || portPreviewSheet != nil
  }

  // MARK: - New Agent

  /// Puts the New Agent sheet up, with the folders the host's panes are in now.
  private func requestNewAgent(on host: DriverrCore.Host) {
    let folders = connections.existingModel(for: host.id)?.session?.tree.agentFolders() ?? []
    newAgentSheet = NewAgentRequest(host: host, recentFolders: folders)
  }

  /// Takes the New Agent sheet down and opens the pane it started.
  ///
  /// The sheet goes first. Neither route to a pane scene is a presentation, so the two can
  /// overlap. A pane the session does not list opens nothing, as `TerminalSceneModel` would
  /// refuse it anyway.
  private func openStartedAgent(_ paneID: String, on host: DriverrCore.Host) {
    newAgentSheet = nil
    guard let model = connections.existingModel(for: host.id),
      model.session?.reportedTree.pane(id: paneID) != nil
    else { return }
    terminalPresenter.present(host: host, model: model, target: .pane(id: paneID))
  }

  // MARK: - Driverr's hooks

  /// The connect-time offer to show now, if nothing else is up at the root.
  private var pendingHookOffer: HookSheetRequest? {
    let scene = terminalPresenter.request?.scene
    let isRootPresenting =
      isShowingSettings || isShowingKeys || hostForm != nil || hostPendingDeletion != nil
      || keySheet != nil || newAgentSheet != nil || portPreviewSheet != nil
      || scene?.isShowingPaneSheet == true
      || scene?.isShowingSubagentSheet == true || scene?.isShowingSettings == true
      || scene?.isShowingPhotoPicker == true || scene?.isShowingFileImporter == true
    guard let offer = connections.pendingHookOffer(isRootPresenting: isRootPresenting) else { return nil }
    return HookSheetRequest(
      hostID: offer.model.host.id,
      hostName: offer.model.host.displayName,
      integration: offer.integration,
      source: .offer
    )
  }

  /// Install Driverr Hooks, from the row's context menu or the host screen.
  private func requestHookInstall(for host: DriverrCore.Host) {
    guard let integration = AgentIntegration.catalog.first else { return }
    hookSheet = HookSheetRequest(
      hostID: host.id, hostName: host.displayName, integration: integration, source: .menu)
  }

  // MARK: - The iPad's split view

  /// Whether nothing of the sidebar covers the detail column's leading edge, read from two
  /// measured insets. Not measured yet counts as not collapsed.
  ///
  /// **Not from a `columnVisibility` binding.** Bound at `.automatic`, the split view
  /// launched with the sidebar hidden on the 13-inch iPad, and the value never read
  /// `.detailOnly` while it was hidden. See `TerminalSceneRoute.isSidebarCollapsed`.
  ///
  /// The detail fills read this and paint, or not, behind the content. They never change
  /// the column's safe area, so the measurement cannot feed back into itself.
  private var isSidebarCollapsed: Bool {
    guard let windowLeadingInset, let detailLeadingInset else { return false }
    return TerminalSceneRoute.isSidebarCollapsed(
      detailLeadingInset: detailLeadingInset, windowLeadingInset: windowLeadingInset)
  }

  /// The host list beside the detail column. Regular width only; `phoneStack` serves compact.
  private var splitView: some View {
    NavigationSplitView {
      hostListScreen
        // The column grows with the text size. At the default size this applies nothing,
        // because the platform's sidebar width differs by device. See `SidebarColumnWidth`.
        .sidebarColumnWidth(SidebarColumnWidth.ideal(scaledBase: scaledSidebarBase))
    } detail: {
      // On regular width the pane scene replaces the host screen in this column, so there is
      // no second level to push and the host list stays beside it.
      //
      // No `NavigationStack` around it. The column is already a navigation container, and a
      // second stack broke the chat's keyboard handling: typing one character dropped the
      // composer and the conversation by about 300 pt
      // (`testTheComposerGrowingKeepsTheEndOfTheAnswerOnScreen`).
      //
      // No environment is injected: the column descends from the root's `.environment` lines.
      Group {
        if terminalRoute == .detailColumn, let request = terminalPresenter.request {
          TerminalScreen(
            scene: request.scene, route: .detailColumn,
            isBehindRootPresentation: hasRootPresentation,
            isSidebarCollapsed: isSidebarCollapsed
          )
        }
        // The host screen for the selected id, or a placeholder below when nothing is chosen.
        else if let model, let selectedHostID,
          let host = model.hosts.first(where: { $0.id == selectedHostID })
        {
          // `.id(host.id)` matters on iPad. The detail column persists, so SwiftUI would reuse
          // this `HostDetailView` for another host and keep the first host's `@State`. A new
          // identity per host fixes that. The connection lives in `ConnectionRegistry`, so
          // switching hosts leaves both connections up.
          HostDetailView(
            host: host,
            hosts: model,
            onEdit: { edited in
              // The detail column cannot present this itself. See `HostDetailView.onEdit`.
              hostForm = HostFormRequest(host: edited)
            },
            onInstallHooks: { requestHookInstall(for: $0) },
            onInstallKey: { keySheet = KeySheetRequest(host: $0) },
            onNewAgent: { requestNewAgent(on: $0) },
            onOpenPortPreview: { portPreviewSheet = PortPreviewRequest(host: $0) },
            offersHooksOnConnect: hostPick.offersHooksOnConnect(for: host.id),
            isSidebarCollapsed: isSidebarCollapsed
          )
          .id(host.id)
        }
        // Two placeholders: "Select a host" is advice nobody can take when the list is empty.
        else if model?.hosts.isEmpty ?? true {
          ContentUnavailableView(
            "No Hosts",
            systemImage: "server.rack",
            description: Text("Add a host to connect over SSH.")
          )
          .accessibilityIdentifier("detail.empty")
        } else {
          ContentUnavailableView(
            "No Host Selected",
            systemImage: "terminal",
            description: Text("Select a host to connect.")
          )
          .accessibilityIdentifier("detail.empty")
        }
      }
      // The column's own leading inset: the sidebar's width while the sidebar is beside it.
      .onGeometryChange(for: Double.self) { Double($0.safeAreaInsets.leading) } action: {
        detailLeadingInset = $0
      }
    }
    // The window's own leading inset, the baseline the detail column's is compared with.
    .onGeometryChange(for: Double.self) { Double($0.safeAreaInsets.leading) } action: {
      windowLeadingInset = $0
    }
    // ⌘, on a zero-size button behind the split view, not on `settings.open`, which is inside
    // a `Menu` and not built until the menu opens. It does not reach the phone's stack; see
    // `phoneStack`. Empty on iPad; see `KeyCommand.settings`.
    .background { settingsShortcut }
  }

  // MARK: - The phone's stack

  /// The host list, the host screen pushed on it, the pane scene pushed on that, and a
  /// sub-agent's chat pushed over the pane.
  ///
  /// No level owns state. Level one derives from `selectedHostID`, level two from
  /// `TerminalPresenter.request`, level three from the scene's pane having a sub-agent open.
  /// `PhoneStackPath` in `DriverrCore` holds the rule, so `swift test` covers it. A push is
  /// not a presentation, so everything here inherits the root's `.environment` values
  /// normally.
  ///
  /// This route binds no ⌘,. Under XCUITest no placement delivers the key behind a
  /// `NavigationStack`, although ⌘N works. `PaneKeyCommandUITests`' class comment lists the
  /// placements tried.
  private var phoneStack: some View {
    NavigationStack(path: phonePath) {
      hostListScreen
        // Every level resolved here, from one typed path. See CLAUDE.md and
        // `PhoneStackPath.Route`: a pane level declared inside the host screen loses the pane
        // on a cross-host pick.
        .navigationDestination(for: PhoneStackPath.Route.self) { route in
          switch route {
          case .host(let id): hostScreen(for: id)
          case .pane: paneScene
          case .subagent: subagentScene
          }
        }
    }
  }

  /// The host screen, level one of the phone's stack. `.id(host.id)` as in the detail column,
  /// so the two routes cannot drift apart.
  @ViewBuilder
  private func hostScreen(for id: DriverrCore.Host.ID) -> some View {
    if let model, let host = model.hosts.first(where: { $0.id == id }) {
      HostDetailView(
        host: host,
        hosts: model,
        onEdit: { edited in
          // Presented at the root. See `HostDetailView.onEdit`.
          hostForm = HostFormRequest(host: edited)
        },
        onInstallHooks: { requestHookInstall(for: $0) },
        onInstallKey: { keySheet = KeySheetRequest(host: $0) },
        onNewAgent: { requestNewAgent(on: $0) },
        onOpenPortPreview: { portPreviewSheet = PortPreviewRequest(host: $0) },
        offersHooksOnConnect: hostPick.offersHooksOnConnect(for: host.id)
      )
      .id(host.id)
    }
  }

  /// The pane scene, level two. It reads the request rather than a host in the path, so a
  /// cross-host pick changes the content of a level that stays pushed.
  @ViewBuilder
  private var paneScene: some View {
    if let request = terminalPresenter.request {
      TerminalScreen(
        scene: request.scene, route: .stack, isBehindRootPresentation: hasRootPresentation
      )
    }
  }

  /// The sub-agent's chat, level three. Like the pane level, it reads the scene rather than
  /// the path, so it carries no link of its own.
  @ViewBuilder
  private var subagentScene: some View {
    if let scene = terminalPresenter.request?.scene, let pane = scene.currentPane,
      let screen = scene.model.paneScreens?.model(for: pane)
    {
      SubagentChatScreen(
        opened: scene.model.transcripts?.existingModel(for: pane.id)?.subagents.top,
        agentName: pane.agent?.name ?? "Agent",
        screen: screen
      )
    }
  }

  /// The pane's transcript model while the scene's pane has a sub-agent open: what the phone's
  /// third level derives from, and what a pop of it closes. Read live from the presenter, never
  /// from captured view state, for the reason on `phonePath`.
  private var paneWithOpenSubagent: PaneTranscriptModel? {
    guard let scene = terminalPresenter.request?.scene, let pane = scene.currentPane,
      let transcript = scene.model.transcripts?.existingModel(for: pane.id),
      transcript.isShowingSubagent
    else { return nil }
    return transcript
  }

  // MARK: - The host list, on both routes

  /// The list, its title and its toolbar: the sidebar on iPad, the stack's root on the phone.
  /// One definition, so a toolbar control cannot reach only one device.
  ///
  /// **The transcript search lives here**, not on the host screen: it covers every connected
  /// host, this is the one screen that lists them all on both devices, and on iPad it is the
  /// sidebar, which stays beside the pane a result opens. It starts on submit. Its results
  /// replace the list until the field is cleared. See `TranscriptSearchModel`.
  @ViewBuilder
  private var hostListScreen: some View {
    Group {
      if transcriptSearch.phase != .idle {
        TranscriptSearchResultsView(
          phase: transcriptSearch.phase, openHitID: openSearchHitID
        ) { openSearchResult($0) }
      } else if let model {
        hostList(model)
      } else {
        ProgressView()
      }
    }
    // "Hosts", not "Driverr": the app's name says nothing the reader does not know.
    .navigationTitle("Hosts")
    .navigationBarTitleDisplayMode(.large)
    .searchable(text: $transcriptQuery, prompt: TranscriptSearchCopy.prompt)
    .onSubmit(of: .search) { submitTranscriptSearch() }
    .onChange(of: transcriptQuery) { _, query in
      if query.isEmpty { transcriptSearch.clear() }
    }
    .toolbar {
      // Two controls. Keys and Settings share an overflow menu, because neither is why the
      // user came here, but Keys has no other way in.
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button {
            isShowingKeys = true
          } label: {
            Label("Keys", systemImage: "key")
          }
          .accessibilityIdentifier("keys.open")

          Button {
            isShowingSettings = true
          } label: {
            Label("Settings", systemImage: "gearshape")
          }
          .accessibilityIdentifier("settings.open")
        } label: {
          // On the label, never the `Menu`: a container's identifier would overwrite the
          // settings and keys identifiers the tests query.
          Label("More", systemImage: "ellipsis.circle")
            .accessibilityIdentifier("hosts.overflow")
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          hostForm = HostFormRequest(host: nil)
        } label: {
          Label("Add Host", systemImage: "plus")
        }
        // ⌘N on the real toolbar button, which is always in the view tree, so key and tap are
        // one action.
        .keyboardShortcut(KeyCommand.addHost.shortcut)
        .accessibilityIdentifier("hosts.add")
      }
    }
  }

  // MARK: - The transcript search

  /// Searches every connected host's agent panes for the field's text.
  private func submitTranscriptSearch() {
    let inputs = TranscriptSearchModel.inputs(from: connections, hosts: model?.hosts ?? [])
    transcriptSearch.submit(
      transcriptQuery, hosts: inputs.hosts, unconnectedHosts: inputs.unconnected)
  }

  /// See `TerminalPresenter.openSearchResult(_:)`.
  private func openSearchResult(_ hit: TranscriptSearchHit) {
    openedSearchHit = hit
    var query: TranscriptSearchQuery?
    if case .done(let searched, _) = transcriptSearch.phase { query = searched }
    terminalPresenter.openSearchResult(hit, query: query)
  }

  /// The result the detail column is showing, which the iPad sidebar marks. `nil` on the phone,
  /// where the results are under the pushed pane, and once the scene shows another pane or
  /// host, so the mark never names a pane that is not open.
  private var openSearchHitID: TranscriptSearchHit.ID? {
    guard sizeClass == .regular, let hit = openedSearchHit,
      let scene = terminalPresenter.request?.scene, scene.host.id == hit.hostID,
      scene.current == .pane(id: hit.paneID)
    else { return nil }
    return hit.id
  }

  // MARK: - Hardware keys

  /// ⌘, opens Driverr's Settings on an iPhone. On an iPad the system keeps the key for its
  /// own Settings item.
  ///
  /// Only while no pane scene is up. `TerminalScreen` binds ⌘, too, and two identical key
  /// commands in one responder chain have no defined winner. The 1 pt frame and near-zero
  /// opacity are needed for the key to reach it; see `TerminalScreen.keyCommands`.
  ///
  /// Attached behind `splitView` only, because the key does not reach the phone's stack
  /// (see `phoneStack`). So it works on an iPhone wide enough for the split view.
  /// `KeyCommand.isSettingsBound` holds the device rule.
  @ViewBuilder
  private var settingsShortcut: some View {
    if KeyCommand.isSettingsBound, terminalRoute == .none {
      Button(KeyCommand.settings.title) { isShowingSettings = true }
        .keyboardShortcut(KeyCommand.settings.shortcut)
        .frame(width: 1, height: 1)
        .opacity(0.01)
        .accessibilityHidden(true)
    }
  }

  // MARK: - Where the pane scene is drawn

  /// The route this window is on. The rule is `TerminalSceneRoute` in `DriverrCore`, tested
  /// by `TerminalSceneRouteTests`.
  private var terminalRoute: TerminalSceneRoute {
    TerminalSceneRoute.route(
      hasRequest: terminalPresenter.request != nil,
      isRegularWidth: sizeClass == .regular
    )
  }

  /// The phone stack's path: the chosen host, the pane scene on top of it, and an open
  /// sub-agent on top of that.
  ///
  /// Derived, never stored. A second copy of `selectedHostID` in a `NavigationPath` would
  /// disagree with it the first time a notification tap wrote one. The rule is
  /// `PhoneStackPath`.
  ///
  /// The setter runs `dismiss()` on a pop (back button, edge swipe, long press), or the host
  /// screen would return with a pane still presented behind it. Do not move this to
  /// `onDisappear`, which would close the scene on a route flip.
  ///
  /// The setter must not guard on the route. `ContentView` is a struct, so the `Binding`'s
  /// closures capture the `self` value from when the stack was built, and a
  /// `terminalRoute == .stack` guard would read `.stack` forever. A path is a source of truth,
  /// not a presentation's echo, so a rotation across the size-class boundary does not write
  /// here (`PaneRouteFlipUITests`).
  private var phonePath: Binding<[PhoneStackPath.Route]> {
    Binding(
      get: {
        PhoneStackPath.path(
          selectedHostID: selectedHostID,
          hasRequest: terminalPresenter.request != nil,
          showsSubagent: paneWithOpenSubagent != nil
        )
      },
      set: { newPath in
        let subagentOwner = paneWithOpenSubagent
        switch PhoneStackPath.effect(
          ofWrite: newPath,
          hadRequest: terminalPresenter.request != nil,
          hadSubagent: subagentOwner != nil
        ) {
        case .none, .deselect:
          break
        case .closeSubagent:
          subagentOwner?.closeAllSubagents()
        case .endScene, .endSceneAndDeselect:
          // Closes the sub-agent too; see `TerminalPresenter.endPresentation`.
          terminalPresenter.dismiss()
        }
        // SwiftUI writes the path only for the user's own push or pop.
        let selection = PhoneStackPath.selection(inWrite: newPath)
        hostPick.userPicked(selection)
        selectedHostID = selection
      }
    )
  }

  /// Removes the host, and the connection nothing on screen could otherwise close.
  private func delete(_ host: DriverrCore.Host) {
    guard let model else { return }
    // Clear the selection with the host. The detail column would show the placeholder
    // anyway, but the sidebar would keep a selection for a row that is gone.
    if selectedHostID == host.id { selectedHostID = nil }
    Task { await model.delete(host) }
    // Remove its Start/Stop override too.
    liveActivityPreferences.forget(host.id)
    // Nothing else could close this host's connection once the row is gone. A separate task,
    // so removing the row does not wait on an SSH teardown.
    Task { await connections.forget(host.id) }
  }

  // MARK: - The host this launch starts on

  /// Where the chosen host is remembered between launches.
  ///
  /// Namespaced, because `UserDefaults.standard` is shared with the other stores.
  /// `BackgroundRefreshRunner` reads it too, so the host the app returns to and the host it
  /// checks in the background are the same.
  static let selectedHostDefaultsKey = "driverr.contentView.selectedHostID"

  /// Which host a launch should start on, given what was stored and what still exists.
  ///
  /// Static and pure so `DriverrTests` can assert it without a window, including a host
  /// deleted since the last launch. `nil` for a missing value, an unparseable one, or a host
  /// that is gone. The caller then drops the stored key silently.
  static func restoredSelection(
    stored: String?,
    hosts: [DriverrCore.Host]
  ) -> DriverrCore.Host.ID? {
    guard let stored, let id = UUID(uuidString: stored) else { return nil }
    return hosts.contains(where: { $0.id == id }) ? id : nil
  }

  /// Hands the driver both halves of the preference value at once.
  private func pushLiveActivityPreferences() {
    let preferences = liveActivityPreferences.preferences
    Task { await environment.blockedPaneActivities.preferencesChanged(preferences) }
    // A Start turns a host back on, and nothing would ask for its card until the next poll.
    connections.pushLiveActivityObservations()
  }

  /// Applies the stored selection, once, if this launch restores at all.
  private func applyRestoredSelection() {
    guard AppEnvironment.isRestoringSelection, selectedHostID == nil else { return }
    let stored = UserDefaults.standard.string(forKey: Self.selectedHostDefaultsKey)
    guard let id = Self.restoredSelection(stored: stored, hosts: model?.hosts ?? []) else {
      if stored != nil {
        UserDefaults.standard.removeObject(forKey: Self.selectedHostDefaultsKey)
      }
      return
    }
    selectedHostID = id
  }

  /// Records the chosen host, or forgets it when there is none.
  private func rememberSelection(_ id: DriverrCore.Host.ID?) {
    guard let id else {
      UserDefaults.standard.removeObject(forKey: Self.selectedHostDefaultsKey)
      return
    }
    UserDefaults.standard.set(id.uuidString, forKey: Self.selectedHostDefaultsKey)
  }

  @ViewBuilder
  private func hostList(_ model: HostListModel) -> some View {
    if model.hosts.isEmpty {
      // The identifier goes on the `Label`: `ContentUnavailableView` would propagate it to
      // every leaf, and `LaunchUITests` finds this state by `app.images["hosts.empty"]`.
      ContentUnavailableView {
        Label("No Hosts", systemImage: "server.rack")
          .accessibilityIdentifier("hosts.empty")
      } description: {
        // What to do first, then what a host needs, so the form holds no surprises.
        Text(
          "Add a machine to reach over SSH. You need its address, a username, and "
            + "either a password or an SSH key."
        )
      } actions: {
        // Prominent, because on a first launch this is the only action. `ProminentButtonLabel`
        // because the prominent style's fixed white label is under 4.5:1 on most bundled
        // themes; `\.themeAccentForeground` clears it on all of them.
        Button {
          hostForm = HostFormRequest(host: nil)
        } label: {
          ProminentButtonLabel("Add Host")
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .accessibilityIdentifier("hosts.emptyAdd")
      }
    } else if sizeClass == .regular {
      // `List(selection:)` makes the chosen host a value, and on iPad highlights the row the
      // detail column belongs to.
      List(selection: sidebarSelection) {
        hostListContent(model)
      }
    } else {
      // The phone keeps a `Host.ID?` selection, not `SidebarSelection?`. With a
      // `SidebarSelection?` selection type, a host row tap built the pushed `HostDetailView`
      // twice (measured; even `.constant(nil)` of that type does it). The second instance
      // found the first one's connect in flight, read it as the user's, and expanded the
      // connection form (`HostConnectUITests.testAnImmediateConnectDoesNotShowTheConnectionForm`).
      List(selection: phoneHostSelection) {
        hostListContent(model)
      }
    }
  }

  /// The host list's rows, the same on both routes; only the selection type differs.
  @ViewBuilder
  private func hostListContent(_ model: HostListModel) -> some View {
    // Without this row, a failed save, load or delete would look like a gesture that did
    // nothing.
    if let message = model.errorMessage {
      Section {
        RowProblemLabel(message, systemImage: "exclamationmark.triangle", font: .body)
          .accessibilityIdentifier("hosts.error")
      }
    }
    Section {
      hostRows(model)
    } footer: {
      // On the footer's `Text`, never the `Section`, whose identifier would rename every
      // row.
      Text(connections.summary(of: model.hosts).text)
        .accessibilityIdentifier("hosts.summary")
    }
  }

  /// The phone's host list selection: the selected host, with no pane in it. A custom
  /// binding, so `hostPick.userPicked` runs only on the user's write. It has no
  /// `sidebarDidSelect` call, because `terminalRoute` is `.detailColumn` only at regular width.
  private var phoneHostSelection: Binding<DriverrCore.Host.ID?> {
    Binding(
      get: { selectedHostID },
      set: { id in
        // A tap, by this binding's design.
        hostPick.userPicked(id)
        selectedHostID = id
      }
    )
  }

  /// What the sidebar highlights: the open pane, a plain shell's host, or the selected
  /// host. Derived, never stored; see `SidebarSelection`.
  private var derivedSidebarSelection: SidebarSelection? {
    let scene = terminalPresenter.request?.scene
    return SidebarSelection.derived(
      selectedHostID: selectedHostID,
      open: scene.map { ($0.host.id, $0.current) }
    )
  }

  /// The sidebar's selection, ending the pane scene on a host tap and opening a pane on a
  /// pane tap.
  ///
  /// A custom binding rather than `$selectedHostID` with `.onChange`, because SwiftUI writes
  /// through a selection binding only for the user's tap. `TerminalPresenter.select` also
  /// moves the selection, for a notification tap or a cross-host pick, and an `.onChange`
  /// would tear down the scene that pick had just presented. The binding also sees a tap on
  /// the already-selected host, which leaves the scene; `.onChange` would not fire for it.
  ///
  /// A pane tap goes through `present(hostID:paneID:)`, never `sidebarDidSelect`, which
  /// closes the open scene. On the scene's own host it switches inside that scene.
  private var sidebarSelection: Binding<SidebarSelection?> {
    Binding(
      get: { derivedSidebarSelection },
      set: { selection in
        switch SidebarSelection.effect(ofWrite: selection, current: derivedSidebarSelection) {
        case .none:
          break
        case .openPane(let hostID, let paneID):
          terminalPresenter.present(hostID: hostID, paneID: paneID)
        case .selectHost(let id):
          // Only while a pane scene is up. With no request `terminalRoute` is `.none`, and
          // there is no scene for `sidebarDidSelect` to end.
          if terminalRoute == .detailColumn {
            terminalPresenter.sidebarDidSelect(hostID: id)
          }
          // A tap, by this binding's design.
          hostPick.userPicked(id)
          selectedHostID = id
        }
      }
    )
  }

  /// What the sidebar must open to show the highlight: the open pane, and where its tree
  /// puts it. The location is part of the value, so a pane opened before its host's tree
  /// arrived is revealed when the tree lands.
  private var sidebarReveal: SidebarReveal? {
    guard case .pane(let hostID, let paneID) = derivedSidebarSelection else { return nil }
    let tree = connections.existingModel(for: hostID)?.session?.tree(keeping: paneID)
    let pane = tree?.pane(id: paneID)
    return SidebarReveal(
      hostID: hostID, paneID: paneID, workspaceID: pane?.workspaceID, tabID: pane?.tabID)
  }

  private func reveal(_ target: SidebarReveal?) {
    guard let target,
      let tree = connections.existingModel(for: target.hostID)?.session?.tree(keeping: target.paneID)
    else { return }
    sidebarDisclosure.reveal(paneID: target.paneID, hostID: target.hostID, tree: tree)
  }

  @ViewBuilder
  private func hostRows(_ model: HostListModel) -> some View {
    ForEach(model.hosts) { host in
      // `NavigationLink(value:)` on both routes, with the route's own value type. On regular
      // width the value is a `SidebarSelection`, which the link writes into the list's
      // selection, and the host's pane tree follows it (`sidebarHost`). On
      // the phone it is the stack's `Route`, and the path setter writes `selectedHostID` from
      // it, so one state drives both devices, through two binding types. A `Button` would
      // lose the disclosure chevron and row treatment on the phone.
      if sizeClass == .regular {
        sidebarHost(host)
      } else {
        hostRowLink(host, value: PhoneStackPath.Route.host(host.id))
      }
    }
  }

  /// A host in the iPad sidebar: its row and, once connected and ready, its pane tree in the
  /// rows after it.
  ///
  /// **Not a `DisclosureGroup`.** As a group's label the host's link lost its highlight, and
  /// a tap on it wrote `nil` into the selection, which emptied the detail column. The row
  /// keeps its link, swipe and menu, and a chevron of its own opens and closes the tree.
  @ViewBuilder
  private func sidebarHost(_ host: DriverrCore.Host) -> some View {
    let tree = sidebarTree(for: host)
    hostRowLink(host, value: SidebarSelection.host(host.id), showsDisclosure: tree != nil)
    if let tree, sidebarDisclosure.isHostExpanded(host.id) {
      paneTree(host, tree: tree)
    }
  }

  /// The tree the sidebar shows under `host`, or `nil` for a host with nothing to show.
  ///
  /// The host screen's condition (`HostDetailView`): connected, and herdr, a core or tmux
  /// ready. The host with the open pane keeps that pane's group, as the switcher does, so
  /// the highlight has a row. Every other host shows `tree`, which leaves out a machine
  /// another connected host shows.
  private func sidebarTree(for host: DriverrCore.Host) -> SessionTree? {
    guard let model = connections.existingModel(for: host.id), case .connected = model.phase,
      model.herdrAvailability?.isReady == true, let session = model.session
    else { return nil }
    let scene = terminalPresenter.request?.scene
    var openPaneID: String?
    if let scene, scene.host.id == host.id, case .pane(let id) = scene.current { openPaneID = id }
    let tree = session.tree(keeping: openPaneID)
    return tree.isEmpty ? nil : tree
  }

  private func paneTree(_ host: DriverrCore.Host, tree: SessionTree) -> some View {
    let model = connections.existingModel(for: host.id)
    return SidebarPaneTree(
      hostID: host.id,
      tree: tree,
      disclosure: $sidebarDisclosure,
      // The host is a plain row, so the outline starts one level in by hand.
      indent: SidebarPaneTree.hostIndent,
      // `existingModel` only: a row must not fetch a transcript. See `SessionTreeView`.
      stop: { pane in model?.transcripts?.existingModel(for: pane.id)?.transcript?.agentStop },
      gitStatus: { pane in model?.gitStates?.status(for: pane) },
      session: model?.session
    )
    // Workspaces start from the first tree's default, once per host.
    .onChange(of: tree.workspaces.map(\.id), initial: true) {
      sidebarDisclosure.seed(hostID: host.id, tree: tree)
    }
  }

  /// One row, as a link carrying whichever value this route's path takes.
  @ViewBuilder
  private func hostRowLink<Value: Hashable>(
    _ host: DriverrCore.Host,
    value: Value,
    showsDisclosure: Bool = false
  ) -> some View {
    NavigationLink(value: value) {
      hostRow(host, showsDisclosure: showsDisclosure)
    }
    .accessibilityIdentifier("hosts.row")
    .swipeActions {
      // UIKit draws a swipe pill's label white whatever the fill, so both pills take a fixed
      // colour, not the theme accent. See `SwipeActionTint`.
      Button("Delete", role: .destructive) { hostPendingDeletion = host }
        .accessibilityIdentifier("hosts.delete")
        .tint(SwipeActionTint.destructive.swiftUIColor)

      Button("Edit") {
        hostForm = HostFormRequest(host: host)
      }
      .accessibilityIdentifier("hosts.edit")
      .tint(SwipeActionTint.neutral.swiftUIColor)
    }
    // The same actions from a long press, for users who do not know the swipe. Delete goes
    // through the same confirmation.
    .contextMenu {
      Button {
        hostForm = HostFormRequest(host: host)
      } label: {
        Label("Edit", systemImage: "pencil")
      }
      .accessibilityIdentifier("hosts.menuEdit")

      // Available at any time, including after a declined offer.
      Button {
        requestHookInstall(for: host)
      } label: {
        Label("Install Driverr Hooks", systemImage: "puzzlepiece.extension")
      }
      .accessibilityIdentifier("hosts.menuInstallHooks")

      Button(role: .destructive) {
        hostPendingDeletion = host
      } label: {
        Label("Delete", systemImage: "trash")
      }
      .accessibilityIdentifier("hosts.menuDelete")
    }
  }

  /// One host's row. The label is `HostRowLabel`; this supplies the live state.
  @ViewBuilder
  private func hostRow(_ host: DriverrCore.Host, showsDisclosure: Bool) -> some View {
    let status = connections.status(for: host)
    HostRowLabel(
      name: host.displayName,
      status: status,
      lonePane: lonePane(host, status: status)
    ) {
      // Draws nothing. Keeps the count above live. See `SessionPollHold`.
      if let session = connections.existingModel(for: host.id)?.session {
        SessionPollHold(session: session)
      }
      if showsDisclosure {
        hostDisclosure(host)
      }
    }
  }

  /// The one blocked pane the row's badge opens, or `nil` when there is no badge or it counts
  /// several (`SessionTree.loneBlockedPane`).
  private func lonePane(_ host: DriverrCore.Host, status: HostStatus) -> HostRowLonePane? {
    // Read through the optional: the registry may forget the host between reading the status
    // and this line.
    guard status.badge != nil,
      let pane = connections.existingModel(for: host.id)?.session?.tree.loneBlockedPane
    else { return nil }
    return .init(title: pane.title) {
      // Through `open`, the entry point notification taps use. The host is connected, so
      // `open` presents at once. `open`, not `reply`: the badge says something is waiting,
      // not that you are answering.
      Task { await terminalPresenter.open(hostID: host.id, paneID: pane.id) }
    }
  }

  /// The iPad sidebar's chevron for a host's pane tree, drawn as a `DisclosureGroup`'s is.
  ///
  /// A borderless button, so the row's link does not take the tap.
  private func hostDisclosure(_ host: DriverrCore.Host) -> some View {
    let isExpanded = sidebarDisclosure.isHostExpanded(host.id)
    return Button {
      withAnimation {
        sidebarDisclosure.setHost(host.id, expanded: !isExpanded)
      }
    } label: {
      Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
        // The width of the tree's own disclosure chevrons, measured on Driverr iPad: about
        // 11.5 pt at the default size. It scales with them.
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Color.primary)
        // At least 20 pt of layout, trailing, so the glyph's right edge and centre line up
        // with the tree's own chevrons. Not a fixed width: at the accessibility sizes the
        // glyph outgrows it.
        .frame(minWidth: 20, minHeight: 20, alignment: .trailing)
    }
    // The hit area is the layout plus 12 pt a side, so at least 44 pt, without growing the
    // row. `contentShape` between the paddings, as on the blocked badge.
    .padding(12)
    .contentShape(Rectangle())
    .padding(-12)
    .padding(.trailing, -disclosureOverhang)
    .buttonStyle(.borderless)
    .accessibilityLabel(isExpanded ? "Hide panes" : "Show panes")
    .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    .accessibilityIdentifier("sidebar.host.disclosure")
  }
}

extension View {
  /// Asks the split view for a sidebar this wide, or asks for nothing.
  ///
  /// `nil` applies no modifier, because any modifier replaces the platform's per-device width
  /// even when asking for the same value. See `SidebarColumnWidth`. The floor stays at the
  /// platform's 320, and the ceiling is the rule's.
  @ViewBuilder
  func sidebarColumnWidth(_ ideal: Double?) -> some View {
    if let ideal {
      navigationSplitViewColumnWidth(
        min: CGFloat(SidebarColumnWidth.base),
        ideal: CGFloat(ideal),
        max: CGFloat(SidebarColumnWidth.maximum)
      )
    } else {
      self
    }
  }
}

/// Keeps one connected host's session polling while its row is on screen, so the badge count
/// and, on iPad, the sidebar's pane tree stay live. The host row and each sidebar workspace row
/// hold one. `SessionModel` counts its holders, so several screens can hold it.
///
/// A view of its own, not `.task`/`.onDisappear` on the row, so retain and release always
/// balance. `stopLiveUpdates` clamps at zero, so an unmatched release would silently drop
/// another screen's hold. The cost is the host screen's own poll, only for hosts already
/// connected.
struct SessionPollHold: View {
  let session: SessionModel

  var body: some View {
    Color.clear
      .frame(width: 0, height: 0)
      .accessibilityHidden(true)
      .task { session.startLiveUpdates() }
      .onDisappear { session.stopLiveUpdates() }
  }
}

/// The one background-task assertion Driverr takes.
///
/// Without it, the poll stops within a few seconds of leaving the app. `beginBackgroundTask`
/// grants about 27 seconds, and polling stops at expiry rather than failing. It is not a
/// background mode and needs no `UIBackgroundModes` key.
///
/// It covers the seconds after the phone goes in a pocket, on an open connection. The
/// `BGAppRefreshTask` in `BackgroundRefresh.swift` covers the time after that.
///
/// A class, because the expiration handler must end its own assertion, and a closure
/// capturing a `View` struct to reach its `@State` would act on a stale copy.
@MainActor
final class BackgroundAssertion {
  private var identifier: UIBackgroundTaskIdentifier = .invalid

  /// Takes one, unless one is already held. `scenePhase` can report a phase twice, and a
  /// second assertion would leak.
  func begin() {
    guard identifier == .invalid else { return }
    identifier = UIApplication.shared.beginBackgroundTask(withName: "driverr.blocked-panes") {
      [weak self] in
      // The documented contract: an assertion the system has to revoke terminates the app.
      self?.end()
    }
  }

  /// Hands it back, on the way to `.active` or on expiry.
  func end() {
    guard identifier != .invalid else { return }
    UIApplication.shared.endBackgroundTask(identifier)
    identifier = .invalid
  }
}

/// The open pane and where its host's tree puts it. See `ContentView.sidebarReveal`.
private struct SidebarReveal: Hashable {
  let hostID: DriverrCore.Host.ID
  let paneID: String
  let workspaceID: String?
  let tabID: String?
}
