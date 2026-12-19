import UIKit
import SnapKit

/// 帖子详情:每楼层一个 Section(楼层头 + 内容块 + 屏蔽占位),40 楼/页。
@MainActor
final class PostListViewController: UIViewController {

    // MARK: - Section / Item

    private enum Item: Hashable {
        case header(PostHeaderModel)
        /// offset = 该块在楼层内的序号,保证相同内容的块(如多个纯空行块)标识唯一
        case block(offset: Int, block: PostBlock)
        case hidden(remark: String?)
        case vote(VoteInfo)
    }

    /// 一次加载与「已加载页窗口」的关系
    private enum PageLoadMode {
        /// 重建:清空窗口只保留目标页(首次进入 / 跳页 / 刷新)
        case replace
        /// 向下扩展:追加窗口末页的下一页
        case append
        /// 向上扩展:前插窗口首页的上一页
        case prepend
    }

    /// 目标页加载完成后的滚动落点
    private enum PageLanding {
        /// 保持当前视口不动(滚动触发的自动加载)
        case keepPosition
        /// 目标页第一条贴视口顶部
        case top
        /// 目标页最后一条贴视口底部
        case bottom
    }

    /// 前插上一页时用于锁定阅读位置的视口锚点
    private struct ViewportAnchor {
        /// 锚点楼层的 pid
        let pid: Int
        /// 锚点楼层顶部距视口顶部的距离(正数表示在视口顶之下,负数表示已滚过)
        let offsetFromTop: CGFloat
    }

    /// 距窗口顶部不足该距离时提前加载上一页,避免滚到顶才等网络
    private static let previousPagePreloadDistance: CGFloat = 300
    /// 距窗口底部不足该距离时提前加载下一页
    private static let nextPagePreloadDistance: CGFloat = 300

    // MARK: - State

    private let threadId: Int
    private let threadTitle: String
    /// 实际展示的标题(接口返回真实主题后覆盖占位标题,更新页码时沿用)
    private var displayTitle: String
    private var forumId: Int?
    private var filterAuthorId: Int?
    private var initialPage: Int?
    private var initialAnchorPid: Int?

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private let placeholder = StatefulPlaceholderView()

    private var posts: [Post] = []
    private var currentVote: VoteInfo?
    private var blocksByPid: [Int: [PostBlock]] = [:]
    private var galleryImages: [PostImage] = []
    /// 已加载页窗口(连续区间);首次加载完成前为 nil
    private var window: PostFeedWindow?
    /// 楼层 pid → 所属页码,用于连续滚动时反查当前可见页
    private var pageByPid: [Int: Int] = [:]
    /// 当前页 = 视口内最上方可见楼层所在页,驱动标题页码、翻页栏与阅读进度
    private var currentPage = 0
    private var pageCount = 1
    private var isLoading = false
    /// 向下追加失败信息(非空时暂停自动追加以免反复重试)
    private var footerError: String?
    /// 向上加载失败信息(非空时暂停自动前插以免反复重试)
    private var previousError: String?
    /// 程序主动调整滚动位置期间,暂停「按可见区域同步页码」与自动加载,避免中途误判
    private var isAdjustingScroll = false
    private var loadTask: Task<Void, Never>?
    private var didRecordHistory = false
    private var needsBlacklistReload = false
    private let quickSideBar = QuickSideBarView(frame: .zero)
    private let sideBarBubble = UILabel()
    private let pagerBar = PostPagerBar()

