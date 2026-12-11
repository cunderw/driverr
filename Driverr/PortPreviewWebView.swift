import SwiftUI
import WebKit

/// The port preview's page: a `WKWebView` on the forward's local address.
///
/// It loads `url` when the URL changes, which a reopen does, and again when `reloadCount`
/// changes. It reports each page it finishes, so a reopen can return to it.
struct PortPreviewWebView: UIViewRepresentable {
  let url: URL
  let reloadCount: Int
  let onFinish: @MainActor (URL) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(onFinish: onFinish)
  }

  func makeUIView(context: Context) -> WKWebView {
    // A non-persistent store, so a dev server's cookies and cache stay with this preview.
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let webView = WKWebView(frame: .zero, configuration: configuration)
    webView.navigationDelegate = context.coordinator
    webView.allowsBackForwardNavigationGestures = true
    // On the web view itself, so a UI test finds the page's own elements under it.
    webView.accessibilityIdentifier = "portPreview.web"
    return webView
  }

  func updateUIView(_ webView: WKWebView, context: Context) {
    let coordinator = context.coordinator
    coordinator.onFinish = onFinish
    guard coordinator.loadedURL != url || coordinator.loadedReloadCount != reloadCount else {
      return
    }
    let isReloadOnly = coordinator.loadedURL == url
    coordinator.loadedURL = url
    coordinator.loadedReloadCount = reloadCount
    if isReloadOnly, webView.url != nil {
      webView.reload()
    } else {
      webView.load(URLRequest(url: url))
    }
  }

  @MainActor
  final class Coordinator: NSObject, WKNavigationDelegate {
    var onFinish: @MainActor (URL) -> Void
    var loadedURL: URL?
    var loadedReloadCount: Int?

    init(onFinish: @escaping @MainActor (URL) -> Void) {
      self.onFinish = onFinish
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      if let url = webView.url { onFinish(url) }
    }
  }
}
