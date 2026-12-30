import AppKit

protocol MarkdownDocumentViewDelegate: AnyObject {
    func documentView(_ view: MarkdownDocumentView, didScrollToBlock blockIndex: Int)
    func documentView(_ view: MarkdownDocumentView, didChangeViewport startFraction: CGFloat, lengthFraction: CGFloat)
    func documentView(_ view: MarkdownDocumentView, didReceiveDropURL url: URL)
}

/// High-performance virtualized AppKit view that renders only the Markdown
/// blocks intersecting the current viewport using CoreText and a 256-entry LRU cache.
final class MarkdownDocumentView: NSView {
    weak var delegate: MarkdownDocumentViewDelegate?

    private(set) var document: FastmarkDocument?
    private var positionIndex = PositionIndex(count: 0)
    private let layoutCache = BlockLayoutCache()
    private let imageCache = MarkdownImageCache()
    private var theme = MarkdownTheme(zoom: AppSettings.shared.zoom, fontStyle: AppSettings.shared.fontStyle)
    private var lastColumnWidth: CGFloat = 0
    private var lastAvailableWidth: CGFloat = 0
    private var tableWidthMode: TableWidthMode = AppSettings.shared.tableWidthMode
    private var tableOverrides: [Int: Bool] = [:]
    private var tableScrollOffsets: [Int: CGFloat] = [:]
    private var hoveredTableBlock: Int?
    private var trackingArea: NSTrackingArea?

    // Find state
    private var findQuery: String?
    private var findHitBlocks: Set<Int> = []
    private var activeFindBlock: Int?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setDocument(_ doc: FastmarkDocument?, anchorByte: UInt32? = nil) {
        self.document = doc
        layoutCache.clear()
        imageCache.clear()
        findHitBlocks.removeAll()
        activeFindBlock = nil
        tableOverrides.removeAll()
        tableScrollOffsets.removeAll()
        hoveredTableBlock = nil

        guard let doc else {
            positionIndex = PositionIndex(count: 0)
            frame = NSRect(origin: .zero, size: enclosingScrollView?.contentSize ?? CGSize(width: 800, height: 600))
            needsDisplay = true
            return
        }

        positionIndex = PositionIndex(count: doc.blockCount)
        recomputeEstimates(resetMeasured: true)
        updateCanvasHeight()

        if let anchor = anchorByte {
            let block = doc.blockAtByte(anchor)
            scrollToBlock(block, animated: false)
        } else {
            scroll(NSPoint.zero)
        }
        needsDisplay = true
    }

    func applySettings(zoom: CGFloat, fontStyle: ReadingFontStyle, tableWidthMode: TableWidthMode = AppSettings.shared.tableWidthMode) {
        let anchorBlock = topVisibleBlockIndex()
        theme = MarkdownTheme(zoom: zoom, fontStyle: fontStyle)
        if self.tableWidthMode != tableWidthMode {
            self.tableWidthMode = tableWidthMode
            tableOverrides.removeAll()
            tableScrollOffsets.removeAll()
        }
        layoutCache.clear()
        recomputeEstimates(resetMeasured: true)
        updateCanvasHeight()
        scrollToBlock(anchorBlock, animated: false)
        needsDisplay = true
    }

    func updateFindState(query: String?, hitBlocks: Set<Int>, activeBlock: Int?) {
        self.findQuery = query
        self.findHitBlocks = hitBlocks
        self.activeFindBlock = activeBlock
        layoutCache.clear()
        needsDisplay = true
    }

