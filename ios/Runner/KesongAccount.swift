import Flutter
import Security
import UIKit
import WebKit

/// 账号凭证的钥匙串读写 + 原生安全验证/官方网页登录。
///
/// token 只放 Keychain（kSecClassGenericPassword），不落 UserDefaults；
/// 人机验证在应用内 WKWebView 里由用户本人完成，不自动绕过。
final class KesongAccount: NSObject {
    private let channel: FlutterMethodChannel
    private let serviceName = "com.yd.kesong.music.account"
    private let accountName = "session"
    private var pendingResult: FlutterResult?

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "com.yd.kesong.music/account", binaryMessenger: messenger)
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result: result)
        }
    }

    private func baseQuery() -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: accountName
        ]
    }

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "save":
            guard let token = args["token"] as? String, !token.isEmpty else {
                result(FlutterError(code: "bad_args", message: "缺少 token", details: nil))
                return
            }
            let payload: [String: Any] = [
                "token": token,
                "userid": args["userid"] as? String ?? "",
                "nickname": args["nickname"] as? String ?? "",
                "avatar": args["avatar"] as? String ?? ""
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: payload) else {
                result(FlutterError(code: "encode", message: "凭证序列化失败", details: nil))
                return
            }
            SecItemDelete(baseQuery() as CFDictionary)
            var query = baseQuery()
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(query as CFDictionary, nil)
            if status == errSecSuccess {
                // Dart 侧按 invokeMethod<bool> 读取，与安卓通道保持一致。
                result(true)
            } else {
                result(FlutterError(code: "keychain", message: "钥匙串写入失败：\(status)", details: nil))
            }
        case "load":
            var query = baseQuery()
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            guard status == errSecSuccess, let data = item as? Data,
                  let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                result(["token": "", "userid": "", "nickname": "", "avatar": ""])
                return
            }
            result([
                "token": payload["token"] as? String ?? "",
                "userid": payload["userid"] as? String ?? "",
                "nickname": payload["nickname"] as? String ?? "",
                "avatar": payload["avatar"] as? String ?? ""
            ])
        case "clear":
            SecItemDelete(baseQuery() as CFDictionary)
            result(true)
        case "riskVerify":
            guard let txAppId = args["txAppId"] as? String, !txAppId.isEmpty else {
                result(FlutterError(code: "bad_args", message: "缺少验证配置", details: nil))
                return
            }
            presentRiskVerify(txAppId: txAppId, result: result)
        case "loginWeb":
            presentWebLogin(result: result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow })
            ?? scenes.flatMap { $0.windows }.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        if let nav = top as? UINavigationController {
            top = nav.visibleViewController ?? top
        }
        if let tab = top as? UITabBarController {
            top = tab.selectedViewController ?? top
        }
        return top
    }

    private func presentRiskVerify(txAppId: String, result: @escaping FlutterResult) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let host = self.topViewController() else {
                result(FlutterError(code: "no_window", message: "当前没有可用的窗口", details: nil))
                return
            }
            let controller = KesongRiskVerifyController(txAppId: txAppId)
            controller.modalPresentationStyle = .pageSheet
            controller.onFinish = { outcome in
                switch outcome {
                case .success(let info):
                    result(info)
                case .cancelled:
                    result(FlutterError(code: "cancelled", message: "已取消人机验证", details: nil))
                case .failure(let message):
                    result(FlutterError(code: "risk_failed", message: message, details: nil))
                }
            }
            host.present(controller, animated: true)
        }
    }

    private func presentWebLogin(result: @escaping FlutterResult) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let host = self.topViewController() else {
                result(FlutterError(code: "no_window", message: "当前没有可用的窗口", details: nil))
                return
            }
            let controller = KesongWebLoginController()
            controller.modalPresentationStyle = .fullScreen
            controller.onFinish = { outcome in
                switch outcome {
                case .success(let info):
                    result(info)
                case .cancelled:
                    result(FlutterError(code: "cancelled", message: "已取消登录", details: nil))
                case .failure(let message):
                    result(FlutterError(code: "login_failed", message: message, details: nil))
                }
            }
            host.present(controller, animated: true)
        }
    }
}

/// 腾讯人机验证：加载 TCaptcha.js，用户完成后用自定义 scheme 把 ticket/randstr 带回来。
final class KesongRiskVerifyController: UIViewController, WKNavigationDelegate {
    enum Outcome {
        case success([String: String])
        case cancelled
        case failure(String)
    }

    var onFinish: ((Outcome) -> Void)?
    private let txAppId: String
    private var webView: WKWebView!
    private var finished = false

    init(txAppId: String) {
        self.txAppId = txAppId
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.98, green: 0.965, blue: 0.949, alpha: 1)

