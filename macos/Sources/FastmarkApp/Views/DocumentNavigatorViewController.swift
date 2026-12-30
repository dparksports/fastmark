import AppKit

protocol DocumentNavigatorDelegate: AnyObject {
    func navigator(_ controller: DocumentNavigatorViewController, didScrubToFraction fraction: CGFloat)
}

/// Interactive minimap canvas that renders a cached abstract silhouette of the
/// entire document with a translucent draggable viewport "thumb lens".
final class MinimapCanvasView: NSView {
    var onScrubFraction: ((CGFloat) -> Void)?

    private var document: FastmarkDocument?
    private var findHitBlocks: Set<Int> = []
    private var activeFindBlock: Int?

    // Cached minimap bitmap so 120 Hz scrolling only redraws the lens rect
    private var cachedMapImage: CGImage?
    private var cachedSize: CGSize = .zero
    private var cachedAppearanceName: NSAppearance.Name?

    // Normalized viewport range [0, 1]
    private var lensStart: CGFloat = 0
    private var lensLength: CGFloat = 1
    private var isDragging = false

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setDocument(_ doc: FastmarkDocument?) {
        document = doc
        findHitBlocks = []
        activeFindBlock = nil
        lensStart = 0
        lensLength = 1
        invalidateMap()
    }

    func updateFindHits(_ blocks: Set<Int>, activeBlock: Int?) {
        findHitBlocks = blocks
        activeFindBlock = activeBlock
        invalidateMap()
    }

