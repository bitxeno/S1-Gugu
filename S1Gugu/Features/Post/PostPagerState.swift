import Foundation

/// 帖子底部翻页栏的纯状态逻辑(不依赖 UIKit),便于单元测试。
struct PostPagerState: Equatable {

    /// 当前页码;加载中尚未确定时为 0
    let currentPage: Int
    /// 总页数,至少为 1
    let pageCount: Int

    init(currentPage: Int, pageCount: Int) {
        self.currentPage = currentPage
        self.pageCount = max(pageCount, 1)
    }

    /// 是否可翻到上一页(首页/单页/未加载时禁用)
    var canPrevious: Bool {
        currentPage > 1 && pageCount > 1
    }

    /// 是否可翻到下一页(末页/单页/未加载时禁用)
    var canNext: Bool {
        currentPage >= 1 && currentPage < pageCount
    }

    /// 胶囊展示文案:未加载完(0)显示占位破折号,否则显示当前页码
    var progressText: String {
        currentPage > 0 ? "\(currentPage)" : "–"
    }

    /// 上一页目标页;不可用时为 nil
    var previousTarget: Int? {
        canPrevious ? currentPage - 1 : nil
    }

    /// 下一页目标页;不可用时为 nil
    var nextTarget: Int? {
        canNext ? currentPage + 1 : nil
    }

    /// 请求页码归一化:任何来源(深链/剪贴板/进度恢复)传入的 0 或负数都收敛到 1。
    static func normalizedPage(_ page: Int) -> Int {
        max(page, 1)
    }
}

/// 帖子详情「已加载页窗口」的纯状态逻辑(不依赖 UIKit),便于单元测试。
///
/// 列表不再是「单页替换」:向下滚动会追加下一页,向上滚动会前插上一页。
/// 因此这里用一段连续页码 `firstPage...lastPage` 描述当前列表里实际装了哪些页,
/// 并只允许向窗口两端紧邻的页扩展,防止乱序响应把非连续页拼进同一个列表。
struct PostFeedWindow: Equatable {

    /// 窗口内最小页码(已加载的最早一页)
    private(set) var firstPage: Int
    /// 窗口内最大页码(已加载的最新一页)
    private(set) var lastPage: Int

    /// 仅加载了单页(首次进入 / 跳页 / 刷新后的初始状态)
    init(singlePage page: Int) {
        let normalized = PostPagerState.normalizedPage(page)
        firstPage = normalized
        lastPage = normalized
    }

    /// 已加载页码范围
    var pages: ClosedRange<Int> { firstPage...lastPage }

    /// 指定页是否已在窗口内
    func contains(_ page: Int) -> Bool {
        firstPage <= page && page <= lastPage
    }

    /// 上方是否还有未加载的页
    var canLoadPrevious: Bool { firstPage > 1 }

    /// 下方是否还有未加载的页
    func canLoadNext(pageCount: Int) -> Bool {
        lastPage < max(pageCount, 1)
    }

    /// 向上滚动时应加载的页码(窗口首页的上一页);已到第一页时为 nil
    var previousPageToLoad: Int? {
        canLoadPrevious ? firstPage - 1 : nil
    }

    /// 向下滚动时应加载的页码(窗口末页的下一页);已到末页时为 nil
    func nextPageToLoad(pageCount: Int) -> Int? {
        canLoadNext(pageCount: pageCount) ? lastPage + 1 : nil
    }

    /// 上一页加载成功:把窗口向上扩展一页。仅接受紧邻窗口上方的页。
    @discardableResult
    mutating func prepend(_ page: Int) -> Bool {
        guard page >= 1, page == firstPage - 1 else { return false }
        firstPage = page
        return true
    }

    /// 下一页加载成功:把窗口向下扩展一页。仅接受紧邻窗口下方的页。
    @discardableResult
    mutating func append(_ page: Int) -> Bool {
        guard page == lastPage + 1 else { return false }
        lastPage = page
        return true
    }
}
