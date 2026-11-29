import Foundation
import OSLog

/// Stage1st 论坛底层 HTTP 客户端。
/// 登录态完全依赖系统 `HTTPCookieStorage.shared`(Discuz `_saltkey`/`_auth` cookie 自动持久化)。
final class S1APIClient: Sendable {

    static let shared = S1APIClient()

    var baseURL: URL { AppSettings.effectiveBaseURL }
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 90
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpCookieStorage = HTTPCookieStorage.shared
        self.session = URLSession(configuration: configuration)
    }

    func get(path: String, query: [String: String] = [:]) async throws -> Data {
        try await request(buildURL(path: path, query: query), method: "GET", form: nil)
    }

    func postForm(path: String, query: [String: String] = [:], form: [String: String]) async throws -> Data {
        try await request(buildURL(path: path, query: query), method: "POST", form: form.map { ($0.key, $0.value) })
    }

    /// 支持重复 key 的表单(如投票 pollanswers[])
    func postFormPairs(path: String, query: [String: String], form: [(String, String)]) async throws -> Data {
        try await request(buildURL(path: path, query: query), method: "POST", form: form)
    }

    /// 直接向完整 URL 提交表单(web 表单通道,action 可能指向 forum.php 各变体)
    func postFormToURL(url: URL, form: [String: String]) async throws -> Data {
        try await request(url, method: "POST", form: form.map { ($0.key, $0.value) })
    }

    /// 直接 GET 完整 URL(HTML 页面:搜索翻页等)
    func getToURL(url: URL) async throws -> Data {
        try await request(url, method: "GET", form: nil)
    }

    /// multipart/form-data(swfupload 附件上传)
    func postMultipart(
        url: URL,
        fields: [String: String],
        fileFieldName: String,
        fileName: String,
        mimeType: String,
        fileData: Data
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let boundary = "s1gugu-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(url.host ?? "stage1st.com", forHTTPHeaderField: "Origin")
        request.setValue(url.absoluteString, forHTTPHeaderField: "Referer")

        var body = Data()
        func appendLine(_ string: String) {
            body.append(Data(string.utf8))
            body.append(Data("\r\n".utf8))
        }
        for (key, value) in fields.sorted(by: { $0.key < $1.key }).map({ ($0.key, $0.value) }) {
            appendLine("--\(boundary)")
            appendLine("Content-Disposition: form-data; name=\"\(key)\"")
            appendLine("")
            appendLine(value)
        }
        appendLine("--\(boundary)")
        appendLine("Content-Disposition: form-data; name=\"\(fileFieldName)\"; filename=\"\(fileName)\"")
        appendLine("Content-Type: \(mimeType)")
        appendLine("")
        body.append(fileData)
        appendLine("")
        appendLine("--\(boundary)--")
        request.httpBody = body

        NetworkLog.net.debug("MULTIPART \(url.absoluteString, privacy: .public)")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else {
                if Self.isWafChallenge(data, headers: http.allHeaderFields) {
                    throw APIError.captchaRequired
                }
                throw APIError.server("HTTP \(http.statusCode)")
            }
            if Self.isWafChallenge(data, headers: http.allHeaderFields) {
                throw APIError.captchaRequired
            }
            return data
        } catch let error as APIError {
            throw error
        } catch let error as URLError {
            throw APIError.network(error)
        } catch {
            throw APIError.invalidResponse
        }
    }

    // MARK: - WAF 验证码识别

    /// 阿里云 ESA WAF 滑动验证码挑战页特征(匹配时统一转小写)。
    /// 命中时响应体是 12KB 左右的验证 JS 页(HTTP 仍为 200),不是业务数据;
    /// 需 WebView 加载原 URL 让用户人工滑过验证,WAF 下发放行 cookie 后重试。
    private static let wafMarkers = ["aliyuncaptcha", "waf_nc", "denied by http_security_level"]

    /// 判定响应是否为 WAF 验证码挑战页(体量小,只扫描前 32KB)
    static func isWafChallenge(_ data: Data, headers: [AnyHashable: Any]) -> Bool {
        if let server = headers["X-Tengine-Error"] as? String, server.contains("http_security_level") {
            return true
        }
        guard data.count > 0, data.count < 128 * 1024 else { return false }
        // 业务响应不会同时含这些标记;只看前 32KB 足够(标记都在页首脚本/头注释)。
        // 大小写不敏感:页面里同时存在 aliyunCaptcha / initAliyunCaptcha 等变体写法
        let head = data.prefix(32 * 1024)
        guard let text = String(data: head, encoding: .utf8) else { return false }
        let lowered = text.lowercased()
        return wafMarkers.contains { lowered.contains($0) }
    }

    // MARK: - Private

    private func buildURL(path: String, query: [String: String]) throws -> URL {
        guard var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false) else {
            throw APIError.invalidResponse
        }
        // Discuz 移动 API 缺 version 参数时会在 JSON 前输出 PHP Warning,统一补齐(对齐 S1-Next ApiVersionInterceptor)
        // 仅移动 API 需要;forum.php/plugin.php 等网页通道带了反而走错插件路由
        var effectiveQuery = query
        if path.contains("api/mobile/index.php"), effectiveQuery["version"] == nil {
            effectiveQuery["version"] = "1"
        }
        components.queryItems = effectiveQuery
            .sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw APIError.invalidResponse }
        return url
    }

    private func request(_ url: URL, method: String, form: [(String, String)]?) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let form {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var parts: [String] = []
            for entry in form {
                let key: String = entry.0.addingPercentEncoding(withAllowedCharacters: .formURLEncoded) ?? entry.0
                let value: String = entry.1.addingPercentEncoding(withAllowedCharacters: .formURLEncoded) ?? entry.1
                parts.append("\(key)=\(value)")
            }
            let body: String = parts.joined(separator: "&")
            request.httpBody = body.data(using: .utf8)
        }

        NetworkLog.net.debug("\(method, privacy: .public) \(url.absoluteString, privacy: .public)")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                NetworkLog.net.error("\(method, privacy: .public) \(url.absoluteString, privacy: .public) 非 HTTP 响应")
                throw APIError.invalidResponse
            }
            guard (200..<300).contains(http.statusCode) else {
                // 非 2xx 也可能是 WAF 验证码拦截(留痕后走统一验证码流程)
                if Self.isWafChallenge(data, headers: http.allHeaderFields) {
                    NetworkLog.net.error("\(method, privacy: .public) \(url.absoluteString, privacy: .public) HTTP \(http.statusCode, privacy: .public) WAF 验证码拦截")
                    throw APIError.captchaRequired
                }
                // 其余非 2xx 一律留痕:状态码 + 响应体落盘,便于排查 5xx
                let dump = FileManager.default.temporaryDirectory
                    .appendingPathComponent("s1gugu_http_\(http.statusCode)_\(Int(Date().timeIntervalSince1970)).html")
                try? data.write(to: dump)
                NetworkLog.net.error("HTTP \(http.statusCode, privacy: .public) \(method, privacy: .public) \(url.absoluteString, privacy: .public) 原文已存 \(dump.path, privacy: .public)")
                throw APIError.server("HTTP \(http.statusCode)")
            }
            // WAF 挑战页伪装成 HTTP 200,体特征识别后走验证码流程
            if Self.isWafChallenge(data, headers: http.allHeaderFields) {
                NetworkLog.net.error("\(method, privacy: .public) \(url.absoluteString, privacy: .public) WAF 验证码拦截(200 伪装)")
                throw APIError.captchaRequired
            }
            NetworkLog.net.debug("HTTP \(http.statusCode, privacy: .public) \(url.absoluteString, privacy: .public) \(data.count, privacy: .public) bytes")
            return data
        } catch let error as APIError {
            throw error
        } catch let error as URLError {
            NetworkLog.net.error("\(method, privacy: .public) \(url.absoluteString, privacy: .public) URLError=\(error.code.rawValue, privacy: .public) \(error.localizedDescription, privacy: .public)")
            throw APIError.network(error)
        } catch {
            NetworkLog.net.error("\(method, privacy: .public) \(url.absoluteString, privacy: .public) 失败 \(String(describing: error), privacy: .public)")
            throw APIError.invalidResponse
        }
    }
}

