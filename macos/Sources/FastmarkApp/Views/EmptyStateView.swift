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

    private func setup() {
        wantsLayer = true

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "doc.richtext", accessibilityDescription: "Fastmark")
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 48, weight: .light)
        icon.contentTintColor = .tertiaryLabelColor
        icon.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "Fastmark")
        title.font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        title.textColor = .labelColor
        title.alignment = .center

        let subtitle = NSTextField(labelWithString: "Open a Markdown file or folder, or drop one anywhere in this window.\nEven 100 MB documents open instantaneously.")
        subtitle.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        subtitle.textColor = .secondaryLabelColor
        subtitle.alignment = .center
        subtitle.maximumNumberOfLines = 2
        subtitle.lineBreakMode = .byWordWrapping

        let openFileBtn = NSButton(title: "Open File…", target: self, action: #selector(handleOpenFile))
        openFileBtn.bezelStyle = .rounded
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
