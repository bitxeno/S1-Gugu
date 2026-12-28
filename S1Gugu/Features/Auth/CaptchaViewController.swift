import UIKit
import WebKit
import SnapKit

/// WAF 滑动验证码(阿里云 ESA)人工校验页。
/// API 请求被 `denied by http_security_level` 拦截时,用 WKWebView 加载被拦截的原始 URL:
/// 用户滑过验证后 WAF 以「原 URL + u_atoken/u_asig」回跳并下发 acw_tc 等放行 cookie;
/// 检测到挑战页消失(正常页面渲染)即同步 cookie 到系统存储并回调完成。
@MainActor
final class CaptchaViewController: UIViewController {

    /// 本轮验证的最终结果:true = 验证通过(cookie 已同步),false = 用户放弃
    var onFinish: ((Bool) -> Void)?

    private var webView: WKWebView!
    /// 被拦截的原始请求地址
    private let targetURL: URL
    /// 本轮只收尾一次,避免成功回调与关闭回调重复触发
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
        // 随时可退出:验证是被动触发的,用户不滑也必须能回去继续看别的内容
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.reportAndDismiss(success: false)
        })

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

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 下滑关闭同样按「放弃验证」收尾,否则入口会以为这一轮还在进行,之后不再弹新的
        navigationController?.presentationController?.delegate = self
    }

    /// 验证通过:同步 cookie 后关闭并回报成功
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
                Toast.show("验证通过", in: self.view)
                self.reportAndDismiss(success: true)
            }
        }
    }

    /// 收尾一次并关闭本页。
    /// 成功回调放在关闭动画之后:排队中的重试可能立刻又撞上 WAF 重新弹页,
    /// 那时上一次 present 必须已经结束,否则会出现「present 正在进行中」的叠层。
    private func reportAndDismiss(success: Bool) {
        guard !didFinish else { return }
        didFinish = true
        let callback = onFinish
        onFinish = nil
        // 验证页包在导航控制器里,由最外层 presenter 负责关闭
        let dismissing: UIViewController = navigationController ?? self
        dismissing.dismiss(animated: true) { callback?(success) }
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
                guard let self, !self.didFinish else { return }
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

extension CaptchaViewController: UIAdaptivePresentationControllerDelegate {

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        // 已经在关闭流程里(成功或点关闭)就不重复回报
        guard !didFinish else { return }
        didFinish = true
        let callback = onFinish
        onFinish = nil
        callback?(false)
    }
}
