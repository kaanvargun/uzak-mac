import UIKit
import WebKit

// iOS'ta Uzak, tablete göre ayarlanmış web istemcisini (uzak.vargun.net/web) tam ekran açar.
// Flutter arayüzü iOS'ta kullanılmaz: dokunmatik, jest ve oyun ayarları web istemcisinde.
let uzakWebAdres = URL(string: "https://uzak.vargun.net/web/")!

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let windowScene = scene as? UIWindowScene else { return }
    let w = UIWindow(windowScene: windowScene)
    w.backgroundColor = .black
    w.rootViewController = UzakWebVC()
    w.makeKeyAndVisible()
    window = w
  }
}

class UzakWebVC: UIViewController, WKNavigationDelegate, WKUIDelegate {
  private var web: WKWebView!
  private var hataGosteriliyor = false

  override func loadView() {
    let ayar = WKWebViewConfiguration()
    ayar.allowsInlineMediaPlayback = true
    ayar.mediaTypesRequiringUserActionForPlayback = []
    ayar.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1 UzakiOS"
    if #available(iOS 15.4, *) { ayar.preferences.isElementFullscreenEnabled = true }
    ayar.preferences.javaScriptCanOpenWindowsAutomatically = true
    ayar.websiteDataStore = .default()

    web = WKWebView(frame: .zero, configuration: ayar)
    web.navigationDelegate = self
    web.uiDelegate = self
    web.allowsBackForwardNavigationGestures = false
    web.allowsLinkPreview = false
    web.isOpaque = false
    web.backgroundColor = .black
    web.scrollView.backgroundColor = .black
    web.scrollView.bounces = false
    web.scrollView.contentInsetAdjustmentBehavior = .never
    if #available(iOS 16.4, *) { web.isInspectable = true }
    view = web
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    UIApplication.shared.isIdleTimerDisabled = true
    web.load(URLRequest(url: uzakWebAdres))
    NotificationCenter.default.addObserver(
      self, selector: #selector(onaGeldi), name: UIApplication.didBecomeActiveNotification, object: nil)
  }

  @objc private func onaGeldi() {
    if hataGosteriliyor { yukle() }
  }

  private func yukle() {
    hataGosteriliyor = false
    web.load(URLRequest(url: uzakWebAdres, cachePolicy: .reloadRevalidatingCacheData))
  }

  override var prefersStatusBarHidden: Bool { true }
  override var prefersHomeIndicatorAutoHidden: Bool { true }
  override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

  // Dış bağlantılar Safari'de açılır; uzak.vargun.net içinde kalır.
  func webView(
    _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = navigationAction.request.url else { return decisionHandler(.allow) }
    let sema = url.scheme?.lowercased() ?? ""
    if sema == "about" || sema == "blob" || sema == "data" { return decisionHandler(.allow) }
    let ic = (sema == "https" || sema == "http") && (url.host?.hasSuffix("vargun.net") ?? false)
    if ic { return decisionHandler(.allow) }
    UIApplication.shared.open(url)
    decisionHandler(.cancel)
  }

  // target=_blank / window.open
  func webView(
    _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
    for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if let url = navigationAction.request.url {
      if url.host?.hasSuffix("vargun.net") ?? false { webView.load(navigationAction.request) }
      else { UIApplication.shared.open(url) }
    }
    return nil
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    hataGoster(error)
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
  ) {
    hataGoster(error)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { yukle() }

  private func hataGoster(_ error: Error) {
    let e = error as NSError
    if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
    hataGosteriliyor = true
    let html = """
      <!doctype html><meta name=viewport content="width=device-width,initial-scale=1">
      <body style="margin:0;height:100vh;display:flex;flex-direction:column;align-items:center;justify-content:center;
      background:#0b0f16;color:#e6ebf2;font:17px -apple-system,sans-serif;text-align:center;gap:16px">
      <div style="font-size:22px;font-weight:600">Bağlantı yok</div>
      <div style="opacity:.7;max-width:320px">İnternete bağlanınca Uzak kendiliğinden açılır.</div>
      <a href="\(uzakWebAdres.absoluteString)" style="padding:12px 28px;border-radius:12px;background:#3b82f6;color:#fff;
      text-decoration:none;font-weight:600">Tekrar dene</a></body>
      """
    web.loadHTMLString(html, baseURL: nil)
  }

  // JS alert / confirm / prompt
  func webView(
    _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
    initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void
  ) {
    let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
    a.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in completionHandler() })
    present(a, animated: true)
  }

  func webView(
    _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
    initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void
  ) {
    let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
    a.addAction(UIAlertAction(title: "Vazgeç", style: .cancel) { _ in completionHandler(false) })
    a.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in completionHandler(true) })
    present(a, animated: true)
  }

  func webView(
    _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
    defaultText: String?, initiatedByFrame frame: WKFrameInfo,
    completionHandler: @escaping (String?) -> Void
  ) {
    let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
    a.addTextField { $0.text = defaultText }
    a.addAction(UIAlertAction(title: "Vazgeç", style: .cancel) { _ in completionHandler(nil) })
    a.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in
      completionHandler(a.textFields?.first?.text)
    })
    present(a, animated: true)
  }

  @available(iOS 15.0, *)
  func webView(
    _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
    decisionHandler: @escaping (WKPermissionDecision) -> Void
  ) {
    decisionHandler(.prompt)
  }
}
