import AppKit
import UniformTypeIdentifiers

private extension NSToolbarItem.Identifier {
    static let toggleSidebar = NSToolbarItem.Identifier("toggleSidebar")
    static let openItem = NSToolbarItem.Identifier("openItem")
    static let fontStyle = NSToolbarItem.Identifier("fontStyle")
    static let zoomOut = NSToolbarItem.Identifier("zoomOut")
    static let zoomIn = NSToolbarItem.Identifier("zoomIn")
    static let findItem = NSToolbarItem.Identifier("findItem")
    static let toggleOutline = NSToolbarItem.Identifier("toggleOutline")
}

final class MainWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate, SidebarViewControllerDelegate, DocumentNavigatorDelegate {
    let splitVC = MainSplitViewController()
    private let fileWatcher: FileWatcher
    private var currentDocument: FastmarkDocument?
    private(set) var currentFolderURL: URL?
    private var lastSavedBlockIndex: Int = -1
    private var isRestoringAnchor: Bool = false
    var onWindowWillClose: (() -> Void)?
    var onSessionChanged: (() -> Void)?

    var currentFileURL: URL? { currentDocument?.url }

    var hasDocumentOrFolder: Bool {
        currentDocument != nil || currentFolderURL != nil
    }

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1220, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Fastmark"
        window.subtitle = ""
        window.toolbarStyle = .unified
        window.backgroundColor = AppPalette.pageBackground
        window.minSize = NSSize(width: 780, height: 500)

        var reloadHandler: (() -> Void)?
        self.fileWatcher = FileWatcher {
            reloadHandler?()
        }
        super.init(window: window)
        reloadHandler = { [weak self] in
            self?.reloadCurrentDocument()
        }

        splitVC.sidebarVC.delegate = self
        splitVC.navigatorVC.delegate = self
        splitVC.documentVC.onScrollBlockChanged = { [weak self] blockIdx in
            guard let self, !self.isRestoringAnchor, let doc = self.currentDocument,
                  blockIdx != self.lastSavedBlockIndex,
                  blockIdx >= 0, blockIdx < doc.metas.count else { return }
            self.lastSavedBlockIndex = blockIdx
            AppSettings.shared.setReadingByte(doc.metas[blockIdx].byteStart, for: doc.url)
        }
        splitVC.documentVC.onViewportChanged = { [weak self] start, length in
            self?.splitVC.navigatorVC.updateViewport(startFraction: start, lengthFraction: length)
        }
        splitVC.documentVC.onFindHitsChanged = { [weak self] blocks, active in
            self?.splitVC.navigatorVC.updateFindHits(blocks, activeBlock: active)
        }
        splitVC.documentVC.onOpenFile = { [weak self] in self?.promptOpenFile() }
        splitVC.documentVC.onOpenFolder = { [weak self] in self?.promptOpenFolder() }
        splitVC.documentVC.onSelectRecent = { [weak self] url in self?.openURL(url) }
        splitVC.documentVC.onDropURL = { [weak self] url in self?.handleDroppedURL(url) }

        contentViewController = splitVC

        let toolbar = NSToolbar(identifier: "FastmarkToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window.toolbar = toolbar
        window.delegate = self

        // Restore window size & position AFTER contentViewController and toolbar are attached
        if !window.setFrameUsingName("FastmarkMainWindow") {
            window.center()
        }
        window.setFrameAutosaveName("FastmarkMainWindow")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func windowWillClose(_ notification: Notification) {
        onWindowWillClose?()
    }

    // MARK: Document Opening
    func openURL(_ url: URL, jumpToByte: UInt32? = nil) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return }

        if isDir.boolValue {
            openFolder(url)
            return
        }

        let parent = url.deletingLastPathComponent()
        if currentFolderURL?.standardizedFileURL != parent.standardizedFileURL {
            currentFolderURL = parent
            splitVC.sidebarVC.setFolder(parent, selectFile: url)
            AppSettings.shared.lastFolderURL = parent
        } else {
            splitVC.sidebarVC.markSelectedFile(url)
        }

