import AppKit

final class DocumentContainerViewController: NSViewController, FindBarViewDelegate, MarkdownDocumentViewDelegate {
    let scrollView = NSScrollView()
    let documentView = MarkdownDocumentView()
    let findBar = FindBarView()
    let emptyState = EmptyStateView()

    var onScrollBlockChanged: ((Int) -> Void)?
    var onViewportChanged: ((CGFloat, CGFloat) -> Void)?
    var onFindHitsChanged: ((Set<Int>, Int?) -> Void)?
    var onOpenFile: (() -> Void)?
    var onOpenFolder: (() -> Void)?
    var onSelectRecent: ((URL) -> Void)?
    var onDropURL: ((URL) -> Void)?

    private var findBarTopConstraint: NSLayoutConstraint?
    private var findBarHeightConstraint: NSLayoutConstraint?
    private(set) var isFindBarVisible = false
    private var findResults: [FastmarkSearchResult] = []
    private var currentFindIndex = 0
    private var findTruncated = false

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        view = root

        findBar.delegate = self
        findBar.isHidden = true
        findBar.translatesAutoresizingMaskIntoConstraints = false

        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = AppPalette.pageBackground
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        documentView.delegate = self
        scrollView.documentView = documentView
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollViewBoundsChanged),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollViewBoundsChanged),
            name: NSView.frameDidChangeNotification,
            object: scrollView.contentView
        )

        emptyState.onOpenFile = { [weak self] in self?.onOpenFile?() }
        emptyState.onOpenFolder = { [weak self] in self?.onOpenFolder?() }
        emptyState.onSelectRecent = { [weak self] url in self?.onSelectRecent?(url) }
        emptyState.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(findBar)
        root.addSubview(scrollView)
        root.addSubview(emptyState)

        let topConstraint = findBar.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor)
        let heightConstraint = findBar.heightAnchor.constraint(equalToConstant: 0)
        findBarTopConstraint = topConstraint
        findBarHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            topConstraint,
            findBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            findBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            heightConstraint,

            scrollView.topAnchor.constraint(equalTo: findBar.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            emptyState.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            emptyState.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            emptyState.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            emptyState.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange),
            name: AppSettings.didChangeNotification,
            object: nil
        )
    }

    func setDocument(_ doc: FastmarkDocument?, anchorByte: UInt32? = nil) {
        emptyState.isHidden = (doc != nil)
        scrollView.isHidden = (doc == nil)
        if doc != nil {
            view.layoutSubtreeIfNeeded()
        }
        documentView.setDocument(doc, anchorByte: anchorByte)

        if isFindBarVisible, !findBar.searchField.stringValue.isEmpty {
            runFind(query: findBar.searchField.stringValue, jumpToFirst: false)
        } else {
            findResults = []
            currentFindIndex = 0
            findBar.updateStatus(current: 0, total: 0, truncated: false)
        }
    }

    func showFindBar() {
        guard !isFindBarVisible else {
            findBar.focus()
            return
        }
        isFindBarVisible = true
        findBar.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            findBarHeightConstraint?.animator().constant = 36
        } completionHandler: { [weak self] in
            self?.findBar.focus()
        }
    }

    func hideFindBar() {
        guard isFindBarVisible else { return }
        isFindBarVisible = false
        findResults = []
        currentFindIndex = 0
        documentView.updateFindState(query: nil, hitBlocks: [], activeBlock: nil)
        onFindHitsChanged?([], nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            findBarHeightConstraint?.animator().constant = 0
        } completionHandler: { [weak self] in
            self?.findBar.isHidden = true
        }
    }

    func findNext() {
        guard !findResults.isEmpty else { return }
        currentFindIndex = (currentFindIndex + 1) % findResults.count
        jumpToCurrentFindHit()
    }

    func findPrevious() {
        guard !findResults.isEmpty else { return }
        currentFindIndex = (currentFindIndex - 1 + findResults.count) % findResults.count
        jumpToCurrentFindHit()
    }

    private func runFind(query: String, jumpToFirst: Bool) {
        guard let doc = documentView.document else { return }
        let trimmed = query
        guard !trimmed.isEmpty else {
            findResults = []
            currentFindIndex = 0
            findTruncated = false
            findBar.updateStatus(current: 0, total: 0, truncated: false)
            documentView.updateFindState(query: nil, hitBlocks: [], activeBlock: nil)
            return
        }
        let (hits, truncated) = doc.search(query: trimmed, caseInsensitive: true)
        findResults = hits
        findTruncated = truncated
        currentFindIndex = 0
        let hitBlocks = Set(hits.map(\.blockIndex))
        let activeBlock = hits.first?.blockIndex
        findBar.updateStatus(current: currentFindIndex, total: hits.count, truncated: truncated)
        documentView.updateFindState(query: trimmed, hitBlocks: hitBlocks, activeBlock: activeBlock)
        onFindHitsChanged?(hitBlocks, activeBlock)
        if jumpToFirst, let first = hits.first {
            documentView.scrollToBlock(first.blockIndex, animated: true)
        }
    }

    private func jumpToCurrentFindHit() {
        guard currentFindIndex >= 0, currentFindIndex < findResults.count else { return }
        let hit = findResults[currentFindIndex]
        let hitBlocks = Set(findResults.map(\.blockIndex))
        findBar.updateStatus(current: currentFindIndex, total: findResults.count, truncated: findTruncated)
        documentView.updateFindState(query: findBar.searchField.stringValue, hitBlocks: hitBlocks, activeBlock: hit.blockIndex)
        onFindHitsChanged?(hitBlocks, hit.blockIndex)
        documentView.scrollToBlock(hit.blockIndex, animated: true)
    }

    @objc private func scrollViewBoundsChanged() {
        documentView.notifyViewportChanged()
    }

    @objc private func settingsDidChange() {
        documentView.applySettings(zoom: AppSettings.shared.zoom, fontStyle: AppSettings.shared.fontStyle)
    }

    // MARK: FindBarViewDelegate
    func findBar(_ bar: FindBarView, didUpdateQuery query: String) {
        runFind(query: query, jumpToFirst: true)
    }

    func findBarDidPressNext(_ bar: FindBarView) { findNext() }
    func findBarDidPressPrevious(_ bar: FindBarView) { findPrevious() }
    func findBarDidClose(_ bar: FindBarView) { hideFindBar() }

    // MARK: MarkdownDocumentViewDelegate
    func documentView(_ view: MarkdownDocumentView, didScrollToBlock blockIndex: Int) {
        onScrollBlockChanged?(blockIndex)
    }

    func documentView(_ view: MarkdownDocumentView, didChangeViewport startFraction: CGFloat, lengthFraction: CGFloat) {
        onViewportChanged?(startFraction, lengthFraction)
    }

    func documentView(_ view: MarkdownDocumentView, didReceiveDropURL url: URL) {
        onDropURL?(url)
    }
}