    func updateViewport(startFraction: CGFloat, lengthFraction: CGFloat) {
        let s = max(0, min(startFraction, 1))
        let l = max(0.02, min(lengthFraction, 1))
        if abs(s - lensStart) > 0.0005 || abs(l - lensLength) > 0.0005 {
            lensStart = s
            lensLength = l
            needsDisplay = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        invalidateMap()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if abs(newSize.width - cachedSize.width) > 1 || abs(newSize.height - cachedSize.height) > 1 {
            invalidateMap()
        }
    }

    private func invalidateMap() {
        cachedMapImage = nil
        needsDisplay = true
    }

    // MARK: Mouse Scrubbing
    override func mouseDown(with event: NSEvent) {
        isDragging = true
        scrub(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        scrub(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
        needsDisplay = true
    }

    private func scrub(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let padY: CGFloat = 10
        let usableH = max(1, bounds.height - padY * 2)
        let rawFraction = (pt.y - padY) / usableH
        // Center the lens under the pointer and clamp to scrollable range
        let centered = rawFraction - (lensLength / 2)
        let maxStart = max(0, 1 - lensLength)
        let clamped = maxStart > 0 ? max(0, min(centered, maxStart)) : 0
        onScrubFraction?(clamped)
    }

    // MARK: Drawing
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        guard let doc = document, doc.blockCount > 0 else { return }

        let padX: CGFloat = 12
        let padY: CGFloat = 10
        let mapRect = bounds.insetBy(dx: padX, dy: padY)
        guard mapRect.width > 10, mapRect.height > 20 else { return }

        // Draw subtle paper card backdrop for the minimap
        let cardPath = CGPath(roundedRect: mapRect, cornerWidth: 8, cornerHeight: 8, transform: nil)
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.setFillColor(NSColor.textBackgroundColor.withAlphaComponent(0.68).cgColor)
        ctx.fillPath()
        ctx.addPath(cardPath)
        ctx.setStrokeColor(NSColor.separatorColor.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
        ctx.restoreGState()

        // Ensure cached minimap bitmap matches current size & appearance
        let currentApp = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        if cachedMapImage == nil || cachedAppearanceName != currentApp || abs(cachedSize.width - bounds.width) > 1 || abs(cachedSize.height - bounds.height) > 1 {
            cachedMapImage = renderMapImage(doc: doc, size: mapRect.size)
            cachedSize = bounds.size
            cachedAppearanceName = currentApp
        }

        // Clip and paint cached document silhouette
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()
        if let img = cachedMapImage {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: mapRect.minY + mapRect.maxY)
            ctx.scaleBy(x: 1.0, y: -1.0)
            ctx.draw(img, in: mapRect)
            ctx.restoreGState()
        }

        // Draw amber ticks for Find matches directly on top of the silhouette
        if !findHitBlocks.isEmpty {
            let total = CGFloat(max(1, doc.blockCount))
            for blockIdx in findHitBlocks {
                let fy = CGFloat(blockIdx) / total
                let y = mapRect.minY + fy * mapRect.height
                let isActive = (blockIdx == activeFindBlock)
                let tickH: CGFloat = isActive ? 3.5 : 2.0
                ctx.setFillColor((isActive ? NSColor.systemOrange : NSColor.systemYellow).withAlphaComponent(isActive ? 0.95 : 0.78).cgColor)
                ctx.fill(CGRect(x: mapRect.minX + 2, y: y - tickH / 2, width: mapRect.width - 4, height: tickH))
            }
        }
        ctx.restoreGState()

        // Draw translucent thumb lens showing the active viewport
        let lensH = max(22, min(mapRect.height, lensLength * mapRect.height))
        let maxLensY = mapRect.maxY - lensH
        let lensY = min(maxLensY, max(mapRect.minY, mapRect.minY + lensStart * mapRect.height))
        let lensRect = CGRect(x: mapRect.minX - 2, y: lensY, width: mapRect.width + 4, height: lensH)
        let lensPath = CGPath(roundedRect: lensRect, cornerWidth: 6, cornerHeight: 6, transform: nil)

        ctx.saveGState()
        ctx.addPath(lensPath)
        ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(isDragging ? 0.22 : 0.14).cgColor)
        ctx.fillPath()
        ctx.addPath(lensPath)
        ctx.setStrokeColor(NSColor.controlAccentColor.withAlphaComponent(isDragging ? 0.85 : 0.58).cgColor)
        ctx.setLineWidth(isDragging ? 1.8 : 1.25)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func renderMapImage(doc: FastmarkDocument, size: CGSize) -> CGImage? {
        let scale: CGFloat = window?.backingScaleFactor ?? 2.0
        let w = max(1, Int((size.width * scale).rounded()))
        let h = max(1, Int((size.height * scale).rounded()))
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // Flip to match NSView coordinates
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)

        let total = doc.blockCount
        guard total > 0 else { return ctx.makeImage() }

        let innerX: CGFloat = 10
        let innerW = max(8, size.width - innerX * 2)
        let usableH = max(8, size.height - 16)
        let topPad: CGFloat = 8

        let headingColor = NSColor.labelColor.withAlphaComponent(0.72).cgColor
        let bodyColor = NSColor.secondaryLabelColor.withAlphaComponent(0.32).cgColor
        let codeBgColor = NSColor.secondaryLabelColor.withAlphaComponent(0.14).cgColor
        let accentColor = NSColor.controlAccentColor.withAlphaComponent(0.50).cgColor
        let ruleColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor

        // Sample up to ~500 representative blocks so even 1,000,000-block docs paint in < 1 ms
        let maxSamples = max(120, min(600, Int(usableH / 2.2)))
        let step = max(1, total / maxSamples)

        var idx = 0
        while idx < total {
            let meta = doc.metas[idx]
            let y = topPad + (CGFloat(idx) / CGFloat(total)) * usableH
            let blockH = max(1.5, (CGFloat(step) / CGFloat(total)) * usableH - 1.2)
            let widthRatio = min(1.0, max(0.28, CGFloat(meta.textLen) / 220.0))

            switch meta.kind {
            case .heading:
                let barH: CGFloat = meta.level == 1 ? 3.8 : (meta.level == 2 ? 2.8 : 2.1)
                let barW = innerW * (meta.level == 1 ? 0.78 : (meta.level == 2 ? 0.64 : 0.50))
                ctx.setFillColor(meta.level == 1 ? accentColor : headingColor)
                ctx.fill(CGRect(x: innerX, y: y, width: barW, height: max(barH, min(blockH, barH + 1))))

            case .code:
                let hBox = max(3.5, min(blockH, 18))
                ctx.setFillColor(codeBgColor)
                ctx.fill(CGRect(x: innerX, y: y, width: innerW * 0.94, height: hBox))
                ctx.setFillColor(accentColor)
                ctx.fill(CGRect(x: innerX, y: y, width: 2.0, height: hBox))

            case .quote:
                let hBar = max(2.2, min(blockH, 10))
                ctx.setFillColor(accentColor)
                ctx.fill(CGRect(x: innerX, y: y, width: 2.0, height: hBar))
                ctx.setFillColor(bodyColor)
                ctx.fill(CGRect(x: innerX + 6, y: y + 0.5, width: (innerW - 6) * widthRatio, height: max(1.4, hBar - 1)))

            case .table:
                let hBox = max(4.0, min(blockH, 14))
                ctx.setFillColor(codeBgColor)
                ctx.fill(CGRect(x: innerX, y: y, width: innerW * 0.92, height: hBox))
                ctx.setFillColor(ruleColor)
                ctx.fill(CGRect(x: innerX, y: y + hBox * 0.4, width: innerW * 0.92, height: 0.75))

            case .image:
                let hBox = max(5.0, min(blockH, 16))
                ctx.setFillColor(accentColor)
                ctx.fill(CGRect(x: innerX, y: y, width: innerW * 0.68, height: hBox))

            case .rule:
                ctx.setFillColor(ruleColor)
                ctx.fill(CGRect(x: innerX, y: y + 1, width: innerW, height: 0.8))

            case .listItem:
                let indent = CGFloat(min(meta.depth, 3)) * 5
                ctx.setFillColor(headingColor)
                ctx.fill(CGRect(x: innerX + indent, y: y + 0.4, width: 2, height: 2))
                ctx.setFillColor(bodyColor)
                ctx.fill(CGRect(x: innerX + indent + 5, y: y + 0.4, width: max(8, (innerW - indent - 5) * widthRatio), height: 1.8))

            default:
                let barH = max(1.6, min(blockH, 3.0))
                ctx.setFillColor(bodyColor)
                ctx.fill(CGRect(x: innerX, y: y, width: innerW * widthRatio, height: barH))
            }

            idx += step
        }

        return ctx.makeImage()
    }
}

/// Right-side Apple HIG Inspector displaying a live document navigator
/// with a draggable thumb lens over the full document silhouette.
final class DocumentNavigatorViewController: NSViewController {
    weak var delegate: DocumentNavigatorDelegate?

