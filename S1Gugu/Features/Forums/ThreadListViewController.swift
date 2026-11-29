import UIKit
import SnapKit

// MARK: - Cell

final class ThreadCell: UICollectionViewListCell {

    private let replyCountChip = UIView()
    private let replyCountLabel = UILabel()
    private let newReplyLabel = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        applyFlatListBackground()

        // 回复数徽标(参考 S1 移动版列表:前置定宽灰底数字,≥1 万缩写为 K)
        replyCountLabel.font = .preferredFont(forTextStyle: .footnote)
        replyCountLabel.textColor = Theme.replyChipUnreadText
        replyCountLabel.adjustsFontForContentSizeCategory = true
        // 定宽徽标:极端大字体下缩字兜底
        replyCountLabel.adjustsFontSizeToFitWidth = true
        replyCountLabel.minimumScaleFactor = 0.75
        replyCountLabel.textAlignment = .center
        replyCountLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        replyCountChip.backgroundColor = Theme.replyChipUnreadBackground
        replyCountChip.layer.cornerRadius = 6
        replyCountChip.clipsToBounds = true
        replyCountChip.addSubview(replyCountLabel)
        replyCountLabel.snp.makeConstraints { make in
            make.leading.greaterThanOrEqualToSuperview().inset(4)
            make.trailing.lessThanOrEqualToSuperview().inset(4)
            make.centerX.equalToSuperview()
            make.top.bottom.equalToSuperview().inset(3)
        }

        // 徽标下方的「+N」新回复数(accent 色小字,无新回复时隐藏)
        newReplyLabel.font = .preferredFont(forTextStyle: .caption2)
        newReplyLabel.textColor = Theme.replyChipNewReply
        newReplyLabel.adjustsFontForContentSizeCategory = true
        newReplyLabel.textAlignment = .center
        newReplyLabel.isHidden = true
        contentView.addSubview(newReplyLabel)

        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontForContentSizeCategory = true

        metaLabel.font = .preferredFont(forTextStyle: .footnote)
        metaLabel.textColor = Theme.secondaryLabel
        metaLabel.adjustsFontForContentSizeCategory = true

        contentView.addSubview(replyCountChip)
        contentView.addSubview(titleLabel)
        contentView.addSubview(metaLabel)
        replyCountChip.snp.makeConstraints { make in
            make.leading.equalTo(contentView.layoutMarginsGuide.snp.leading)
            make.top.equalToSuperview().inset(12)
            make.width.equalTo(40)
        }
        newReplyLabel.snp.makeConstraints { make in
            make.centerX.equalTo(replyCountChip)
            make.top.equalTo(replyCountChip.snp.bottom).offset(1)
            make.leading.greaterThanOrEqualToSuperview().inset(2)
            make.trailing.lessThanOrEqualToSuperview().inset(2)
        }
        titleLabel.snp.makeConstraints { make in
            make.leading.equalTo(replyCountChip.snp.trailing).offset(10)
            make.top.equalToSuperview().inset(10)
            make.trailing.equalTo(contentView.layoutMarginsGuide.snp.trailing)
        }
        metaLabel.snp.makeConstraints { make in
            make.leading.equalTo(replyCountChip.snp.trailing).offset(10)
            make.top.equalTo(titleLabel.snp.bottom).offset(Theme.Spacing.titleToSecondary)
            make.trailing.equalTo(contentView.layoutMarginsGuide.snp.trailing)
            make.bottom.lessThanOrEqualToSuperview().inset(10)
        }
        // 分隔线从标题 leading 开始,不伸进左侧回复数徽标区域
        separatorLayoutGuide.leadingAnchor
            .constraint(equalTo: titleLabel.leadingAnchor)
            .isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 收藏 / 浏览历史等「标题 + 备注 + 回复数」列表复用主题列表的行布局。
    /// 不展示置顶/投票徽标,其余与 `configure(_:isRead:)` 一致。
    func configure(title: String, meta: String, replyCount: Int, newReplyCount: Int = 0, isRead: Bool) {
        applyReplyChipStyle(isRead: isRead)
        replyCountLabel.text = Self.replyCountText(replyCount)
        if newReplyCount > 0 {
            newReplyLabel.text = "+\(newReplyCount)"
            newReplyLabel.isHidden = false
        } else {
            newReplyLabel.text = nil
            newReplyLabel.isHidden = true
        }

        titleLabel.attributedText = nil
        titleLabel.text = title
        titleLabel.textColor = Theme.label
        metaLabel.text = meta
        metaLabel.textColor = Theme.secondaryLabel
    }

