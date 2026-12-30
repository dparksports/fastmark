import AppKit

protocol FindBarViewDelegate: AnyObject {
    func findBar(_ bar: FindBarView, didUpdateQuery query: String)
    func findBarDidPressNext(_ bar: FindBarView)
    func findBarDidPressPrevious(_ bar: FindBarView)
    func findBarDidClose(_ bar: FindBarView)
}

/// Native macOS-style inline Find bar that slides beneath the unified toolbar.
final class FindBarView: NSVisualEffectView, NSSearchFieldDelegate {
    weak var delegate: FindBarViewDelegate?

    let searchField = NSSearchField()
    private let countLabel = NSTextField(labelWithString: "")
    private let prevButton = NSButton()
    private let nextButton = NSButton()
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)
    private let bottomBorder = NSBox()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        material = .headerView
        blendingMode = .withinWindow
        state = .followsWindowActiveState
        translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = "Find in Document"
        searchField.delegate = self
        searchField.controlSize = .small
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.setContentHuggingPriority(.required, for: .horizontal)

        prevButton.image = NSImage(systemSymbolName: "chevron.up", accessibilityDescription: "Previous Match")
        prevButton.bezelStyle = .accessoryBarAction
        prevButton.isBordered = false
        prevButton.target = self
        prevButton.action = #selector(handlePrev)

        nextButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Next Match")
        nextButton.bezelStyle = .accessoryBarAction
        nextButton.isBordered = false
        nextButton.target = self
        nextButton.action = #selector(handleNext)

        doneButton.bezelStyle = .inline
        doneButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        doneButton.target = self
        doneButton.action = #selector(handleClose)

        let stack = NSStackView(views: [searchField, countLabel, prevButton, nextButton, doneButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        bottomBorder.boxType = .separator
        bottomBorder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomBorder)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            bottomBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomBorder.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    func focus() {
        window?.makeFirstResponder(searchField)
        searchField.selectText(nil)
    }

    func updateStatus(current: Int, total: Int, truncated: Bool) {
        if searchField.stringValue.isEmpty {
            countLabel.stringValue = ""
            prevButton.isEnabled = false
            nextButton.isEnabled = false
        } else if total == 0 {
            countLabel.stringValue = "No matches"
            prevButton.isEnabled = false
            nextButton.isEnabled = false
        } else {
            let suffix = truncated ? "+" : ""
            countLabel.stringValue = "\(current + 1) of \(total)\(suffix)"
            prevButton.isEnabled = true
            nextButton.isEnabled = true
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        delegate?.findBar(self, didUpdateQuery: searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            handleClose()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                handlePrev()
            } else {
                handleNext()
            }
            return true
        }
        return false
    }

    @objc private func handlePrev() { delegate?.findBarDidPressPrevious(self) }
    @objc private func handleNext() { delegate?.findBarDidPressNext(self) }
    @objc private func handleClose() { delegate?.findBarDidClose(self) }
}
