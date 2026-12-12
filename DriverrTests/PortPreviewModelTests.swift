import DriverrCore
import DriverrSSH
import Foundation
import SwiftUI
import Testing
import UIKit
import WebKit

@testable import Driverr

/// The port preview's web view, loading a page through a real `PortForwarder` over the fake
/// transport.
@MainActor
@Suite("Port preview", .timeLimit(.minutes(1)))
struct PortPreviewModelTests {
  /// A connected fake transport, as the app's `-uiTesting` launch has.
  private func connectedTransport() async throws -> FakeSSHTransport {
    let transport = FakeSSHTransport()
    try await transport.connect(
      to: DriverrCore.Host(name: "fake", hostname: "workbox", username: "carson"),
      hostKeyValidator: TrustAll())
    try await transport.authenticate(.password("x"))
    return transport
  }

  /// The measurement behind the Info.plist decision: whether App Transport Security lets a
  /// `WKWebView` load plain `http://127.0.0.1` with no exception. A refusal names its error
  /// code, so an ATS block (`NSURLErrorAppTransportSecurityRequiresSecureConnection`, -1022)
  /// cannot pass for a connect failure.
  @Test("a web view loads the forwarded page over plain http on the loopback")
  func aWebViewLoadsTheForwardedPage() async throws {
    let transport = try await connectedTransport()
    let forwarder = try await PortForwarder.open(port: 3000, over: transport)
    let webView = WKWebView(frame: CGRect(origin: .zero, size: HostedProbe.phone))
    let host = UIViewController()
    host.view.addSubview(webView)
    let window = UIWindow(
      windowScene: UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        .first!)
    window.frame = CGRect(origin: .zero, size: HostedProbe.phone)
    window.rootViewController = host
    window.makeKeyAndVisible()
    let outcome = await WebLoad.run(webView, url: forwarder.localURL, within: .seconds(30))
    window.isHidden = true
    await forwarder.close()

    guard case .finished = outcome else {
      Issue.record("The page did not load: \(outcome)")
      return
    }
    let text = try await webView.evaluateJavaScript("document.body.innerText") as? String
    #expect(text?.contains("Driverr test page on port 3000") == true)
  }
}

extension PortPreviewModelTests {
  /// A model whose forwards open over `transport`, and the ports it remembered.
  private func model(
    over transport: FakeSSHTransport, port: Int = 3000, hostName: String = "workbox"
  ) -> (PortPreviewModel, RememberedPorts) {
    let remembered = RememberedPorts()
    let model = PortPreviewModel(
      hostName: hostName,
      port: port,
      openForward: { try await PortForwarder.open(port: $0, over: transport) },
      remember: { remembered.ports.append($0) }
    )
    return (model, remembered)
  }

  /// Whether anything answers on `url` now: a request through the forward, or a refused
  /// connect once it has closed.
  private func answers(_ url: URL) async -> Bool {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 5
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    guard let (data, _) = try? await session.data(from: url) else { return false }
    return String(decoding: data, as: UTF8.self).contains("Driverr test page")
  }

  @Test("Open shows the page on the forward's local port and remembers the port")
  func openShowsThePage() async throws {
    let transport = try await connectedTransport()
    let (model, remembered) = model(over: transport, port: 5173)
    await model.open()
    #expect(model.phase == .showing)
    let page = try #require(model.page)
    #expect(page.host() == "127.0.0.1")
    #expect(page.port != nil && page.port != 5173)
    #expect(await answers(page))
    #expect(remembered.ports == [5173])
    #expect(model.openPort == 5173)
    await model.close()
  }

  @Test("a refused port stays on the port field with the reason, and is not remembered")
  func aRefusalStaysOnTheField() async throws {
    let transport = try await connectedTransport()
    await transport.refusePort(3000)
    let (model, remembered) = model(over: transport)
    await model.open()
    #expect(model.phase == .failed(.portUnreachable(host: "workbox", port: 3000)))
    #expect(model.page == nil)
    #expect(remembered.ports.isEmpty)
    // Editing the port clears the reason.
    model.portText = "3001"
    #expect(model.phase == .choosingPort)
  }

  @Test("the port field takes only a port")
  func theFieldTakesOnlyAPort() async throws {
    let transport = try await connectedTransport()
    let (model, _) = model(over: transport)
    #expect(model.canOpen)
    model.portText = "70000"
    #expect(!model.canOpen)
    await model.open()
    #expect(model.phase == .choosingPort)
    #expect(await transport.forwardedPorts.isEmpty)
  }

