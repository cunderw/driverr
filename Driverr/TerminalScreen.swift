import DriverrCore
import DriverrHerdr
import DriverrSSH
import DriverrTerm
import SwiftUI
import UIKit

/// One host's terminal scene, on screen.
///
/// The screen owns the presentation. `TerminalSceneModel` owns which pane is shown and the
/// warm ones around it, because a rotation or Split View reflow rebuilds this view while
/// several sessions stay alive.
struct TerminalScreen: View {
  @Environment(\.colorScheme) private var colorScheme
  /// Whether the scene is short: a landscape phone, and nothing else this app runs on.
  ///
  /// From the size class, not a width-height comparison, because a `GeometryReader` here
  /// would rebuild the terminal on every keyboard frame. Compact vertical is exactly "phone
  /// turned sideways". See `isComposerCollapsed`.
  @Environment(\.verticalSizeClass) private var verticalSizeClass
  @Environment(\.terminalPresenter) private var presenter
  @Environment(\.settingsModel) private var settingsModel
  /// For the pane menu's Start/Stop Live Activity. Read here, because `PaneActionsMenu`
  /// has no host.
  @Environment(\.liveActivityPreferences) private var liveActivityPreferences
  /// The composer's saved prompts, one list for the whole app.
  @Environment(\.savedPrompts) private var savedPrompts
  /// For the pane menu's Continue in Background. Read here for the same reason.
  @Environment(\.backgroundWatch) private var backgroundWatch

  let scene: TerminalSceneModel
  /// Which route this screen is drawn on: the phone's stack or the detail column.
  ///
  /// **Passed in, not derived from this view's `horizontalSizeClass`.** A
  /// `NavigationSplitView` gives its columns their own traits, so only `ContentView`, at the
  /// root, can answer for the window. Same reason as `PaneSheetView.isRegularWidth`.
  let route: TerminalSceneRoute

  /// Whether `ContentView` has a sheet or alert up at its root, over this scene. Passed in,
  /// because only the root holds those flags. See `PaneKeyActions.isBehindRootPresentation`.
  var isBehindRootPresentation = false

  /// Whether nothing of the sidebar covers the detail column's leading edge. `ContentView`
  /// measures it from two safe-area insets (see `ContentView.isSidebarCollapsed`). Decides
  /// whether the full-bleed fills paint the leading safe area; see
  /// `TerminalSceneRoute.fillsLeadingSafeArea(isSidebarCollapsed:)`.
  var isSidebarCollapsed = false

  private var host: DriverrCore.Host { scene.host }
  private var model: ConnectionModel { scene.model }

  /// The forced notice's own closed flag. `AppEnvironment.isForcingHardwareKeyboardNotice`
  /// bypasses `KeyboardNoticeModel`, so without this the close button could not be tested.
  @State private var isHardwareNoticeDismissed = false
  @FocusState private var isReconnectFieldFocused: Bool
  /// Where the terminal region ends, in window coordinates. The other half of the keyboard
  /// obstruction is where the accessory row starts, which only the terminal can see.
  @State private var terminalRegionBottom: Double = 0
  /// Where `paneSurfaces` ends, in window coordinates.
  ///
  /// A diagnostic, not a layout input. `debug.keyboardMetrics` and
  /// `PaneSwitchUITests.testLandscapeKeepsTheComposerAndTheSurfaceToggleReachable` read it, and
  /// that test catches a re-ordered modifier chain.
  ///
  /// Read from the surfaces' own frame, below its floor and clip, where the composer bar is
  /// attached. The content would read taller than the slot in a landscape phone with the
  /// keyboard up.
  @State private var surfacesBottom: Double = 0
  /// Where `paneSurfaces` starts. A block centred in a slot it does not fit overhangs both
  /// edges, so the top says by how much. Read in the same `onGeometryChange` as the bottom,
  /// because two probes can report from different layout passes.
  @State private var surfacesTop: Double = 0
  /// The surfaces' safe-area insets. The top is the status bar and the navigation bar when no
  /// banner stands above the surfaces, 0 when one does. The bottom is the home indicator with
  /// the keyboard down, and the keyboard's overlap with it up. The slot's clip opens by these
  /// so a conversation can pass under the bar and run to the screen's bottom edge; see
  /// `slotClip`. A layout input to the clip only, which is a render mask and cannot move the
  /// frame it is read from.
  @State private var surfacesInsets = EdgeInsets()
  /// Whether the chat is drawing a conversation, the one surface that reaches outside the slot.
  /// Reported by `PaneChatView.onDrawsConversation`. See `slotClip`.
  @State private var chatDrawsConversation = false
  /// The region the whole pane stack is laid out in: the safe area below the navigation
  /// bar. Nothing inside the stack moves it, so the surfaces' maximum height is safe to
  /// derive from it, and it is the baseline for spotting an overflow.
  @State private var regionTop: Double = 0
  @State private var regionBottom: Double = 0
  /// Where the chat surface is laid out, when there is one. The terminals take whatever
  /// they are offered; the chat's chrome can report more than the slot. A diagnostic, left
  /// stale on the terminal side to save a write per switch.
  @State private var chatTop: Double = 0
  @State private var chatBottom: Double = 0
  /// Where the chat surface's own frame starts horizontally. Tells a sideways content
  /// offset (the scroll view's fault) from a misplaced frame. See `ChatScrollProbe`.
  @State private var chatMinX: Double = 0
  /// The conversation's scroll geometry, reported by `PaneChatView` only on a launch with
  /// `-uiTestingKeyboardMetrics`. See `ChatScrollProbe`.
  @State private var chatScroll = ChatScrollProbe()
  /// Where the reader's place is and who put it there, under the same flag. See
  /// `ChatPlaceProbe`.
  @State private var chatPlace = ChatPlaceProbe()
  /// Where the terminals block starts, in window coordinates.
  @State private var terminalRegionTop: Double = 0
  /// The composer bar's own frame, as a diagnostic only.
  ///
  /// Nothing lays out from it: `safeAreaBar` insets the chat in one layout pass, where a
  /// published height was a frame late. It feeds the `keyboardTop` against
  /// `composerBottom` readout, and is measured only with `-uiTestingKeyboardMetrics`, so a
  /// shipping build never measures the bar.
  @State private var composerFrame: CGRect = .zero
  /// The top of the software keyboard in window coordinates, or `nil` when there is none.
  ///
  /// From the keyboard notification, not a view. With the keyboard up its end frame still
  /// sits below the composer by the bottom safe-area inset.
  @State private var keyboardTop: Double?
  /// Whether the composer has the keyboard, so the chat can return to the newest turn when
  /// the viewport shrinks. Held here because the composer and the chat are siblings.
  @State private var isComposerFocused = false
  /// Whether the app is in front, so the mode button's screen read waits for it.
  @Environment(\.scenePhase) private var scenePhase

  /// The chat image being viewed full size, or `nil`.
  ///
  /// Here, not in `PaneChatView`: the composer is a `safeAreaBar` attached around the chat
  /// in `paneSurfaces`, so a viewer drawn inside the chat would sit under the reply field.
  /// It is drawn at the end of this screen's chain instead.
  @State private var viewingImage: TranscriptImage?
  /// What is typed into the inline reconnect prompt. On the screen, not the scene, so a
  /// password does not outlive the bar.
  @State private var reconnectPassword = ""
  /// The sub-agents button's clock: an active sub-agent can stop being active with nothing
  /// else changing, so while the button is up its count and presence are re-read on the
  /// sheet's tick. A `TimelineView` cannot decide whether a `ToolbarItem` exists.
  @State private var subagentTick = Date.now