    init(threadId: Int, threadTitle: String, jumpPage: Int? = nil, anchorPid: Int? = nil) {
        self.threadId = threadId
        self.threadTitle = threadTitle
        self.displayTitle = threadTitle
        // 页码入口归一化:深链/剪贴板/进度恢复可能传入 0 或负数,统一收敛到 1,
        // 否则会把 page=0 发给接口,或让日志/标题显示成 0。
        self.initialPage = jumpPage.map(PostPagerState.normalizedPage)
        self.initialAnchorPid = anchorPid
        super.init(nibName: nil, bundle: nil)
        // 帖子详情沉浸阅读:隐藏全局 TabBar,改用底部功能栏(导航栏保留)
        hidesBottomBarWhenPushed = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.contentBackground
        navigationItem.title = threadTitle
        setupPagerBar()
        setupCollectionView()
        setupPageNavigation()
        NotificationCenter.default.addObserver(
            self, selector: #selector(postDidChange),
            name: .postDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(blacklistDidChange),
            name: BlacklistService.didChangeNotification, object: nil
        )
        setupQuickSideBar()

        Task { [weak self] in
            await BlacklistService.shared.reloadIfNeeded()
            guard let self else { return }
            if self.initialPage == nil, AppSettings.autoRestoreProgress,
               let progress = await ReadProgressService.progress(for: self.threadId) {
                self.initialPage = PostPagerState.normalizedPage(progress.page)
                self.initialAnchorPid = progress.anchorPid
            }
            self.loadPage(PostPagerState.normalizedPage(self.initialPage ?? 1), anchorPid: self.initialAnchorPid, mode: .replace, landing: .top)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if needsBlacklistReload, !isLoading {
            needsBlacklistReload = false
            if currentPage > 0 {
                loadPage(currentPage, mode: .replace)
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        saveReadProgress()
    }

    private func setupQuickSideBar() {
        guard AppSettings.quickSideBarEnabled else { return }
        quickSideBar.isHidden = true
        view.addSubview(quickSideBar)
        quickSideBar.snp.makeConstraints { make in
            make.trailing.equalToSuperview()
            make.top.equalTo(view.safeAreaLayoutGuide).offset(24)
            make.bottom.equalTo(pagerBar.snp.top).offset(-24)
            make.width.equalTo(20)
        }
        quickSideBar.onIndexChange = { [weak self] index in
            self?.jumpToSidebarIndex(index)
        }
        quickSideBar.onTouchEnd = { [weak self] in
            self?.sideBarBubble.removeFromSuperview()
        }

        sideBarBubble.numberOfLines = 0
        sideBarBubble.textAlignment = .center
        sideBarBubble.font = .monospacedDigitSystemFont(ofSize: 20, weight: .bold)
        sideBarBubble.textColor = .white
        sideBarBubble.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        sideBarBubble.layer.cornerRadius = 12
        sideBarBubble.clipsToBounds = true
    }

    /// 字母索引 → 楼层 section 等比映射 + 中央气泡
    private func jumpToSidebarIndex(_ index: Int) {
        guard !posts.isEmpty else { return }
        let target = min(index * posts.count / QuickSideBarView.letters.count, posts.count - 1)
        collectionView.scrollToItem(at: IndexPath(item: 0, section: target), at: .top, animated: false)
        let letter = QuickSideBarView.letters[index]
        let floor = posts[target].floor ?? target + 1
        if sideBarBubble.superview == nil {
            view.addSubview(sideBarBubble)
        }
        sideBarBubble.text = "\(letter)\n\(floor)楼"
        sideBarBubble.snp.remakeConstraints { make in
            make.center.equalToSuperview()
            make.width.equalTo(88)
            make.height.equalTo(88)
        }
        view.bringSubviewToFront(sideBarBubble)
    }

    /// 楼层加载后显隐侧边条
    private func updateSideBarVisibility() {
        guard AppSettings.quickSideBarEnabled else { return }
        quickSideBar.isHidden = posts.count < 5
    }

    @objc private func postDidChange() {
        guard currentPage > 0 else { return }
        loadPage(currentPage, mode: .replace)
    }

    /// 黑名单或屏蔽词变更:当前可见就重载本页,否则等下次进入帖子时刷新
    @objc private func blacklistDidChange() {
        guard viewIfLoaded?.window != nil, navigationController?.topViewController === self else {
            needsBlacklistReload = true
            return
        }
        guard currentPage > 0 else { return }
        if isLoading {
            needsBlacklistReload = true
        } else {
            loadPage(currentPage, mode: .replace)
        }
    }

    private func openReply(quotePost: Post?) {
        guard SessionStore.shared.state.isLoggedIn else {
            present(LoginViewController(), animated: true)
            return
        }
        present(UINavigationController(rootViewController: ReplyViewController(threadId: threadId, quotePost: quotePost)), animated: true)
    }

    // MARK: - UI Setup

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            self?.makeSectionLayout(sectionIndex: sectionIndex, environment: environment) ?? NSCollectionLayoutSection(group: .vertical(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1)), subitems: []))
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = Theme.contentBackground
        // 底部留白:让最后一楼可以上滑离开底部功能栏,不贴着 pager bar
        collectionView.contentInset.bottom = 96
        collectionView.verticalScrollIndicatorInsets.bottom = 96
        collectionView.delegate = self

        let headerRegistration = UICollectionView.CellRegistration<PostHeaderCell, PostHeaderModel> { [weak self] cell, _, model in
            cell.configure(model)
            cell.onAvatarTap = {
                guard let self, model.authorId > 0 else { return }
                self.navigationController?.pushViewController(UserHomeViewController(uid: String(model.authorId)), animated: true)
            }
        }
        let textRegistration = UICollectionView.CellRegistration<TextBlockCell, AttributedText> { [weak self] cell, _, attributed in
            cell.configure(attributed.value)
            cell.onLinkTap = { url in
                guard let self else { return }
                LinkRouter.handle(url, from: self)
            }
        }
        let imageRegistration = UICollectionView.CellRegistration<ImageBlockCell, PostImage> { [weak self] cell, _, image in
            cell.configure(image, index: 0) { [weak self] postImage in
                self?.openGallery(postImage)
            }
        }
        let quoteRegistration = UICollectionView.CellRegistration<QuoteBlockCell, (String?, String?, AttributedText)> { [weak self] cell, _, payload in
            cell.configure(author: payload.0, dateText: payload.1, attributed: payload.2.value)
            cell.onLinkTap = { url in
                guard let self else { return }
                LinkRouter.handle(url, from: self)
            }
        }
        let codeRegistration = UICollectionView.CellRegistration<CodeBlockCell, String> { cell, _, code in
            cell.configure(code)
        }
        let fileRegistration = UICollectionView.CellRegistration<FileAttachmentCell, PostFileAttachment> { [weak self] cell, _, file in
            cell.configure(file) { [weak self] url in
                guard let self else { return }
                let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                self.present(activity, animated: true)
            }
        }
        let hiddenRegistration = UICollectionView.CellRegistration<HiddenPostCell, String?> { cell, _, remark in
            cell.configure(remark: remark)
        }
        let voteRegistration = UICollectionView.CellRegistration<VoteCell, VoteInfo> { [weak self] cell, _, vote in
            cell.configure(vote) { [weak self] optionIds in
                self?.submitVote(optionIds)
            }
        }

        dataSource = UICollectionViewDiffableDataSource<Int, Item>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            guard let self else { return UICollectionViewCell() }
            switch item {
            case let .header(model):
                return collectionView.dequeueConfiguredReusableCell(using: headerRegistration, for: indexPath, item: model)
            case let .block(_, block):
                switch block {
                case let .text(attributed):
                    return collectionView.dequeueConfiguredReusableCell(using: textRegistration, for: indexPath, item: attributed)
                case let .image(image):
                    return collectionView.dequeueConfiguredReusableCell(using: imageRegistration, for: indexPath, item: image)
                case let .quote(author, dateText, attributed):
                    return collectionView.dequeueConfiguredReusableCell(using: quoteRegistration, for: indexPath, item: (author, dateText, attributed))
                case let .code(code):
                    return collectionView.dequeueConfiguredReusableCell(using: codeRegistration, for: indexPath, item: code)
                case let .fileAttachment(file):
                    return collectionView.dequeueConfiguredReusableCell(using: fileRegistration, for: indexPath, item: file)
                case let .fallback(attributed):
                    return collectionView.dequeueConfiguredReusableCell(using: textRegistration, for: indexPath, item: attributed)
                }
            case let .hidden(remark):
                return collectionView.dequeueConfiguredReusableCell(using: hiddenRegistration, for: indexPath, item: remark)
            case let .vote(vote):
                return collectionView.dequeueConfiguredReusableCell(using: voteRegistration, for: indexPath, item: vote)
            }
        }