extension CharacterSet {
    /// application/x-www-form-urlencoded(RFC 3986,空格转 %20)
    static let formURLEncoded: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()
}

// MARK: - 图片请求头

import Kingfisher
import OSLog

private let imageRequestLogger = Logger(subsystem: "app.bitxeno.s1gugu", category: "image")

/// S1 图床/附件图对站外直链有校验:图片请求统一携带站内 Referer,
/// 并手动补上论坛域的登录 Cookie——图床(img.stage1st.com)与论坛
/// (www.saraba1st.com)不同域,HTTPCookieStorage 按域匹配不会自动携带,
/// 不带 Cookie 附件图一律 403。全局经 Kingfisher defaultOptions 生效。
struct S1ImageRequestModifier: ImageDownloadRequestModifier {

    private static let forumURL = URL(string: "https://www.saraba1st.com/2b/")

    private static func cookieHeader(for requestURL: URL?) -> String {
        let storage = HTTPCookieStorage.shared
        var cookies: [HTTPCookie] = []
        if let requestURL {
            cookies += storage.cookies(for: requestURL) ?? []
        }
        if let forumURL {
            cookies += storage.cookies(for: forumURL) ?? []
        }
        var seen = Set<String>()
        var parts: [String] = []
        for cookie in cookies where seen.insert(cookie.name).inserted {
            parts.append("\(cookie.name)=\(cookie.value ?? "")")
        }
        return parts.joined(separator: "; ")
    }

    func modified(for request: URLRequest) -> URLRequest? {
        var request = request
        request.setValue("https://www.saraba1st.com/2b/", forHTTPHeaderField: "Referer")
        let header = Self.cookieHeader(for: request.url)
        if !header.isEmpty {
            request.setValue(header, forHTTPHeaderField: "Cookie")
        }
        return request
    }
}
