import DriverrCore
import DriverrSSH
import Foundation
import Observation

/// One port preview's state: the port asked for, the forward that serves it, and the page.
///
/// The forward lives only while the sheet is up, the app is in front and the link is up. Each
/// of those ending closes it, and each coming back opens a new one through `reopen()`, on a new
/// local port, at the page the reader was on.
@MainActor
@Observable
final class PortPreviewModel {
  enum Phase: Equatable {
    /// The port field is up.
    case choosingPort
    /// The first forward is opening.
    case opening
    /// The page is up. A forward may be closed behind it: see `notice`.
    case showing
    /// The first forward was refused. The port field stays up with the reason.
    case failed(AppError)
  }

  /// What went wrong behind a page that is up, and whether Reload can help.
  struct Notice: Equatable {
    let text: String
    /// `false` while the link is down: a Reload cannot reach the host, so the text says the
    /// way back instead.
    let offersReload: Bool
  }

  let hostName: String
  /// What the port field holds.
  var portText: String {
    didSet {
      if case .failed = phase, portText != oldValue { phase = .choosingPort }
    }
  }
  private(set) var phase: Phase = .choosingPort
  /// The address the web view shows. It changes on every reopen, because the listener takes a
  /// new local port each time.
  private(set) var page: URL?
  /// Bumped by Reload, so the web view loads `page` again even when it has not changed.
  private(set) var reloadCount = 0
  /// What went wrong behind a page that is up: a connection the host refused, the link
  /// dropping, or a reopen that failed. Shown over the page.
  private(set) var notice: Notice?
  /// The port the page is from, once one has opened.
  private(set) var openPort: Int?

  @ObservationIgnored private let openForward: @MainActor (Int) async throws -> PortForwarder
  @ObservationIgnored private let remember: @MainActor (Int) -> Void
  @ObservationIgnored private var forwarder: PortForwarder?
  @ObservationIgnored private var failureWatch: Task<Void, Never>?
  /// The path and query of the last page the web view finished, so a reopen lands there.
  @ObservationIgnored private var visitedPath = "/"
  /// Set by `close()`. Nothing opens after it.
  private(set) var isClosed = false
  /// Counts opens, so one that a close or a newer open overtook throws its forwarder away.
  @ObservationIgnored private var openCount = 0

  /// - Parameters:
  ///   - openForward: opens a forward on the host's current connection. Resolved per call by
  ///     the caller, because a reconnect replaces the connection's coordinator.
  ///   - remember: told the port once a forward to it has opened.
  init(
    hostName: String,
    port: Int,
    openForward: @escaping @MainActor (Int) async throws -> PortForwarder,
    remember: @escaping @MainActor (Int) -> Void = { _ in }
  ) {
    self.hostName = hostName
    portText = String(port)
    self.openForward = openForward
    self.remember = remember
  }

  /// The port in the field, or `nil` when it is not one.
  var enteredPort: Int? { PortEntry.port(from: portText) }

  var canOpen: Bool { enteredPort != nil && phase != .opening }

  /// Whether a forward is open now. For tests.
  var isForwarding: Bool { forwarder != nil }

  /// Opens the port in the field and shows its page. A refusal stays on the port field.
  func open() async {
    guard canOpen, let port = enteredPort, !isClosed else { return }
    phase = .opening
    do {
      let url = try await start(port: port)
      openPort = port
      visitedPath = "/"
      page = url
      phase = .showing
      remember(port)
    } catch AppError.cancelled {
      // A close, the background or a lost link overtook the open. Nothing went wrong to say.
      phase = .choosingPort
    } catch {
      guard !isClosed else { return }
      phase = .failed(appError(error))
    }
  }

  /// Opens a new forward for the page that is up, after a close the reader did not ask for.
  /// Does nothing on the port field, or while a forward is open.
  func reopen() async {
    guard phase == .showing, forwarder == nil, let port = openPort, !isClosed else { return }
    do {
      let url = try await start(port: port)
      notice = nil
      page = URL(string: visitedPath, relativeTo: url)?.absoluteURL ?? url
    } catch AppError.cancelled {
      // Overtaken, as in `open()`. Whatever overtook it says what it needs to.
    } catch AppError.notConnected {
      guard !isClosed else { return }
      notice = linkDownNotice
    } catch {
      guard !isClosed else { return }
      notice = problem(appError(error))
    }
  }

  /// Reload: loads the page again, or opens a new forward when none is open.
  func reload() async {
    guard phase == .showing else { return }
    if forwarder == nil {
      await reopen()
    } else {
      notice = nil
      reloadCount += 1
    }
  }

  /// Closes the forward and keeps the page on screen, for the app going to the background.
  func suspend() async {
    await closeForward()
  }

  /// Closes the forward and says the way back over the page, for the link going down.
  ///
  /// Nothing reconnects a host while this sheet is up: only a terminal scene does that. So the
  /// notice sends the reader to the host screen, and offers no Reload.
  func linkLost() async {
    await closeForward()
    if phase == .showing { notice = linkDownNotice }
  }

  /// The notice for a link that is down.
  private var linkDownNotice: Notice {
    Notice(
      text: "Driverr lost the connection to \(hostName). Tap Done, then reconnect.",
      offersReload: false)
  }

  /// Closes the forward for good, for the sheet going away.
  func close() async {
    isClosed = true
    await closeForward()
  }

  /// Records the page the web view finished on, so a reopen returns there.
  func visited(_ url: URL) {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return }
    var path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
    if let query = components.percentEncodedQuery { path += "?" + query }
    visitedPath = path
  }

  // MARK: - The forward

  private func start(port: Int) async throws -> URL {
    openCount += 1
    let attempt = openCount
    let opened = try await openForward(port)
    // A close, or a newer open, overtook this one.
    guard !isClosed, attempt == openCount, forwarder == nil else {
      await opened.close()
      throw AppError.cancelled
    }
    forwarder = opened
    watchFailures(of: opened)
    return opened.localURL
  }

  private func closeForward() async {
    // Overtakes any open still out. See `start(port:)`.
    openCount += 1
    failureWatch?.cancel()
    failureWatch = nil
    let closing = forwarder
    forwarder = nil
    await closing?.close()
  }

  private func watchFailures(of forwarder: PortForwarder) {
    failureWatch?.cancel()
    failureWatch = Task { [weak self] in
      for await failure in forwarder.failures {
        guard let self, self.forwarder === forwarder else { return }
        self.notice = self.problem(self.appError(failure))
      }
    }
  }

  /// The error to show, naming the host the way this sheet does. The transport names it by
  /// its address, and the sheet's footer by the name in the host list.
  private func appError(_ error: any Error) -> AppError {
    switch error as? AppError {
    case .portUnreachable(_, let port): .portUnreachable(host: hostName, port: port)
    case let error?: error
    case nil: .channelFailed(reason: "The port could not be opened.")
    }
  }

  private func problem(_ error: AppError) -> Notice {
    Notice(text: error.errorDescription ?? "The page could not be reached.", offersReload: true)
  }
}