  @Test("closing ends the forward, so the local port stops answering")
  func closeEndsTheForward() async throws {
    let transport = try await connectedTransport()
    let (model, _) = model(over: transport)
    await model.open()
    let page = try #require(model.page)
    #expect(await answers(page))
    await model.close()
    #expect(!model.isForwarding)
    #expect(await !answers(page))
    // Nothing reopens after a close.
    await model.reopen()
    #expect(!model.isForwarding)
  }

  @Test("the background closes the forward and coming back opens a new one at the same page")
  func backgroundThenActiveReopensAtTheSamePage() async throws {
    let transport = try await connectedTransport()
    let (model, _) = model(over: transport)
    await model.open()
    let first = try #require(model.page)
    model.visited(URL(string: "/docs/start?tab=2", relativeTo: first)!.absoluteURL)

    await model.suspend()
    #expect(!model.isForwarding)
    #expect(model.phase == .showing)
    #expect(await !answers(first))

    await model.reopen()
    let second = try #require(model.page)
    #expect(model.isForwarding)
    #expect(second.port != first.port)
    #expect(second.path() == "/docs/start")
    #expect(second.query() == "tab=2")
    #expect(await answers(second))
    #expect(model.notice == nil)
    await model.close()
  }

  @Test("a lost link closes the forward and says the way back, with no Reload")
  func aLostLinkSaysTheWayBack() async throws {
    let transport = try await connectedTransport()
    let (model, _) = model(over: transport, hostName: "Desk")
    await model.open()
    await model.linkLost()
    #expect(
      model.notice
        == .init(
          text: "Driverr lost the connection to Desk. Tap Done, then reconnect.",
          offersReload: false))
    #expect(!model.isForwarding)

    // The link coming back opens a new forward and clears the notice.
    await model.reopen()
    #expect(model.isForwarding)
    #expect(model.notice == nil)
    await model.close()
  }

  @Test("a reopen with the host not connected says the way back, with no Reload")
  func aReopenWithNoLinkSaysTheWayBack() async throws {
    let transport = try await connectedTransport()
    let link = Link()
    let model = PortPreviewModel(
      hostName: "Desk",
      port: 3000,
      openForward: { port in
        guard link.isUp else { throw AppError.notConnected(host: "Desk") }
        return try await PortForwarder.open(port: port, over: transport)
      }
    )
    await model.open()
    await model.suspend()
    link.isUp = false
    await model.reopen()
    #expect(model.notice?.offersReload == false)
    #expect(model.notice?.text.contains("Tap Done, then reconnect.") == true)
    await model.close()
  }

  @Test("Cancel during the first open ends it with no forward and no error")
  func aCloseDuringOpenLeavesNothingOpen() async throws {
    let transport = try await connectedTransport()
    let gate = OpenGate()
    let model = PortPreviewModel(
      hostName: "workbox",
      port: 3000,
      openForward: { port in
        await gate.wait()
        return try await PortForwarder.open(port: port, over: transport)
      }
    )
    let opening = Task { await model.open() }
    await gate.waitUntilHeld()
    await model.close()
    await gate.release()
    await opening.value
    #expect(!model.isForwarding)
    #expect(model.notice == nil)
    if case .failed = model.phase { Issue.record("A close during the open showed an error") }
    #expect(await transport.openForwardCount == 0)
  }

  @Test("the background landing during the first open leaves the port field with no error")
  func aSuspendDuringOpenIsNotAnError() async throws {
    let transport = try await connectedTransport()
    let gate = OpenGate()
    let model = PortPreviewModel(
      hostName: "workbox",
      port: 3000,
      openForward: { port in
        await gate.wait()
        return try await PortForwarder.open(port: port, over: transport)
      }
    )
    let opening = Task { await model.open() }
    await gate.waitUntilHeld()
    #expect(model.phase == .opening)
    await model.suspend()
    await gate.release()
    await opening.value
    #expect(model.phase == .choosingPort)
    #expect(!model.isForwarding)
    #expect(await transport.openForwardCount == 0)
  }

  @Test("a reopen the host refuses leaves the page with the reason")
  func aRefusedReopenShowsANotice() async throws {
    let transport = try await connectedTransport()
    let (model, _) = model(over: transport, hostName: "Desk")
    await model.open()
    await model.suspend()
    await transport.refusePort(3000)
    await model.reopen()
    // Named as the host list names it, not by the address the transport used.
    let refusal = AppError.portUnreachable(host: "Desk", port: 3000)
    #expect(model.notice == .init(text: refusal.errorDescription!, offersReload: true))
    #expect(model.phase == .showing)
  }
}

/// Whether the host is connected, changed after the closure that reads it is made. A box,
/// because a captured `var` mutated after capture by a sendable closure is a warning.
@MainActor
private final class Link {
  var isUp = true
}