    func configure(_ thread: Thread, isRead: Bool) {
        applyReplyChipStyle(isRead: isRead)
        replyCountLabel.text = Self.replyCountText(thread.replyCount)
        if let newCount = thread.newReplyCount {
            newReplyLabel.text = "+\(newCount)"
            newReplyLabel.isHidden = false
        } else {
            newReplyLabel.text = nil
            newReplyLabel.isHidden = true
        }

        if thread.isHiddenByBlacklist {
            titleLabel.attributedText = nil
            titleLabel.text = "已屏蔽主题"
            titleLabel.textColor = Theme.tertiaryLabel
            metaLabel.text = thread.blacklistRemark.map { "\(thread.author) · \($0)" } ?? thread.author
            metaLabel.textColor = Theme.tertiaryLabel
            return
        }

        // 置顶/投票方框徽标以文本附件形式内联在标题前:换行自然,
        // 第二行从标题 leading 起始,徽标只占第一行前缀
        let titleFont = UIFont.preferredFont(forTextStyle: .body)
        let titleColor: UIColor = isRead ? Theme.secondaryLabel : Theme.label
        let accent = Theme.accent.resolvedColor(with: traitCollection)
        let content = NSMutableAttributedString()
        if thread.isSticky {
            content.append(NSAttributedString(attachment: Self.badgeAttachment(text: "置顶", accent: accent, titleFont: titleFont, scale: traitCollection.displayScale)))
        }
        if thread.isVote {
            content.append(NSAttributedString(attachment: Self.badgeAttachment(text: "投票", accent: accent, titleFont: titleFont, scale: traitCollection.displayScale)))
        }
        if content.length > 0 {
            content.append(NSAttributedString(string: " ", attributes: [.font: titleFont]))
        }
        content.append(NSAttributedString(
            string: thread.title,
            attributes: [.font: titleFont, .foregroundColor: titleColor]
        ))
        titleLabel.attributedText = content

        var meta: [String] = []
        if !thread.author.isEmpty { meta.append(thread.author) }
        let published = thread.relativePublishedText
        if !published.isEmpty { meta.append(published) }
        metaLabel.text = meta.joined(separator: " · ")
        metaLabel.textColor = Theme.secondaryLabel
    }

    /// 已读:深橄榄底白字;未读:浅橄榄底绿字;「+N」统一用未读绿
    private func applyReplyChipStyle(isRead: Bool) {
        replyCountChip.backgroundColor = isRead ? Theme.replyChipReadBackground : Theme.replyChipUnreadBackground
        replyCountLabel.textColor = isRead ? Theme.replyChipReadText : Theme.replyChipUnreadText
        newReplyLabel.textColor = Theme.replyChipNewReply
    }

    // MARK: 内联方框徽标

    private static var badgeImageCache: [String: UIImage] = [:]