  var body: some View {
    content
      // Set but not drawn. The title still names the scene to VoiceOver, the back button's
      // long-press menu and the multitasking switcher; the bar shows only floating glass
      // buttons, with no title, no subtitle and no background band. The host is named by the
      // pane switcher's sections and the back menu (CLAUDE.md).
      .navigationTitle(scene.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar(removing: .title)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          // A named back control in the detail column, where the column swapped its content
          // and the way back is the host screen.
          //
          // **Nothing on the phone's stack.** A custom leading item disables the edge-swipe
          // pop (CLAUDE.md). `leavePaneScene` finds the system back button by position.
          //
          // While a sub-agent is open in place, the way back is to the pane's own chat, named
          // by the pane. The phone pushes the sub-agent instead and its system back button does
          // this. Its own identifier, so `leavePaneScene` still finds `terminal.back` to leave.
          if route == .detailColumn, let chatModel, isShowingSubagentInPlace {
            Button {
              chatModel.closeSubagent()
            } label: {
              // An `HStack`, for the reason below.
              HStack(spacing: 4) {
                Image(systemName: "chevron.backward")
                // One line, cut at the tail, and capped: the bar lays items out at their ideal
                // width, so an uncapped long pane title pushed the Panes button off the bar.
                Text(scene.title)
                  .lineLimit(1)
                  .truncationMode(.tail)
                  .frame(maxWidth: 260, alignment: .leading)
              }
            }
            // Styled exactly as `terminal.back`: the same control, one level down.
            .tint(Color.primary)
            .accessibilityLabel("Back to \(scene.title)")
            .accessibilityIdentifier("pane.subagent.back")
          } else if route == .detailColumn {
            Button {
              presenter.dismiss()
            } label: {
              // **An `HStack`, not a `Label`.** A navigation bar draws a `Label` icon-only even
              // with `.titleAndIcon`, which hides the host's name. The accessibility tree
              // keeps the name either way, so only a capture shows this.
              HStack(spacing: 4) {
                Image(systemName: "chevron.backward")
                Text(host.displayName)
              }
            }
            // Label-coloured: a text control on the toolbar glass (CLAUDE.md, Style).
            .tint(Color.primary)
            // Spoken as a destination, not a bare host name.
            .accessibilityLabel("Back to \(host.displayName)")
            .accessibilityIdentifier("terminal.back")
          }
        }
        // The chat or terminal switch, in a capsule ahead of Panes and ⋯. Only on a pane
        // with two surfaces, so the spacer goes with it and a shell pane gets no gap.
        //
        // The sub-agents button shares the toggle's capsule, because both are about this pane's
        // chat. It is first, so the toggle does not move when it comes and goes.
        if showsSurfaceToggle {
          if let subagentRows = shownSubagentRows {
            ToolbarItem(placement: .primaryAction) { subagentsButton(subagentRows) }
          }
          ToolbarItem(placement: .primaryAction) { surfaceToggle }
          ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        // Absent on a host with no panes, per `PaneStripModel.showsSwitcher`. Otherwise a
        // plain shell grows a button whose sheet holds only the terminal already on screen.
        //
        // **Do not add `|| isLinkDown`.** It would hide the brief empty tree after a
        // reconnect, but it cannot tell that from a host with no herdr session, and would
        // show the button there for the whole outage. `Self.showsPanesButton(strip:)` names
        // the rule so `TerminalScreenPanesButtonTests` can call it; no UI test drops the link.
        if Self.showsPanesButton(strip: scene.strip) {
          ToolbarItem(placement: .primaryAction) {
            Button {
              scene.showPaneSheet()
            } label: {
              // The count of waiting panes, so the reason to open this shows without opening
              // it. See `PanesButtonLabel`.
              PanesButtonLabel(count: scene.strip.blockedElsewhereCount)
            }
            .accessibilityLabel("Panes")
            .accessibilityValue(
              scene.strip.blockedElsewhereCount > 0
                ? Text(scene.strip.blockedElsewhereCount, format: .number) : Text(""))
            // The label stops growing at `.accessibility1`, so a long press shows it large,
            // count included, because the drawn count is what the reader could not see.
            .accessibilityShowsLargeContentViewer {
              let count = scene.strip.blockedElsewhereCount
              Label(
                count > 0 ? "Panes, \(count) waiting" : "Panes",
                systemImage: "square.grid.2x2")
            }
            // Dimmed and inert while the link is down. Opening the sheet would start
            // `pane read` polls against an absent host.
            .opacity(isLinkDown ? 0.45 : 1)
            .disabled(isLinkDown)
            .animation(.default, value: isLinkDown)
            // Label-coloured, like every glyph on this bar (CLAUDE.md, Style). On the
            // `Button`, not the label, so the count keeps its own red.
            .tint(Color.primary)
            .accessibilityIdentifier("terminal.panes")
          }
        }
        ToolbarItem(placement: .primaryAction) {
          // Label-coloured, as above. `PaneActionsMenu` does not tint itself.
          PaneActionsMenu(
            model: scene.actions,
            liveActivity: settingsModel.settings.liveActivities
              ? LiveActivityMenuItem(
                isStarted: liveActivityPreferences.isStarted(for: host.id),
                toggle: {
                  liveActivityPreferences.setStarted(
                    !liveActivityPreferences.isStarted(for: host.id), for: host.id)
                })
              : nil,
            // Only while connected and no other host holds the run.
            // `BackgroundWatch.isInMenu` owns the rule. The menu hides the item where the host
            // screen dims it, because a `Menu` has nowhere to show the reason.
            //
            // The subject is the pane's title here, because iOS's card names it and the tap
            // came from that pane.
            backgroundWatch: BackgroundWatch.isInMenu(
              isConnected: model.phase == .connected,
              isRunningForAnotherHost: backgroundWatch.isRunningForAnotherHost(than: host.id))
              ? BackgroundWatchMenuItem(
                isRunning: backgroundWatch.isRunning(for: host.id),
                toggle: {
                  backgroundWatch.toggle(
                    host: host,
                    subject: scene.actions?.pane.title ?? host.displayName,
                    session: model)
                })
              : nil,
            onSettings: { scene.showSettings() })
          .tint(Color.primary)
        }
      }
      // No sheets are attached here. `TerminalSceneSheets` attaches them at `ContentView`'s
      // root for both routes, because the detail column must not present.
      //
      // Every tree change gives the scene a chance to adopt a split's new pane; see
      // `TerminalSceneModel.newPane()`.
      .onChange(of: model.session?.reportedTree ?? .empty) { _, _ in
        scene.treeChanged()
      }
      // A pane never switched by hand follows the setting, so what it holds on the host
      // follows too. `firstSurface` reads the same value at every open.
      .onChange(of: settingsModel.settings.panesOpenOn) { _, _ in
        scene.firstSurfaceChanged()
      }
      // Only `start()`, which needs no balancing half: a second call from a rebuilt view
      // returns early. The retain/release pairs live in `TerminalPresenter.beginPresentation`.
      .task { scene.start() }
      // Only while the button is up: time can end an active sub-agent but never start one,
      // so a hidden button comes back only through a new list or page, which redraws anyway.
      .task(id: shownSubagentRows != nil) {
        guard shownSubagentRows != nil else { return }
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(Self.subagentTickInterval))
          subagentTick = .now
        }
      }
      // The keyboard's end frame, since nothing in the view tree can see it.
      // `willChangeFrame` carries the end frame, so it lands in the same layout pass the
      // keyboard animates into.
      .onReceive(
        NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
      ) { note in
        guard
          let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        else { return }
        // A keyboard on its way out reports a frame at or below the screen's bottom, which
        // must not count as a position.
        //
        // The screen comes from the window scene, not the deprecated `UIScreen.main`. The
        // notification's frame is in that scene's coordinates.
        let screenBottom =
          (note.object as? UIScreen)?.bounds.maxY
          ?? UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen.bounds.maxY }
            .first
          ?? .greatestFiniteMagnitude
        keyboardTop = frame.minY >= screenBottom ? nil : Double(frame.minY)
      }
      .onReceive(
        NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)
      ) { _ in
        keyboardTop = nil
      }
      .overlay(alignment: .topLeading) { keyboardMetricsReadout }
      // Hardware key commands, behind the content because nothing here is seen or touched.
      .background { keyCommands }
      // The rest, in the Pane menu. See `PaneCommands`.
      .focusedSceneValue(\.paneKeyActions, paneKeyActions)
  }

  private var settings: TerminalSettings { settingsModel.settings }

  /// The surfaces' clip, opened past the slot only for the conversation.
  ///
  /// The conversation reaches under the navigation bar and the home indicator
  /// (`PaneChatView`), and a clip at the slot would cut it flat at the bar's bottom edge and a
  /// home indicator's height above the screen's edge. So the clip opens upward by the top
  /// safe-area inset, which is 0 whenever a banner stands above, so the banners stay covered,
  /// and downward by the home indicator.
  ///
  /// - **Only for a drawn conversation.** `PaneScreenView`, the notices and the file picker
  ///   are SwiftUI scroll views, which draw into the safe area on their own; opened for them,
  ///   a character grid would scroll under the glass. They keep the slot's clip.
  /// - **Never by the keyboard.** With the keyboard up, the bottom inset is the keyboard's
  ///   overlap, and the clip stays at the slot's bottom. The keyboard covers that strip anyway.
  /// - The terminals cannot paint there: they are not current while the chat shows, so they
  ///   are drawn at zero opacity, and they never ignore the safe area.
  private var slotClip: SlotClip {
    guard isShowingChat, chatDrawsConversation else { return SlotClip() }
    return SlotClip(
      topOutset: surfacesInsets.top,
      bottomOutset: keyboardTop == nil ? surfacesInsets.bottom : 0)
  }

  @ViewBuilder
  private var content: some View {
    ZStack(alignment: .bottom) {
      // **Chrome order.** There is no permanent band: the chat or terminal switch is a
      // toolbar button (`surfaceToggle`). Widest subject first: the connection (while the
      // link is down nothing about a pane is true), then the per-pane banners, then the
      // keyboard notice, which is about the terminal's input and sits next to it.
      VStack(spacing: 0) {
        connectionBar
        closedPaneBanner
        // Inline, not an alert: the detail column must not present (CLAUDE.md). See
        // `PanePromptBar`.
        if let actions = scene.actions { PanePromptBar(model: actions) }
        scenePromptBar
        hardwareKeyboardNotice
        // The composer is a `safeAreaBar` on the chat layer inside `paneSurfaces`; see there.
        //
        // **Not `.ignoresSafeArea()` on the bar or a stack child.** That aligns `.bottom`
        // against the screen's edge, and the card sat the home indicator's height under the
        // keys. A bar in the safe area rises with the keyboard.
        paneSurfaces
          // A floor the chrome cannot push through. The surfaces are the one flexible child,
          // so they absorb every banner. In landscape with the keyboard up, enough bands would
          // squeeze them to zero height, which nothing recovers. With a floor the chrome
          // overflows instead, which dismissing the keyboard recovers.
          //
          // A `.frame(minHeight:)` does not compress a child that will not fit: it centres it
          // and lets it hang off both ends. The surfaces plus the composer overhung upward over
          // the segment band that used to sit above them, and the way back to the terminal
          // was not drawn.
          //
          // **Do not fix that with `alignment: .top`. It hangs the app.** The block then no
          // longer fills its slot, the terminal's measure-and-pad loop stops converging, and
          // the app never reports idle (`PaneSwitchUITests.testDoneStillDismissesAfterSwitchingPanes`
          // times out). `.zIndex` does not help, because it is layout, not paint order.
          //
          // The fix is that nothing needs squeezing. In the one posture with no room (landscape
          // phone, keyboard up) the composer collapses to one row (`isComposerCollapsed`) and
          // the floor gives way with it (`surfaceFloor`), so the conversation gets its height.
          // Portrait always fits.
          .frame(minHeight: surfaceFloor)
          // **Everything below this frame is attached to the slot; everything above it to the
          // surfaces' own content.** The frame is the region the surfaces were given, and
          // `.clipped()` below hides the overhang.
          //
          // Two rules follow, and a violation compiles and passes every frame assertion:
          //
          // - Keep this probe below the frame. Above it, it reads the overflowing content,
          //   not the slot.
          // - Do not attach the composer to this chain. A `safeAreaBar` insets every child
          //   of what it is attached to, which here would include the terminals, and
          //   `DriverrTerminalView.sizeChanged` would resize the remote pane by the composer's
          //   height. The bar is on the chat layer in `paneSurfaces`, with a frame of its own
          //   pinning it to the slot.
          //
          // Only `PaneSwitchUITests.testLandscapeKeepsTheComposerAndTheSurfaceToggleReachable`
          // catches a re-order, by reading these probes on the device (including its
          // `terminalBottom` check). `PaneSurfaceLayoutTests` models the shapes on a fixture and
          // does not guard this chain.
          //
          // The probe is a diagnostic, not a layout input, and is attached only when
          // `isReportingKeyboardMetrics`; see `SurfaceGeometryProbe`. A probe on the composer
          // feeding the composer's own layout would be a feedback loop.
          .modifier(
            SurfaceGeometryProbe(
              report: Self.isReportingKeyboardMetrics
                ? { surfacesTop = Double($0.minY); surfacesBottom = Double($0.maxY) }
                : nil
            )
          )

          .onGeometryChange(for: EdgeInsets.self, of: { $0.safeAreaInsets }) {
            surfacesInsets = $0
          }
          // **A clip over the whole slot.** Content that does not fit is centred and would
          // paint over the banners above it. In portrait nothing overflows and this does
          // nothing.
          //
          // It must stay at the slot's bottom, below where the composer bar attaches. A clip
          // above the bar would cut the conversation at the card's top edge, leaving the glass
          // nothing to blur. `ChatGlassLayoutTests` cannot see that, because a clip on an
          // ancestor is a render mask, not a frame change; only a capture shows it.
          //
          // Opened past the slot's ends while a conversation is drawn; see `slotClip`.
          .clipShape(slotClip)
          // The last frame stays, dimmed, while the link is down. A blank surface would read as
          // the pane being gone.
          .opacity(isLinkDown ? 0.45 : 1)
          .animation(.default, value: isLinkDown)
      }
      // The slot everything above is laid out in. Bounded by its parent, so it is the
      // baseline `keyboardMetricsReadout` judges every overflow against.
      .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
        regionTop = Double($0.minY)
        regionBottom = Double($0.maxY)
      }
      statusBanner
    }

    // A full-bleed fill, so a landscape phone's side safe areas paint in the terminal's
    // colour.
    //
    // **A `.background`, not a `ZStack` child.** A child with `.ignoresSafeArea()` expands
    // the stack, and `alignment: .bottom` then aligns to the screen's edge, putting the
    // composer behind the keyboard's accessory row.
    //
    // The chat side is painted `ChatColumn.ground` (a fixed #151515 in dark), not the terminal
    // theme, because the chat's translucent chrome blends with what is behind it.
    //
    // **Not the leading edge in the detail column while the sidebar shows.** There the
    // leading safe area is the sidebar's width, and the glass sidebar is translucent over
    // whatever this paints under it, so a full-bleed fill changed the sidebar's colour on
    // entering a pane. With the sidebar collapsed the leading edge is painted again.
    .background {
      (isShowingChat
        ? ChatColumn.ground
        : settings.theme.surfaceColor(for: colorScheme == .dark ? .dark : .light))
        .ignoresSafeArea(edges: route.fillEdges(isSidebarCollapsed: isSidebarCollapsed))
    }
    // The full-size image, last in the chain so it covers the composer too.
    //
    // An overlay, not a sheet; see `TranscriptImageViewer`. It leaves the navigation bar
    // visible, because hiding the bar would move the region under the viewer.
    .overlay {
      if let viewingImage {
        TranscriptImageViewer(
          image: viewingImage,
          backdropEdges: route.fillEdges(isSidebarCollapsed: isSidebarCollapsed)
        ) { self.viewingImage = nil }
      }
    }
    // An image belongs to its pane and surface, and `@State` survives both changes.
    .onChange(of: scene.currentPane?.id) { previous, _ in
      viewingImage = nil
      // A sub-agent opened in the pane being left closes with it. The chat view now holds
      // the next pane's model and cannot reach this one.
      if let previous { model.transcripts?.existingModel(for: previous)?.closeAllSubagents() }
    }
    .onChange(of: isShowingChat) { viewingImage = nil }
    // A Shift-Tab typed on the terminal side changes Claude Code's mode without the chat
    // seeing it, so the chat's next appearance reads the screen again.
    .onChange(of: TerminalShownKey(pane: scene.currentPane?.id, isTerminal: !isShowingChat),
      initial: true
    ) { _, key in
      guard key.isTerminal, let pane = key.pane else { return }
      model.paneScreens?.existingModel(for: pane)?.terminalShown()
    }
    // Leaving the scene closes a sub-agent too, in `TerminalPresenter.endPresentation`, not in
    // an `onDisappear` here: the phone's push of the sub-agent fires it.
  }

  // MARK: - Chat or terminal

  /// Whether this pane gets the chat or terminal toggle: if and only if it has an agent,
  /// even with an unreadable transcript. A shell pane opens straight into the terminal.
  ///
  /// The rule and the selection live on the scene, because the surface decides whether the
  /// pane holds the attach token or an observer.
  private var showsSurfaceToggle: Bool { scene.showsSurfaceToggle }

  private var surface: PaneSurface { scene.surface }

  /// Whether the chat is on screen. Needs both models as well as the selection, so a
  /// cleared cache falls back to the terminal, and `Show the screen` always has a screen
  /// model behind it.
  private var isShowingChat: Bool {
    surface == .chat && chatModel != nil && screenModel != nil
  }

  /// This pane's conversation, from the connection's cache. See `PaneTranscriptCache` for
  /// why reading it from a body is safe.
  private var chatModel: PaneTranscriptModel? {
    guard let pane = scene.currentPane, pane.agent != nil else { return nil }
    return model.transcripts?.model(for: pane)
  }

  /// This pane's composer, from the connection's cache, so a failed reply survives the
  /// bar being rebuilt by a switch to Terminal and back.
  private var composerModel: PaneComposerModel? {
    guard let pane = scene.currentPane, pane.agent != nil else { return nil }
    return model.composers?.model(for: pane)
  }

  /// Whether the composer may send typed text, from the pane's agent and the screen the chat
  /// read for a question, whatever the chat has loaded. See
  /// `PaneComposerHold.reason(agent:screen:)`.
  ///
  /// An open picker stays held while a restarted watch has no settled read, so the hold lifts
  /// only on a settled read, answered or refused. A refused read also releases it, the chosen
  /// trade against a hold that sticks for ever on a pane whose reads keep failing. See
  /// `PaneComposerHold.reason(agent:screen:awaitingRead:previous:)`.
  private var composerHold: PaneComposerHold? {
    PaneComposerHold.reason(
      agent: scene.currentPane?.agent, screen: screenForQuestion,
      awaitingRead: watchesScreenForQuestion && screenModel?.hasReadForQuestion != true,
      previous: composerModel?.hold)
  }

  /// Whether the chat reads the pane's screen for a question, by `PaneChatView`'s rule, so the
  /// hold and the focus gate read the screen the chips come from.
  private var watchesScreenForQuestion: Bool {
    PaneQuestionScreen.watches(
      agent: scene.currentPane?.agent,
      pendingCall: chatModel?.transcript?.pendingToolCall)
  }

  /// The screen the chat read for a question, or `nil` while it is not reading one. Without
  /// the rule, a capture from before a Codex started working would hold its composer.
  private var screenForQuestion: PaneScreen? {
    watchesScreenForQuestion ? screenModel?.screenForQuestion : nil
  }

  /// The reply surface, under either chat-side surface. Here, not in `PaneChatView`, so it
  /// sits under the captured screen too.
  ///
  /// **Not on the Terminal side**, where the pane already has a keyboard and the attach
  /// token, and a second input with different rules would conflict.
  ///
  /// An ordinary bar that presents nothing.
  @ViewBuilder
  private var paneComposer: some View {
    // No composer while a sub-agent's chat is shown in place: a reply would go to the pane's
    // agent. On the phone the sub-agent is pushed over this, and the pane's chat keeps its
    // composer, so a back-swipe reveals it whole.
    if isShowingChat, !isShowingSubagentInPlace, let composerModel,
      let pane = scene.currentPane
    {
      let modeControl = shiftTabControl(for: pane)
      PaneComposerBar(
        model: composerModel,
        // Mined for the `/` list. `nil` when there is nothing to offer.
        transcript: chatModel?.transcript,
        // What the host has installed, the other half of the `/` list.
        catalog: chatModel?.skillCatalog ?? .empty,
        // From the live pane, not the cached model's copy, so the sentence follows status.
        header: PaneComposerHeader(pane: pane),
        takeFocusRequest: { scene.takeComposerFocusRequest() },
        // A pane asking its own question keeps the keyboard down, so its chips are not
        // under it. Waits for the chat's read, and while the chat reads the screen, for the
        // screen read that can find a question the file lacks.
        focusGate: ComposerFocusGate(
          isSettled: (chatModel.map { !$0.isLoading && $0.state != .idle } ?? true)
            && (!watchesScreenForQuestion || screenModel?.hasReadForQuestion == true),
          pendingCall: Transcript.questionCall(
            in: chatModel?.transcript, screen: screenForQuestion,
            agentStatus: pane.agent?.status),
          hold: composerHold
        ),
        onFocusChange: { isComposerFocused = $0 },
        // `nil` in shipping builds. See `composerFrame`.
        onLayoutProbe: Self.isReportingKeyboardMetrics ? { composerFrame = $0 } : nil,
        isCollapsed: isComposerCollapsed,
        // The bar cannot present a picker from the detail column, so the scene asks
        // `ContentView`'s root to.
        onAttach: { source in
          switch source {
          case .photos: scene.requestImageAttachment()
          case .files: scene.requestFileAttachment()
          }
        },
        modeControl: modeControl,
        mode: screenModel?.mode,
        savedPrompts: savedPrompts,
        hold: composerHold
      )
      // The mode on the button comes from the screen, so read it where the button is drawn:
      // on appearance and on coming back to the app if the capture is old or the terminal was
      // up since the last read (`PaneScreenModel.terminalShown()`), and whenever the
      // agent's status changes, which a mode change can follow (plan mode ends on approval).
      // No poller. A Shift-Tab reads through `onSent`.
      .task(
        id: ModeReadKey(
          pane: pane.id, isReading: modeControl != .hidden && scenePhase == .active)
      ) {
        guard modeControl != .hidden, scenePhase == .active else { return }
        screenModel?.refreshForModeOnAppearance()
      }
      .onChange(of: pane.agent?.status) {
        guard modeControl != .hidden, scenePhase == .active else { return }
        screenModel?.refresh()
      }
    }
  }

  /// Which pane's terminal is on screen, for `PaneScreenModel.terminalShown()`.
  private struct TerminalShownKey: Equatable {
    let pane: String?
    let isTerminal: Bool
  }

  /// When the mode button's screen read runs again. See `paneComposer`.
  private struct ModeReadKey: Hashable {
    let pane: String
    let isReading: Bool
  }

  /// The Shift-Tab button's state for `pane`, from the live pane, so it turns off the moment
  /// the pane is blocked.
  private func shiftTabControl(for pane: Pane) -> PaneModeControl {
    PaneModeControl(
      pane: pane,
      deliversShiftTab: model.herdrAvailability?.deliversShiftTab(toPane: pane.id) == true)
  }

  /// Whether this launch asked for `keyboardMetricsReadout`. A name, because both the
  /// readout and `PaneChatView`'s scroll observer check it.
  ///
  /// False in Release, which reads no argument. `isShowingKeyboardMetrics` exists in `DEBUG`
  /// only, like its one reader.
  #if DEBUG
  static let isReportingKeyboardMetrics =
    ProcessInfo.processInfo.arguments.contains("-uiTestingKeyboardMetrics")

  /// Whether the readout is also drawn on screen, so a device screenshot carries the
  /// numbers. `DEBUG` only, and it also needs `-uiTestingKeyboardMetrics`. Decided at
  /// launch, because a branch that flips at run time changes view identity. Not a Settings
  /// toggle (CLAUDE.md, "Not a config surface").
  static let isShowingKeyboardMetrics =
    isReportingKeyboardMetrics
    && ProcessInfo.processInfo.arguments.contains("-uiTestingKeyboardMetricsVisible")
  #else
  static let isReportingKeyboardMetrics = false
  #endif

  /// Where the keyboard is, for a test that cannot see it.
  ///
  /// `app.keyboards.firstMatch.frame` starts 44 pt below the keyboard's drawn top, because
  /// the candidate row is drawn by the keyboard process, so a clearance assertion against it
  /// can never fail. The app publishes the numbers it lays out against through the
  /// accessibility tree, since app-side `print` never reaches the gate log (CLAUDE.md).
  ///
  /// Behind `-uiTestingKeyboardMetrics`, not `-uiTesting`, so the other UI classes do not
  /// carry an extra element.
  @ViewBuilder private var keyboardMetricsReadout: some View {
    if Self.isReportingKeyboardMetrics {
      metricsCarrier
        .accessibilityElement()
        .accessibilityIdentifier("debug.keyboardMetrics")
        .accessibilityLabel(keyboardMetricsLabel)
    }
  }

  /// What carries the readout: a 1×1 `Color.clear` that the gates read, or the same string
  /// drawn small; see `isShowingKeyboardMetrics`. No identified ancestor, so the identifier
  /// survives.
  ///
  /// **It must not inset or intercept anything**, or it changes what it measures. So it is
  /// `.fixedSize` inside an overlay, with `.allowsHitTesting(false)`. Do not add
  /// `.accessibilityHidden`: the label is what the gates read.
  @ViewBuilder private var metricsCarrier: some View {
    #if DEBUG
      if Self.isShowingKeyboardMetrics {
        Text(keyboardMetricsLabel.replacingOccurrences(of: " ", with: "\n"))
          .font(.system(size: 8, design: .monospaced))
          .foregroundStyle(.primary)
          .padding(4)
          .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 4))
          .fixedSize()
          .allowsHitTesting(false)
      } else {
        Color.clear.frame(width: 1, height: 1)
      }
    #else
      Color.clear.frame(width: 1, height: 1)
    #endif
  }

  /// The readout as one string, so the accessibility label and the visible overlay cannot
  /// drift apart.
  private var keyboardMetricsLabel: String {
    "keyboardTop=\(keyboardTop.map { String(format: "%.2f", $0) } ?? "nil") "
      + "surfacesBottom=\(String(format: "%.2f", surfacesBottom)) "
      + "regionTop=\(String(format: "%.2f", regionTop)) "
      + "regionBottom=\(String(format: "%.2f", regionBottom)) "
      + "surfacesTop=\(String(format: "%.2f", surfacesTop)) "
      + "terminalTop=\(String(format: "%.2f", terminalRegionTop)) "
      + "terminalBottom=\(String(format: "%.2f", terminalRegionBottom)) "
      + "chatTop=\(String(format: "%.2f", chatTop)) "
      + "chatBottom=\(String(format: "%.2f", chatBottom)) "
      + "composerHeight=\(String(format: "%.2f", composerFrame.height)) "
      // The card's measured bottom edge, so `keyboardTop` minus this is the keyboard
      // deficit. Zero on a simulator; see `isComposerCollapsed` for the hardware case.
      + "composerBottom=\(String(format: "%.2f", composerFrame.maxY)) "
      // `chatMinX` is the surface's frame; the `chatContent*` fields are the scroll view's
      // own geometry. See `ChatScrollProbe`.
      + "chatMinX=\(String(format: "%.2f", chatMinX)) "
      + "chatContentOffsetX=\(String(format: "%.2f", chatScroll.contentOffsetX)) "
      + "chatContentWidth=\(String(format: "%.2f", chatScroll.contentWidth)) "
      + "chatContainerWidth=\(String(format: "%.2f", chatScroll.containerWidth)) "
      + "chatContentHeight=\(String(format: "%.2f", chatScroll.contentHeight)) "
      // The conversation's bottom inset and two of the numbers it derives from. See
      // `ChatCollectionView.Coordinator.applyInsets`.
      + "chatInsetBottom=\(String(format: "%.2f", chatScroll.insetBottom)) "
      + "chatBoundsHeight=\(String(format: "%.2f", chatScroll.boundsHeight)) "
      + "chatSlotHeight=\(String(format: "%.2f", chatScroll.slotHeight)) "
      // A `chatDistanceFromEnd` well past `ChatEndProximity.jumpTolerance` with
      // `chatHasStandingTarget=true` means a stale scroll target is re-applied on every
      // layout pass. With `false` it is a reader who scrolled back.
      // `chatPositionedByUser` says which moved the content last; it is reported, not acted
      // on.
      //
      // The parser in `DriverrUITests/UITestSupport.swift` ignores unknown keys, so new
      // fields break no test.
      + "chatDistanceFromEnd=\(String(format: "%.2f", chatPlace.distanceFromEnd)) "
      + "chatPositionedByUser=\(chatPlace.isPositionedByUser) "
      + "chatHasStandingTarget=\(chatPlace.hasStandingTarget) "
      + "grid=\(gridDescription)"
  }

  /// The grid SwiftTerm last reported to the far side over SIGWINCH, for comparing against
  /// the visible region in a gate.
  private var gridDescription: String {
    guard let size = scene.session(for: scene.current)?.reportedSize else { return "none" }
    return "\(size.columns)x\(size.rows)"
  }

  /// The one state with no room for a two-row composer: a landscape phone with the keyboard
  /// up, which leaves about 100 pt. The composer collapses to one row, so the conversation
  /// keeps some height. Both inputs are values this screen already tracks.
  ///
  /// **Keyboard facts no simulator shows.** On hardware the keyboard's end frame sits about
  /// 31 pt (the home indicator's inset) higher than a composer laid out on the safe area
  /// alone. The simulator reads 0. If the card ever runs under the keys on a device, correct
  /// it inside `PaneComposerBar`, bounded, and read `keyboardTop` against `composerBottom` in
  /// `debug.keyboardMetrics`. `UIWindow.keyboardLayoutGuide` reports the window's bottom with
  /// the keyboard up and is no use here.
  ///
  /// Not guaranteed: the interrupt confirmation and any banner raised while collapsed
  /// still ask for more than the region. The clip keeps them inside it, and the conversation
  /// gives way.
  private var isComposerCollapsed: Bool {
    verticalSizeClass == .compact && keyboardTop != nil
  }

  /// The surfaces' floor: `minimumSurfaceHeight`, or zero when collapsed. With nothing above
  /// the surfaces the 64 pt floor fits the collapsed posture's ~96 pt region; it only binds
  /// when a banner sits above the surfaces in that posture, and then it would overflow.
  private var surfaceFloor: CGFloat {
    isComposerCollapsed ? 0 : Self.minimumSurfaceHeight
  }

  /// What the conversation says about itself at its foot. `ChatActivity` owns the rule. A
  /// blocked pane says nothing here, because the conversation already shows the question
  /// and its chips.
  private var chatActivity: ChatActivity? {
    guard let pane = scene.currentPane else { return nil }
    return ChatActivity(
      header: PaneComposerHeader(pane: pane),
      status: composerModel?.status
    )
  }

  /// This pane's captured screen, from the connection's cache, so it survives the chat
  /// surface being rebuilt.
  private var screenModel: PaneScreenModel? {
    guard let pane = scene.currentPane, pane.agent != nil else { return nil }
    return model.paneScreens?.model(for: pane)
  }

  /// The chat or terminal toggle, a toolbar button that names where it goes: the terminal's
  /// glyph while the chat is up, the chat's while the terminal is. Its identifier and spoken
  /// label are the destination too, matching ⌘⇧T's title in the Pane menu.
  ///
  /// **It stays while `isComposerCollapsed`.** It is in the navigation bar, so it costs the
  /// conversation no height, unlike the band it replaced.
  ///
  /// Icon only on the phone. Words beside the glyph in the detail column, as an `HStack`,
  /// not a `Label`: a navigation bar draws a `Label` icon-only even with `.titleAndIcon`.
  private var surfaceToggle: some View {
    let destination = surface.toggled
    let command: KeyCommand = destination == .terminal ? .showTerminal : .showChat
    let systemImage =
      destination == .terminal ? "apple.terminal" : "bubble.left.and.text.bubble.right"
    return Button {
      scene.show(destination)
    } label: {
      if route == .detailColumn {
        HStack(spacing: 6) {
          Image(systemName: systemImage)
          Text(destination == .terminal ? "Terminal" : "Chat")
        }
      } else {
        Image(systemName: systemImage)
      }
    }
    // Label-coloured, like every glyph on this bar (CLAUDE.md, Style).
    .tint(Color.primary)
    .accessibilityLabel(command.title)
    .help(command.title)
    .accessibilityIdentifier(
      destination == .terminal ? "pane.surface.terminal" : "pane.surface.chat")
  }

  /// Whether a sub-agent replaces the pane's chat on this screen: the iPad's detail column,
  /// which cannot push. The phone pushes `SubagentChatScreen` over this screen instead, which
  /// keeps the pane's own chat, so nothing here changes for it.
  private var isShowingSubagentInPlace: Bool {
    route == .detailColumn && chatModel?.isShowingSubagent == true
  }

  /// The sub-agents button's tick, `SubagentSheetView`'s and `PaneChatView.ageTick`'s value.
  private static let subagentTickInterval: TimeInterval = 30

  /// The session's active sub-agents while the bar offers them: the chat is up with the pane's
  /// own conversation, and at least one sub-agent is running or freshly idle
  /// (`SubagentList.activeRows(merging:asOf:)`). `nil` otherwise. A sub-agent shown in place
  /// has `pane.subagent.back` in the bar instead.
  private var shownSubagentRows: [SubagentRow]? {
    guard isShowingChat, let chatModel, !isShowingSubagentInPlace,
      !chatModel.subagentList.isEmpty
    else { return nil }
    // Read for its invalidation only: the rows are judged at the real time, so a list that
    // lands between ticks is not judged on a clock up to a tick behind it.
    _ = subagentTick
    let rows = chatModel.subagentList.activeRows(
      merging: chatModel.transcript?.turns ?? [], asOf: .now)
    return rows.isEmpty ? nil : rows
  }

  /// Opens the session's sub-agent list. The glyph and how many are active, so the reason to
  /// open it shows without opening it.
  ///
  /// **An `HStack`, not a `Label`**, for `surfaceToggle`'s reason. The count is not red: red
  /// on this bar is the Panes count, which means a pane is waiting.
  private func subagentsButton(_ rows: [SubagentRow]) -> some View {
    Button {
      scene.showSubagentSheet()
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "person.2")
        Text(rows.count, format: .number)
          .monospacedDigit()
      }
    }
    // Label-coloured, like every glyph on this bar (CLAUDE.md, Style).
    .tint(Color.primary)
    .accessibilityLabel("Sub-agents")
    .accessibilityValue(Text(rows.count, format: .number))
    .accessibilityHint(TranscriptChatCopy.subagentListHint)
    .help("Sub-agents")
    .accessibilityIdentifier("pane.subagents")
  }

  /// The pane's Continue opt-in, read from and written to `ConnectionModel.limitResets`.
  /// `nil`, so no control, until the pane's reminder is in the system: with notifications
  /// off there is no card for Continue to be on.
  private func continueAtReset(forPane paneID: String) -> Binding<Bool>? {
    let resets = model.limitResets
    guard resets.offersContinue(paneID: paneID) else { return nil }
    return Binding(
      get: { resets.continues(paneID: paneID) },
      set: { resets.setContinues($0, paneID: paneID) })
  }

  /// The two surfaces: the terminals always laid out, the chat drawn over them.
  ///
  /// **The terminals are never torn down by the switch.** An `if` would take their
  /// emulators with it, and the pane would reopen cold after every read of the chat.
  ///
  /// The chat is a plain `if`. Hidden with `opacity` and `.accessibilityHidden`, its
  /// rows stayed in the accessibility tree over the terminal. Rebuilding it costs only a
  /// scroll position, because the transcript is cached on the connection.
  @ViewBuilder
  private var paneSurfaces: some View {
    ZStack {
      terminals
      if isShowingChat, let chatModel, let screenModel {
        // A flexible `Color.clear` takes the slot exactly, and an overlay cannot change its
        // parent's frame, so the composer bar below stays pinned to the slot's bottom edge.
        Color.clear.overlay(alignment: .bottom) {
          PaneChatView(
            model: chatModel,
            agentName: scene.currentPane?.agent?.name ?? "Agent",
            // The pane's captured screen: the exit from every chat failure, and the Chat side
            // for agents with no transcript reader. Reading it stays on `.chat` and uses its
            // own `pane read` channel, so it never takes the attach token.
            screen: screenModel,
            // The chat renders the pending question's options; the composer sends them.
            onSendReply: composerModel.map { model in { chip in Task { await model.send(chip) } } },
            onScreenQuestionAdvanced: composerModel.map { model in { model.transcriptAdvanced() } },
            isSending: composerModel?.isSending ?? false,
            // Built here because it needs the live pane and the composer's send state.
            activity: chatActivity,
            onRetry: composerModel.map { model in { Task { await model.retry() } } },
            // **The keyboard is dismissed first.** It is drawn in its own window, so no
            // overlay can cover it, and the composer's focus is `PaneComposerBar`'s own
            // `@FocusState`. Focus is not restored on close; the typed text survives on the
            // model, and a tap brings the keyboard back.
            onOpenImage: { image in
              UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
              viewingImage = image
            },
            isComposerFocused: isComposerFocused,
            // The one posture where scrolling may dismiss the keyboard, because that brings
            // back the full composer and the rows the collapse hides.
            isComposerCollapsed: isComposerCollapsed,
            // `nil` unless the readout was asked for. See `ChatScrollProbe`.
            onScrollGeometry: Self.isReportingKeyboardMetrics ? { chatScroll = $0 } : nil,
            onPlaceChange: Self.isReportingKeyboardMetrics ? { chatPlace = $0 } : nil,
            // Opens the surfaces' clip; see `slotClip`.
            onDrawsConversation: { chatDrawsConversation = $0 },
            // In place on the detail column; pushed over this chat on the phone.
            followsSubagents: route == .detailColumn,
            // The stop notice's opt-in for the reset alert's Continue, held per pane by the
            // connection, so it outlives this view.
            continueAtReset: continueAtReset(forPane: chatModel.pane.id),
            // Under the provenance caption. The live pane, because the store reads only agent
            // panes and the model's copy can be a read behind.
            gitStatus: scene.currentPane.flatMap { model.gitStates?.status(for: $0) }
          )
          // A readable measure on the detail route, centred by the `ZStack`. Never on the
          // terminal: its width is the remote pane's, and narrowing it would reflow the PTY.
          .readableColumn(route)
          // The composer, on the conversation only, pinned to the slot.
          //
          // - **Not on `paneSurfaces`' chain.** A `safeAreaBar` insets every child of what it
          //   is attached to, so the terminals would shrink by the composer's height and
          //   `DriverrTerminalView.sizeChanged` would resize the remote pane.
          // - Inside the `Color.clear` overlay. On the conversation alone, the bar's
          //   proposal is the conversation's height; in landscape the composite overflows and
          //   `.frame(minHeight:)` centres the overflow across both edges. The overlay keeps
          //   the bottom edge on the slot, so an overflow goes upward, where `.clipped()`
          //   hides it.
          // - Do not re-try `.frame(maxHeight: .infinity, alignment: .bottom)`. It reports
          //   its content's height when the content will not fit, so it does not clamp.
          // - Do not re-try `.ignoresSafeArea(.container, edges: .bottom)` on `terminals`.
          //   The grid runs under the home indicator and reports hidden rows to the far side.
          //
          // `ChatComposerBarPlacementTests` measures this placement against the bar on the
          // conversation without the overlay; the other rejected shapes are prose there.
          // `outsetBy` gives back the insets
          // `PaneComposerBar.barContent` adds, or it is capped twice; see
          // `readableColumn(_:outsetBy:)`. The device check is
          // `PaneSwitchUITests.testLandscapeKeepsTheComposerAndTheSurfaceToggleReachable`.
          .safeAreaBar(edge: .bottom, spacing: 0) {
            paneComposer.readableColumn(route, outsetBy: ChatColumn.inset * 2)
          }
          // Which child of this `ZStack` reports more than the slot. Gated, diagnostic only.
          .modifier(
            SurfaceGeometryProbe(
              report: Self.isReportingKeyboardMetrics
                ? {
                  chatTop = Double($0.minY)
                  chatBottom = Double($0.maxY)
                  chatMinX = Double($0.minX)
                }
                : nil
            )
          )
        }
      }
    }
    // No fetch starts here. `PaneChatView` asks on appearance, the only moment the session
    // tree is sure to have arrived; a trigger here could fire before the pane's agent is
    // known and leave a spinner nothing resolves.
  }

  /// One terminal view per warm entry, all in the hierarchy, only the current one visible.
  ///
  /// **The hidden ones are laid out, not just retained**, so an observed pane's emulator is
  /// fed at the phone's size and paints at once when chosen. Hidden by `opacity`, not `if`,
  /// which would destroy the emulator. They are not hit-testable, hidden from
  /// accessibility (so a test finds the visible `terminal.view`), and never take the
  /// keyboard.
  @ViewBuilder
  private var terminals: some View {
    ZStack {
      // In the same stack, so warm views keep their full size while a cold pane opens.
      if scene.isOpening {
        ProgressView("Opening…")
          .accessibilityIdentifier("terminal.progress")
      }
      ForEach(scene.orderedEntries) { entry in
        // A terminal behind the chat is treated as not current, for the same three rules.
        let isCurrent = entry.target == scene.current && !isShowingChat
        DriverrTerminalView(
          session: entry.session,
          settings: settings,
          focusRequest: scene.focusRequest,
          wantsKeyboardFocus: isCurrent,
          keyboardNotice: scene.keyboardNotice,
          copyNotice: scene.copyNotice,
          // Read in this body, not in the representable. `updateUIView` does not establish
          // observation, so the row would not react to a keyboard being plugged in.
          showsAccessoryRow: scene.keyboardNotice.showsAccessoryRow,
          accessibilityIdentifier: isCurrent ? "terminal.view" : "terminal.view.warm"
        )
        .opacity(isCurrent ? 1 : 0)
        .allowsHitTesting(isCurrent)
        .accessibilityHidden(!isCurrent)
      }
    }
    // **Not `.ignoresSafeArea(.container, edges: .bottom)`.** SwiftTerm sizes its grid from
    // the view's bounds and reports the rows over SIGWINCH, so rows under the home indicator
    // would be counted but unseen. The fill behind already paints edge to edge.
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    // The keyboard accessory row iOS left inside the safe area; see
    // `KeyboardNoticeModel.obstruction(forRegionEndingAt:)`.
    .padding(.bottom, scene.keyboardNotice.obstruction(forRegionEndingAt: terminalRegionBottom))
    // **Measured outside the padding, which is why it converges.** The block still takes
    // all the height left, so this number describes the safe area, not the inset derived
    // from it. From layout, not the keyboard notification, which can disagree.
    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
      terminalRegionTop = Double($0.minY)
      terminalRegionBottom = Double($0.maxY)
    }
    // A gutter, so the first column is off the display edge. The grid is measured inside
    // it, so no counted column is hidden.
    .padding(.horizontal, Self.terminalGutter)
    // **Width from the container, not the `VStack`.** A `VStack` is as wide as its widest
    // child, so a chrome row too wide at large text sizes dragged the terminal off both
    // edges, and the far side was told about columns nobody could see.
    .containerRelativeFrame(.horizontal)
    // Over the terminals, not a band above them. See `copyNoticeOverlay`.
    .copyNoticeOverlay(scene.copyNotice)
  }

  /// The least the conversation or terminal may be squeezed to: about three terminal lines.
  /// Not scaled with text size, because it is a floor against chrome, and growing it would
  /// push chrome off a landscape phone.
  ///
  /// Not `private`, so `PaneSurfaceLayoutTests` binds to it rather than copying it.
  static let minimumSurfaceHeight: CGFloat = 64

  /// The gutter down each side of the grid. The theme's fill shows through it.
  private static let terminalGutter: CGFloat = 8

  /// Whether the connection is gone: reconnecting, waiting for a password, or given up.
  /// Everything it greys out talks to the host.
  private var isLinkDown: Bool {
    switch scene.notice {
    case .reconnecting?, .needsPassword?, .disconnected?: true
    default: false
    }
  }

  // MARK: - Hardware keys

  /// The two keys the Pane menu cannot carry, ⌘, (not on iPad) and Escape, as tiny buttons
  /// behind the content. The rest are in `PaneCommands`, which says why these two stayed.
  ///
  /// **Buttons with `.keyboardShortcut`, not `onKeyPress` or `UIKeyCommand`.** A device
  /// probe found every key reached a `.keyboardShortcut` button, and Escape reached nothing
  /// else.
  ///
  /// Escape and ⌘, have no UI test: XCUITest does not deliver Escape to a SwiftUI field, and
  /// ⌘, did not arrive over an open pane. The Escape rule is asserted as a value in
  /// `DriverrTests`. Read `PaneKeyCommandUITests`' class comment before changing a shortcut.
  ///
  /// Keep the 1 pt frame and near-zero opacity, the shape the probe verified. `.hidden()`
  /// removes the view from layout, and its shortcut is not reliable then.
  @ViewBuilder
  private var keyCommands: some View {
    ZStack {
      // ⌘, opens the scene's Settings sheet, not on iPad; see `KeyCommand.isSettingsBound`.
      // `ContentView.settingsShortcut` binds ⌘, only when there is no scene, so exactly one
      // binding is live.
      if KeyCommand.isSettingsBound {
        Button(KeyCommand.settings.title) { scene.showSettings() }
          .keyboardShortcut(KeyCommand.settings.shortcut)
      }

      // Escape only when there is something to close. Otherwise the button is absent and
      // the key reaches SwiftTerm, because remote programs need it. It never leaves the
      // pane scene.
      if let action = escapeAction {
        Button(KeyCommand.dismiss.title) { perform(action) }
          .keyboardShortcut(KeyCommand.dismiss.shortcut)
      }
    }
    .frame(width: 1, height: 1)
    .opacity(0.01)
    // Not for readers. The system's shortcut list reads the titles from the key commands.
    .accessibilityHidden(true)
  }

  /// The keys the Pane menu carries, acting on this scene. Only `.commands` reaches the
  /// iPadOS menu bar. See `PaneCommands`; `PaneKeyCommandUITests` presses every key.
  private var paneKeyActions: PaneKeyActions {
    PaneKeyActions(
      // ⌘1 to ⌘9: the switcher's places in sheet order. Keys past the end are no-ops.
      goToPlace: { index in
        guard let target = scene.strip.target(atShortcutIndex: index) else { return }
        scene.select(target)
      },
      // ⌘⇧] and ⌘⇧[: the neighbours, wrapping. See `PaneStripModel.target(after:)`.
      nextPane: {
        guard let target = scene.strip.target(after: scene.current) else { return }
        scene.select(target)
      },
      previousPane: {
        guard let target = scene.strip.target(before: scene.current) else { return }
        scene.select(target)
      },
      // ⌘⇧T does what the toolbar toggle does. Shifted, so ⌘T stays free for "new tab".
      // Gated on the pane having two surfaces, the same rule as the toggle.
      surfaceCommand: scene.showsSurfaceToggle
        ? (surface == .chat ? .showTerminal : .showChat) : nil,
      toggleSurface: { scene.show(surface.toggled) },
      // A `focusedSceneValue` is scene-wide, so the menu is still live while the scene
      // presents over itself. The pane's own keys go quiet then; see `PaneKeyActions`.
      isPresenting: scene.isShowingPaneSheet || scene.isShowingSubagentSheet
        || scene.isShowingSettings || scene.isShowingPhotoPicker || scene.isShowingFileImporter,
      isBehindRootPresentation: isBehindRootPresentation,
      commandW: commandW,
      // ⌘W closes what is up over the scene, or else leaves it, through
      // `TerminalPresenter.dismiss()` like the back control and the phone's pop.
      performCommandW: {
        switch commandW {
        case .closeSwitcher: scene.hidePaneSheet()
        case .closeSubagents: scene.hideSubagentSheet()
        case .closeSettings: scene.hideSettings()
        case .closePhotos: scene.hidePhotoPicker()
        case .closeFiles: scene.hideFileImporter()
        default: presenter.dismiss()
        }
      }
    )
  }

  /// What ⌘W does now. `KeyCommand.commandW` owns the rule.
  private var commandW: KeyCommand {
    KeyCommand.commandW(
      isShowingPaneSheet: scene.isShowingPaneSheet,
      isShowingSubagentSheet: scene.isShowingSubagentSheet,
      isShowingSettings: scene.isShowingSettings,
      isShowingPhotoPicker: scene.isShowingPhotoPicker,
      isShowingFileImporter: scene.isShowingFileImporter
    )
  }

  /// What Escape closes on this screen now, or `nil` when the key must reach the terminal.
  /// A value, so `TerminalScreenEscapeTests` can assert it; XCUITest cannot send Escape.
  enum EscapeAction: Equatable {
    case closePaneSheet
    case closeSubagentSheet
    case closeSettings
    case dismissPrompt
  }

  /// The rule.
  ///
  /// - Parameter terminalHoldsKeyboard: whether typing would reach the terminal. The sheets
  ///   ignore it, because a sheet takes first responder whatever the surface says.
  static func escapeAction(
    isShowingPaneSheet: Bool,
    isShowingSubagentSheet: Bool,
    isShowingSettings: Bool,
    hasPrompt: Bool,
    terminalHoldsKeyboard: Bool
  ) -> EscapeAction? {
    if isShowingPaneSheet { return .closePaneSheet }
    if isShowingSubagentSheet { return .closeSubagentSheet }
    if isShowingSettings { return .closeSettings }
    // The prompt bar is inline, so the terminal may still hold the keyboard, and then
    // Escape belongs to the far side.
    if hasPrompt && !terminalHoldsKeyboard { return .dismissPrompt }
    return nil
  }

  private var escapeAction: EscapeAction? {
    Self.escapeAction(
      isShowingPaneSheet: scene.isShowingPaneSheet,
      isShowingSubagentSheet: scene.isShowingSubagentSheet,
      isShowingSettings: scene.isShowingSettings,
      hasPrompt: scene.actions?.prompt != nil,
      terminalHoldsKeyboard: terminalHoldsKeyboard
    )
  }

  /// Whether typing would reach the terminal: not when the chat is showing or the prompt's
  /// rename field has the keyboard. Other prompt variants have no field.
  private var terminalHoldsKeyboard: Bool {
    if isShowingChat { return false }
    if case .rename = scene.actions?.prompt { return false }
    return true
  }

  private func perform(_ action: EscapeAction) {
    switch action {
    case .closePaneSheet: scene.hidePaneSheet()
    case .closeSubagentSheet: scene.hideSubagentSheet()
    case .closeSettings: scene.hideSettings()
    case .dismissPrompt: scene.actions?.dismissPrompt()
    }
  }

  /// Whether the Panes toolbar item belongs on screen. Static so `DriverrTests` can call it.
  /// **Takes no link state**; see the call site and `TerminalScreenPanesButtonTests`.
  static func showsPanesButton(strip: PaneStripModel) -> Bool {
    strip.showsSwitcher
  }

  /// The pane is gone, so say so rather than dismiss under the reader's thumb. The way out
  /// is in the toolbar.
  @ViewBuilder
  private var closedPaneBanner: some View {
    // Closed from the menu, or ended by herdr for a reason other than another device.
    if scene.actions?.didClose == true || scene.paneWasClosed || scene.notice == .closed {
      // With a next step, naming the pane it goes to, because every other control now
      // addresses a pane that is gone.
      if let next = scene.nearestLivePane {
        noticeBar(
          "This pane was closed.",
          textIdentifier: "terminal.pane.closed",
          action: "Go to \(next.title)",
          actionIdentifier: "terminal.pane.closed.goTo"
        ) {
          scene.select(.pane(id: next.id))
        }
      } else {
        Text("This pane was closed.")
          .font(.footnote)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity)
          .background(.thinMaterial)
          .accessibilityIdentifier("terminal.pane.closed")
      }
    }
  }

  /// What the scene has to say about two clients on one pane, or a failed open.
  ///
  /// Inline, like `PanePromptBar`, not an alert, because the detail column must not present.
  /// Separate from
  /// `PaneActionsModel.Prompt`, which must not know the bridge exists. No identifier on the
  /// container.
  @ViewBuilder
  private var scenePromptBar: some View {
    switch scene.notice {
    case .refused?:
      noticeBar(
        "Another device is controlling this pane.",
        textIdentifier: "terminal.pane.refused",
        action: "Take Over",
        actionIdentifier: "terminal.takeover"
      ) {
        scene.takeOver()
      }
    case .takenOver?:
      noticeBar(
        "Another device took control of this pane.",
        textIdentifier: "terminal.pane.takenOver",
        action: "Take Back",
        actionIdentifier: "terminal.takeback"
      ) {
        scene.takeOver()
      }
    case .failed(let error)?:
      // With a Retry, because most opens fail transiently. Not for a pane whose terminal
      // Driverr cannot show at all, where a second attempt would only fail again, nor for a
      // notification's answer that was refused, where nothing is left to open.
      noticeBar(
        error.errorDescription ?? "The pane could not be opened.",
        textIdentifier: "terminal.error",
        action: error == .paneTerminalUnavailable || error == .promptNoLongerWaiting
          ? nil : "Retry",
        actionIdentifier: "terminal.error.retry"
      ) {
        scene.retryOpen()
      }
    // `.closed` is drawn by `closedPaneBanner`, so both kinds of close read the same. The
    // connection cases are `connectionBar`'s.
    case .closed?, .reconnecting?, .needsPassword?, .disconnected?, nil:
      EmptyView()
    }
  }

  /// What the connection has to say, the widest subject on this screen. Inline, including
  /// the password case, for the pane bars' reason.
  @ViewBuilder
  private var connectionBar: some View {
    switch scene.notice {
    case .reconnecting?:
      // A host holding the reconnect for a sign-in on the web, as Tailscale SSH's check mode
      // does. The hold can last half an hour, so the URL and a way out are both here.
      let signInURL = scene.model.signInURL
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("Reconnecting to \(host.displayName)…")
            .font(.footnote)
            .accessibilityIdentifier("terminal.reconnecting")
          if signInURL != nil {
            Spacer(minLength: 0)
            Button {
              Task { await scene.stopReconnecting() }
            } label: {
              BorderedButtonLabel("Cancel")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("terminal.signIn.cancel")
          }
        }
        if let signInURL {
          SignInRow(url: signInURL, identifiers: .terminal)
        }
      }
      .padding(12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.thinMaterial)
    case .disconnected?:
      noticeBar(
        "The connection to \(host.displayName) was lost.",
        textIdentifier: "terminal.disconnected",
        action: "Reconnect",
        actionIdentifier: "terminal.reconnect"
      ) {
        scene.reconnectNow()
      }
    case .needsPassword?:
      reconnectPasswordBar
    case .refused?, .takenOver?, .closed?, .failed?, nil:
      EmptyView()
    }
  }

  /// The password prompt for reconnecting a host whose password was never saved: a bar with
  /// a secure field, not an alert. Nothing retries while it is up. No identifier on the
  /// container.
  @ViewBuilder
  private var reconnectPasswordBar: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("The connection to \(host.displayName) was lost. Its password is needed to get back.")
        .font(.footnote)
        .accessibilityIdentifier("terminal.reconnect.prompt")
      // Only after a refusal, so the first ask accuses nobody.
      if scene.passwordWasRefused {
        Text("That password was refused.")
          .font(.footnote)
          .foregroundStyle(.red)
          .accessibilityIdentifier("terminal.reconnect.refused")
      }
      SecureField("Password", text: $reconnectPassword)
        .textFieldStyle(.roundedBorder)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        // Lets the password manager offer a saved password.
        .textContentType(.password)
        // Return submits.
        .submitLabel(.go)
        .onSubmit(submitReconnect)
        .focused($isReconnectFieldFocused)
        .accessibilityIdentifier("terminal.reconnect.password")
      HStack {
        Spacer()
        Button(action: submitReconnect) { BorderedButtonLabel("Reconnect") }
          // An empty password would only be refused.
          .disabled(reconnectPassword.isEmpty)
          .accessibilityIdentifier("terminal.reconnect")
      }
    }
    // The bar exists to be typed into, so it takes the keyboard.
    .onAppear { isReconnectFieldFocused = true }
    .buttonStyle(.bordered)
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.thinMaterial)
  }

  /// The one submit path for the button and Return.
  private func submitReconnect() {
    guard !reconnectPassword.isEmpty else { return }
    scene.reconnect(with: reconnectPassword)
    // Cleared, so a refusal does not bring the field back pre-filled.
    reconnectPassword = ""
  }

  private func noticeBar(
    _ message: String,
    textIdentifier: String,
    action: String?,
    actionIdentifier: String,
    perform: @escaping () -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(message)
        .font(.footnote)
        .accessibilityIdentifier(textIdentifier)
      if let action {
        HStack {
          Spacer()
          Button(action: perform) { BorderedButtonLabel(action) }
            .accessibilityIdentifier(actionIdentifier)
        }
      }
    }
    .buttonStyle(.bordered)
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.thinMaterial)
  }

  /// Explains the missing software keyboard. iOS hides it when it sees a hardware one, and
  /// with iPhone Mirroring no keyboard is anywhere near the phone. Inline, like the other
  /// banners.
  @ViewBuilder
  private var hardwareKeyboardNotice: some View {
    // The forcing flag is OR'd in because no test controls whether `GCKeyboard.coalesced` is
    // nil: the model shows the notice in a UI test only when Simulator.app's Connect Hardware
    // Keyboard is on, so a test that needs the notice forces it and checks only rendering.
    // `KeyboardNoticeModelTests` covers the state machine. A capture that must not ship
    // with the notice asserts it absent, as `ScreenshotTourUITests` does for the terminal.
    if scene.keyboardNotice.showsHardwareKeyboardNotice
      || (AppEnvironment.isForcingHardwareKeyboardNotice && !isHardwareNoticeDismissed)
    {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        // The model's words, which depend on the idiom.
        Text(scene.keyboardNotice.noticeText)
          .font(.footnote)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityIdentifier("terminal.keyboard.hardwareNotice")
        // A close button. It stays closed for the life of the scene.
        Button {
          scene.keyboardNotice.dismissNotice()
          isHardwareNoticeDismissed = true
        } label: {
          Image(systemName: "xmark")
            .font(.footnote.weight(.semibold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("terminal.keyboard.hardwareNotice.close")
      }
      .padding(.vertical, 8)
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.thinMaterial)
    }
  }

  @ViewBuilder
  private var statusBanner: some View {
    // Quiet while the scene has something more specific to say, and while a reattach is in
    // flight: the ended stream left the session `.closed`, and "The session ended." would
    // be false. A failed reattach raises `Notice.failed` instead.
    if scene.notice == nil, !scene.isReattaching, let session = scene.currentSession {
      switch session.state {
      case .idle, .running:
        EmptyView()
      case .closed:
        // "The shell ended." for the plain shell, which the user never thought of as a
        // session.
        banner(
          scene.current == .shell ? "The shell ended." : "The session ended.",
          identifier: "terminal.closed"
        )
      case .failed(let error):
        banner(
          error.errorDescription ?? "The session ended unexpectedly.",
          identifier: "terminal.failed"
        )
      }
    }
  }

  private func banner(_ text: String, identifier: String) -> some View {
    Text(text)
      .font(.footnote)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity)
      .background(.thinMaterial)
      .accessibilityIdentifier(identifier)
  }
}

