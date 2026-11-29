import UIKit

/// WAF 验证码统一弹出入口。
/// 从任意ViewController present CaptchaViewController,验证通过后回调 retry。
@MainActor
enum CaptchaFlow {

    /// 在最顶层的ViewController上弹出人机验证页。
    /// - Parameters:
    ///   - url: 被拦截的原始请求地址(WKWebView 直接加载它,挑战通过后自动回跳)
    ///   - from: 发起方,用于找不到顶层控制器时兜底
    ///   - onRetry: 验证通过后的重试动作
    static func present(url: URL, from: UIViewController?, onRetry: @escaping () -> Void) {
        let presenter = Self.topPresenter(over: from)
        guard let presenter else { return }
        let captcha = CaptchaViewController(url: url)
        captcha.onSuccess = onRetry
        presenter.present(captcha, animated: true)
    }

    /// 取当前最顶层的 present 起点:优先传入控制器的顶层,兜底根窗口
    private static func topPresenter(over base: UIViewController?) -> UIViewController? {
        var controller = base
        if controller == nil {
            controller = UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
                .first
        }
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