    /// 方框徽标渲染为图片(accent 描边 + 圆角,内留 padding),按颜色/倍率缓存
    private static func badgeImage(text: String, accent: UIColor, scale: CGFloat) -> UIImage {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        accent.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let key = "\(text)|\(Int(red * 255)),\(Int(green * 255)),\(Int(blue * 255))|\(scale)"
        if let cached = badgeImageCache[key] { return cached }

        let font = UIFont.preferredFont(forTextStyle: .caption1)
        let insets = UIEdgeInsets(top: 2, left: 5, bottom: 2, right: 5)
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        let size = CGSize(
            width: ceil(textSize.width) + insets.left + insets.right + 1,
            height: ceil(textSize.height) + insets.top + insets.bottom + 1
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(scale, 1)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let border = UIBezierPath(
                roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5),
                cornerRadius: 3
            )
            accent.withAlphaComponent(0.45).setStroke()
            border.lineWidth = 1
            border.stroke()
            (text as NSString).draw(
                at: CGPoint(x: insets.left, y: insets.top),
                withAttributes: [.font: font, .foregroundColor: accent]
            )
        }
        badgeImageCache[key] = image
        return image
    }

    /// 文本附件:chip 图片相对标题首行 cap 高度垂直居中
    private static func badgeAttachment(text: String, accent: UIColor, titleFont: UIFont, scale: CGFloat) -> NSTextAttachment {
        let image = badgeImage(text: text, accent: accent, scale: scale)
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = CGRect(
            x: 0,
            y: ((titleFont.capHeight - image.size.height) / 2).rounded(),
            width: image.size.width,
            height: image.size.height
        )
        return attachment
    }

    /// 8891 → "8891",13041 → "13.0K"
    private static func replyCountText(_ count: Int) -> String {
        count >= 10_000 ? String(format: "%.1fK", Double(count) / 1000) : "\(count)"
    }
}

final class FooterCell: UICollectionViewCell {

    private let spinner = UIActivityIndicatorView(style: .medium)
    private let textLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private var retryAction: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        textLabel.font = .preferredFont(forTextStyle: .footnote)
        textLabel.textColor = Theme.tertiaryLabel
        textLabel.adjustsFontForContentSizeCategory = true

        retryButton.configuration = {
            var config = UIButton.Configuration.gray()
            config.title = "重试"
            config.cornerStyle = .capsule
            return config
        }()
        retryButton.addAction(UIAction { [weak self] _ in self?.retryAction?() }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [spinner, textLabel, retryButton])
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        contentView.addSubview(stack)
        stack.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.top.equalToSuperview().inset(16)
            make.bottom.equalToSuperview().inset(16)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(isLoading: Bool, canLoadMore: Bool, error: String?, retry: (() -> Void)?) {
        spinner.isHidden = !isLoading
        if isLoading { spinner.startAnimating() } else { spinner.stopAnimating() }
        retryAction = retry
        retryButton.isHidden = (error == nil)
        if let error {
            textLabel.text = error
            textLabel.textColor = Theme.secondaryLabel
        } else {
            textLabel.text = canLoadMore ? "" : "没有更多了"
            textLabel.textColor = Theme.tertiaryLabel
        }
    }
}

// MARK: - ViewController

/// 版块主题列表:50 条/页无限滚动;黑名单在模型组装层过滤。
@MainActor
final class ThreadListViewController: UIViewController {

    enum ListItem: Hashable {
        case thread(Thread)
        case footer(isLoading: Bool, canLoadMore: Bool, error: String?)
    }

    private let forum: Forum
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, ListItem>!

    private let placeholder = StatefulPlaceholderView()
    /// 导航栏正下方的细条加载指示:仅用于「有缓存时重新进入的后台自动刷新」
    private let loadingBar = LoadingBar()
    /// 列表顶部 header 的缓存时间文案:展示当前列表数据的更新时间,由 supplementaryViewProvider 渲染
    private var cacheAgeText: String?
    /// 当前屏上显示缓存时间的 header 标签(供文案变化时就地更新)
    private weak var cacheAgeLabel: UILabel?
    /// 缓存时间 header 的 elementKind
    private static let cacheAgeHeaderKind = "cacheAgeHeader"