        let bar = UIView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        let title = UILabel()
        title.text = "安全验证"
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.textColor = UIColor(red: 0.23, green: 0.18, blue: 0.16, alpha: 1)
        title.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(title)
        let close = UIButton(type: .system)
        close.setTitle("关闭", for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 16)
        close.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(close)

        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        view.addSubview(webView)

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 48),
            close.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -16),
            close.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            title.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let safeAppId = txAppId.replacingOccurrences(of: "'", with: "")
        let html = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1">
        <style>
        body{margin:0;font-family:-apple-system,'PingFang SC',sans-serif;background:#FAF6F2;color:#3B2F28;
        display:flex;align-items:center;justify-content:center;height:100vh;text-align:center;padding:24px;box-sizing:border-box}
        h2{font-size:20px;margin:0 0 10px}p{font-size:14px;line-height:1.6;color:#6F6057;margin:0 0 18px}
        button{height:44px;padding:0 22px;border:none;border-radius:999px;background:#A84831;color:#fff;font-size:15px;font-weight:600}
        </style>
        <script src="https://turing.captcha.qcloud.com/TCaptcha.js"></script></head>
        <body><div><h2>腾讯人机验证</h2><p id="tip">正在打开人机验证，请按页面提示操作…</p>
        <button id="retry" type="button">重新打开验证</button></div>
        <script>
        function launch(){
          var tip=document.getElementById('tip');
          if(!window.TencentCaptcha){tip.innerText='验证码脚本加载失败，请检查网络后点下面重试';return;}
          try{
            var cap=new TencentCaptcha('\(safeAppId)', function(res){
              if(Number(res.ret)===0 && res.ticket && res.randstr){
                window.location.href='kesong-captcha://ok?ticket='+encodeURIComponent(res.ticket)+'&randstr='+encodeURIComponent(res.randstr);
              } else { tip.innerText='还没有完成验证，可以再点一次重新验证'; }
            }, {type:'', showHeader:false});
            cap.show();
          }catch(e){ tip.innerText='验证组件打开失败：'+e; }
        }
        window.addEventListener('load', launch);
        document.getElementById('retry').addEventListener('click', launch);
        </script></body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://turing.captcha.qcloud.com"))
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url, url.scheme == "kesong-captcha" {
            decisionHandler(.cancel)
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            var map: [String: String] = [:]
            for item in items { map[item.name] = item.value ?? "" }
            finish(.success(map))
            return
        }
        decisionHandler(.allow)
    }

    private func finish(_ outcome: Outcome) {
        guard !finished else { return }
        finished = true
        let handler = onFinish
        onFinish = nil
        dismiss(animated: true) { handler?(outcome) }
    }

    @objc private func cancelTapped() { finish(.cancelled) }
}

/// 酷狗官方 H5 登录页：手机号/验证码/扫码概率都在官方页面里完成，只从 cookie 取结果。
final class KesongWebLoginController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    enum Outcome {
        case success([String: String])
        case cancelled
        case failure(String)
    }

    var onFinish: ((Outcome) -> Void)?
    private let loginURL = URL(string: "https://openapi-user.kugou.com/login/mindex.html")!
    private var webView: WKWebView!
    private var timer: Timer?
    private var finished = false
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let tipLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        let bar = UIView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        let title = UILabel()
        title.text = "酷狗登录"
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(title)
        let close = UIButton(type: .system)
        close.setTitle("取消", for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 16)
        close.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        close.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(close)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        view.addSubview(webView)

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()
        view.addSubview(spinner)
        tipLabel.text = "正在打开酷狗登录页…"
        tipLabel.font = .systemFont(ofSize: 13)
        tipLabel.textColor = .secondaryLabel
        tipLabel.textAlignment = .center
        tipLabel.numberOfLines = 0
        tipLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tipLabel)

        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 48),
            close.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            close.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            title.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            title.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            tipLabel.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 12),
            tipLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            tipLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])

        startPolling()
        clearKugouCookiesThenLoad()
    }

    deinit { timer?.invalidate() }

    private func clearKugouCookiesThenLoad() {
        let store = webView.configuration.websiteDataStore.httpCookieStore
        store.getAllCookies { [weak self] cookies in
            guard let self = self, !self.finished else { return }
            let stale = cookies.filter { $0.domain.contains("kugou.com") }
            guard !stale.isEmpty else { self.loadLoginPage(); return }
            let group = DispatchGroup()
            for cookie in stale {
                group.enter()
                store.delete(cookie) { group.leave() }
            }
            group.notify(queue: .main) {
                guard !self.finished else { return }
                self.loadLoginPage()
            }
        }
    }

    private func loadLoginPage() { webView.load(URLRequest(url: loginURL)) }

    private func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            self?.checkCookies()
        }
    }

    private func checkCookies() {
        guard !finished else { return }
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self = self, !self.finished else { return }
            let kugou = cookies.filter { $0.domain.contains("kugou.com") }
            guard let token = kugou.first(where: { $0.name == "token" })?.value, !token.isEmpty else { return }
            let userid = kugou.first(where: { $0.name == "userid" })?.value ?? ""
            self.finish(.success(["token": token, "userid": userid]))
        }
    }

    private func finish(_ outcome: Outcome) {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        timer = nil
        let handler = onFinish
        onFinish = nil
        DispatchQueue.main.async {
            self.dismiss(animated: true) { handler?(outcome) }
        }
    }

    @objc private func cancelTapped() { finish(.cancelled) }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if !finished, let url = navigationAction.request.url,
           let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            let map = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
            if let token = map["token"], !token.isEmpty {
                decisionHandler(.cancel)
                finish(.success(["token": token, "userid": map["userid"] ?? ""]))
                return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        spinner.stopAnimating()
        tipLabel.isHidden = true
        checkCookies()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        spinner.stopAnimating()
        tipLabel.isHidden = false
        tipLabel.text = "页面打不开：\(error.localizedDescription)"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        spinner.stopAnimating()
        tipLabel.isHidden = false
        tipLabel.text = "网络异常：\(error.localizedDescription)"
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}