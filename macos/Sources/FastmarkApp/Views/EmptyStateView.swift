import AppKit

final class EmptyStateView: NSView {
    var onOpenFile: (() -> Void)?
    var onOpenFolder: (() -> Void)?
    var onSelectRecent: ((URL) -> Void)?

    private let recentStack = NSStackView()
    private let recentHeader = NSTextField(labelWithString: "RECENT")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshRecentFiles),
            name: AppSettings.didChangeNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = AppPalette.isDark(effectiveAppearance)
        let top = isDark
            ? NSColor(srgbRed: 0.251, green: 0.259, blue: 0.302, alpha: 1.0).cgColor
            : NSColor(srgbRed: 0.988, green: 0.984, blue: 0.949, alpha: 1.0).cgColor
        let bottom = isDark
            ? NSColor(srgbRed: 0.122, green: 0.129, blue: 0.149, alpha: 1.0).cgColor
            : NSColor(srgbRed: 0.929, green: 0.914, blue: 0.871, alpha: 1.0).cgColor

        if let grad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [top, bottom] as CFArray,
            locations: [0, 1]
        ) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: bounds.midX, y: bounds.maxY),
                end: CGPoint(x: bounds.midX, y: bounds.minY),
                options: []
            )
        }
    }

    private func setup() {
        wantsLayer = true

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "doc.richtext", accessibilityDescription: "Fastmark")
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        icon.contentTintColor = AppPalette.vermilion
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "Fastmark")
        title.font = NSFont.systemFont(ofSize: 24, weight: .bold)
        title.textColor = AppPalette.textPrimary
        title.alignment = .center

        let subtitle = NSTextField(labelWithString: "Open a Markdown file or folder, or drop one anywhere in this window.\nEven 100 MB documents open instantaneously.")
        subtitle.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        subtitle.textColor = AppPalette.textSecondary
        subtitle.alignment = .center
        subtitle.maximumNumberOfLines = 2
        subtitle.lineBreakMode = .byWordWrapping

        let openFileBtn = NSButton(title: "Open File…", target: self, action: #selector(handleOpenFile))
        openFileBtn.bezelStyle = .rounded
        openFileBtn.bezelColor = AppPalette.vermilion
        openFileBtn.keyEquivalent = "\r"
        openFileBtn.controlSize = .large

        let openFolderBtn = NSButton(title: "Open Folder…", target: self, action: #selector(handleOpenFolder))
        openFolderBtn.bezelStyle = .rounded
        openFolderBtn.controlSize = .large

        let buttonRow = NSStackView(views: [openFileBtn, openFolderBtn])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 12

        recentHeader.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        recentHeader.textColor = AppPalette.textTertiary
        recentHeader.alignment = .center

        recentStack.orientation = .vertical
        recentStack.alignment = .centerX
        recentStack.spacing = 4

        let stack = NSStackView(views: [icon, title, subtitle, buttonRow, recentHeader, recentStack])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14
        stack.setCustomSpacing(6, after: title)
        stack.setCustomSpacing(20, after: subtitle)
        stack.setCustomSpacing(22, after: buttonRow)
        stack.setCustomSpacing(6, after: recentHeader)
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -12),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 460)
        ])

        refreshRecentFiles()
    }

    @objc func refreshRecentFiles() {
        recentStack.arrangedSubviews.forEach {
            recentStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let recents = Array(AppSettings.shared.recentFileURLs.prefix(5))
        recentHeader.isHidden = recents.isEmpty
        recentStack.isHidden = recents.isEmpty

        for (idx, url) in recents.enumerated() {
            let folder = url.deletingLastPathComponent().lastPathComponent
            let btn = NSButton(title: "\(url.lastPathComponent) — \(folder)", target: self, action: #selector(handleRecentClick(_:)))
            btn.bezelStyle = .accessoryBarAction
            btn.isBordered = false
            btn.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
            btn.contentTintColor = AppPalette.textSecondary
            btn.tag = idx
            btn.toolTip = url.path
            recentStack.addArrangedSubview(btn)
        }
    }

    @objc private func handleRecentClick(_ sender: NSButton) {
        let recents = Array(AppSettings.shared.recentFileURLs.prefix(5))
        guard sender.tag >= 0, sender.tag < recents.count else { return }
        onSelectRecent?(recents[sender.tag])
    }

    @objc private func handleOpenFile() {
        onOpenFile?()
    }

    @objc private func handleOpenFolder() {
        onOpenFolder?()
    }
}
