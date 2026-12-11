import DriverrCore
import DriverrSSH
import Foundation
import Testing
import UIKit
import WebKit

@testable import Driverr

/// The port preview's web view, loading a page through a real `PortForwarder` over the fake
/// transport.
@MainActor
@Suite("Port preview")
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
    let outcome = await WebLoad.run(webView, url: forwarder.localURL, within: .seconds(10))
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
