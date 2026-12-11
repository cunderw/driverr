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

  /// Page-sized on iPad from the start, for the web page that follows the port field. A
  /// sizing is read once, at presentation, so it cannot change between the two stages.
  @ViewBuilder
  var body: some View {
    if isRegularWidth {
      stack.presentationSizing(.page)
    } else {
      stack
    }
  }

  private var stack: some View {
    let isConnected = connectionPhase() == .connected
    let phase = connectionPhase()
    return NavigationStack {
      Group {
        switch model.phase {
        case .choosingPort, .opening, .failed:
          portForm
        case .showing:
          pageView
        }
      }
      .navigationBarTitleDisplayMode(.inline)
    }
    .interactiveDismissDisabled(model.phase == .opening)
    .onChange(of: scenePhase) { _, newPhase in
      switch newPhase {
      case .background: Task { await model.suspend() }
      case .active: if isConnected { Task { await model.reopen() } }
      default: break
      }
    }
    .onChange(of: isConnected) { _, connected in
      if connected {
        Task { await model.reopen() }
      } else {
        Task { await model.linkLost(Self.loss(from: phase, host: model.hostName)) }
      }
    }
    // Every way the sheet goes ends the forward: Done, Cancel, a swipe, or the root taking it
    // down.
    .onDisappear { Task { await model.close() } }
  }

  /// What a link that is not up says, from the phase it is in.
  private static func loss(from phase: ConnectionPhase?, host: String) -> AppError {
    switch phase {
    case .lost(let error), .failed(let error): error
    default: .notConnected(host: host)
    }
  }

  // MARK: - The port field

  private var portForm: some View {
    Form {
      Section {
        TextField("Port", text: $model.portText, prompt: Text(verbatim: "3000"))
          .keyboardType(.numberPad)
          .textContentType(.none)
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
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel") { dismiss() }
          .disabled(model.phase == .opening)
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
  private var pageView: some View {
    if let page = model.page {
      PortPreviewWebView(url: page, reloadCount: model.reloadCount) { model.visited($0) }
        .ignoresSafeArea(edges: .bottom)
        .overlay(alignment: .top) {
          if let notice = model.notice { noticeBanner(notice) }
        }
        // A `String`, not a localized key, which would print the port as "3,000".
        .navigationTitle(model.openPort.map { "Port " + String($0) } ?? "Port")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button {
              Task { await model.reload() }
            } label: {
              Label("Reload", systemImage: "arrow.clockwise")
            }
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
  private func noticeBanner(_ error: AppError) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      RowProblemLabel(
        error.errorDescription ?? "The page could not be reached.",
        systemImage: "exclamationmark.triangle"
      )
      .accessibilityIdentifier("portPreview.error")
      Spacer(minLength: 0)
      Button("Reload") { Task { await model.reload() } }
        .font(.footnote.weight(.semibold))
        .accessibilityIdentifier("portPreview.noticeReload")
    }
    .padding(12)
    .background(.regularMaterial, in: .rect(cornerRadius: 12))
    .padding(.horizontal, 12)
    .padding(.top, 8)
  }
}
