import AppKit

protocol SidebarViewControllerDelegate: AnyObject {
    func sidebar(_ controller: SidebarViewController, didSelectFile url: URL, jumpToByte: UInt32?)
}

/// Native macOS Sidebar with vibrant material, instant folder file list,
/// and cancellable folder-wide keyword search powered by Rust `memchr`.
final class SidebarViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    weak var delegate: SidebarViewControllerDelegate?

    private let effectView = NSVisualEffectView()
    private let searchField = NSSearchField()
    private let headerLabel = NSTextField(labelWithString: "FILES")
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private let searchService = FolderSearchService()

    private var currentFolder: URL?
    private var allFiles: [URL] = []
    private var selectedFileURL: URL?
    private var searchHits: [FolderSearchHit] = []
    private var isShowingSearch = false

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

        headerLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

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
        effectView.addSubview(headerLabel)
        effectView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: effectView.safeAreaLayoutGuide.topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -12),

            headerLabel.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 12),
            headerLabel.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 16),
            headerLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -12),

            scrollView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
        ])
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
        headerLabel.stringValue = folder.lastPathComponent.uppercased()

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
                self.tableView.reloadData()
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
            headerLabel.stringValue = (currentFolder?.lastPathComponent ?? "Files").uppercased()
            tableView.reloadData()
        }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        if !allFiles.contains(where: { $0.resolvingSymlinksInPath().standardizedFileURL == resolved }) {
            allFiles.append(url)
            allFiles.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            tableView.reloadData()
        }
        highlightSelectedFile()
    }

    private func highlightSelectedFile() {
        guard let url = selectedFileURL else { return }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard let row = allFiles.firstIndex(where: { $0.resolvingSymlinksInPath().standardizedFileURL == resolved }) else {
            return
        }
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
            headerLabel.stringValue = (currentFolder?.lastPathComponent ?? "Files").uppercased()
            tableView.reloadData()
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
        headerLabel.stringValue = "SEARCHING…"
        searchService.search(folder: folder, files: allFiles, query: query) { [weak self] hits in
            guard let self, self.isShowingSearch else { return }
            self.searchHits = hits
            self.headerLabel.stringValue = hits.isEmpty ? "NO RESULTS" : "\(hits.count) MATCHES"
            self.tableView.reloadData()
        }
    }

    // MARK: NSTableViewDataSource / Delegate
    func numberOfRows(in tableView: NSTableView) -> Int {
        isShowingSearch ? searchHits.count : allFiles.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        isShowingSearch ? 44 : 26
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if isShowingSearch {
            let hit = searchHits[row]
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
        } else {
            let url = allFiles[row]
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
        }
    }

    @objc private func handleRowAction() {
        let row = tableView.selectedRow
        guard row >= 0 else { return }
        if isShowingSearch {
            guard row < searchHits.count else { return }
            let hit = searchHits[row]
            delegate?.sidebar(self, didSelectFile: hit.fileURL, jumpToByte: hit.byte)
        } else {
            guard row < allFiles.count else { return }
            delegate?.sidebar(self, didSelectFile: allFiles[row], jumpToByte: nil)
        }
    }
}
