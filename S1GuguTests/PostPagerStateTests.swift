import XCTest
@testable import S1Gugu

final class PostPagerStateTests: XCTestCase {

    func testFirstPageCannotGoPrevious() {
        let state = PostPagerState(currentPage: 1, pageCount: 5)
        XCTAssertFalse(state.canPrevious)
        XCTAssertTrue(state.canNext)
        XCTAssertNil(state.previousTarget)
        XCTAssertEqual(state.nextTarget, 2)
        XCTAssertEqual(state.progressText, "1")
    }

    func testLastPageCannotGoNext() {
        let state = PostPagerState(currentPage: 5, pageCount: 5)
        XCTAssertTrue(state.canPrevious)
        XCTAssertFalse(state.canNext)
        XCTAssertEqual(state.previousTarget, 4)
        XCTAssertNil(state.nextTarget)
        XCTAssertEqual(state.progressText, "5")
    }

    func testMiddlePageBothDirections() {
        let state = PostPagerState(currentPage: 3, pageCount: 5)
        XCTAssertTrue(state.canPrevious)
        XCTAssertTrue(state.canNext)
        XCTAssertEqual(state.previousTarget, 2)
        XCTAssertEqual(state.nextTarget, 4)
    }

    func testSinglePageDisablesBoth() {
        let state = PostPagerState(currentPage: 1, pageCount: 1)
        XCTAssertFalse(state.canPrevious)
        XCTAssertFalse(state.canNext)
        XCTAssertNil(state.previousTarget)
        XCTAssertNil(state.nextTarget)
    }

    func testLoadingStateShowsPlaceholder() {
        let state = PostPagerState(currentPage: 0, pageCount: 3)
        XCTAssertFalse(state.canPrevious)
        XCTAssertFalse(state.canNext)
        XCTAssertEqual(state.progressText, "–")
    }

    func testPageCountClampedToAtLeastOne() {
        let state = PostPagerState(currentPage: 0, pageCount: 0)
        XCTAssertEqual(state.pageCount, 1)
    }

    func testNormalizedPageClampsToFirstPage() {
        // 深链/进度恢复传入 0 或负数时,请求页码必须收敛到 1
        XCTAssertEqual(PostPagerState.normalizedPage(0), 1)
        XCTAssertEqual(PostPagerState.normalizedPage(-5), 1)
        XCTAssertEqual(PostPagerState.normalizedPage(1), 1)
        XCTAssertEqual(PostPagerState.normalizedPage(7), 7)
    }
}

final class PostFeedWindowTests: XCTestCase {

    func testSinglePageWindowSitsInTheMiddle() {
        let window = PostFeedWindow(singlePage: 5)
        XCTAssertEqual(window.pages, 5...5)
        XCTAssertTrue(window.contains(5))
        XCTAssertFalse(window.contains(4))
        XCTAssertFalse(window.contains(6))
        XCTAssertTrue(window.canLoadPrevious)
        XCTAssertTrue(window.canLoadNext(pageCount: 10))
        XCTAssertEqual(window.previousPageToLoad, 4)
        XCTAssertEqual(window.nextPageToLoad(pageCount: 10), 6)
    }

    func testFirstPageWindowCannotLoadPrevious() {
        let window = PostFeedWindow(singlePage: 1)
        XCTAssertFalse(window.canLoadPrevious)
        XCTAssertNil(window.previousPageToLoad)
        XCTAssertEqual(window.nextPageToLoad(pageCount: 3), 2)
    }

    func testLastPageWindowCannotLoadNext() {
        let window = PostFeedWindow(singlePage: 10)
        XCTAssertFalse(window.canLoadNext(pageCount: 10))
        XCTAssertNil(window.nextPageToLoad(pageCount: 10))
        XCTAssertEqual(window.previousPageToLoad, 9)
    }

    func testSinglePageCountStopsBothDirections() {
        let window = PostFeedWindow(singlePage: 1)
        XCTAssertNil(window.previousPageToLoad)
        XCTAssertNil(window.nextPageToLoad(pageCount: 1))
    }

    func testPrependExtendsWindowUpward() {
        var window = PostFeedWindow(singlePage: 5)
        XCTAssertTrue(window.prepend(4))
        XCTAssertEqual(window.pages, 4...5)
        XCTAssertTrue(window.prepend(3))
        XCTAssertEqual(window.pages, 3...5)
        XCTAssertEqual(window.nextPageToLoad(pageCount: 10), 6)
        XCTAssertEqual(window.previousPageToLoad, 2)
    }

    func testAppendExtendsWindowDownward() {
        var window = PostFeedWindow(singlePage: 5)
        XCTAssertTrue(window.append(6))
        XCTAssertEqual(window.pages, 5...6)
        XCTAssertTrue(window.append(7))
        XCTAssertEqual(window.pages, 5...7)
        XCTAssertEqual(window.previousPageToLoad, 4)
        XCTAssertEqual(window.nextPageToLoad(pageCount: 10), 8)
    }

    func testBidirectionalGrowthKeepsContiguousRange() {
        var window = PostFeedWindow(singlePage: 5)
        XCTAssertTrue(window.append(6))
        XCTAssertTrue(window.prepend(4))
        XCTAssertTrue(window.append(7))
        XCTAssertTrue(window.prepend(3))
        XCTAssertEqual(window.pages, 3...7)
        for page in 3...7 { XCTAssertTrue(window.contains(page)) }
    }

    func testNonAdjacentPagesAreRejected() {
        var window = PostFeedWindow(singlePage: 5)
        // 重复页、跨页、越界页都不能把窗口撑成非连续区间
        XCTAssertFalse(window.prepend(5))
        XCTAssertFalse(window.prepend(3))
        XCTAssertFalse(window.prepend(0))
        XCTAssertFalse(window.append(5))
        XCTAssertFalse(window.append(7))
        XCTAssertEqual(window.pages, 5...5)
    }

    func testAtBoundaryThereIsNothingMoreToLoad() {
        var window = PostFeedWindow(singlePage: 2)
        XCTAssertEqual(window.previousPageToLoad, 1)
        XCTAssertTrue(window.prepend(1))
        XCTAssertNil(window.previousPageToLoad)
        XCTAssertFalse(window.prepend(0))

        window = PostFeedWindow(singlePage: 9)
        XCTAssertEqual(window.nextPageToLoad(pageCount: 10), 10)
        XCTAssertTrue(window.append(10))
        XCTAssertNil(window.nextPageToLoad(pageCount: 10))
        XCTAssertNil(window.nextPageToLoad(pageCount: 10))
    }

    func testPageCountShrinkStopsNextPage() {
        // 服务端返回的总页数比窗口末页还小(帖子被删减):不再往下加载
        var window = PostFeedWindow(singlePage: 8)
        XCTAssertTrue(window.append(9))
        XCTAssertFalse(window.canLoadNext(pageCount: 8))
        XCTAssertNil(window.nextPageToLoad(pageCount: 8))
    }
}