extension View {
  /// Caps a column of prose at the route's readable measure.
  ///
  /// A no-op where `TerminalSceneRoute.readableContentWidth` is `nil`, so no frame is
  /// inserted on the phone. The container does the centring.
  ///
  /// `outsetBy` is for a view that caps itself inside its own padding.
  /// `PaneComposerBar.barContent` caps at `ChatColumn.width` and then pads `ChatColumn.inset`
  /// each side, so the bare measure would cap it twice and the card would come out narrower
  /// than the bubbles above it.
  @ViewBuilder
  func readableColumn(_ route: TerminalSceneRoute, outsetBy outset: CGFloat = 0) -> some View {
    if let width = route.readableContentWidth {
      frame(maxWidth: CGFloat(width) + outset)
    } else {
      self
    }
  }
}

/// The pane surfaces' clip: their own frame, extended upward by `topOutset` and downward by
/// `bottomOutset`. See `TerminalScreen.slotClip`.
private struct SlotClip: Shape {
  var topOutset: CGFloat = 0
  var bottomOutset: CGFloat = 0

  func path(in rect: CGRect) -> Path {
    Path(
      CGRect(
        x: rect.minX, y: rect.minY - topOutset,
        width: rect.width, height: rect.height + topOutset + bottomOutset))
  }
}

/// Reports a surface's frame in window coordinates, and attaches nothing when `report` is
/// `nil`. `onGeometryChange` costs something every layout pass, and these probes only feed
/// `debug.keyboardMetrics`, so a shipping build attaches none.
private struct SurfaceGeometryProbe: ViewModifier {
  var report: ((CGRect) -> Void)?

  func body(content: Content) -> some View {
    if let report {
      content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { report($0) }
    } else {
      content
    }
  }
}