    func scrollToBlock(_ blockIndex: Int, animated: Bool = true) {
        guard let doc = document, doc.blockCount > 0 else { return }
        let clamped = max(0, min(blockIndex, doc.blockCount - 1))
        let targetY = max(0, positionIndex.offset(of: clamped) + theme.verticalPadding - 24)
        guard let clipView = enclosingScrollView?.contentView else { return }
        let maxY = max(0, frame.height - clipView.bounds.height)
        let finalPoint = NSPoint(x: 0, y: min(targetY, maxY))

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clipView.animator().setBoundsOrigin(finalPoint)
            }
        } else {
            clipView.setBoundsOrigin(finalPoint)
            enclosingScrollView?.reflectScrolledClipView(clipView)
        }
        needsDisplay = true
    }

    func topVisibleBlockIndex() -> Int {
        guard let doc = document, doc.blockCount > 0 else { return 0 }
        let y = max(0, visibleRect.minY - theme.verticalPadding)
        return positionIndex.firstBlock(at: y)
    }

    func viewportFractions() -> (start: CGFloat, length: CGFloat) {
        guard let clipView = enclosingScrollView?.contentView, frame.height > 1 else {
            return (0, 1)
        }
        let totalH = max(frame.height, 1)
        let start = max(0, min(clipView.bounds.minY / totalH, 1))
        let length = max(0.02, min(clipView.bounds.height / totalH, 1))
        return (start, length)
    }

    func scrollToFraction(_ fraction: CGFloat) {
        guard let clipView = enclosingScrollView?.contentView else { return }
        let totalH = max(frame.height, clipView.bounds.height)
        let maxY = max(0, totalH - clipView.bounds.height)
        let targetY = max(0, min(fraction * totalH, maxY))
        clipView.setBoundsOrigin(NSPoint(x: 0, y: targetY))
        enclosingScrollView?.reflectScrolledClipView(clipView)
        notifyViewportChanged()
    }

    func notifyViewportChanged() {
        let width = currentColumnWidth()
        let avail = currentAvailableWidth()
        if (abs(width - lastColumnWidth) > 2.0 || abs(avail - lastAvailableWidth) > 2.0), document != nil {
            let anchor = topVisibleBlockIndex()
            lastColumnWidth = width
            lastAvailableWidth = avail
            layoutCache.clear()
            recomputeEstimates(resetMeasured: true)
            updateCanvasHeight()
            scrollToBlock(anchor, animated: false)
        }
        let vp = viewportFractions()
        delegate?.documentView(self, didScrollToBlock: topVisibleBlockIndex())
        delegate?.documentView(self, didChangeViewport: vp.start, lengthFraction: vp.length)
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layoutCache.clear()
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let colW = currentColumnWidth()
        let avail = currentAvailableWidth()
        if (abs(colW - lastColumnWidth) > 2.0 || abs(avail - lastAvailableWidth) > 2.0), document != nil {
            lastColumnWidth = colW
            lastAvailableWidth = avail
            layoutCache.clear()
            recomputeEstimates(resetMeasured: true)
            updateCanvasHeight()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hitTable = tableBlock(at: pt)
        if hitTable != hoveredTableBlock {
            hoveredTableBlock = hitTable
            needsDisplay = true
        }
        if let idx = hitTable,
           let rect = tableRect(for: idx),
           currentAvailableWidth() > currentColumnWidth() + 24,
           MarkdownBlockRenderer.tablePillRect(for: rect, zoom: theme.zoom).contains(pt) {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredTableBlock != nil {
            hoveredTableBlock = nil
            NSCursor.arrow.set()
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = tableBlock(at: pt),
           let rect = tableRect(for: idx),
           currentAvailableWidth() > currentColumnWidth() + 24,
           MarkdownBlockRenderer.tablePillRect(for: rect, zoom: theme.zoom).contains(pt),
           let doc = document {
            let colW = currentColumnWidth()
            let availW = currentAvailableWidth()
            let currentLayout = layoutCache.get(idx) ?? MarkdownBlockRenderer.buildLayout(
                doc: doc,
                blockIndex: idx,
                columnWidth: colW,
                availableWidth: availW,
                tableWidthMode: tableWidthMode,
                tableOverrideExpanded: tableOverrides[idx],
                theme: theme
            )
            let nextExpanded = !currentLayout.isTableExpanded
            tableOverrides[idx] = nextExpanded
            tableScrollOffsets[idx] = 0
            let rebuilt = MarkdownBlockRenderer.buildLayout(
                doc: doc,
                blockIndex: idx,
                columnWidth: colW,
                availableWidth: availW,
                tableWidthMode: tableWidthMode,
                tableOverrideExpanded: nextExpanded,
                theme: theme,
                findQuery: findHitBlocks.contains(idx) ? findQuery : nil,
                activeFindInBlock: activeFindBlock == idx
            )
            layoutCache.set(rebuilt)
            positionIndex.setMeasured(idx, height: rebuilt.contentHeight)
            updateCanvasHeight()
            needsDisplay = true
            return
        }
        super.mouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) && abs(event.scrollingDeltaX) > 0.1 {
            let pt = convert(event.locationInWindow, from: nil)
            if let idx = tableBlock(at: pt), let layout = layoutCache.get(idx),
               layout.tableContentWidth > layout.columnWidth + 2 {
                let maxOffset = layout.tableContentWidth - layout.columnWidth
                let prev = tableScrollOffsets[idx] ?? 0
                let next = max(0, min(maxOffset, prev - event.scrollingDeltaX))
                if abs(next - prev) > 0.25 {
                    tableScrollOffsets[idx] = next
                    needsDisplay = true
                }
                return
            }
        }
        super.scrollWheel(with: event)
    }

    private func tableBlock(at pt: NSPoint) -> Int? {
        guard let doc = document, doc.blockCount > 0 else { return nil }
        let yInDoc = pt.y - theme.verticalPadding
        guard yInDoc >= 0 else { return nil }
        let idx = positionIndex.firstBlock(at: yInDoc)
        guard idx >= 0, idx < doc.blockCount, doc.metas[idx].kind == .table else { return nil }
        if let rect = tableRect(for: idx), rect.contains(pt) {
            return idx
        }
        return nil
    }

    private func tableRect(for idx: Int) -> CGRect? {
        guard let doc = document, idx >= 0, idx < doc.blockCount else { return nil }
        let slot = positionIndex.frame(for: idx)
        let w = layoutCache.get(idx)?.columnWidth ?? currentColumnWidth()
        let x = floor((bounds.width - w) / 2.0)
        return CGRect(x: x, y: theme.verticalPadding + slot.y, width: w, height: slot.contentHeight)
    }

    // Pinch-to-zoom on Trackpad
    override func magnify(with event: NSEvent) {
        let newZoom = AppSettings.shared.zoom * (1.0 + event.magnification)
        AppSettings.shared.zoom = newZoom
    }

    // MARK: Drag & Drop
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              let first = urls.first else {
            return false
        }
        delegate?.documentView(self, didReceiveDropURL: first)
        return true
    }

    // MARK: Drawing
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(theme.pageBackground.cgColor)
        ctx.fill(dirtyRect)

        guard let doc = document, doc.blockCount > 0 else { return }

        let colW = currentColumnWidth()
        let availW = currentAvailableWidth()
        let canToggleTables = availW > colW + 24
        let topPad = theme.verticalPadding

        let queryMinY = max(0, dirtyRect.minY - topPad - 200)
        let queryMaxY = dirtyRect.maxY - topPad + 200

        var idx = positionIndex.firstBlock(at: queryMinY)
        var heightChanged = false
        let totalBlocks = doc.blockCount

        while idx < totalBlocks {
            let slot = positionIndex.frame(for: idx)
            if slot.y > queryMaxY {
                break
            }

            let layout: RenderedBlockLayout
            if let cached = layoutCache.get(idx),
               (cached.kind == .table || abs(cached.columnWidth - colW) < 1.0) {
                layout = cached
            } else {
                let q = findHitBlocks.contains(idx) ? findQuery : nil
                let isActive = (activeFindBlock == idx)
                let built = MarkdownBlockRenderer.buildLayout(
                    doc: doc,
                    blockIndex: idx,
                    columnWidth: colW,
                    availableWidth: availW,
                    tableWidthMode: tableWidthMode,
                    tableOverrideExpanded: tableOverrides[idx],
                    theme: theme,
                    findQuery: q,
                    activeFindInBlock: isActive
                )
                layoutCache.set(built)
                layout = built
            }

            if abs(layout.contentHeight - slot.contentHeight) > 0.5 {
                positionIndex.setMeasured(idx, height: layout.contentHeight)
                heightChanged = true
            }

            let blockX = floor((bounds.width - layout.columnWidth) / 2.0)
            let origin = CGPoint(x: blockX, y: topPad + slot.y)
            ctx.saveGState()
            ctx.textMatrix = .identity
            MarkdownBlockRenderer.draw(
                layout: layout,
                at: origin,
                ctx: ctx,
                theme: theme,
                imageCache: imageCache,
                docURL: doc.url,
                tableScrollOffsetX: tableScrollOffsets[idx] ?? 0,
                isTableHovered: hoveredTableBlock == idx,
                canToggleTableWidth: canToggleTables
            ) { [weak self] in
                self?.needsDisplay = true
            }
            ctx.restoreGState()

            idx += 1
        }

        if heightChanged {
            DispatchQueue.main.async { [weak self] in
                self?.updateCanvasHeight()
            }
        }
    }

    private func currentAvailableWidth() -> CGFloat {
        let viewportW = enclosingScrollView?.contentSize.width ?? bounds.width
        return max(220, viewportW - theme.horizontalPadding * 2)
    }

    private func currentColumnWidth() -> CGFloat {
        min(currentAvailableWidth(), theme.maxColumnWidth)
    }

    private func recomputeEstimates(resetMeasured: Bool) {
        guard let doc = document else { return }
        let colW = currentColumnWidth()
        lastColumnWidth = colW
        lastAvailableWidth = currentAvailableWidth()
        if resetMeasured {
            positionIndex.resetMeasured()
        }
        positionIndex.fillEstimates { idx in
            MarkdownBlockRenderer.estimate(meta: doc.metas[idx], columnWidth: colW, theme: theme)
        }
    }

    private func updateCanvasHeight() {
        let viewportSize = enclosingScrollView?.contentSize ?? CGSize(width: 800, height: 600)
        let totalH = max(viewportSize.height, positionIndex.totalHeight + theme.verticalPadding * 2 + 120)
        let newSize = NSSize(width: viewportSize.width, height: ceil(totalH))
        if abs(frame.width - newSize.width) > 0.5 || abs(frame.height - newSize.height) > 0.5 {
            frame = NSRect(origin: .zero, size: newSize)
        }
    }
}
