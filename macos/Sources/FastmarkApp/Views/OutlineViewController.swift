import AppKit

protocol OutlineViewControllerDelegate: AnyObject {
    func outline(_ controller: OutlineViewController, didSelectBlock blockIndex: Int)
}

/// Native macOS Inspector panel showing the live document Table of Contents.
final class OutlineViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    weak var delegate: OutlineViewControllerDelegate?

    private let effectView = NSVisualEffectView()
    private let headerLabel = NSTextField(labelWithString: "OUTLINE")
    private let tableView = NSTableView()
    private let scrollView = NSScrollView()
    private var items: [FastmarkTocItem] = []
    private var suppressSelectionCallback = false

    override func loadView() {
        effectView.material = .sidebar
        effectView.blendingMode = .behindWindow
        effectView.state = .followsWindowActiveState
        view = effectView

        headerLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("OutlineColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.style = .sourceList
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(handleRowAction)
        tableView.intercellSpacing = NSSize(width: 0, height: 1)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(headerLabel)
        effectView.addSubview(scrollView)

        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: effectView.safeAreaLayoutGuide.topAnchor, constant: 14),
            headerLabel.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 16),
            headerLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -12),

            scrollView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
        ])
    }

    func setItems(_ items: [FastmarkTocItem]) {
        self.items = items
        headerLabel.stringValue = items.isEmpty ? "OUTLINE" : "OUTLINE · \(items.count)"
        tableView.reloadData()
    }

    func highlightHeading(forBlock blockIndex: Int) {
        guard !items.isEmpty else { return }
        // Find the last heading at or before `blockIndex`
        var lo = 0
        var hi = items.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if items[mid].blockIndex <= blockIndex {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let target = max(0, lo - 1)
        if tableView.selectedRow != target {
            suppressSelectionCallback = true
            tableView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
            tableView.scrollRowToVisible(target)
            suppressSelectionCallback = false
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        items.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        items[row].level == 1 ? 26 : 23
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let cellID = NSUserInterfaceItemIdentifier("TocCell")
        let cell = (tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = cellID
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            tf.tag = 100
            v.addSubview(tf)
            v.textField = tf
            return v
        }()

        guard let tf = cell.textField else { return cell }
        tf.stringValue = item.title
        let indent = CGFloat(max(0, item.level - 1)) * 12 + 8
        tf.font = item.level == 1
            ? NSFont.systemFont(ofSize: 12.5, weight: .semibold)
            : (item.level == 2 ? NSFont.systemFont(ofSize: 12, weight: .medium) : NSFont.systemFont(ofSize: 11.5, weight: .regular))
        tf.textColor = item.level <= 2 ? .labelColor : .secondaryLabelColor

        cell.constraints.forEach { if $0.firstItem === tf { cell.removeConstraint($0) } }
        NSLayoutConstraint.activate([
            tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: indent),
            tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    @objc private func handleRowAction() {
        guard !suppressSelectionCallback else { return }
        let row = tableView.selectedRow
        guard row >= 0, row < items.count else { return }
        delegate?.outline(self, didSelectBlock: items[row].blockIndex)
    }
}
