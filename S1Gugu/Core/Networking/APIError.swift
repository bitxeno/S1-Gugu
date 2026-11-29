import Foundation

extension Error {
    /// 单行展示用的错误文案:折叠换行与连续空白(维护公告等多行消息),footer / Toast 等单行场景使用
    var singleLineMessage: String {
        let text = (self as? LocalizedError)?.errorDescription ?? "加载失败"
        return text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// WAF 滑动验证码拦截,需 WebView 人工校验后重试
    var isCaptchaRequired: Bool {
        if case .captchaRequired = self as? APIError { return true }
        return false
    }
}

enum APIError: Error, LocalizedError, Sendable {
    /// 顶层 `error` 字段
    case server(String)
    /// `Message.messageval` 非成功后缀,取 messagestr
    case actionFailed(String)
    case needLogin
    /// WAF 滑动验证码拦截(阿里云 ESA):需 WebView 人工校验,通过后携带放行 cookie 重试
    case captchaRequired
    case authenticityTokenMissing
    case invalidResponse
    case decoding(String)
    case network(URLError)

    var errorDescription: String? {
        switch self {
        case let .server(message):
            return message.isEmpty ? "服务器返回错误" : message
        case let .actionFailed(message):
            return message
        case .needLogin:
            return "请先登录"
        case .captchaRequired:
            return "需要人机验证"
        case .authenticityTokenMissing:
            return "会话校验失败,请重新进入页面"
        case .invalidResponse:
            return "服务器响应格式异常"
        case let .decoding(detail):
            return "数据解析失败:\(detail)"
        case let .network(error):
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return "网络不可用,请检查网络连接"
            case .timedOut:
                return "连接超时,请稍后重试"
            default:
                return "网络请求失败(\(error.code.rawValue))"
            }
        }
    }
}