/// Three-pane Apple HIG `NSSplitViewController` (Sidebar · Document · Document Navigator).
final class MainSplitViewController: NSSplitViewController {
    let sidebarVC = SidebarViewController()
    let documentVC = DocumentContainerViewController()
    let navigatorVC = DocumentNavigatorViewController()

    private(set) var sidebarItem: NSSplitViewItem!
    private(set) var documentItem: NSSplitViewItem!
    private(set) var outlineItem: NSSplitViewItem!

    override func viewDidLoad() {
        super.viewDidLoad()
        splitView.autosaveName = "FastmarkMainSplitView"
        splitView.dividerStyle = .thin

        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarVC)
        sidebarItem.minimumThickness = 210
        sidebarItem.maximumThickness = 360
        sidebarItem.canCollapse = true
        sidebarItem.isCollapsed = !AppSettings.shared.showSidebar

        documentItem = NSSplitViewItem(viewController: documentVC)
        documentItem.minimumThickness = 420
        documentItem.holdingPriority = .defaultLow

        outlineItem = NSSplitViewItem(inspectorWithViewController: navigatorVC)
        outlineItem.minimumThickness = 156
        outlineItem.maximumThickness = 260
        outlineItem.canCollapse = true
        outlineItem.isCollapsed = !AppSettings.shared.showOutline

        addSplitViewItem(sidebarItem)
        addSplitViewItem(documentItem)
        addSplitViewItem(outlineItem)
    }

    func toggleSidebar() {
        let newCollapsed = !sidebarItem.isCollapsed
        sidebarItem.animator().isCollapsed = newCollapsed
        AppSettings.shared.showSidebar = !newCollapsed
    }

    func toggleOutline() {
        let newCollapsed = !outlineItem.isCollapsed
        outlineItem.animator().isCollapsed = newCollapsed
        AppSettings.shared.showOutline = !newCollapsed
    }
}
