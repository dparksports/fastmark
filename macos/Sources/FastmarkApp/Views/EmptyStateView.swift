import AppKit

final class EmptyStateView: NSView {
    var onOpenFile: (() -> Void)?
    var onOpenFolder: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = AppPalette.isDark(effectiveAppearance)
        let top = isDark
            ? NSColor(srgbRed: 0.251, green: 0.259, blue: 0.302, alpha: 1.0).cgColor // #40424D
            : NSColor(srgbRed: 0.988, green: 0.984, blue: 0.949, alpha: 1.0).cgColor // #FCFBF2
        let bottom = isDark
            ? NSColor(srgbRed: 0.122, green: 0.129, blue: 0.149, alpha: 1.0).cgColor // #1F2126
            : NSColor(srgbRed: 0.929, green: 0.914, blue: 0.871, alpha: 1.0).cgColor // #EDE9DE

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

        let stack = NSStackView(views: [icon, title, subtitle, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14
        stack.setCustomSpacing(6, after: title)
        stack.setCustomSpacing(20, after: subtitle)
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -16),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 460)
        ])
    }

    @objc private func handleOpenFile() {
        onOpenFile?()
    }

    @objc private func handleOpenFolder() {
        onOpenFolder?()
    }
}
