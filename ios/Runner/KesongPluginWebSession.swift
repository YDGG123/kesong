import Flutter
import UIKit
import WebKit

/// 插件隔离网页登录 / 安全验证弹层（`com.yd.kesong.music/web_session`）。
/// iOS 使用 `WKWebsiteDataStore.nonPersistent()`，不共享 App/其他插件的 Cookie；宿主不注入账号脚本、不代填。
/// `mode=captcha` 时以紧凑卡片展示验证页，通过只读检测跳转或成功文案后自动关闭，不提供手动「已完成」按钮。
/// 结束条件 cookie / urlPrefix / 按钮为 OR；用户取消 -> `cancelled`，超时 -> `timeout`。
final class KesongPluginWebSession: NSObject {
  private let channel: FlutterMethodChannel
  private var activeController: KesongWebSessionController?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.yd.kesong.music/web_session", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    guard call.method == "open" else {
      result(FlutterMethodNotImplemented)
      return
    }
    if activeController != nil {
      result(FlutterError(code: "unavailable", message: "已有登录网页正在进行", details: nil))
      return
    }
    guard let args = call.arguments as? [String: Any] else {
      result(FlutterError(code: "invalid-argument", message: "登录网页参数不合法", details: nil))
      return
    }
    guard let rawUrl = args["url"] as? String,
      let url = URL(string: rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)),
      url.scheme?.lowercased() == "https",
      let host = url.host, !host.isEmpty
    else {
      result(FlutterError(code: "invalid-argument", message: "登录网页地址仅支持 HTTPS", details: nil))
      return
    }
    let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let effectiveTitle = (title?.isEmpty == false) ? title! : "登录"
    let userAgent = (args["userAgent"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let captchaMode = ((args["mode"] as? String) ?? "").lowercased() == "captcha"
    let finish = args["finish"] as? [String: Any] ?? [:]
    let cookie = (finish["cookie"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let urlPrefix = (finish["urlPrefix"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let button = captchaMode ? nil : (finish["button"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let prefix = urlPrefix, !prefix.isEmpty, !prefix.hasPrefix("https://") {
      result(FlutterError(code: "invalid-argument", message: "finish.urlPrefix 必须以 https:// 开头", details: nil))
      return
    }
    let rawTimeout = (args["timeoutMs"] as? NSNumber)?.doubleValue ?? 600000
    let timeoutMs = min(max(rawTimeout, 1000), 900000)
    guard let presenter = Self.topPresenter() else {
      result(FlutterError(code: "unavailable", message: "当前页面不可用", details: nil))
      return
    }

    let controller = KesongWebSessionController(
      url: url,
      title: effectiveTitle,
      userAgent: (userAgent?.isEmpty == false) ? userAgent : nil,
      finishCookie: (cookie?.isEmpty == false) ? cookie : nil,
      finishUrlPrefix: (urlPrefix?.isEmpty == false) ? urlPrefix : nil,
      finishButton: (button?.isEmpty == false) ? button : nil,
      captchaMode: captchaMode,
      timeoutMs: timeoutMs
    )
    activeController = controller
    controller.onFinish = { [weak self] outcome in
      self?.activeController = nil
      switch outcome {
      case .success(let url, let cookies):
        result(["url": url, "cookies": cookies])
      case .cancelled:
        result(FlutterError(code: "cancelled", message: "已取消网页登录", details: nil))
      case .timeout:
        result(FlutterError(code: "timeout", message: "网页登录超时", details: nil))
      case .failed(let message):
        result(FlutterError(code: "unavailable", message: message, details: nil))
      }
    }
    controller.modalPresentationStyle = captchaMode ? .overFullScreen : .fullScreen
    controller.modalTransitionStyle = captchaMode ? .crossDissolve : .coverVertical
    presenter.present(controller, animated: true)
  }

  /// 若 App 即将销毁/引擎重建，结束进行中的弹层，避免 Dart 侧等待永久挂起。
  func dispose() {
    activeController?.cancelFromHost()
    activeController = nil
  }

  private static func topPresenter() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
    let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow })
      ?? scenes.flatMap { $0.windows }.first
    guard var top = window?.rootViewController else { return nil }
    while let presented = top.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    return top
  }
}

private enum KesongWebSessionOutcome {
  case success(url: String, cookies: [String: String])
  case cancelled
  case timeout
  case failed(message: String)
}

private final class KesongWebSessionController: UIViewController, WKNavigationDelegate, WKUIDelegate {
  private let initialUrl: URL
  private let pageTitle: String
  private let userAgent: String?
  private let finishCookie: String?
  private let finishUrlPrefix: String?
  private let finishButton: String?
  private let captchaMode: Bool
  private let timeoutMs: Double

  var onFinish: ((KesongWebSessionOutcome) -> Void)?

  private var webView: WKWebView!
  private var timer: Timer?
  private var timeoutWork: DispatchWorkItem?
  private var finished = false
  private var currentURLString: String
  private var initialPageLoaded = false
  private var initialPageURL = ""
  private var captchaBaselineProbed = false
  private var captchaBaselineHit = false
  private var captchaProbeInFlight = false

  init(
    url: URL,
    title: String,
    userAgent: String?,
    finishCookie: String?,
    finishUrlPrefix: String?,
    finishButton: String?,
    captchaMode: Bool,
    timeoutMs: Double
  ) {
    self.initialUrl = url
    self.currentURLString = url.absoluteString
    self.pageTitle = title
    self.userAgent = userAgent
    self.finishCookie = finishCookie
    self.finishUrlPrefix = finishUrlPrefix
    self.finishButton = finishButton
    self.captchaMode = captchaMode
    self.timeoutMs = timeoutMs
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    finishCleanup()
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = captchaMode
      ? UIColor.black.withAlphaComponent(0.34)
      : .systemBackground

    let content: UIView
    if captchaMode {
      let card = UIView()
      card.translatesAutoresizingMaskIntoConstraints = false
      card.backgroundColor = .systemBackground
      card.layer.cornerRadius = 24
      card.layer.cornerCurve = .continuous
      card.clipsToBounds = true
      view.addSubview(card)
      NSLayoutConstraint.activate([
        card.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
        card.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
        card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        card.heightAnchor.constraint(equalTo: view.heightAnchor, multiplier: 0.64),
        card.heightAnchor.constraint(lessThanOrEqualToConstant: 540),
      ])
      content = card
    } else {
      content = view
    }

    let bar = UIView()
    bar.translatesAutoresizingMaskIntoConstraints = false
    bar.backgroundColor = .secondarySystemBackground
    content.addSubview(bar)

    let titleLabel = UILabel()
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.text = pageTitle
    titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
    titleLabel.lineBreakMode = .byTruncatingTail
    bar.addSubview(titleLabel)

    let cancelButton = UIButton(type: .system)
    cancelButton.translatesAutoresizingMaskIntoConstraints = false
    cancelButton.setTitle(captchaMode ? "关闭" : "取消", for: .normal)
    cancelButton.titleLabel?.font = .systemFont(ofSize: 15)
    cancelButton.addTarget(self, action: #selector(onCancelTapped), for: .touchUpInside)
    bar.addSubview(cancelButton)

    var rightAnchor = bar.trailingAnchor
    var rightInset: CGFloat = -12
    if let finishButton = finishButton {
      let doneButton = UIButton(type: .system)
      doneButton.translatesAutoresizingMaskIntoConstraints = false
      doneButton.setTitle(finishButton, for: .normal)
      doneButton.titleLabel?.font = .systemFont(ofSize: 15, weight: .semibold)
      doneButton.addTarget(self, action: #selector(onDoneTapped), for: .touchUpInside)
      bar.addSubview(doneButton)
      NSLayoutConstraint.activate([
        doneButton.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
        doneButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
      ])
      rightAnchor = doneButton.leadingAnchor
      rightInset = -8
    }

    let config = WKWebViewConfiguration()
    config.websiteDataStore = WKWebsiteDataStore.nonPersistent()
    if captchaMode {
      // 只做完成信号观察：页面调用 window.close() 时转成宿主可识别的完成地址，不改验证流程。
      let hook = WKUserScript(
        source: "try{window.close=function(){try{window.location.href='kesong-captcha://done';}catch(e){}};}catch(e){}",
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
      )
      config.userContentController.addUserScript(hook)
    }
    let web = WKWebView(frame: .zero, configuration: config)
    web.translatesAutoresizingMaskIntoConstraints = false
    web.navigationDelegate = self
    web.uiDelegate = self
    if let userAgent = userAgent, !userAgent.isEmpty {
      web.customUserAgent = userAgent
    }
    webView = web
    content.addSubview(web)

    if captchaMode {
      NSLayoutConstraint.activate([
        bar.topAnchor.constraint(equalTo: content.topAnchor),
        bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
        bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        bar.heightAnchor.constraint(equalToConstant: 48),

        cancelButton.trailingAnchor.constraint(equalTo: rightAnchor, constant: rightInset),
        cancelButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

        titleLabel.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 14),
        titleLabel.trailingAnchor.constraint(equalTo: cancelButton.leadingAnchor, constant: -8),
        titleLabel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

        web.topAnchor.constraint(equalTo: bar.bottomAnchor),
        web.leadingAnchor.constraint(equalTo: content.leadingAnchor),
        web.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        web.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      ])
    } else {
      let guide = view.safeAreaLayoutGuide
      NSLayoutConstraint.activate([
        bar.topAnchor.constraint(equalTo: guide.topAnchor),
        bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
        bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        bar.heightAnchor.constraint(equalToConstant: 48),

        cancelButton.trailingAnchor.constraint(equalTo: rightAnchor, constant: rightInset),
        cancelButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

        titleLabel.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
        titleLabel.trailingAnchor.constraint(equalTo: cancelButton.leadingAnchor, constant: -8),
        titleLabel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),

        web.topAnchor.constraint(equalTo: bar.bottomAnchor),
        web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
        web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      ])
    }

    let scheduled = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
      self?.evaluateFinish()
    }
    RunLoop.main.add(scheduled, forMode: .common)
    timer = scheduled

    let work = DispatchWorkItem { [weak self] in
      self?.finish(.timeout)
    }
    timeoutWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + timeoutMs / 1000.0, execute: work)

    webView.load(URLRequest(url: initialUrl))
  }

  @objc private func onCancelTapped() {
    finish(.cancelled)
  }

  @objc private func onDoneTapped() {
    finishSuccess()
  }

  /// 宿主主动关闭（引擎销毁等），按取消结束。
  func cancelFromHost() {
    finish(.cancelled)
  }

  private static let captchaProbeJS = """
  (function(){
    try {
      if (!document.body) return 'pending';
      var exact = /^(验证成功|验证通过|验证已完成|已完成验证|安全验证成功|通过验证|验证完成)[!！。.，,：:\\s]*$/;
      var follow = /^(验证成功|验证通过|验证已完成|已完成验证|安全验证成功|通过验证|验证完成)[!！。.，,：:\\s]+(请|即将|正在|您|返回|关闭|继续)/;
      var isSuccess = function(s) { return exact.test(s) || follow.test(s); };
      if (isSuccess((document.title || '').trim())) return 'success';
      var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null);
      var node;
      while ((node = walker.nextNode())) {
        var text = (node.nodeValue || '').trim();
        if (!text || text.length > 24 || !isSuccess(text)) continue;
        var el = node.parentElement;
        if (!el || el.offsetParent === null) continue;
        var rect = el.getBoundingClientRect();
        if (rect.width > 0 && rect.height > 0) return 'success';
      }
      return 'pending';
    } catch (e) { return 'pending'; }
  })();
  """

  private func normalizedURL(_ raw: String) -> String {
    if let idx = raw.firstIndex(of: "#") { return String(raw[..<idx]) }
    return raw
  }

  private func isTrustedTencentHost(_ url: URL?) -> Bool {
    guard let host = url?.host?.lowercased(), !host.isEmpty else { return false }
    let domains = ["qq.com", "tencent.com", "qcloud.com", "gtimg.com"]
    for domain in domains {
      if host == domain || host.hasSuffix(".\(domain)") { return true }
    }
    return false
  }

  private func probeCaptchaSuccess() {
    guard captchaMode, initialPageLoaded, !finished, !captchaProbeInFlight else { return }
    captchaProbeInFlight = true
    webView.evaluateJavaScript(Self.captchaProbeJS) { [weak self] result, _ in
      DispatchQueue.main.async {
        guard let self = self else { return }
        self.captchaProbeInFlight = false
        guard !self.finished, self.captchaMode, self.initialPageLoaded else { return }
        let hit = (result as? String) == "success"
        if !self.captchaBaselineProbed {
          self.captchaBaselineProbed = true
          self.captchaBaselineHit = hit
          return
        }
        if hit && !self.captchaBaselineHit {
          self.finishSuccess()
        }
      }
    }
  }

  private func evaluateFinish() {
    guard !finished else { return }
    let current = currentURLString
    if captchaMode {
      guard initialPageLoaded else { return }
      if normalizedURL(current) != normalizedURL(initialPageURL),
        isTrustedTencentHost(URL(string: current))
      {
        finishSuccess()
        return
      }
      probeCaptchaSuccess()
      return
    }
    if let prefix = finishUrlPrefix, !prefix.isEmpty, current.hasPrefix(prefix) {
      finishSuccess()
      return
    }
    guard let cookieName = finishCookie, !cookieName.isEmpty else { return }
    webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
      guard let self = self, !self.finished else { return }
      if cookies.contains(where: { $0.name == cookieName }) {
        DispatchQueue.main.async {
          self.finishSuccess()
        }
      }
    }
  }

  private func finishSuccess() {
    guard !finished else { return }
    let url = currentURLString
    webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
      var map: [String: String] = [:]
      for cookie in cookies {
        map[cookie.name] = cookie.value
      }
      DispatchQueue.main.async {
        self?.finish(.success(url: url, cookies: map))
      }
    }
  }

  private func finish(_ outcome: KesongWebSessionOutcome) {
    if finished { return }
    finished = true
    finishCleanup()
    let callback = onFinish
    onFinish = nil
    if presentingViewController != nil {
      dismiss(animated: captchaMode) {
        callback?(outcome)
      }
    } else {
      callback?(outcome)
    }
  }

  private func finishCleanup() {
    timer?.invalidate()
    timer = nil
    timeoutWork?.cancel()
    timeoutWork = nil
    webView?.navigationDelegate = nil
    webView?.uiDelegate = nil
    webView?.stopLoading()
  }

  // MARK: - WKNavigationDelegate

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationResponse: WKNavigationResponse,
    decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    if captchaMode,
      !initialPageLoaded,
      let http = navigationResponse.response as? HTTPURLResponse,
      http.statusCode >= 400
    {
      let status = http.statusCode
      decisionHandler(.cancel)
      finish(.failed(message: "安全验证页面打不开（HTTP \(status)），请稍后重试或改用扫码登录"))
      return
    }
    decisionHandler(.allow)
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = navigationAction.request.url else {
      decisionHandler(.cancel)
      return
    }
    let scheme = url.scheme?.lowercased() ?? ""
    if scheme == "https" || url.absoluteString == "about:blank" {
      if captchaMode,
        navigationAction.targetFrame?.isMainFrame == true,
        initialPageLoaded,
        normalizedURL(url.absoluteString) != normalizedURL(initialPageURL),
        !isTrustedTencentHost(url)
      {
        decisionHandler(.cancel)
        return
      }
      decisionHandler(.allow)
      return
    }
    if captchaMode {
      let callbackSchemes: Set<String> = ["kesong-captcha", "qqmusic", "tencentmusic", "mqq", "mqqapi"]
      if callbackSchemes.contains(scheme) {
        decisionHandler(.cancel)
        finishSuccess()
        return
      }
    }
    decisionHandler(.cancel)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    if let current = webView.url?.absoluteString {
      currentURLString = current
    }
    if captchaMode && !initialPageLoaded {
      initialPageLoaded = true
      initialPageURL = currentURLString
      probeCaptchaSuccess()
      return
    }
    if captchaMode, initialPageLoaded,
      normalizedURL(currentURLString) != normalizedURL(initialPageURL),
      isTrustedTencentHost(URL(string: currentURLString))
    {
      finishSuccess()
      return
    }
    evaluateFinish()
  }

  func webViewDidClose(_ webView: WKWebView) {
    if captchaMode { finishSuccess() }
  }

  func webView(
    _ webView: WKWebView,
    didStartProvisionalNavigation navigation: WKNavigation!
  ) {
    if let current = webView.url?.absoluteString {
      currentURLString = current
    }
  }

  // MARK: - WKUIDelegate

  func webView(
    _ webView: WKWebView,
    createWebViewWith configuration: WKWebViewConfiguration,
    for navigationAction: WKNavigationAction,
    windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
      webView.load(URLRequest(url: url))
    }
    return nil
  }
}