        view.addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide)
            make.leading.trailing.equalToSuperview()
            make.bottom.equalTo(pagerBar.snp.top)
        }
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.topAnchor.constraint(equalTo: collectionView.topAnchor),
            placeholder.bottomAnchor.constraint(equalTo: collectionView.bottomAnchor),
            placeholder.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            placeholder.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        // 底部功能栏需始终浮在列表/占位之上
        view.bringSubviewToFront(pagerBar)
    }

    private func makeSectionLayout(sectionIndex: Int, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.showsSeparators = false
        // list section 默认自绘系统背景,必须显式指定,否则盖住页面米白
        config.backgroundColor = Theme.contentBackground
        let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
        // 楼层之间留出空白,让相邻回复界限清晰(末楼不再追加,避免与底部留白叠加)
        let isLast = sectionIndex >= posts.count - 1
        section.contentInsets = NSDirectionalEdgeInsets(
            top: 0,
            leading: 0,
            bottom: isLast ? 0 : Theme.floorSpacing,
            trailing: 0
        )
        return section
    }

    private func setupPageNavigation() {
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "ellipsis.circle"),
            menu: makeMenu()
        )
    }

    private func setupPagerBar() {
        view.addSubview(pagerBar)
        pagerBar.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.bottom.equalToSuperview()
        }
        pagerBar.onPrevious = { [weak self] in
            self?.goToPreviousPage()
        }
        pagerBar.onNext = { [weak self] in
            self?.goToNextPage()
        }
        pagerBar.onProgress = { [weak self] in
            self?.presentPageJumpSheet()
        }
        pagerBar.onReply = { [weak self] in
            self?.openReply(quotePost: nil)
        }
        pagerBar.onShare = { [weak self] in
            self?.shareCurrentPage()
        }
    }

    private func refreshPagerBar() {
        pagerBar.update(currentPage: currentPage, pageCount: pageCount)
    }

    private func presentPageJumpSheet() {
        guard pageCount >= 1, currentPage >= 1 else { return }
        let sheet = PageJumpSheetViewController(total: pageCount, current: currentPage) { [weak self] page in
            self?.jumpToPage(page)
        }
        present(sheet, animated: true)
    }

    private func shareCurrentPage() {
        let url = LinkRouter.threadURL(tid: threadId, page: max(currentPage, 1))
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = pagerBar
        present(activity, animated: true)
    }

    private func makeMenu() -> UIMenu {
        var actions: [UIAction] = []
        actions.append(UIAction(title: "收藏本帖", image: UIImage(systemName: "star")) { [weak self] _ in
            self?.addFavorite()
        })
        actions.append(UIAction(title: "页内搜索", image: UIImage(systemName: "text.magnifyingglass")) { [weak self] _ in
            self?.showInPageSearch()
        })
        actions.append(UIAction(title: "只看楼主", image: UIImage(systemName: "person.crop.circle.badge.clock")) { [weak self] _ in
            guard let self, let authorId = self.posts.first(where: { $0.isFirst })?.authorId, authorId > 0 else { return }
            self.toggleAuthorFilter(authorId: authorId, name: self.posts.first(where: { $0.isFirst })?.author)
        })
        if filterAuthorId != nil {
            actions.append(UIAction(title: "显示全部楼层", image: UIImage(systemName: "line.3.horizontal")) { [weak self] _ in
                self?.toggleAuthorFilter(authorId: nil, name: nil)
            })
        }
        actions.append(UIAction(title: "备份全帖(离线)", image: UIImage(systemName: "arrow.down.doc")) { [weak self] _ in
            self?.backupWholeThread()
        })
        actions.append(UIAction(title: "在浏览器打开", image: UIImage(systemName: "safari")) { [weak self] _ in
            guard let self else { return }
            LinkRouter.handle(LinkRouter.threadURL(tid: self.threadId, page: max(self.currentPage, 1)), from: self)
        })
        return UIMenu(children: actions)
    }

    // MARK: - Data

    /// 加载一页并按 mode 并入列表。
    /// - replace:清空已加载窗口,只保留目标页(首次进入 / 跳页 / 刷新)
    /// - append / prepend:只接受紧邻窗口末页 / 首页的页,分别向下追加、向上前插
    private func loadPage(
        _ requestedPage: Int,
        anchorPid: Int? = nil,
        mode: PageLoadMode,
        landing: PageLanding = .keepPosition
    ) {
        guard !isLoading else { return }
        // 兜底:页码归一化到 >= 1,避免任何调用方把 0/负数传给接口
        let page = PostPagerState.normalizedPage(requestedPage)
        // 追加/前插只允许紧邻窗口的页,乱序或过期请求一律丢弃
        switch mode {
        case .replace:
            break
        case .append:
            guard let window, page == window.lastPage + 1 else { return }
        case .prepend:
            guard let window, page == window.firstPage - 1 else { return }
        }
        isLoading = true
        if mode == .replace {
            placeholder.state = .loading("正在加载帖子")
        }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            // 缓存先行(replace 时秒开,后台继续刷新)
            if mode == .replace, let cached = await ResponseCacheService.json(
                forKey: await ResponseCacheService.postsKey(tid: self.threadId, page: page, authorId: self.filterAuthorId)
            ) {
                let cachedResult = DiscuzAPI.parsePosts(cached)
                guard !Task.isCancelled else { return }
                await self.mergeLoadedPage(cachedResult, page: page, anchorPid: anchorPid, mode: .replace, landing: landing)
            }
            do {
                let result = try await DiscuzAPI.shared.posts(tid: self.threadId, page: page, authorId: self.filterAuthorId)
                guard !Task.isCancelled else { return }
                let applied = await self.mergeLoadedPage(result, page: page, anchorPid: anchorPid, mode: mode, landing: landing)
                guard applied, !Task.isCancelled else { return }
                self.isLoading = false
                // 跳转进入时的标题是占位(主题 #tid),用接口返回的真实标题覆盖
                if let subject = result.thread?.subject, !subject.isEmpty {
                    self.displayTitle = subject
                    self.updateTitleView()
                }
                // 落到下一轮 runloop 再评估两端自动加载:既避免在当前 loadTask 里取消自己,
                // 也照顾到「首屏/下一页内容不足一屏、不会产生滚动事件」的情况
                DispatchQueue.main.async { [weak self] in
                    self?.resumeAutoLoad()
                }
                // 历史与回复数落库不占用 loadTask:后续自动加载会取消 loadTask,别把这两次写入一起取消
                if !self.didRecordHistory {
                    self.didRecordHistory = true
                    let historyTitle = result.thread?.subject ?? self.threadTitle
                    let historyThreadId = self.threadId
                    Task.detached(priority: .utility) {
                        await HistoryService.add(threadId: historyThreadId, title: historyTitle)
                    }
                }
                // 记录本次浏览时的回复总数,供版块列表计算「+N 新回复」
                if let replies = result.thread?.replies, let count = Int(replies), count > 0 {
                    let replyThreadId = self.threadId
                    Task.detached(priority: .utility) {
                        await DbThreadService.save(threadId: replyThreadId, replyCount: count)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                // 离线回退:有整帖备份时读备份
                if self.posts.isEmpty, let offline = await PostBackupService.offlinePages(threadId: self.threadId),
                   let target = offline.pages.first(where: { $0.page == page }) {
                    let summary = PostsResult.ThreadSummary(tid: String(self.threadId), subject: offline.subject, replies: "0", author: "", authorId: 0, maxposition: nil)
                    let assembled = target.posts.map { PostAssembler.assemble($0, threadAuthor: summary.author) }
                    let filtered = self.filterPosts(assembled)
                    let parsed = await self.parseBlocks(posts: filtered)
                    guard !Task.isCancelled else { return }
                    self.forumId = nil
                    self.posts = filtered
                    self.blocksByPid = parsed.blocks
                    self.galleryImages = parsed.images
                    self.window = PostFeedWindow(singlePage: page)
                    self.pageByPid = Dictionary(uniqueKeysWithValues: filtered.map { ($0.pid, page) })
                    self.currentPage = page
                    self.pageCount = offline.pages.count
                    self.footerError = nil
                    self.previousError = nil
                    self.isLoading = false
                    self.applySnapshot()
                    self.updateSideBarVisibility()
                    self.placeholder.isHidden = true
                    Toast.show("离线备份内容(第 \(page) 页)", in: self.view)
                    return
                }
                self.isLoading = false
                // WAF 验证码拦截:弹 WebView 人工校验,通过后自动重载本页
                if error.isCaptchaRequired {
                    self.presentCaptcha { [weak self] in
                        self?.loadPage(page, anchorPid: anchorPid, mode: mode, landing: landing)
                    }
                    return
                }
                let message = error.singleLineMessage
                if self.posts.isEmpty {
                    self.renderError(error, page: page)
                } else {
                    // 目标页加载失败但仍保留着已有内容(典型:胶囊跳页回第一页时服务端 503,或连续滚动翻页失败)。
                    // 必须收起整页 loading,否则会一直停在「正在加载帖子」——既看不到内容也没有报错。
                    // 失败标记按方向记录:向上失败不阻塞向下追加,反之亦然;再次滚动到边界不会自动重试,点按钮可重试。
                    if mode == .prepend {
                        self.previousError = message
                    } else {
                        self.footerError = message
                    }
                    self.applySnapshot()
                    self.placeholder.isHidden = true
                    // 接口报错:Toast 提示错误消息(已显示内容保留)
                    Toast.show("第 \(page) 页加载失败:\(message)", in: self.view)
                }
            }
        }
    }

    /// 把一页结果并入列表、刷新快照并完成定位。
    /// - Returns: false 表示任务已取消,调用方不应再改状态
    @discardableResult
    private func mergeLoadedPage(
        _ result: PostsResult,
        page: Int,
        anchorPid: Int?,
        mode: PageLoadMode,
        landing: PageLanding
    ) async -> Bool {
        let filtered = filterPosts(result.posts)
        let incoming: [Post]
        switch mode {
        case .replace:
            incoming = filtered
        case .append, .prepend:
            // 翻页边界 API 可能重复返回相邻页末楼/首楼,先剔除列表中已有的楼层再解析
            incoming = filtered.uniqued(by: \.pid, excluding: posts)
        }
        let (parsedBlocks, pageImages) = await parseBlocks(posts: incoming)
        guard !Task.isCancelled else { return false }

        // 前插前先记住用户正在看的楼层,新内容插到上方后把它放回屏幕原位
        // 只有滚动触发的自动前插才需要锁定原视口;点「上一页」是明确要跳到目标页末条
        let anchor = (mode == .prepend && landing == .keepPosition) ? captureViewportAnchor() : nil

        if let fid = result.forumId { forumId = fid }
        pageCount = max(result.pageCount, 1)
        switch mode {
        case .replace:
            posts = incoming
            blocksByPid = parsedBlocks
            galleryImages = pageImages
            currentVote = result.vote
            window = PostFeedWindow(singlePage: page)
            pageByPid = Dictionary(uniqueKeysWithValues: incoming.map { ($0.pid, page) })
            currentPage = page
        case .append:
            posts.append(contentsOf: incoming)
            for (pid, blocks) in parsedBlocks { blocksByPid[pid] = blocks }
            galleryImages += pageImages
            for post in incoming { pageByPid[post.pid] = page }
            window?.append(page)
            if currentPage == 0 { currentPage = page }
        case .prepend:
            posts.insert(contentsOf: incoming, at: 0)
            for (pid, blocks) in parsedBlocks { blocksByPid[pid] = blocks }
            galleryImages.insert(contentsOf: pageImages, at: 0)
            for post in incoming { pageByPid[post.pid] = page }
            window?.prepend(page)
            if currentPage == 0 { currentPage = page }
        }
        footerError = nil
        previousError = nil
        applySnapshot()
        updateSideBarVisibility()
        placeholder.isHidden = !posts.isEmpty
        if posts.isEmpty {
            placeholder.state = .empty(icon: "doc.text", title: "暂无内容", message: "这个主题还没有可显示的楼层")
        }

        // 程序定位滚动期间暂停「按可见区域同步页码」与自动加载,定位结束后统一同步一次
        withoutPageSync {
            collectionView.layoutIfNeeded()
            switch mode {
            case .replace:
                if let anchorPid, let index = posts.firstIndex(where: { $0.pid == anchorPid }) {
                    // 阅读进度恢复:定位到锚点楼层
                    DispatchQueue.main.async { [weak self] in
                        self?.collectionView.scrollToItem(at: IndexPath(item: 0, section: index), at: .top, animated: false)
                    }
                } else if landing == .top {
                    scrollToTop()
                }
            case .append:
                if landing == .top { scrollToPageTop(page) }
            case .prepend:
                if let anchor {
                    // 自动向上加载:新页插在列表上方,锁定原视口位置,让用户无感继续向上滚
                    restoreViewportAnchor(anchor)
                } else if landing == .bottom {
                    scrollToPageBottom(page)
                }
            }
        }
        syncCurrentPageAfterProgrammaticScroll()
        return true
    }

    // MARK: - 连续翻页与定位

    /// 程序定位滚动期间挂起滚动回调里的页码同步与自动加载,避免中途经过的页被误判为当前页
    private func withoutPageSync(_ body: () -> Void) {
        isAdjustingScroll = true
        defer { isAdjustingScroll = false }
        body()
    }

    /// 当前页 = 视口内最上方可见楼层所在页
    private func syncCurrentPageWithVisiblePosts() {
        guard currentPage > 0, !posts.isEmpty, !isAdjustingScroll else { return }
        guard let topSection = collectionView.indexPathsForVisibleItems.map(\.section).min(),
              posts.indices.contains(topSection),
              let page = pageByPid[posts[topSection].pid],
              page != currentPage else { return }
        currentPage = page
        updateTitleView()
    }

    /// 程序定位滚动(上一页/下一页/跳页)之后同步页码:先让布局消化新的 contentOffset,
    /// 否则 indexPathsForVisibleItems 还是滚动前的旧可见项,页码会慢一拍
    private func syncCurrentPageAfterProgrammaticScroll() {
        collectionView.layoutIfNeeded()
        syncCurrentPageWithVisiblePosts()
    }

    /// 加载收尾后重新评估两端:内容不足一屏或视口已贴近边界时继续自动加载
    private func resumeAutoLoad() {
        guard !isLoading, !isAdjustingScroll else { return }
        loadPreviousPageIfNeeded()
        loadNextPageIfNeeded()
    }

    /// 视口接近窗口顶部且上方还有页时,自动前插上一页(锚定原视口,用户可无感继续向上滚)
    private func loadPreviousPageIfNeeded() {
        guard !isLoading, !isAdjustingScroll, currentPage > 0,
              let window, let previous = window.previousPageToLoad else { return }
        let distanceToTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        if previousError != nil {
            // 上次失败后不再自动重试;只有用户继续上滑、真正顶到列表顶部时才重试一次
            guard distanceToTop <= 0 else { return }
            previousError = nil
        } else {
            guard distanceToTop <= Self.previousPagePreloadDistance else { return }
        }
        loadPage(previous, mode: .prepend)
    }

    /// 视口接近窗口底部(或内容不足以填满视口)且下方还有页时,自动追加下一页
    private func loadNextPageIfNeeded() {
        guard !isLoading, !isAdjustingScroll, currentPage > 0,
              let window, let next = window.nextPageToLoad(pageCount: pageCount) else { return }
        let visibleBottom = collectionView.contentOffset.y + collectionView.bounds.height
        let contentBottom = collectionView.contentSize.height + collectionView.adjustedContentInset.bottom
        let distanceToBottom = contentBottom - visibleBottom
        if footerError != nil {
            // 同上:失败后只在用户真正滑到底时重试,避免反复请求
            guard distanceToBottom <= 0 else { return }
            footerError = nil
        } else {
            guard distanceToBottom <= Self.nextPagePreloadDistance else { return }
        }
        loadPage(next, mode: .append)
    }

    /// 记住视口内最上方可见楼层及其距视口顶部的位置
    private func captureViewportAnchor() -> ViewportAnchor? {
        guard let topSection = collectionView.indexPathsForVisibleItems.map(\.section).min(),
              posts.indices.contains(topSection),
              let attrs = collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: topSection))
        else { return nil }
        return ViewportAnchor(pid: posts[topSection].pid, offsetFromTop: attrs.frame.minY - collectionView.contentOffset.y)
    }

    /// 前插内容后把锚点楼层放回视口原位。
    /// 自尺寸 cell 的高度要跨几轮布局才稳定(文本/图片测量),所以这里同步校正一次,
    /// 再在随后的几轮 runloop 里继续校正,直到锚点相对视口的位置与记录值一致。
    private func restoreViewportAnchor(_ anchor: ViewportAnchor, attemptsLeft: Int = 4) {
        guard let section = posts.firstIndex(where: { $0.pid == anchor.pid }) else { return }
        let indexPath = IndexPath(item: 0, section: section)
        collectionView.layoutIfNeeded()
        guard let attrs = collectionView.layoutAttributesForItem(at: indexPath) else {
            // 极端情况下拿不到 layout attributes:退化为把锚点楼层置顶,至少不让阅读位置错乱
            collectionView.scrollToItem(at: indexPath, at: .top, animated: false)
            return
        }
        let target = attrs.frame.minY - anchor.offsetFromTop
        let delta = target - collectionView.contentOffset.y
        guard abs(delta) > 0.5 else { return }
        collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: target), animated: false)
        guard attemptsLeft > 0 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // 用户已经接手滚动就不要再回拉,否则会和他抢滚动
            guard !self.isDraggingOrDecelerating else { return }
            self.restoreViewportAnchor(anchor, attemptsLeft: attemptsLeft - 1)
        }
    }

    /// 用户正在拖动或惯性滚动
    private var isDraggingOrDecelerating: Bool {
        collectionView.isDragging || collectionView.isDecelerating
    }

    /// 窗口内（含已加载的多页）第一个属于指定页的 section
    private func firstSection(ofPage page: Int) -> Int? {
        posts.firstIndex { pageByPid[$0.pid] == page }
    }

    /// 窗口内最后一个属于指定页的 section
    private func lastSection(ofPage page: Int) -> Int? {
        posts.lastIndex { pageByPid[$0.pid] == page }
    }

    private func scrollToTop() {
        let top = CGPoint(x: collectionView.contentOffset.x, y: -collectionView.adjustedContentInset.top)
        collectionView.setContentOffset(top, animated: false)
    }

    /// 把指定页第一条楼层滚到视口顶部
    private func scrollToPageTop(_ page: Int) {
        guard let section = firstSection(ofPage: page) else { return }
        collectionView.scrollToItem(at: IndexPath(item: 0, section: section), at: .top, animated: false)
    }

    /// 把指定页最后一条楼层滚到视口底部(向上阅读时从该页末条开始)
    private func scrollToPageBottom(_ page: Int) {
        guard let section = lastSection(ofPage: page) else { return }
        collectionView.scrollToItem(at: IndexPath(item: lastItemIndex(inSection: section), section: section), at: .bottom, animated: false)
    }

    /// 与 applySnapshot 的条目构成保持一致:返回该楼层 section 内最后一项的下标
    private func lastItemIndex(inSection section: Int) -> Int {
        guard posts.indices.contains(section) else { return 0 }
        let post = posts[section]
        if post.hideFlag == 1 { return 0 }
        var count = 1 // 楼层头
        if post.isFirst, currentVote != nil { count += 1 }
        count += (blocksByPid[post.pid] ?? []).count
        return max(count - 1, 0)
    }

    /// 上一页:定位到目标页最后一条(贴视口底部);目标页尚未加载时先向上前插再定位
    private func goToPreviousPage() {
        guard let target = PostPagerState(currentPage: currentPage, pageCount: pageCount).previousTarget,
              let window else { return }
        if window.contains(target) {
            // 目标页已加载:直接滚到该页末条;若该页楼层全被过滤,则停到窗口内更早一页的末条
            let fallback = stride(from: target, through: window.firstPage, by: -1).first { lastSection(ofPage: $0) != nil }
            if let page = fallback {
                withoutPageSync { scrollToPageBottom(page) }
                syncCurrentPageAfterProgrammaticScroll()
            } else if let previous = window.previousPageToLoad {
                loadPage(previous, mode: .prepend, landing: .bottom)
            }
            return
        }
        // 窗口只覆盖连续页且当前页在窗口内,所以窗口外的上一页必然是紧邻窗口顶部的一页
        if target == window.firstPage - 1 {
            loadPage(target, mode: .prepend, landing: .bottom)
        }
    }

    /// 下一页:定位到目标页第一条(贴视口顶部);目标页尚未加载时先向下追加再定位
    private func goToNextPage() {
        guard let target = PostPagerState(currentPage: currentPage, pageCount: pageCount).nextTarget,
              let window else { return }
        if window.contains(target) {
            let fallback = (target...window.lastPage).first { firstSection(ofPage: $0) != nil }
            if let page = fallback {
                withoutPageSync { scrollToPageTop(page) }
                syncCurrentPageAfterProgrammaticScroll()
            } else if let next = window.nextPageToLoad(pageCount: pageCount) {
                loadPage(next, mode: .append, landing: .top)
            }
            return
        }
        if target == window.lastPage + 1 {
            loadPage(target, mode: .append, landing: .top)
        }
    }

    /// 跳页(滚轮选择):目标页已加载则直接滚到该页首条;未加载则重建为该页并从页首开始
    private func jumpToPage(_ page: Int) {
        guard page >= 1, page <= pageCount, let window else { return }
        if window.contains(page) {
            if let sectionPage = (page...window.lastPage).first(where: { firstSection(ofPage: $0) != nil }) {
                withoutPageSync { scrollToPageTop(sectionPage) }
                syncCurrentPageAfterProgrammaticScroll()
            }
            return
        }
        loadPage(page, mode: .replace, landing: .top)
    }

    /// 黑名单/屏蔽词过滤(模型组装层,对齐 S1-Next Posts.filterPostList)
    private func filterPosts(_ input: [Post]) -> [Post] {
        let snapshot = BlacklistService.shared.snapshot
        var output: [Post] = []
        output.reserveCapacity(input.count)
        for var post in input.uniqued(by: \.pid) {
            if post.isFirst {
                // 主楼标题也可命中屏蔽词
                if snapshot.wordLevel(in: threadTitle) == 2 { continue }
            }
            switch snapshot.postLevel(uid: post.authorId, name: post.author) {
            case 2: continue
            case 1:
                post.hideFlag = 1
                post.hideRemark = snapshot.matchedRemark(uid: post.authorId, name: post.author)
            default: break
            }
            if post.hideFlag == 0, snapshot.wordLevel(in: post.preprocessedHTML) == 2 { continue }
            if post.hideFlag == 0, snapshot.wordLevel(in: post.preprocessedHTML) == 1 {
                post.hideFlag = 1
                post.hideRemark = nil
            }
            output.append(post)
        }
        return output
    }

    private func parseBlocks(posts: [Post]) async -> (blocks: [Int: [PostBlock]], images: [PostImage]) {
        let snapshot = BlacklistService.shared.snapshot
        let quoteReplacer: @Sendable (String) -> String? = { snapshot.quoteReplacement(author: $0) }
        let baseURL = S1APIClient.shared.baseURL
        let result = await Task.detached(priority: .userInitiated) { () -> ([Int: [PostBlock]], [PostImage]) in
            var blocksMap: [Int: [PostBlock]] = [:]
            var images: [PostImage] = []
            for post in posts {
                // 全部附件(含图片附件)交给拆分器:移动 API 游客态不内嵌附件图,补到块尾;
                // 登录态正文里的 [attach] BBCode 用附件元数据替换为图片/文件链接。
                let extras = post.attachments.sorted(by: { $0.key < $1.key }).map(\.value)
                let blocks = BlockSplitter.split(
                    html: post.preprocessedHTML,
                    baseURL: baseURL,
                    quoteReplacer: quoteReplacer,
                    extraAttachments: extras,
                    attachmentsByAid: post.attachments
                )
                blocksMap[post.pid] = blocks
                for block in blocks {
                    if case let .image(image) = block { images.append(image) }
                }
            }
            return (blocksMap, images)
        }.value
        return (result.0, result.1)
    }

    // MARK: - Snapshot

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        // 兜底:同一 pid 两次出现会让 diffable data source 抛 IDENTIFIER_ALREADY_EXISTS
        for post in posts.uniqued(by: \.pid) {
            snapshot.appendSections([post.pid])
            if post.hideFlag == 1 {
                snapshot.appendItems([.hidden(remark: post.hideRemark)], toSection: post.pid)
                continue
            }
            let header = PostHeaderModel(
                pid: post.pid,
                author: post.author,
                authorId: post.authorId,
                avatarURL: post.avatarURL,
                dateTimeText: post.dateTimeText,
                floor: post.floor,
                isOp: post.isOp,
                showsTopDivider: !post.isFirst
            )
            snapshot.appendItems([.header(header)], toSection: post.pid)
            if post.isFirst, let vote = currentVote {
                snapshot.appendItems([.vote(vote)], toSection: post.pid)
            }
            for (offset, block) in (blocksByPid[post.pid] ?? []).enumerated() {
                snapshot.appendItems([.block(offset: offset, block: block)], toSection: post.pid)
            }
        }
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            self?.updateTitleView()
        }
    }

    private func updateTitleView() {
        title = "\(displayTitle)(\(currentPage)/\(pageCount))"
        navigationItem.rightBarButtonItem?.menu = makeMenu()
        refreshPagerBar()
    }

    /// WAF 验证码:弹 WebView 人工校验,通过后执行 retry(通常为重载本页)
    private func presentCaptcha(retry: @escaping () -> Void) {
        CaptchaFlow.present(url: AppSettings.effectiveBaseURL.appending(path: "forum.php"), from: self, onRetry: retry)
    }

    private func renderError(_ error: Error, page: Int) {
        // 记录本次实际请求的页码,而非尚未写入的 currentPage(否则首次进入会误报 page=0)
        NetworkLog.net.error("帖子加载失败 tid=\(self.threadId, privacy: .public) page=\(page, privacy: .public) error=\(String(describing: error), privacy: .public)")
        placeholder.state = .error(
            icon: "wifi.exclamationmark",
            title: "帖子加载失败",
            message: error.singleLineMessage,
            retry: { [weak self] in
                self?.loadPage(PostPagerState.normalizedPage(page), mode: .replace, landing: .top)
            }
        )
    }

    // MARK: - 阅读进度

    private func saveReadProgress() {
        guard AppSettings.autoSaveProgress, currentPage > 0 else { return }
        let visibleSections = collectionView.indexPathsForVisibleItems.map(\.section)
        guard let firstSection = visibleSections.min(), posts.indices.contains(firstSection) else { return }
        let anchorPid = posts[firstSection].pid
        let page = currentPage
        Task { await ReadProgressService.save(threadId: threadId, page: page, anchorPid: anchorPid) }
    }

    // MARK: - M3:投票 / 备份 / 长图 / 页内搜索 / 只看他

    private func submitVote(_ optionIds: [Int]) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await DiscuzAPI.shared.votePoll(tid: self.threadId, optionIds: optionIds)
                Toast.show("投票成功", in: self.view ?? UIView())
                self.loadPage(self.currentPage, mode: .replace)
            } catch {
                Toast.show(error.singleLineMessage, in: self.view ?? UIView())
            }
        }
    }

    private func backupWholeThread() {
        let alert = UIAlertController(title: "备份全帖", message: "将逐页抓取全部 \(pageCount) 页并保存到本机(约 \(pageCount * 1)s)", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "开始备份", style: .default) { [weak self] _ in
            guard let self else { return }
            Task {
                do {
                    try await PostBackupService.backupWholeThread(threadId: self.threadId, pageCount: self.pageCount) { done, total, _ in
                        Toast.show("备份中 \(done)/\(total) 页…", in: self.view ?? UIView())
                    }
                    Toast.show("备份完成,可在「我的 - 帖子备份」离线阅读", in: self.view ?? UIView())
                } catch {
                    Toast.show(error.singleLineMessage, in: self.view ?? UIView())
                }
            }
        })
        present(alert, animated: true)
    }

    private func sharePostAsImage(_ post: Post) {
        let blocks = blocksByPid[post.pid] ?? []
        let url = LinkRouter.threadURL(tid: threadId, page: max(currentPage, 1))
        Task { [weak self] in
            guard let self else { return }
            let image = await ShareCardRenderer.render(
                post: post,
                blocks: blocks,
                threadTitle: self.navigationItem.title ?? self.threadTitle,
                threadURL: url
            )
            let activity = UIActivityViewController(activityItems: [image], applicationActivities: nil)
            self.present(activity, animated: true)
        }
    }

    private func showInPageSearch() {
        let alert = UIAlertController(title: "页内搜索", message: "在已加载的楼层中搜索", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "关键词或用户名" }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "搜索", style: .default) { [weak self] _ in
            guard let self, let keyword = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !keyword.isEmpty
            else { return }
            self.locateInPage(keyword: keyword)
        })
        present(alert, animated: true)
    }

    private func locateInPage(keyword: String) {
        for (index, post) in posts.enumerated() where post.hideFlag == 0 {
            let hitAuthor = post.author.localizedCaseInsensitiveContains(keyword)
            let hitBody = blocksByPid[post.pid]?.contains { block in
                switch block {
                case let .text(attributed), let .fallback(attributed), let .quote(_, _, attributed):
                    return attributed.value.string.localizedCaseInsensitiveContains(keyword)
                case let .code(code):
                    return code.localizedCaseInsensitiveContains(keyword)
                default: return false
                }
            } ?? false
            if hitAuthor || hitBody {
                collectionView.scrollToItem(at: IndexPath(item: 0, section: index), at: .top, animated: true)
                Toast.show("定位到 \(post.floor ?? index + 1) 楼", in: view)
                return
            }
        }
        Toast.show("已加载楼层中未找到", in: view)
    }

    private func toggleAuthorFilter(authorId: Int?, name: String?) {
        filterAuthorId = authorId
        reloadWithFilter(name: name)
    }

    private func reloadWithFilter(name: String?) {
        navigationItem.title = filterAuthorId != nil ? "\(name ?? "只看该用户")的楼层" : displayTitle
        loadPage(1, mode: .replace, landing: .top)
    }

    // MARK: - 收藏

    private func addFavorite() {
        guard SessionStore.shared.state.isLoggedIn else {
            present(LoginViewController(), animated: true)
            return
        }
        let alert = UIAlertController(title: "收藏本帖", message: threadTitle, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "备注(可选)"
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "收藏", style: .default) { [weak self] _ in
            guard let self else { return }
            Task {
                do {
                    try await DiscuzAPI.shared.addFavorite(tid: self.threadId, description: alert.textFields?.first?.text ?? "")
                    Toast.show("已收藏", in: self.view ?? UIView())
                } catch {
                    Toast.show(error.singleLineMessage, in: self.view ?? UIView())
                }
            }
        })
        present(alert, animated: true)
    }

    // MARK: - Gallery

    private func openGallery(_ tapped: PostImage) {
        guard let index = galleryImages.firstIndex(where: { $0.url == tapped.url }) else { return }
        let gallery = GalleryViewController(images: galleryImages, startIndex: index)
        present(gallery, animated: false)
    }
}

