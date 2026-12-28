import UIKit

/// WAF 验证码统一弹出入口。
/// 从任意ViewController present CaptchaViewController,验证通过后回调 retry。
///
/// 全进程同一时刻只保留一轮验证:回前台刷新、翻页等多个请求并发被 WAF 拦截时,
/// 后续请求只并入本轮排队重试,不会各弹一个验证页叠在一起。
@MainActor
enum CaptchaFlow {

    /// 当前这一轮弹出的验证页容器(weak:被关掉或释放后自动失效,不会卡住后续验证)
    private static weak var activeSheet: UIViewController?
    /// 当前轮次标识:回调凭它认领本轮,不依赖验证页对象的存活
    private static var activeRoundID: UUID?
    /// 本轮排队状态
    private static var round = CaptchaRound()

    /// 在最顶层的ViewController上弹出人机验证页。
    /// 已有一轮验证在进行时只登记重试,不再弹第二个。
    /// - Parameters:
    ///   - url: 被拦截的原始请求地址(WKWebView 直接加载它,挑战通过后自动回跳)
    ///   - from: 发起方,用于找不到顶层控制器时兜底
    ///   - onRetry: 验证通过后的重试动作
    static func present(url: URL, from: UIViewController?, onRetry: @escaping () -> Void) {
        // 已有一轮在进行(含弹出/关闭动画中):并入本轮,验证通过后统一重试
        if round.isActive, activeSheet != nil {
            round.join(onRetry)
            return
        }
        // 上一轮没有正常收尾(承载它的页面被关掉等):丢弃残留重试,重新开一轮
        activeSheet = nil
        activeRoundID = nil
        round = CaptchaRound()
        guard let presenter = topPresenter(over: from), presenter.viewIfLoaded?.window != nil else { return }

        let captcha = CaptchaViewController(url: url)
        let sheet = UINavigationController(rootViewController: captcha)
        let roundID = UUID()
        captcha.onFinish = { success in
            // 只认当前这一轮:上一轮验证页晚到的回执不能影响新一轮
            guard activeRoundID == roundID else { return }
            activeRoundID = nil
            activeSheet = nil
            round.finish(success: success).forEach { $0() }
        }
        activeSheet = sheet
        activeRoundID = roundID
        round.start(onRetry)
        // 包一层导航栏:验证页需要标题,以及随时可退出、不必非得滑完的关闭按钮
        presenter.present(sheet, animated: true)
    }

    /// 当前窗口最顶层的 present 起点
    private static func topPresenter(over base: UIViewController?) -> UIViewController? {
        // 优先从窗口根控制器向上找:发起方可能已被别的页面盖住,不能在它上面弹
        var controller = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .first ?? base
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}

/// 一轮人机验证的去重状态:首个被拦截的请求开轮,其余请求并入排队,
/// 验证结束后统一重试;用户放弃则整批丢弃,避免反复打扰。
@MainActor
struct CaptchaRound {

    private(set) var isActive = false
    private var retries: [() -> Void] = []

    /// 开新一轮(首个被拦截请求的重试动作)
    mutating func start(_ retry: @escaping () -> Void) {
        isActive = true
        retries = [retry]
    }

    /// 并入本轮;本轮已结束则忽略
    mutating func join(_ retry: @escaping () -> Void) {
        guard isActive else { return }
        retries.append(retry)
    }

    /// 结束本轮并交出待重试动作;用户放弃验证时丢弃(返回空)
    mutating func finish(success: Bool) -> [() -> Void] {
        defer {
            isActive = false
            retries = []
        }
        return success ? retries : []
    }
}
