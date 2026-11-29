import XCTest
@testable import S1Gugu

/// WAF 验证码挑战页识别(阿里云 ESA denied by http_security_level)
final class WafChallengeTests: XCTestCase {

    /// 从真实拦截响应截取的特征片段
    private func makeChallengeBody() -> Data {
        Data("""
        <!doctypehtml><meta charset="UTF-8"><title></title><script>
        window._waf_is_mobile=!1;initAliyunCaptcha(e)
        </script>
        <textarea id="renderData" style="display:none">var requestInfo = {"type":"GET","token":"ff8a773b"};</textarea>
        """.utf8)
    }

    func testChallengePageWithMarkerDetected() {
        let body = makeChallengeBody()
        XCTAssertTrue(S1APIClient.isWafChallenge(body, headers: ["X-Tengine-Error": "denied by http_security_level"]))
    }

    func testChallengePageDetectedByBodyWithoutHeader() {
        let body = makeChallengeBody()
        XCTAssertTrue(S1APIClient.isWafChallenge(body, headers: [:]))
    }

    func testNormalJSONResponseNotFlagged() {
        let body = Data("{\"Variables\":{\"forum\":{}},\"error\":\"\"}".utf8)
        XCTAssertFalse(S1APIClient.isWafChallenge(body, headers: [:]))
        XCTAssertFalse(S1APIClient.isWafChallenge(body, headers: ["Content-Type": "application/json"]))
    }

    func testMaintenanceNoticeNotFlagged() {
        // 维护公告 JSON 含中文 error,不是验证码挑战
        let body = Data("{\"error\":\"维护公告\\r\\n\\r\\n又爬满了\"}".utf8)
        XCTAssertFalse(S1APIClient.isWafChallenge(body, headers: [:]))
    }

    func testLargeBodyBeyondScanWindowNotFlagged() {
        // 帖子正文 HTML 超过 128KB,即便尾部出现关键词(如用户贴了验证码教程)也不误判
        let filler = String(repeating: "<p>正文内容</p>", count: 20_000)
        var text = filler
        text += "aliyunCaptcha"
        XCTAssertFalse(S1APIClient.isWafChallenge(Data(text.utf8), headers: [:]))
    }

    func testForumPageWithCaptchaWordInContentNotFlagged() {
        // 正文含 "captcha" 单词不应命中(waf 标记是 aliyuncaptcha/waf_nc/denied by http_security_level)
        let body = Data("<html><body>captcha tutorial</body></html>".utf8)
        XCTAssertFalse(S1APIClient.isWafChallenge(body, headers: [:]))
    }

    func testChallengeDetectionCaseInsensitive() {
        // 页面里存在 InitAliyunCaptcha / ALIYUNCAPTCHA 等大小写变体也要命中
        let body = Data("<script>InitAliyunCaptcha(opts)</script>".utf8)
        XCTAssertTrue(S1APIClient.isWafChallenge(body, headers: [:]))
    }

    func testCaptchaRequiredErrorSingleLine() {
        let error = APIError.captchaRequired
        XCTAssertEqual(error.errorDescription, "需要人机验证")
        XCTAssertEqual(error.singleLineMessage, "需要人机验证")
        XCTAssertTrue(error.isCaptchaRequired)
    }

    func testOtherErrorsNotCaptcha() {
        XCTAssertFalse(APIError.needLogin.isCaptchaRequired)
        XCTAssertFalse(APIError.server("维护公告").isCaptchaRequired)
        struct Unknown: Error {}
        XCTAssertFalse(Unknown().isCaptchaRequired)
    }
}