// MARK: - UICollectionViewDelegate

extension PostListViewController: UICollectionViewDelegate {

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isAdjustingScroll else { return }
        syncCurrentPageWithVisiblePosts()
        // 向上连续阅读:接近窗口顶部时前插上一页
        loadPreviousPageIfNeeded()
        // 向下连续阅读:接近窗口底部时追加下一页(willDisplay 之外再兜一层,内容不足一屏时也生效)
        loadNextPageIfNeeded()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        // 滚动到窗口末尾附近时提前追加下一页
        guard !isLoading, footerError == nil, currentPage > 0,
              indexPath.section >= posts.count - 2,
              let window, let next = window.nextPageToLoad(pageCount: pageCount) else { return }
        loadPage(next, mode: .append)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard posts.indices.contains(indexPath.section) else { return nil }
        let post = posts[indexPath.section]
        guard post.hideFlag == 0 else { return nil }

        let copyText = UIAction(
            title: "复制楼层文本",
            image: UIImage(systemName: "doc.on.doc")
        ) { [weak self] _ in
            guard let self else { return }
            let blocks = self.blocksByPid[post.pid] ?? []
            let text = blocks.compactMap { block -> String? in
                switch block {
                case let .text(attributed), let .fallback(attributed), let .quote(_, _, attributed):
                    return attributed.value.string
                case let .code(code):
                    return code
                default: return nil
                }
            }.joined(separator: "\n")
            UIPasteboard.general.string = text
            Toast.show("已复制", in: self.view ?? UIView())
        }
        let copyLink = UIAction(
            title: "复制楼层链接",
            image: UIImage(systemName: "link")
        ) { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.string = LinkRouter.threadURL(tid: self.threadId, page: max(self.currentPage, 1)).absoluteString
            Toast.show("已复制链接", in: self.view ?? UIView())
        }
        let favorite = UIAction(
            title: "收藏本帖",
            image: UIImage(systemName: "star")
        ) { [weak self] _ in
            self?.addFavorite()
        }
        let shareCard = UIAction(
            title: "生成长图",
            image: UIImage(systemName: "photo.on.rectangle.angled")
        ) { [weak self] _ in
            guard let self else { return }
            self.sharePostAsImage(post)
        }
        let reply = UIAction(
            title: "回复",
            image: UIImage(systemName: "arrowshape.turn.up.left")
        ) { [weak self] _ in
            self?.openReply(quotePost: nil)
        }
        let quoteReply = UIAction(
            title: "引用回复",
            image: UIImage(systemName: "quote.opening")
        ) { [weak self] _ in
            self?.openReply(quotePost: post)
        }
        let rate = UIAction(
            title: "评分",
            image: UIImage(systemName: "star.circle")
        ) { [weak self] _ in
            guard let self else { return }
            self.present(RateViewController(threadId: self.threadId, postId: post.pid, authorName: post.author), animated: true)
        }
        let rateDetails = UIAction(
            title: "评分明细",
            image: UIImage(systemName: "list.star")
        ) { [weak self] _ in
            guard let self else { return }
            self.navigationController?.pushViewController(
                RateDetailsViewController(threadId: self.threadId, postId: post.pid, authorName: post.author),
                animated: true
            )
        }
        let report = UIAction(
            title: "举报",
            image: UIImage(systemName: "exclamationmark.shield"),
            attributes: .destructive
        ) { [weak self] _ in
            guard let self else { return }
            ReportFlow.present(from: self, threadId: self.threadId, postId: post.pid)
        }
        var children: [UIAction] = [reply, quoteReply, copyText, copyLink, favorite, rate, rateDetails, shareCard, report]
        // 自己的帖子:编辑(需要 fid——从当前 URL 上下文取不到时退化为隐藏)
        if post.authorId == SessionStore.shared.state.uid, let fid = self.forumId {
            let edit = UIAction(
                title: "编辑",
                image: UIImage(systemName: "pencil")
            ) { [weak self] _ in
                guard let self else { return }
                self.present(UINavigationController(rootViewController: EditPostViewController(forumId: fid, threadId: self.threadId, postId: post.pid)), animated: true)
            }
            children.append(edit)
        }
        return UIContextMenuConfiguration(actionProvider: { _ in
            UIMenu(children: children)
        })
    }
}
