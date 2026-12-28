import XCTest
@testable import S1Gugu

/// 人机验证轮次去重:并发拦截只开一轮,结束后统一重试
@MainActor
final class CaptchaRoundTests: XCTestCase {

    /// 首个被拦截请求开轮,后续请求并入,验证通过后按登记顺序全部重试
    func testJoinQueuesRetriesInOrder() {
        var round = CaptchaRound()
        var calls: [Int] = []
        round.start { calls.append(1) }
        round.join { calls.append(2) }
        round.join { calls.append(3) }

        XCTAssertTrue(round.isActive)
        round.finish(success: true).forEach { $0() }
        XCTAssertEqual(calls, [1, 2, 3])
    }

    /// 用户放弃验证:整批丢弃,不自动重试
    func testFinishFailureDropsRetries() {
        var round = CaptchaRound()
        var retried = false
        round.start { retried = true }
        round.join { retried = true }

        XCTAssertTrue(round.finish(success: false).isEmpty)
        XCTAssertFalse(retried)
        XCTAssertFalse(round.isActive)
    }

    /// 本轮结束后才到的拦截不再并入,避免重试串到下一轮
    func testJoinAfterFinishIgnored() {
        var round = CaptchaRound()
        var calls = 0
        round.start { calls += 1 }
        _ = round.finish(success: true)
        round.join { calls += 1 }

        XCTAssertTrue(round.finish(success: true).isEmpty)
        XCTAssertEqual(calls, 0)
    }

    /// 收尾只交出一次重试,重复收尾不会重复触发
    func testFinishIsIdempotent() {
        var round = CaptchaRound()
        var calls = 0
        round.start { calls += 1 }

        round.finish(success: true).forEach { $0() }
        round.finish(success: true).forEach { $0() }
        XCTAssertEqual(calls, 1)
    }
}
