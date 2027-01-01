import AppKit

protocol SidebarViewControllerDelegate: AnyObject {
    func sidebar(_ controller: SidebarViewController, didSelectFile url: URL, jumpToByte: UInt32?)
}

/// Native macOS Sidebar with vibrant material, Recent Files across all folders,
/// current folder file list, and cancellable folder-wide keyword search.
final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    weak var delegate: SidebarViewControllerDelegate?

    private enum RowItem {
        case header(String)
        case recentFile(URL)
        case folderFile(URL)
        case searchHit(FolderSearchHit)
    }

    private let effectView = NSVisualEffectView()
    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let searchService = FolderSearchService()

    private var currentFolder: URL?
    private var allFiles: [URL] = []
    private var selectedFileURL: URL?
    private var searchHits: [FolderSearchHit] = []
    private var isShowingSearch = false
    private var rows: [RowItem] = []

    override func loadView() {
        effectView.material = .sidebar
        effectView.blendingMode = .behindWindow
        effectView.state = .followsWindowActiveState
        view = effectView

        searchField.placeholderString = "Search Folder"
        searchField.delegate = self
        searchField.controlSize = .regular
        searchField.sendsSearchStringImmediately = false
        searchField.sendsWholeSearchString = true
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MainColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.style = .sourceList
        tableView.rowSizeStyle = .default
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(handleRowAction)
        tableView.selectionHighlightStyle = .regular
        tableView.intercellSpacing = NSSize(width: 0, height: 2)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(searchField)
        effectView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: effectView.safeAreaLayoutGuide.topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -12),

            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
        ])

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(settingsDidChange),
            name: AppSettings.didChangeNotification,
            object: nil
        )
        rebuildRows()
    }

    func focusSearch() {
        view.window?.makeFirstResponder(searchField)
        searchField.selectText(nil)
    }

    func setFolder(_ folder: URL, selectFile: URL? = nil) {
        currentFolder = folder
        selectedFileURL = selectFile
        searchService.cancel()
        isShowingSearch = false
        searchHits = []
        searchField.stringValue = ""

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var files = Self.enumerateMarkdownFiles(in: folder)
            if let selectFile {
                let resolvedSelect = selectFile.resolvingSymlinksInPath().standardizedFileURL
                if !files.contains(where: { $0.resolvingSymlinksInPath().standardizedFileURL == resolvedSelect }) {
                    files.append(selectFile)
                    files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                }
            }
            DispatchQueue.main.async {
                guard let self, self.currentFolder == folder else { return }
                self.allFiles = files
                self.rebuildRows()
                self.highlightSelectedFile()
            }
        }
    }

    func markSelectedFile(_ url: URL) {
        selectedFileURL = url
        if isShowingSearch {
            searchService.cancel()
            isShowingSearch = false
            searchHits = []
            searchField.stringValue = ""
        }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        if !allFiles.contains(where: { $0.resolvingSymlinksInPath().standardizedFileURL == resolved }) {
            allFiles.append(url)
            allFiles.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        rebuildRows()
        highlightSelectedFile()
    }

    @objc private func settingsDidChange() {
        guard !isShowingSearch else { return }
        rebuildRows()
        highlightSelectedFile()
    }

    private func rebuildRows() {
        var newRows: [RowItem] = []
        if isShowingSearch {
            let label = searchHits.isEmpty ? "NO RESULTS" : "\(searchHits.count) MATCHES"
            newRows.append(.header(label))
            for hit in searchHits {
                newRows.append(.searchHit(hit))
            }
        } else {
            let recents = Array(AppSettings.shared.recentFileURLs.prefix(10))
            if !recents.isEmpty {
                newRows.append(.header("RECENT"))
                for url in recents {
                    newRows.append(.recentFile(url))
                }
            }
            if let folder = currentFolder {
                newRows.append(.header(folder.lastPathComponent.uppercased()))
                for url in allFiles {
                    newRows.append(.folderFile(url))
                }
            }
        }
        rows = newRows
        tableView.reloadData()
    }

    private func highlightSelectedFile() {
        guard let url = selectedFileURL else { return }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        // Prefer highlighting inside the current folder section, else recent section
        let folderRow = rows.firstIndex {
            if case .folderFile(let u) = $0 {
                return u.resolvingSymlinksInPath().standardizedFileURL == resolved
            }
            return false
        }
        let recentRow = rows.firstIndex {
            if case .recentFile(let u) = $0 {
                return u.resolvingSymlinksInPath().standardizedFileURL == resolved
            }
            return false
        }
        guard let row = folderRow ?? recentRow else { return }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    private static func enumerateMarkdownFiles(in folder: URL) -> [URL] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey]
        guard let enumerator = fm.enumerator(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var results: [URL] = []
        let skipDirs: Set<String> = ["target", "node_modules", ".build", "build", "dist", "bin", "obj"]

        for case let fileURL as URL in enumerator {
            let name = fileURL.lastPathComponent
            if skipDirs.contains(name) {
                enumerator.skipDescendants()
                continue
            }
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            guard values?.isRegularFile == true else { continue }
            let ext = fileURL.pathExtension.lowercased()
            if FolderSearchService.markdownExtensions.contains(ext) {
                results.append(fileURL)
            }
            if results.count >= 5000 { break }
        }
        return results.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    // MARK: NSSearchFieldDelegate
    func controlTextDidChange(_ obj: Notification) {
        if searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            searchService.cancel()
            isShowingSearch = false
            searchHits = []
            rebuildRows()
            highlightSelectedFile()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            runFolderSearch()
            return true
        }
        return false
    }

    private func runFolderSearch() {
        guard let folder = currentFolder else { return }
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        isShowingSearch = true
        rows = [.header("SEARCHING…")]
        tableView.reloadData()

        searchService.search(folder: folder, files: allFiles, query: query) { [weak self] hits in
            guard let self, self.isShowingSearch else { return }
            self.searchHits = hits
            self.rebuildRows()
        }
    }

    // MARK: NSTableViewDataSource / Delegate
    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .header = rows[row] { return false }
        return true
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .header: return 24
        case .recentFile: return 38
        case .folderFile: return 26
        case .searchHit: return 44
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let title):
            let cellID = NSUserInterfaceItemIdentifier("HeaderCell")
            let cell = (tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = cellID
                let tf = NSTextField(labelWithString: "")
                tf.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
                tf.textColor = .secondaryLabelColor
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(tf)
                v.textField = tf
                NSLayoutConstraint.activate([
                    tf.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
                    tf.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -3)
                ])
                return v
            }()
            cell.textField?.stringValue = title
            return cell

        case .recentFile(let url):
            let cellID = NSUserInterfaceItemIdentifier("RecentFileCell")
            let cell = (tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = cellID
                let img = NSImageView()
                img.image = NSImage(systemSymbolName: "clock", accessibilityDescription: nil)
                img.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .regular)
                img.contentTintColor = .secondaryLabelColor
                img.translatesAutoresizingMaskIntoConstraints = false

                let title = NSTextField(labelWithString: "")
                title.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
                title.textColor = .labelColor
                title.lineBreakMode = .byTruncatingMiddle

                let sub = NSTextField(labelWithString: "")
                sub.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
                sub.textColor = .tertiaryLabelColor
                sub.lineBreakMode = .byTruncatingMiddle
                sub.tag = 2

                let stack = NSStackView(views: [title, sub])
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = 0
                stack.translatesAutoresizingMaskIntoConstraints = false

                v.addSubview(img)
                v.addSubview(stack)
                v.imageView = img
                v.textField = title
                NSLayoutConstraint.activate([
                    img.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    img.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    img.widthAnchor.constraint(equalToConstant: 16),
                    stack.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: 6),
                    stack.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
                    stack.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            cell.textField?.stringValue = url.lastPathComponent
            if let sub = cell.viewWithTag(2) as? NSTextField {
                sub.stringValue = url.deletingLastPathComponent().lastPathComponent
            }
            return cell

        case .folderFile(let url):
            let cellID = NSUserInterfaceItemIdentifier("FileCell")
            let cell = (tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = cellID
                let img = NSImageView()
                img.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
                img.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
                img.contentTintColor = .secondaryLabelColor
                img.translatesAutoresizingMaskIntoConstraints = false
                let tf = NSTextField(labelWithString: "")
                tf.font = NSFont.systemFont(ofSize: 13, weight: .regular)
                tf.lineBreakMode = .byTruncatingMiddle
                tf.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(img)
                v.addSubview(tf)
                v.imageView = img
                v.textField = tf
                NSLayoutConstraint.activate([
                    img.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4),
                    img.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                    img.widthAnchor.constraint(equalToConstant: 16),
                    tf.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
                    tf.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            if let folder = currentFolder {
                let base = folder.standardizedFileURL.path + "/"
                let full = url.standardizedFileURL.path
                cell.textField?.stringValue = full.hasPrefix(base) ? String(full.dropFirst(base.count)) : url.lastPathComponent
            } else {
                cell.textField?.stringValue = url.lastPathComponent
            }
            return cell

        case .searchHit(let hit):
            let cellID = NSUserInterfaceItemIdentifier("SearchHitCell")
            let cell = (tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTableCellView) ?? {
                let v = NSTableCellView()
                v.identifier = cellID
                let title = NSTextField(labelWithString: "")
                title.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
                title.textColor = .labelColor
                title.lineBreakMode = .byTruncatingMiddle
                let sub = NSTextField(labelWithString: "")
                sub.font = NSFont.systemFont(ofSize: 11, weight: .regular)
                sub.textColor = .secondaryLabelColor
                sub.lineBreakMode = .byTruncatingTail
                let stack = NSStackView(views: [title, sub])
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = 1
                stack.translatesAutoresizingMaskIntoConstraints = false
                v.addSubview(stack)
                v.textField = title
                title.tag = 1
                sub.tag = 2
                NSLayoutConstraint.activate([
                    stack.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
                    stack.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
                    stack.centerYAnchor.constraint(equalTo: v.centerYAnchor)
                ])
                return v
            }()
            cell.textField?.stringValue = "\(hit.relativePath):\(hit.lineNumber)"
            if let sub = cell.viewWithTag(2) as? NSTextField {
                sub.stringValue = hit.snippet
            }
            return cell
        }
    }

    @objc private func handleRowAction() {
        let row = tableView.selectedRow
        guard row >= 0, row < rows.count else { return }
        switch rows[row] {
        case .header:
            break
        case .recentFile(let url), .folderFile(let url):
            delegate?.sidebar(self, didSelectFile: url, jumpToByte: nil)
        case .searchHit(let hit):
            delegate?.sidebar(self, didSelectFile: hit.fileURL, jumpToByte: hit.byte)
        }
    }
}
