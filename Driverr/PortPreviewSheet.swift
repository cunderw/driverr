import DriverrCore
import DriverrSSH
import SwiftUI

/// Open a port on the host and show what serves it: first a port field, then the page.
///
/// Presented by `ContentView`'s root, because its entry is on the host screen, which is the
/// iPad's detail column, where nothing may present. Both stages are one sheet, so the page
/// never presents a second one (CLAUDE.md, "Never present from inside a presentation").
///
/// The forward follows the sheet, the app and the link. See `PortPreviewModel`.
struct PortPreviewSheet: View {
  @State var model: PortPreviewModel
  /// The host's connection phase now, read in `body` so a change re-renders the sheet. A
  /// closure, because a reconnect replaces the connection the root would otherwise hand in.
  let connectionPhase: @MainActor () -> ConnectionPhase?
  /// Resolved at the root from the window, because an iPad form sheet reports compact from
  /// inside itself. See `PaneSheetView.isRegularWidth`.
  var isRegularWidth = false

  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @FocusState private var isPortFocused: Bool

  /// Page-sized on iPad from the start, for the web page that follows the port field. A
  /// sizing is read once, at presentation, so it cannot change between the two stages.
  ///
  /// The lifetime handlers sit on the `ZStack`, outside the branch. A size-class change swaps
  /// the branch, and a handler inside it would see the old branch disappear and close the
  /// preview for good. Not a `Group`, which hands its modifiers to each child.
  var body: some View {
    let isConnected = connectionPhase() == .connected
    return ZStack {
      if isRegularWidth {
        stack(isConnected: isConnected).presentationSizing(.page)
      } else {
        stack(isConnected: isConnected)
      }
    }
    .onChange(of: scenePhase) { _, newPhase in
      switch newPhase {
      case .background: Task { await model.suspend() }
      case .active: if isConnected { Task { await model.reopen() } }
      default: break
      }
    }
    .onChange(of: isConnected) { _, connected in
      Task {
        if connected { await model.reopen() } else { await model.linkLost() }
      }
    }
    // Every way the sheet goes ends the forward: Done, Cancel, a swipe, or the root taking it
    // down.
    .onDisappear { Task { await model.close() } }
  }

  private func stack(isConnected: Bool) -> some View {
    NavigationStack {
      Group {
        switch model.phase {
        case .choosingPort, .opening, .failed:
          portForm
        case .showing:
          pageView(isConnected: isConnected)
        }
      }
      .navigationBarTitleDisplayMode(.inline)
    }
  }

  // MARK: - The port field

  private var portForm: some View {
    Form {
      Section {
        TextField("Port", text: $model.portText, prompt: Text(verbatim: "3000"))
          .keyboardType(.numberPad)
          .textContentType(.none)
          .focused($isPortFocused)
          .accessibilityIdentifier("portPreview.port")
      } header: {
        Text("Port")
      } footer: {
        Text(
          "Driverr carries this port on \(model.hostName) over the SSH connection and shows its page here. Nothing on the host changes."
        )
      }
      .disabled(model.phase == .opening)
      if case .failed(let error) = model.phase {
        Section {
          RowProblemLabel(
            error.errorDescription ?? "The port could not be opened.",
            systemImage: "xmark.octagon"
          )
          .accessibilityIdentifier("portPreview.error")
        }
      }
      openSection
    }
    .navigationTitle("Open a Port")
    // On the phone the number pad comes up with the field, so a port can be typed at once.
    // Not on iPad: there the pad is a popover, and the first tap outside it, on Open, only
    // closes the pad (measured on `Driverr iPad`).
    .onAppear { if model.phase == .choosingPort, !isRegularWidth { isPortFocused = true } }
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        // Enabled while opening: a host that never answers must not hold the sheet. A close
        // that overtakes an open is handled by the model.
        Button("Cancel") { dismiss() }
          // Toolbar text takes `Color.primary`. See CLAUDE.md, "Style".
          .tint(Color.primary)
          .accessibilityIdentifier("portPreview.cancel")
      }
    }
  }

  private var openSection: some View {
    Section {
      Button {
        Task { await model.open() }
      } label: {
        HStack {
          Spacer()
          if model.phase == .opening {
            // `Color.secondary`, not `.secondary`, which blends with the button's tint.
            ProgressView()
            Text("Opening…")
              .foregroundStyle(Color.secondary)
          } else {
            ProminentButtonLabel("Open")
          }
          Spacer()
        }
        .accessibilityElement(children: .combine)
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
      .disabled(!model.canOpen)
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      // On the button, never inside it (CLAUDE.md, "Test traps").
      .accessibilityIdentifier(model.phase == .opening ? "portPreview.opening" : "portPreview.open")
    }
  }

  // MARK: - The page

  @ViewBuilder
  private func pageView(isConnected: Bool) -> some View {
    if let page = model.page {
      PortPreviewWebView(url: page, reloadCount: model.reloadCount) { model.visited($0) }
        .ignoresSafeArea(edges: .bottom)
        // An inset, not an overlay, so the page starts below the notice and none of it is
        // hidden. A representable takes the inset as a smaller frame (CLAUDE.md, "UI and
        // layout traps"), which is what is wanted here.
        .safeAreaInset(edge: .top, spacing: 0) {
          if let notice = model.notice { noticeBanner(notice) }
        }
        // A `String`, not a localized key, which would print the port as "3,000".
        .navigationTitle(model.openPort.map { "Port " + String($0) } ?? "Port")
        // The bar takes the sheet's own colour, as the port field's does. On iPad nothing
        // was drawn behind the bar, so the dimmed screen under the sheet showed through as a
        // darker band. The background runs under the bar, and the bar draws none of its own.
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            // Disabled while the link is down, where it cannot reach the host. Kept in the
            // bar, so the bar keeps its shape.
            Button {
              Task { await model.reload() }
            } label: {
              Label("Reload", systemImage: "arrow.clockwise")
            }
            .disabled(!isConnected)
            .accessibilityIdentifier("portPreview.reload")
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") { dismiss() }
              .tint(Color.primary)
              .accessibilityIdentifier("portPreview.done")
          }
        }
    }
  }

  /// What went wrong behind the page, with the way back.
  private func noticeBanner(_ notice: PortPreviewModel.Notice) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      RowProblemLabel(notice.text, systemImage: "exclamationmark.triangle")
        .accessibilityIdentifier("portPreview.error")
      Spacer(minLength: 0)
      if notice.offersReload {
        Button("Reload") { Task { await model.reload() } }
          .font(.footnote.weight(.semibold))
          .accessibilityIdentifier("portPreview.noticeReload")
      }
    }
    .padding(12)
    .background(.regularMaterial, in: .rect(cornerRadius: 12))
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
  }
}