@MainActor
private final class RememberedPorts {
  var ports: [Int] = []
}

private struct TrustAll: HostKeyValidator {
  func validate(_ key: SSHHostKey, for host: DriverrCore.Host) async -> HostKeyDecision { .trust }
}

/// One navigation's outcome, with the error's domain and code when it failed.
@MainActor
final class WebLoad: NSObject, WKNavigationDelegate {
  enum Outcome: Equatable, CustomStringConvertible {
    case finished
    case failed(domain: String, code: Int, text: String)
    case timedOut

    var description: String {
      switch self {
      case .finished: "finished"
      case let .failed(domain, code, text): "failed \(domain) \(code): \(text)"
      case .timedOut: "timed out"
      }
    }
  }

  private var continuation: CheckedContinuation<Outcome, Never>?

  /// Loads `url` and answers how it ended, or `timedOut` once `limit` passes.
  static func run(_ webView: WKWebView, url: URL, within limit: Duration) async -> Outcome {
    let load = WebLoad()
    webView.navigationDelegate = load
    let timer = Task { @MainActor in
      try? await Task.sleep(for: limit)
      load.settle(.timedOut)
    }
    let outcome = await withCheckedContinuation { continuation in
      load.continuation = continuation
      webView.load(URLRequest(url: url))
    }
    timer.cancel()
    webView.navigationDelegate = nil
    return outcome
  }

  private func settle(_ outcome: Outcome) {
    continuation?.resume(returning: outcome)
    continuation = nil
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    settle(.finished)
  }

  func webView(
    _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error
  ) {
    let error = error as NSError
    settle(.failed(domain: error.domain, code: error.code, text: error.localizedDescription))
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: any Error
  ) {
    let error = error as NSError
    settle(.failed(domain: error.domain, code: error.code, text: error.localizedDescription))
  }
}

/// Holds one `openForward` until the test releases it.
private actor OpenGate {
  private var held: CheckedContinuation<Void, Never>?
  private var watchers: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    await withCheckedContinuation { continuation in
      held = continuation
      for watcher in watchers { watcher.resume() }
      watchers = []
    }
  }

  func waitUntilHeld() async {
    if held != nil { return }
    await withCheckedContinuation { watchers.append($0) }
  }

  func release() {
    held?.resume()
    held = nil
  }
}

/// The sheet in a real window, for the wiring between its lifetime and the model's.
@MainActor
@Suite("Port preview sheet lifetime", .timeLimit(.minutes(1)))
struct PortPreviewSheetLifetimeTests {
  @Test("a size-class change with the page up keeps the forward open")
  func aSizeClassChangeKeepsTheForward() async throws {
    let (model, harness, window) = try await shownPage()
    harness.isRegularWidth = true
    // A close runs in a `Task` from `onDisappear`. A sleep yields the main actor, so the
    // update and any such task run. A wait for something that must not happen needs a window.
    try await Task.sleep(for: .milliseconds(500))
    #expect(!model.isClosed)
    #expect(model.isForwarding)
    harness.isShown = false
    await waitUntil("the sheet going closes the model") { model.isClosed }
    withExtendedLifetime(window) {}
  }

  @Test("the sheet going away closes the forward")
  func theSheetGoingClosesTheForward() async throws {
    let (model, harness, window) = try await shownPage()
    harness.isShown = false
    await waitUntil("the sheet going closes the model") { model.isClosed }
    await waitUntil("the forward closes") { !model.isForwarding }
    withExtendedLifetime(window) {}
  }

  private func shownPage() async throws -> (PortPreviewModel, SheetHarness, UIWindow) {
    let transport = FakeSSHTransport()
    try await transport.connect(
      to: DriverrCore.Host(name: "fake", hostname: "workbox", username: "carson"),
      hostKeyValidator: TrustAll())
    try await transport.authenticate(.password("x"))
    let model = PortPreviewModel(
      hostName: "workbox",
      port: 3000,
      openForward: { try await PortForwarder.open(port: $0, over: transport) }
    )
    let harness = SheetHarness()
    let window = HostedProbe.window(
      SheetHarnessView(harness: harness, model: model), size: HostedProbe.pad)
    await model.open()
    #expect(model.phase == .showing)
    return (model, harness, window)
  }
}

@MainActor
@Observable
private final class SheetHarness {
  var isRegularWidth = false
  var isShown = true
}

private struct SheetHarnessView: View {
  let harness: SheetHarness
  let model: PortPreviewModel

  var body: some View {
    if harness.isShown {
      PortPreviewSheet(
        model: model, connectionPhase: { .connected }, isRegularWidth: harness.isRegularWidth)
    }
  }
}