    private let effectView = NSVisualEffectView()
    private let headerLabel = NSTextField(labelWithString: "NAVIGATOR")
    private let percentLabel = NSTextField(labelWithString: "")
    private let canvasView = MinimapCanvasView()
    private let footerLabel = NSTextField(labelWithString: "Drag lens to jump")

    override func loadView() {
        effectView.material = .sidebar
        effectView.blendingMode = .behindWindow
        effectView.state = .followsWindowActiveState
        view = effectView

        headerLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

        percentLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        percentLabel.textColor = .tertiaryLabelColor
        percentLabel.alignment = .right
        percentLabel.translatesAutoresizingMaskIntoConstraints = false

        canvasView.translatesAutoresizingMaskIntoConstraints = false
        canvasView.onScrubFraction = { [weak self] fraction in
            guard let self else { return }
            self.delegate?.navigator(self, didScrubToFraction: fraction)
        }

        footerLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        footerLabel.textColor = .tertiaryLabelColor
        footerLabel.alignment = .center
        footerLabel.translatesAutoresizingMaskIntoConstraints = false

        effectView.addSubview(headerLabel)
        effectView.addSubview(percentLabel)
        effectView.addSubview(canvasView)
        effectView.addSubview(footerLabel)

        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: effectView.safeAreaLayoutGuide.topAnchor, constant: 14),
            headerLabel.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 14),

            percentLabel.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),
            percentLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -14),

            canvasView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 6),
            canvasView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            canvasView.bottomAnchor.constraint(equalTo: footerLabel.topAnchor, constant: -4),

            footerLabel.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 10),
            footerLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -10),
            footerLabel.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -12)
        ])
    }

    func setDocument(_ doc: FastmarkDocument?) {
        canvasView.setDocument(doc)
        if let doc {
            let blocks = NumberFormatter.localizedString(from: NSNumber(value: doc.blockCount), number: .decimal)
            footerLabel.stringValue = "\(blocks) blocks · drag lens"
            percentLabel.stringValue = "0%"
        } else {
            footerLabel.stringValue = "Open a document"
            percentLabel.stringValue = ""
        }
    }

    func updateViewport(startFraction: CGFloat, lengthFraction: CGFloat) {
        canvasView.updateViewport(startFraction: startFraction, lengthFraction: lengthFraction)
        let maxStart = max(0.0001, 1.0 - lengthFraction)
        let pct = lengthFraction >= 0.999 ? 100 : Int(((startFraction / maxStart) * 100).rounded())
        percentLabel.stringValue = "\(max(0, min(100, pct)))%"
    }

    func updateFindHits(_ blocks: Set<Int>, activeBlock: Int?) {
        canvasView.updateFindHits(blocks, activeBlock: activeBlock)
    }
}