    private var threads: [Thread] = []
    private var page = 0
    private var canLoadMore = true
    private var isLoading = false
    private var footerError: String?
    private var loadTask: Task<Void, Never>?
    private var readThreadIds: Set<Int> = []
    private var lastReplyCounts: [Int: Int] = [:]
    private var threadTypes: [String: String] = [:]
    private var subForums: [Forum] = []
    private var selectedTypeId: String?
    private var isForumFavorite = false
    private var needsBlacklistReload = false
    /// 最近一次第一页网络刷新时间,用于「后台超过一小时切回前台自动刷新」
    private var lastDataRefreshAt: Date?
    /// 切回前台时数据超过该时长则重新拉取第一页
    private static let dataStaleInterval: TimeInterval = 3600
    /// 程序化显示下拉菊花时,列表需要上滚露出菊花的高度
    private static let refreshRevealHeight: CGFloat = 60
    /// 程序化显示菊花前列表的位置,刷新结束后还原(避免首行被截断)
    private var programmaticRefreshOrigin: CGPoint?
    /// 还原偏移的令牌,避免上一轮的延迟还原覆盖新一轮刷新的位置
    private var refreshRestoreToken: Int = 0

    init(forum: Forum) {
        self.forum = forum
        super.init(nibName: nil, bundle: nil)
        // 帖子列表沉浸浏览:隐藏全局 TabBar,返回论坛首页时自动恢复
        hidesBottomBarWhenPushed = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.background
        navigationItem.title = forum.name ?? "主题列表"
        setupCollectionView()
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: makeMenu())
        setupLoadingBar()
        setupPlaceholder()
        NotificationCenter.default.addObserver(
            self, selector: #selector(blacklistDidChange),
            name: BlacklistService.didChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil
        )
        Task { [weak self] in
            await BlacklistService.shared.reloadIfNeeded()
            guard let self else { return }
            self.isForumFavorite = await ForumFavoriteService.isFavorite(forumId: self.forum.id)
            await self.reloadReadState()
            self.reloadFirstPage()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if needsBlacklistReload, !isLoading {
            needsBlacklistReload = false
            reloadFirstPage()
        }
        // 从帖子返回时刷新已读状态、上次浏览回复数、版块收藏状态与相对时间文案
        Task { [weak self] in
            guard let self else { return }
            self.isForumFavorite = await ForumFavoriteService.isFavorite(forumId: self.forum.id)
            await self.reloadReadState(refreshTimes: true)
        }
    }

    /// 黑名单或屏蔽词变更:当前可见就重新拉取第一页,否则等下次进入列表时刷新
    @objc private func blacklistDidChange() {
        guard viewIfLoaded?.window != nil, navigationController?.topViewController === self else {
            needsBlacklistReload = true
            return
        }
        if isLoading {
            needsBlacklistReload = true
        } else {
            reloadFirstPage()
        }
    }

    /// 后台切回前台:列表数据超过一小时则重新拉取第一页刷新
    @objc private func appWillEnterForeground() {
        guard viewIfLoaded?.window != nil, navigationController?.topViewController === self else { return }
        guard !isLoading, page > 0, let loadedAt = lastDataRefreshAt else { return }
        guard Date().timeIntervalSince(loadedAt) > Self.dataStaleInterval else { return }
        lastDataRefreshAt = Date()
        // 用系统下拉刷新菊花提示刷新中
        beginRefreshingFromTop()
        // 缓存先行展示旧列表,菊花持续到网络返回,避免整页 loading 盖住内容
        reloadFirstPage(fromPullToRefresh: true)
    }

    private func reloadReadState(refreshTimes: Bool = false) async {
        let history = await HistoryService.entries()
        let ids = Set(history.map(\.threadId))
        let counts = await DbThreadService.entries(threadIds: ids.sorted())
        var changed = false
        if ids != readThreadIds {
            readThreadIds = ids
            changed = true
        }
        let newCounts = counts.mapValues(\.lastCountWhenView)
        if newCounts != lastReplyCounts {
            lastReplyCounts = newCounts
            changed = true
        }
        // 相对时间会随停留时间变旧,回到列表时即使已读状态没变也重跑一次配置
        if changed || refreshTimes {
            reconfigureThreadCells()
        }
    }

