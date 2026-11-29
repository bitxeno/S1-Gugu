import UIKit
import WebKit
import SnapKit

/// WAF 滑动验证码(阿里云 ESA)人工校验页。
/// API 请求被 `denied by http_security_level` 拦截时,用 WKWebView 加载被拦截的原始 URL:
/// 用户滑过验证后 WAF 以「原 URL + u_atoken/u_asig」回跳并下发 acw_tc 等放行 cookie;
/// 检测到挑战页消失(正常页面渲染)即同步 cookie 到系统存储并回调完成。
@MainActor
final class CaptchaViewController: UIViewController {

    /// 验证通过(目标 URL 正常渲染)后的回调
    var onSuccess: (() -> Void)?

    private var webView: WKWebView!
    /// 被拦截的原始请求地址
    private let targetURL: URL
    /// 首次正常渲染即完成,避免后续导航再次触发
    private var didFinish = false

    init(url: URL) {
        self.targetURL = url
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.contentBackground
        navigationItem.title = "人机验证"

        let configuration = WKWebViewConfiguration()
        // 与 WebLoginViewController 一致:cookie 落在默认池,persistent 且可读回
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        view.addSubview(webView)
        webView.snp.makeConstraints { make in
            make.edges.equalTo(view.safeAreaLayoutGuide)
        }

        webView.load(URLRequest(url: targetURL))
    }

    /// 挑战页消失:把 WKWebView cookie 池中的论坛 cookie 同步到 HTTPCookieStorage,
    /// 之后 URLSession 请求即携带放行凭证。acw_tc 为 HttpOnly,getAllCookies 可读。
    private func syncCookiesIfNeeded() {
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            Task { @MainActor in
                guard let self else { return }
                let storage = HTTPCookieStorage.shared
                var synced = 0
                for cookie in cookies
                where cookie.domain.contains("stage1st") || cookie.domain.contains("saraba1st") {
                    storage.setCookie(cookie)
                    synced += 1
                }
                NetworkLog.net.info("WAF 验证通过:同步 \(synced, privacy: .public) 条论坛 cookie")
                self.didFinish = true
                Toast.show("验证通过", in: self.view)
                self.onSuccess?()
                self.dismiss(animated: true)
            }
        }
    }
}

extension CaptchaViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !didFinish else { return }
        // 验证成功 = 加载的不再是 WAF 挑战页(挑战页含 aliyunCaptcha / waf_nc 标记)
        webView.evaluateJavaScript(
            "document.documentElement.outerHTML.indexOf('aliyunCaptcha') < 0 && document.documentElement.outerHTML.indexOf('waf_nc') < 0"
        ) { [weak self] passed, _ in
            Task { @MainActor in
                guard let self else { return }
                if (passed as? Bool) == true {
                    self.syncCookiesIfNeeded()
                }
            }
        }
    }

    /// 外链(验证脚本加载的 alicdn 等)不由本页处理;默认全部放行
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(.allow)
    }
}