        loadFile(url, anchorByte: jumpToByte)
    }

    func openFolder(_ folder: URL) {
        currentFolderURL = folder
        AppSettings.shared.lastFolderURL = folder
        splitVC.sidebarVC.setFolder(folder)
        if splitVC.sidebarItem.isCollapsed {
            splitVC.toggleSidebar()
        }
    }

    private func loadFile(_ url: URL, anchorByte: UInt32? = nil) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let start = CFAbsoluteTimeGetCurrent()
            do {
                let doc = try FastmarkDocument(url: url)
                let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.currentDocument = doc
                    self.lastSavedBlockIndex = -1
                    self.isRestoringAnchor = true
                    AppSettings.shared.lastFileURL = url
                    AppSettings.shared.addRecentFile(url)
                    self.onSessionChanged?()
                    self.fileWatcher.watch(url)
                    let resolvedAnchor = anchorByte ?? AppSettings.shared.readingByte(for: url)
                    self.splitVC.documentVC.setDocument(doc, anchorByte: resolvedAnchor)
                    self.splitVC.navigatorVC.setDocument(doc)
                    self.updateWindowTitle(doc: doc, loadMs: elapsedMs)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.currentDocument === doc else { return }
                        if let anchor = resolvedAnchor {
                            let block = doc.blockAtByte(anchor)
                            self.splitVC.documentVC.documentView.scrollToBlock(block, animated: false)
                        }
                        let vp = self.splitVC.documentVC.documentView.viewportFractions()
                        self.splitVC.navigatorVC.updateViewport(startFraction: vp.start, lengthFraction: vp.length)
                        self.isRestoringAnchor = false
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self?.presentError(error)
                }
            }
        }
    }

    private func reloadCurrentDocument() {
        guard let doc = currentDocument else { return }
        let topBlock = splitVC.documentVC.documentView.topVisibleBlockIndex()
        let anchorByte = (topBlock < doc.metas.count) ? doc.metas[topBlock].byteStart : nil
        loadFile(doc.url, anchorByte: anchorByte)
    }

    private func updateWindowTitle(doc: FastmarkDocument, loadMs: Double) {
        window?.title = doc.url.lastPathComponent
        let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(doc.byteLength), countStyle: .file)
        let blockStr = NumberFormatter.localizedString(from: NSNumber(value: doc.blockCount), number: .decimal)
        let timeStr = String(format: "%.1f ms", loadMs)
        window?.subtitle = "\(sizeStr) · \(blockStr) blocks · \(doc.encoding) · \(timeStr)"
        window?.representedURL = doc.url
    }

    private func handleDroppedURL(_ url: URL) {
        openURL(url)
    }

    // MARK: Actions
    @objc func promptOpenFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "md") ?? .plainText,
            .plainText
        ]
        if let dir = currentFolderURL {
            panel.directoryURL = dir
        }
        panel.beginSheetModal(for: window!) { [weak self] response in
            if response == .OK, let url = panel.url {
                self?.openURL(url)
            }
        }
    }

    @objc func promptOpenFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if let dir = currentFolderURL {
            panel.directoryURL = dir
        }
        panel.beginSheetModal(for: window!) { [weak self] response in
            if response == .OK, let url = panel.url {
                self?.openFolder(url)
            }
        }
    }

    @objc func toggleSidebarAction() { splitVC.toggleSidebar() }
    @objc func toggleOutlineAction() { splitVC.toggleOutline() }
    @objc func showFindAction() { splitVC.documentVC.showFindBar() }
    @objc func findNextAction() { splitVC.documentVC.findNext() }
    @objc func findPreviousAction() { splitVC.documentVC.findPrevious() }
    @objc func focusFolderSearchAction() {
        if splitVC.sidebarItem.isCollapsed {
            splitVC.toggleSidebar()
        }
        splitVC.sidebarVC.focusSearch()
    }

    @objc func zoomInAction() { AppSettings.shared.zoom += 0.1 }
    @objc func zoomOutAction() { AppSettings.shared.zoom -= 0.1 }
    @objc func zoomResetAction() { AppSettings.shared.zoom = 1.0 }

    @objc func toggleFontStyleAction() {
        AppSettings.shared.fontStyle = (AppSettings.shared.fontStyle == .sans) ? .serif : .sans
    }

    @objc func setAppearanceSystem() { AppSettings.shared.appearance = .system }
    @objc func setAppearanceLight() { AppSettings.shared.appearance = .light }
    @objc func setAppearanceDark() { AppSettings.shared.appearance = .dark }

    // MARK: Sidebar & Navigator Delegates
    func sidebar(_ controller: SidebarViewController, didSelectFile url: URL, jumpToByte: UInt32?) {
        openURL(url, jumpToByte: jumpToByte)
    }

    func navigator(_ controller: DocumentNavigatorViewController, didScrubToFraction fraction: CGFloat) {
        splitVC.documentVC.documentView.scrollToFraction(fraction)
    }

    // MARK: NSToolbarDelegate
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .toggleSidebar,
            .openItem,
            .flexibleSpace,
            .fontStyle,
            .zoomOut,
            .zoomIn,
            .findItem,
            .toggleOutline
        ]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [
            .toggleSidebar,
            .openItem,
            .flexibleSpace,
            .fontStyle,
            .findItem,
            .toggleOutline
        ]
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        switch itemIdentifier {
        case .toggleSidebar:
            item.label = "Files"
            item.toolTip = "Show or Hide Files Sidebar"
            item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Toggle Sidebar")
            item.target = self
            item.action = #selector(toggleSidebarAction)
            item.isBordered = true
        case .openItem:
            item.label = "Open"
            item.toolTip = "Open Markdown File"
            item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "Open")
            item.target = self
            item.action = #selector(promptOpenFile)
            item.isBordered = true
        case .fontStyle:
            item.label = "Reading Font"
            item.toolTip = "Toggle Sans / Serif Reading Font"
            item.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: "Toggle Reading Font")
            item.target = self
            item.action = #selector(toggleFontStyleAction)
            item.isBordered = true
        case .zoomOut:
            item.label = "Smaller"
            item.toolTip = "Decrease Font Size"
            item.image = NSImage(systemSymbolName: "textformat.size.smaller", accessibilityDescription: "Zoom Out")
            item.target = self
            item.action = #selector(zoomOutAction)
            item.isBordered = true
        case .zoomIn:
            item.label = "Larger"
            item.toolTip = "Increase Font Size"
            item.image = NSImage(systemSymbolName: "textformat.size.larger", accessibilityDescription: "Zoom In")
            item.target = self
            item.action = #selector(zoomInAction)
            item.isBordered = true
        case .findItem:
            item.label = "Find"
            item.toolTip = "Find in Document (⌘F)"
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Find")
            item.target = self
            item.action = #selector(showFindAction)
            item.isBordered = true
        case .toggleOutline:
            item.label = "Navigator"
            item.toolTip = "Show or Hide Document Navigator"
            item.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "Toggle Navigator")
            item.target = self
            item.action = #selector(toggleOutlineAction)
            item.isBordered = true
        default:
            return nil
        }
        return item
    }
}