    /// 已读状态与相对时间烘在 cell 配置里:对现有 item 走 reconfigure 重跑 cell provider,
    /// 不能用 reloadData(与 diffable data source 混用会破坏其内部快照状态)
    private func reconfigureThreadCells() {
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        let threadItems = snapshot.itemIdentifiers.filter {
            if case .thread = $0 { return true } else { return false }
        }
        guard !threadItems.isEmpty else { return }
        snapshot.reconfigureItems(threadItems)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func setupCollectionView() {
        var listConfig = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        listConfig.showsSeparators = true
        // list section 默认自绘系统背景,必须显式指定,否则盖住页面米白
        listConfig.backgroundColor = Theme.background
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            let section = NSCollectionLayoutSection.list(using: listConfig, layoutEnvironment: environment)
            // 列表只有一个 section,去掉 insetGrouped 默认约 35pt 的组顶留白,
            // 让首行贴近导航栏;header(缓存时间)高度自定
            section.contentInsets.top = 0
            // 缓存时间 header:绝对高度,无文案时为零高度(不可见)
            let headerSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .absolute((self?.cacheAgeText != nil) ? 28 : 0)
            )
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: Self.cacheAgeHeaderKind,
                alignment: .top
            )
            section.boundarySupplementaryItems = [header]
            // insetGrouped 的 section 横向 inset 会与 cell 的 16pt 内容边距叠加,
            // 归零后左右回到系统标准的 16pt 内容边距。
            section.contentInsets.leading = 0
            section.contentInsets.trailing = 0
            return section
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = Theme.background
        collectionView.delegate = self

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in
            self?.reloadFirstPage(forceRefresh: true, fromPullToRefresh: true)
        }, for: .valueChanged)
        collectionView.refreshControl = refresh

        let threadRegistration = UICollectionView.CellRegistration<ThreadCell, Thread> { [weak self] cell, _, thread in
            guard let self else { return }
            var thread = thread
            thread.lastReplyCount = self.lastReplyCounts[thread.id] ?? 0
            let isRead = self.readThreadIds.contains(thread.id)
            cell.configure(thread, isRead: isRead)
        }
        let footerRegistration = UICollectionView.CellRegistration<FooterCell, ListItem> { [weak self] cell, _, item in
            if case let .footer(isLoading, canLoadMore, error) = item {
                cell.configure(isLoading: isLoading, canLoadMore: canLoadMore, error: error) {
                    self?.loadNextPage()
                }
            }
        }

        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: Self.cacheAgeHeaderKind
        ) { [weak self] header, _, _ in
            let label = UILabel()
            label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = Theme.tertiaryLabel
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 1
            label.text = self?.cacheAgeText
            label.translatesAutoresizingMaskIntoConstraints = false
            header.contentView.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: header.contentView.centerXAnchor),
                label.centerYAnchor.constraint(equalTo: header.contentView.centerYAnchor),
                label.leadingAnchor.constraint(greaterThanOrEqualTo: header.contentView.layoutMarginsGuide.leadingAnchor),
                label.trailingAnchor.constraint(lessThanOrEqualTo: header.contentView.layoutMarginsGuide.trailingAnchor),
            ])
            self?.cacheAgeLabel = label
        }

        dataSource = UICollectionViewDiffableDataSource<Int, ListItem>(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case let .thread(thread):
                return collectionView.dequeueConfiguredReusableCell(using: threadRegistration, for: indexPath, item: thread)
            case .footer:
                return collectionView.dequeueConfiguredReusableCell(using: footerRegistration, for: indexPath, item: item)
            }
        }
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            guard kind == Self.cacheAgeHeaderKind else { return nil }
            return collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }

        view.addSubview(collectionView)
    }

    private func makeMenu() -> UIMenu {
        var children: [UIMenuElement] = []
        children.append(UIAction(title: "发新主题", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
            guard let self else { return }
            guard SessionStore.shared.state.isLoggedIn else {
                self.present(LoginViewController(), animated: true)
                return
            }
            self.present(UINavigationController(rootViewController: NewThreadViewController(forumId: self.forum.id, forumName: self.forum.name)), animated: true)
        })
        if !threadTypes.isEmpty {
            var typeActions: [UIAction] = [
                UIAction(title: "全部类型", state: selectedTypeId == nil ? .on : .off) { [weak self] _ in
                    self?.selectedTypeId = nil
                    self?.reloadFirstPage()
                }
            ]
            for (id, name) in threadTypes.sorted(by: { $0.key < $1.key }) {
                typeActions.append(UIAction(title: name, state: selectedTypeId == id ? .on : .off) { [weak self] _ in
                    self?.selectedTypeId = id
                    self?.reloadFirstPage()
                })
            }
            children.append(UIMenu(title: "按类型筛选", image: UIImage(systemName: "line.3.horizontal.decrease"), children: typeActions))
        }
        if !subForums.isEmpty {
            children.append(UIMenu(
                title: "子版块",
                image: UIImage(systemName: "square.stack.3d.up"),
                children: subForums.map { forum in
                    UIAction(title: forum.displayName) { [weak self] _ in
                        self?.navigationController?.pushViewController(ThreadListViewController(forum: forum), animated: true)
                    }
                }
            ))
        }
        children.append(makeFavoriteMenuAction())
        return UIMenu(children: children)
    }

    /// 收藏/取消收藏当前版块(本地 forumfavorite 表)
    private func makeFavoriteMenuAction() -> UIAction {
        UIAction(
            title: isForumFavorite ? "取消收藏版块" : "收藏版块",
            image: UIImage(systemName: isForumFavorite ? "star.slash" : "star"),
        ) { [weak self] _ in
            guard let self else { return }
            Task {
                await ForumFavoriteService.toggle(forum: self.forum)
                self.isForumFavorite.toggle()
                Toast.show(self.isForumFavorite ? "已收藏版块" : "已取消收藏", in: self.view)
            }
        }
    }

    private func setupLoadingBar() {
        view.addSubview(loadingBar)
        loadingBar.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.leading.trailing.equalToSuperview()
            make.height.equalTo(LoadingBar.preferredHeight)
        }
    }

    /// 更新缓存时间提示:仅在以缓存渲染时显示「列表缓存:X 前」,传 nil 隐藏。
    /// header 高度在 layout 里按 cacheAgeText 有无取 0/28,文案有无变化时需失效布局重建 header。
    private func updateCacheAgeLabel(timestamp: Int?) {
        let hadText = (cacheAgeText != nil)
        guard let timestamp else {
            cacheAgeText = nil
            refreshCacheAgeHeader()
            if hadText { collectionView.collectionViewLayout.invalidateLayout() }
            return
        }
        cacheAgeText = "列表缓存:\(ResponseCacheService.ageText(timestamp))"
        refreshCacheAgeHeader()
        if hadText == false {
            collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    /// 就地更新屏上 header 文案;header 尚不存在(首次 apply 前)则交给 snapshot 渲染
    private func refreshCacheAgeHeader() {
        if let label = cacheAgeLabel {
            label.text = cacheAgeText
            label.isHidden = (cacheAgeText == nil)
        }
    }

    private func setupPlaceholder() {
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.topAnchor.constraint(equalTo: loadingBar.bottomAnchor),
            placeholder.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            placeholder.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            placeholder.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    // MARK: - Data

    /// 程序化刷新时在列表顶部展示系统下拉刷新菊花。
    /// refresh control 只有被「下拉露出」时才可见,所以要先滚到顶部再往上一段,
    /// 否则 beginRefreshing 后菊花一直藏在导航栏后面看不见。
    private func beginRefreshingFromTop() {
        guard let control = collectionView.refreshControl, !control.isRefreshing else { return }
        // 刚进页面时可能还没完成布局,先强制布局才能拿到正确的 adjustedContentInset
        collectionView.layoutIfNeeded()
        let topY = -collectionView.adjustedContentInset.top
        if collectionView.contentOffset.y > topY - 1 {
            // 记录拉动前的原始偏移,刷新结束后原样还原,避免首行被导航栏截断
            programmaticRefreshOrigin = collectionView.contentOffset
            collectionView.setContentOffset(
                CGPoint(x: 0, y: topY - Self.refreshRevealHeight),
                animated: true
            )
        }
        control.beginRefreshing()
    }

    /// 结束刷新,并把为了让菊花露出而上滚的列表还原到刷新前的位置。
    /// 不能立刻设置 offset:endRefreshing 会动画收缩 inset,此刻仍把 offset 钳制在露出位置,
    /// 导致首行一直停在导航栏下方被截断。等收起动画结束后再还原。
    private func endRefreshingFromTop() {
        loadingBar.stopAnimating()
        let origin = programmaticRefreshOrigin
        programmaticRefreshOrigin = nil
        collectionView.refreshControl?.endRefreshing()
        guard let origin else { return }
        refreshRestoreToken &+= 1
        let token = refreshRestoreToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.refreshRestoreToken == token else { return }
            // 又发起了新一轮刷新则交给新一轮处理
            guard !self.isLoading, self.programmaticRefreshOrigin == nil else { return }
            // 只有列表仍停在「露出菊花」的位置才还原;用户已手动滚动就不干预
            let revealedY = origin.y - Self.refreshRevealHeight
            guard abs(self.collectionView.contentOffset.y - revealedY) < 4 else { return }
            self.collectionView.setContentOffset(origin, animated: true)
        }
    }

    private func reloadFirstPage(forceRefresh: Bool = false, fromPullToRefresh: Bool = false) {
        // beginRefreshing 后若因 isLoading 直接返回,必须补一个 endRefreshing,否则菊花永不消失
        guard !isLoading else {
            if fromPullToRefresh { collectionView.refreshControl?.endRefreshing() }
            return
        }
        isLoading = true
        canLoadMore = true
        footerError = nil
        loadingBar.stopAnimating()
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            let cacheKey = await ResponseCacheService.threadsKey(fid: forum.id, typeId: selectedTypeId, page: 1)

            // 缓存先行:秒开,后台继续刷新(下拉刷新跳过)
            if !forceRefresh, let cached = await ResponseCacheService.json(forKey: cacheKey) {
                let cachedResult = DiscuzAPI.parseThreads(cached)
                guard !Task.isCancelled else { return }
                self.threads = self.filter(cachedResult.threads)
                self.threadTypes = cachedResult.threadTypes
                self.subForums = cachedResult.subForums
                self.page = 1
                self.canLoadMore = !cachedResult.threads.isEmpty
                self.applySnapshot(animating: false)
                self.placeholder.isHidden = !self.threads.isEmpty
                // 顶部提示当前列表的缓存时间
                let cacheTime = await ResponseCacheService.timestamp(forKey: cacheKey)
                self.updateCacheAgeLabel(timestamp: cacheTime)
                // 缓存已上屏但仍在后台刷新:用导航栏下方细条提示,不打断阅读位置。
                // 回前台/下拉刷新那条路径已有系统菊花,不重复显示细条
                if !fromPullToRefresh {
                    self.loadingBar.startAnimating()
                }
            } else if !fromPullToRefresh {
                // 纯首次加载(无菊花提示的场景)才用整页 loading
                placeholder.state = .loading("正在加载主题")
                placeholder.isHidden = false
            }

            do {
                let result = try await DiscuzAPI.shared.threads(fid: forum.id, page: 1, typeId: self.selectedTypeId)
                guard !Task.isCancelled else { return }
                self.threads = self.filter(result.threads)
                self.threadTypes = result.threadTypes
                self.subForums = result.subForums
                self.page = 1
                self.canLoadMore = !result.threads.isEmpty
                self.isLoading = false
                self.footerError = nil
                // 记录网络刷新时间,供回前台的过期刷新判定
                self.lastDataRefreshAt = Date()
                self.applySnapshot(animating: false)
                self.placeholder.isHidden = !self.threads.isEmpty
                if self.threads.isEmpty {
                    self.placeholder.state = .empty(icon: "tray", title: "暂无主题", message: "这个版块还没有主题")
                }
                // 网络刷新成功:数据已是最新的,隐藏缓存时间提示
                self.updateCacheAgeLabel(timestamp: nil)
                self.endRefreshingFromTop()
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.endRefreshingFromTop()
                // WAF 验证码拦截:弹 WebView 人工校验,通过后自动重试本页
                if error.isCaptchaRequired {
                    self.presentCaptcha { [weak self] in self?.reloadFirstPage(forceRefresh: true, fromPullToRefresh: fromPullToRefresh) }
                    return
                }
                let message = error.singleLineMessage
                if self.threads.isEmpty {
                    // 首次加载失败:整页错误占位已完整展示消息,不再重复弹 Toast
                    self.renderError(error)
                } else {
                    // 已有缓存/数据:接口报错时 Toast 提示,内容保留不清屏
                    Toast.show(message, in: self.view)
                    self.footerError = message
                    self.applySnapshot(animating: false)
                }
            }
        }
    }

    private func loadNextPage() {
        guard !isLoading, canLoadMore, page > 0 else { return }
        isLoading = true
        footerError = nil
        applySnapshot(animating: false)
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await DiscuzAPI.shared.threads(fid: forum.id, page: self.page + 1, typeId: self.selectedTypeId)
                guard !Task.isCancelled else { return }
                // 分页接口每页都会重复携带置顶帖
                self.threads.appendUniqued(contentsOf: self.filter(result.threads), by: \.id)
                self.page += 1
                self.canLoadMore = !result.threads.isEmpty
                self.isLoading = false
                self.applySnapshot(animating: false)
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                // WAF 验证码拦截:弹 WebView 人工校验,通过后自动重试下一页
                if error.isCaptchaRequired {
                    self.presentCaptcha { [weak self] in self?.loadNextPage() }
                    return
                }
                let message = error.singleLineMessage
                // 接口报错:Toast 提示错误消息(已加载内容保留)
                Toast.show(message, in: self.view)
                self.footerError = message
                self.applySnapshot(animating: false)
            }
        }
    }

    /// WAF 验证码:弹 WebView 人工校验,通过后执行 retry(通常为重载本页)
    private func presentCaptcha(retry: @escaping () -> Void) {
        CaptchaFlow.present(url: AppSettings.effectiveBaseURL.appending(path: "forum.php"), from: self, onRetry: retry)
    }

    /// 黑名单 + 屏蔽词过滤(模型组装层,对齐 S1-Next Threads.getFilterThread)
    private func filter(_ input: [Thread]) -> [Thread] {
        let snapshot = BlacklistService.shared.snapshot
        var output: [Thread] = []
        output.reserveCapacity(input.count)
        for var thread in input.uniqued(by: \.id) {
            switch snapshot.forumLevel(uid: thread.authorId, name: thread.author) {
            case 4: continue
            case 3: thread.isHiddenByBlacklist = true
            default: break
            }
            if !thread.isHiddenByBlacklist {
                switch snapshot.wordLevel(in: thread.title) {
                case 2: continue
                case 1: thread.isHiddenByBlacklist = true
                default: break
                }
            }
            output.append(thread)
        }
        return output
    }

    private func applySnapshot(animating: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<Int, ListItem>()
        snapshot.appendSections([0])
        // 兜底:同一 tid 两次出现会让 diffable data source 抛 IDENTIFIER_ALREADY_EXISTS
        var items = threads.uniqued(by: \.id).map { ListItem.thread($0) }
        items.append(.footer(isLoading: isLoading, canLoadMore: canLoadMore, error: footerError))
        snapshot.appendItems(items)
        dataSource.apply(snapshot, animatingDifferences: animating)
    }

    private func renderError(_ error: Error) {
        placeholder.state = .error(
            icon: "wifi.exclamationmark",
            title: "主题加载失败",
            message: error.singleLineMessage,
            retry: { [weak self] in self?.reloadFirstPage() }
        )
    }
}

extension ThreadListViewController: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath), case let .thread(thread) = item else { return }
        guard !thread.isHiddenByBlacklist else { return }
        let controller = PostListViewController(threadId: thread.id, threadTitle: thread.title)
        navigationController?.pushViewController(controller, animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath), case .footer = item else { return }
        if !isLoading, canLoadMore, footerError == nil {
            loadNextPage()
        }
    }
}
