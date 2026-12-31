import AppKit
import CoreText
import ImageIO

/// Cached CoreText layout artifact for a single realized Markdown block.
/// Only ~256 recently visible entries are kept in memory, regardless of file size.
final class RenderedBlockLayout {
    let blockIndex: Int
    let contentHeight: CGFloat
    let columnWidth: CGFloat
    let kind: BlockKind
    let level: Int
    let depth: Int
    let marker: String
    let language: String
    let attributedString: NSAttributedString?
    let framesetter: CTFramesetter?
    let textFrame: CTFrame?
    let textInsets: NSEdgeInsets
    let table: ParsedMarkdownTable?
    let tableRowHeights: [CGFloat]
    let tableColWidths: [CGFloat]
    let tableContentWidth: CGFloat
    let imageAlt: String
    let imageURL: String
    let imageSize: CGSize

    init(
        blockIndex: Int,
        contentHeight: CGFloat,
        columnWidth: CGFloat,
        kind: BlockKind,
        level: Int = 0,
        depth: Int = 0,
        marker: String = "",
        language: String = "",
        attributedString: NSAttributedString? = nil,
        framesetter: CTFramesetter? = nil,
        textFrame: CTFrame? = nil,
        textInsets: NSEdgeInsets = NSEdgeInsetsZero,
        table: ParsedMarkdownTable? = nil,
        tableRowHeights: [CGFloat] = [],
        tableColWidths: [CGFloat] = [],
        tableContentWidth: CGFloat = 0,
        imageAlt: String = "",
        imageURL: String = "",
        imageSize: CGSize = .zero
    ) {
        self.blockIndex = blockIndex
        self.contentHeight = contentHeight
        self.columnWidth = columnWidth
        self.kind = kind
        self.level = level
        self.depth = depth
        self.marker = marker
        self.language = language
        self.attributedString = attributedString
        self.framesetter = framesetter
        self.textFrame = textFrame
        self.textInsets = textInsets
        self.table = table
        self.tableRowHeights = tableRowHeights
        self.tableColWidths = tableColWidths
        self.tableContentWidth = tableContentWidth
        self.imageAlt = imageAlt
        self.imageURL = imageURL
        self.imageSize = imageSize
    }
}

/// 256-entry LRU cache of realized CoreText block layouts.
final class BlockLayoutCache {
    private let capacity = 256
    private var entries: [Int: RenderedBlockLayout] = [:]
    private var order: [Int] = [] // oldest at index 0, newest at end

    func clear() {
        entries.removeAll(keepingCapacity: true)
        order.removeAll(keepingCapacity: true)
    }

    func get(_ index: Int) -> RenderedBlockLayout? {
        guard let item = entries[index] else { return nil }
        if let pos = order.firstIndex(of: index) {
            order.remove(at: pos)
            order.append(index)
        }
        return item
    }

    func set(_ layout: RenderedBlockLayout) {
        let idx = layout.blockIndex
        if entries[idx] != nil {
            entries[idx] = layout
            if let pos = order.firstIndex(of: idx) {
                order.remove(at: pos)
                order.append(idx)
            }
            return
        }
        if order.count >= capacity, let evicted = order.first {
            order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
        entries[idx] = layout
        order.append(idx)
    }
}

/// Async thumbnail cache for inline Markdown images.
final class MarkdownImageCache {
    private var cache: [String: NSImage] = [:]
    private var inFlight: Set<String> = []
    private let queue = DispatchQueue(label: "io.fastmark.images", qos: .utility)

    func clear() {
        cache.removeAll()
        inFlight.removeAll()
    }

    func image(for rawURL: String, relativeTo docURL: URL, onLoaded: @escaping () -> Void) -> NSImage? {
        if let cached = cache[rawURL] {
            return cached
        }
        guard !rawURL.isEmpty, !inFlight.contains(rawURL) else { return nil }

        guard !rawURL.hasPrefix("http://"), !rawURL.hasPrefix("https://") else {
            return nil
        }

        let resolved: URL
        if rawURL.hasPrefix("file://"), let u = URL(string: rawURL) {
            resolved = u
        } else if rawURL.hasPrefix("/") {
            resolved = URL(fileURLWithPath: rawURL)
        } else {
            resolved = docURL.deletingLastPathComponent().appendingPathComponent(rawURL)
        }

        inFlight.insert(rawURL)
        queue.async { [weak self] in
            defer {
                DispatchQueue.main.async {
                    self?.inFlight.remove(rawURL)
                }
            }
            guard let source = CGImageSourceCreateWithURL(resolved as CFURL, nil) else { return }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
            ]
            guard let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return
            }
            let img = NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
            DispatchQueue.main.async {
                self?.cache[rawURL] = img
                onLoaded()
            }
        }
        return nil
    }
}

/// CoreText builder & painter for all Markdown block types.
enum MarkdownBlockRenderer {

    private static let codeHighlightLanguages: Set<String> = [
        "swift", "rust", "rs", "python", "py", "js", "javascript", "ts", "typescript",
        "tsx", "jsx", "c", "cpp", "cc", "h", "hpp", "java", "kt", "kotlin", "go",
        "rb", "ruby", "php", "cs", "csharp", "sh", "bash", "zsh", "fish", "sql",
        "json", "yaml", "yml", "toml", "css", "scss", "zig", "lua", "perl", "scala", "dart"
    ]

    private static let syntaxKeywords: Set<String> = [
        "func", "let", "var", "struct", "class", "enum", "protocol", "extension", "import",
        "return", "if", "else", "for", "while", "switch", "case", "break", "continue", "guard",
        "try", "catch", "throw", "throws", "async", "await", "fn", "pub", "use", "mod", "impl",
        "trait", "where", "match", "mut", "const", "static", "self", "Self", "true", "false",
        "nil", "null", "none", "None", "Some", "Ok", "Err", "def", "from", "as", "in", "is",
        "not", "and", "or", "function", "export", "default", "new", "this", "final", "private",
        "public", "internal", "override", "type", "interface", "unsafe", "extern"
    ]

    static func estimate(meta: BlockMeta, columnWidth: CGFloat, theme: MarkdownTheme) -> (height: CGFloat, margin: CGFloat) {
        let charsPerLine = max(24, Int((columnWidth / (theme.bodyFontSize * 0.54)).rounded()))
        let lineCount = max(1, Int(meta.lineCount))
        let textLen = Int(meta.textLen)

        switch meta.kind {
        case .heading:
            let level = max(1, Int(meta.level))
            let lh = theme.lineHeight(forHeading: level)
            let estLines = max(lineCount, (textLen + max(12, charsPerLine / 2) - 1) / max(12, charsPerLine / 2))
            let margin: CGFloat = (level == 1 ? 18 : level == 2 ? 14 : 10) * theme.zoom
            return (CGFloat(estLines) * lh + 4 * theme.zoom, margin)
        case .paragraph:
            let estLines = max(lineCount, (textLen + charsPerLine - 1) / charsPerLine)
            return (CGFloat(estLines) * theme.bodyFontSize * theme.bodyLineHeightMultiple, 14 * theme.zoom)
        case .quote:
            let estLines = max(lineCount, (textLen + charsPerLine - 1) / charsPerLine)
            return (CGFloat(estLines) * theme.bodyFontSize * theme.bodyLineHeightMultiple + 8 * theme.zoom, 12 * theme.zoom)
        case .listItem:
            let indent = CGFloat(meta.depth) * 20 * theme.zoom + 24 * theme.zoom
            let availChars = max(18, Int(((columnWidth - indent) / (theme.bodyFontSize * 0.54)).rounded()))
            let estLines = max(lineCount, (textLen + availChars - 1) / availChars)
            return (CGFloat(estLines) * theme.bodyFontSize * theme.bodyLineHeightMultiple, 6 * theme.zoom)
        case .code:
            let lh = theme.codeFontSize * theme.codeLineHeightMultiple
            let headerH: CGFloat = 24 * theme.zoom
            return (CGFloat(lineCount) * lh + 24 * theme.zoom + headerH, 16 * theme.zoom)
        case .html:
            let lh = theme.codeFontSize * theme.codeLineHeightMultiple
            return (CGFloat(lineCount) * lh + 10 * theme.zoom, 10 * theme.zoom)
        case .table:
            let rowH = theme.bodyFontSize * 2.1
            return (CGFloat(lineCount) * rowH + 4, 16 * theme.zoom)
        case .image:
            return (220 * theme.zoom, 16 * theme.zoom)
        case .rule:
            return (2 * theme.zoom, 20 * theme.zoom)
        }
    }

    static func buildLayout(
        doc: FastmarkDocument,
        blockIndex: Int,
        columnWidth: CGFloat,
        availableWidth: CGFloat = 0,
        theme: MarkdownTheme,
        findQuery: String? = nil,
        activeFindInBlock: Bool = false
    ) -> RenderedBlockLayout {
        let meta = doc.metas[blockIndex]
        let width = max(120, columnWidth)
        let maxTableW = max(width, availableWidth)

        switch meta.kind {
        case .rule:
            return RenderedBlockLayout(
                blockIndex: blockIndex,
                contentHeight: 2 * theme.zoom,
                columnWidth: width,
                kind: .rule
            )

        case .image:
            let img = MarkdownEngine.parseImage(document: doc.mapped, meta: meta)
            return RenderedBlockLayout(
                blockIndex: blockIndex,
                contentHeight: 220 * theme.zoom,
                columnWidth: width,
                kind: .image,
                imageAlt: img.alt,
                imageURL: img.url,
                imageSize: CGSize(width: width, height: 200 * theme.zoom)
            )

        case .table:
            let table = MarkdownEngine.parseTable(document: doc.mapped, meta: meta)
            let numCols = max(1, table.rows.map(\.count).max() ?? 1)
            let padX: CGFloat = 12 * theme.zoom
            let padY: CGFloat = 8 * theme.zoom

            // Measure each column's natural width from header + up to 24 rows
            let minColW: CGFloat = 88 * theme.zoom
            let maxColW: CGFloat = 340 * theme.zoom
            var naturalColWidths = [CGFloat](repeating: minColW, count: numCols)
            for (rIdx, row) in table.rows.prefix(24).enumerated() {
                let font = theme.proseFont(size: theme.bodyFontSize * 0.92, bold: rIdx == 0)
                for cIdx in 0..<min(numCols, row.count) {
                    let measured = (row[cIdx] as NSString).size(withAttributes: [.font: font]).width + padX * 2 + 4
                    naturalColWidths[cIdx] = max(naturalColWidths[cIdx], min(maxColW, ceil(measured)))
                }
            }
            let naturalTotalW = naturalColWidths.reduce(0, +)
            let displayW = min(maxTableW, max(width, naturalTotalW))

            // If naturalTotalW exceeds displayW (e.g. 10+ columns), allow horizontal pan over contentW
            let minReadableTotalW = CGFloat(numCols) * (100 * theme.zoom)
            let contentW = max(displayW, min(naturalTotalW, max(displayW, minReadableTotalW)))
            let scale = naturalTotalW > 0 ? (contentW / naturalTotalW) : 1
            let colWidths = naturalColWidths.map { max(64 * theme.zoom, $0 * scale) }

            var rowHeights: [CGFloat] = []
            var totalH: CGFloat = 0

            for (rIdx, row) in table.rows.enumerated() {
                var maxCellH = theme.bodyFontSize * 1.45 + padY * 2
                let isHeader = (rIdx == 0)
                let font = theme.proseFont(size: theme.bodyFontSize * 0.92, bold: isHeader)
                for (cIdx, cell) in row.enumerated() {
                    let cW = colWidths[min(cIdx, colWidths.count - 1)]
                    let attr = NSAttributedString(string: cell, attributes: [.font: font])
                    let fs = CTFramesetterCreateWithAttributedString(attr)
                    let size = CTFramesetterSuggestFrameSizeWithConstraints(
                        fs,
                        CFRangeMake(0, attr.length),
                        nil,
                        CGSize(width: max(20, cW - padX * 2), height: .greatestFiniteMagnitude),
                        nil
                    )
                    maxCellH = max(maxCellH, ceil(size.height) + padY * 2)
                }
                rowHeights.append(maxCellH)
                totalH += maxCellH
            }

            return RenderedBlockLayout(
                blockIndex: blockIndex,
                contentHeight: max(totalH, 24),
                columnWidth: displayW,
                kind: .table,
                table: table,
                tableRowHeights: rowHeights,
                tableColWidths: colWidths,
                tableContentWidth: colWidths.reduce(0, +)
            )

        case .code:
            let parsed = MarkdownEngine.parseCodeBlock(document: doc.mapped, meta: meta)
            let attr = buildCodeAttributedString(
                lines: parsed.lines,
                language: parsed.language,
                theme: theme,
                findQuery: findQuery,
                activeFind: activeFindInBlock
            )
            let insetX: CGFloat = 16 * theme.zoom
            let headerH: CGFloat = parsed.language.isEmpty ? 12 * theme.zoom : 28 * theme.zoom
            let bottomPad: CGFloat = 12 * theme.zoom
            let insets = NSEdgeInsets(top: headerH, left: insetX, bottom: bottomPad, right: insetX)
            let innerW = max(60, width - insets.left - insets.right)
            let (fs, frame, textH) = makeCoreTextFrame(attr: attr, width: innerW)
            let minH = theme.codeFontSize * theme.codeLineHeightMultiple
            return RenderedBlockLayout(
                blockIndex: blockIndex,
                contentHeight: max(textH, minH) + insets.top + insets.bottom,
                columnWidth: width,
                kind: .code,
                language: parsed.language,
                attributedString: attr,
                framesetter: fs,
                textFrame: frame,
                textInsets: insets
            )

        case .listItem:
            let parsed = MarkdownEngine.parseListItem(document: doc.mapped, meta: meta)
            let depth = Int(meta.depth)
            let indent = CGFloat(depth) * 20 * theme.zoom + 26 * theme.zoom
            let insets = NSEdgeInsets(top: 0, left: indent, bottom: 0, right: 0)
            let attr = buildProseAttributedString(
                lines: parsed.lines,
                kind: .listItem,
                level: 0,
                theme: theme,
                findQuery: findQuery,
                activeFind: activeFindInBlock
            )
            let innerW = max(60, width - insets.left - insets.right)
            let (fs, frame, textH) = makeCoreTextFrame(attr: attr, width: innerW)
            return RenderedBlockLayout(
                blockIndex: blockIndex,
                contentHeight: max(textH, theme.bodyFontSize * 1.4),
                columnWidth: width,
                kind: .listItem,
                depth: depth,
                marker: parsed.marker,
                attributedString: attr,
                framesetter: fs,
                textFrame: frame,
                textInsets: insets
            )

        default:
            let lines = MarkdownEngine.parseProseLines(document: doc.mapped, meta: meta)
            let level = max(1, Int(meta.level))
            let depth = Int(meta.depth)
            var insets = NSEdgeInsetsZero
            if meta.kind == .quote {
                let indent = CGFloat(max(1, depth)) * 16 * theme.zoom
                insets = NSEdgeInsets(top: 4 * theme.zoom, left: indent, bottom: 4 * theme.zoom, right: 0)
            } else if meta.kind == .html {
                insets = NSEdgeInsets(top: 4 * theme.zoom, left: 10 * theme.zoom, bottom: 4 * theme.zoom, right: 0)
            }

            let attr = buildProseAttributedString(
                lines: lines,
                kind: meta.kind,
                level: level,
                theme: theme,
                findQuery: findQuery,
                activeFind: activeFindInBlock
            )
            let innerW = max(60, width - insets.left - insets.right)
            let (fs, frame, textH) = makeCoreTextFrame(attr: attr, width: innerW)
            let minH: CGFloat = (meta.kind == .heading) ? theme.lineHeight(forHeading: level) : theme.bodyFontSize * 1.4
            return RenderedBlockLayout(
                blockIndex: blockIndex,
                contentHeight: max(textH, minH) + insets.top + insets.bottom,
                columnWidth: width,
                kind: meta.kind,
                level: level,
                depth: depth,
                attributedString: attr,
                framesetter: fs,
                textFrame: frame,
                textInsets: insets
            )
        }
    }

    private static func makeCoreTextFrame(attr: NSAttributedString, width: CGFloat) -> (CTFramesetter, CTFrame, CGFloat) {
        let fs = CTFramesetterCreateWithAttributedString(attr)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            fs,
            CFRangeMake(0, attr.length),
            nil,
            CGSize(width: width, height: .greatestFiniteMagnitude),
            nil
        )
        let h = ceil(suggested.height) + 2
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: max(h, 1)), transform: nil)
        let frame = CTFramesetterCreateFrame(fs, CFRangeMake(0, attr.length), path, nil)
        return (fs, frame, h)
    }

    private static func buildProseAttributedString(
        lines: [[(String, InlineStyle)]],
        kind: BlockKind,
        level: Int,
        theme: MarkdownTheme,
        findQuery: String?,
        activeFind: Bool
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let isHeading = (kind == .heading)
        let isQuote = (kind == .quote)
        let isHtml = (kind == .html)

        let paragraphStyle = NSMutableParagraphStyle()
        if isHeading {
            paragraphStyle.lineHeightMultiple = 1.18
            paragraphStyle.paragraphSpacing = 0
        } else if isHtml {
            paragraphStyle.lineHeightMultiple = theme.codeLineHeightMultiple
        } else {
            paragraphStyle.lineHeightMultiple = theme.bodyLineHeightMultiple
        }

        let baseColor: NSColor = isQuote ? theme.textSecondary : (isHtml ? theme.textTertiary : theme.textPrimary)

        for (li, line) in lines.enumerated() {
            if li > 0 {
                result.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: paragraphStyle]))
            }
            for (text, style) in line {
                let isBold = style.contains(.bold)
                let isItalic = style.contains(.italic)
                let isMono = style.contains(.mono)
                let isLink = style.contains(.link)
                let isDim = style.contains(.dim)
                let isStrike = style.contains(.strike)

                let font: NSFont
                if isMono || isHtml {
                    let s = isHeading ? theme.headingFont(level: level).pointSize * 0.86 : theme.bodyFontSize * 0.90
                    font = theme.monoFont(size: s, bold: isBold || isHeading)
                } else if isHeading {
                    font = theme.headingFont(level: level)
                } else {
                    font = theme.proseFont(size: theme.bodyFontSize, bold: isBold, italic: isItalic)
                }

                var attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: isLink ? theme.linkColor : (isDim ? theme.textTertiary : baseColor),
                    .paragraphStyle: paragraphStyle
                ]
                if isHeading && level <= 2 {
                    attrs[.kern] = level == 1 ? -0.6 : -0.35
                }
                if isMono && !isHtml {
                    attrs[.backgroundColor] = theme.inlineCodeBackground
                }
                if isStrike {
                    attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
                if isLink {
                    attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    attrs[.underlineColor] = theme.linkColor.withAlphaComponent(0.35)
                }
                result.append(NSAttributedString(string: text, attributes: attrs))
            }
        }

        if let query = findQuery, !query.isEmpty {
            highlightQuery(query, in: result, theme: theme, active: activeFind)
        }
        return result
    }

    private static func buildCodeAttributedString(
        lines: [[(String, InlineStyle)]],
        language: String,
        theme: MarkdownTheme,
        findQuery: String?,
        activeFind: Bool
    ) -> NSAttributedString {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = theme.codeLineHeightMultiple

        let full = lines.map { line in line.map(\.0).joined() }.joined(separator: "\n")
        let result = NSMutableAttributedString(
            string: full,
            attributes: [
                .font: theme.monoFont(),
                .foregroundColor: theme.textPrimary,
                .paragraphStyle: paragraphStyle
            ]
        )

        if codeHighlightLanguages.contains(language.lowercased()) {
            applyLightweightSyntaxHighlighting(to: result, text: full, theme: theme)
        }
        if let query = findQuery, !query.isEmpty {
            highlightQuery(query, in: result, theme: theme, active: activeFind)
        }
        return result
    }

    private static func applyLightweightSyntaxHighlighting(
        to attr: NSMutableAttributedString,
        text: String,
        theme: MarkdownTheme
    ) {
        let ns = text as NSString
        var i = 0
        let length = ns.length
        while i < length {
            let c = ns.character(at: i)

            if c == 47 && i + 1 < length && ns.character(at: i + 1) == 47 {
                let start = i
                while i < length && ns.character(at: i) != 10 { i += 1 }
                attr.addAttribute(.foregroundColor, value: theme.syntaxComment, range: NSRange(location: start, length: i - start))
                continue
            }
            if c == 35 && (i == 0 || ns.character(at: i - 1) == 10 || ns.character(at: i - 1) == 32) {
                let start = i
                while i < length && ns.character(at: i) != 10 { i += 1 }
                attr.addAttribute(.foregroundColor, value: theme.syntaxComment, range: NSRange(location: start, length: i - start))
                continue
            }

            if c == 34 || c == 39 {
                let quote = c
                let start = i
                i += 1
                while i < length {
                    let ch = ns.character(at: i)
                    if ch == 92 { i += 2; continue }
                    if ch == quote { i += 1; break }
                    if ch == 10 { break }
                    i += 1
                }
                attr.addAttribute(.foregroundColor, value: theme.syntaxString, range: NSRange(location: start, length: min(i, length) - start))
                continue
            }

            if (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 {
                let start = i
                while i < length {
                    let ch = ns.character(at: i)
                    let isIdent = (ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || (ch >= 48 && ch <= 57) || ch == 95
                    if !isIdent { break }
                    i += 1
                }
                let word = ns.substring(with: NSRange(location: start, length: i - start))
                if syntaxKeywords.contains(word) {
                    attr.addAttribute(.foregroundColor, value: theme.syntaxKeyword, range: NSRange(location: start, length: i - start))
                }
                continue
            }

            if c >= 48 && c <= 57 {
                let start = i
                while i < length {
                    let ch = ns.character(at: i)
                    if (ch >= 48 && ch <= 57) || ch == 46 || ch == 95 { i += 1 } else { break }
                }
                attr.addAttribute(.foregroundColor, value: theme.syntaxNumber, range: NSRange(location: start, length: i - start))
                continue
            }

            i += 1
        }
    }

    private static func highlightQuery(
        _ query: String,
        in attr: NSMutableAttributedString,
        theme: MarkdownTheme,
        active: Bool
    ) {
        let ns = attr.string as NSString
        var searchRange = NSRange(location: 0, length: ns.length)
        let color = active ? theme.findActiveHighlightBackground : theme.findHighlightBackground
        while searchRange.location < ns.length {
            let found = ns.range(of: query, options: [.caseInsensitive], range: searchRange)
            if found.location == NSNotFound { break }
            attr.addAttribute(.backgroundColor, value: color, range: found)
            searchRange.location = found.location + max(1, found.length)
            searchRange.length = ns.length - searchRange.location
        }
    }

    // MARK: Drawing (Flipped NSView coordinates)
    static func draw(
        layout: RenderedBlockLayout,
        at origin: CGPoint,
        ctx: CGContext,
        theme: MarkdownTheme,
        imageCache: MarkdownImageCache,
        docURL: URL,
        tableScrollOffsetX: CGFloat = 0,
        findQuery: String? = nil,
        activeFindInBlock: Bool = false,
        onImageLoaded: @escaping () -> Void
    ) {
        let rect = CGRect(x: origin.x, y: origin.y, width: layout.columnWidth, height: layout.contentHeight)

        switch layout.kind {
        case .rule:
            let y = origin.y + rect.height / 2
            ctx.setStrokeColor(theme.ruleColor.cgColor)
            ctx.setLineWidth(1.0)
            ctx.move(to: CGPoint(x: rect.minX, y: y))
            ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
            ctx.strokePath()

        case .code:
            let radius: CGFloat = 10 * theme.zoom
            let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(bgPath)
            ctx.setFillColor(theme.codeBlockBackground.cgColor)
            ctx.fillPath()
            ctx.addPath(bgPath)
            ctx.setStrokeColor(theme.codeBlockBorder.cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokePath()

            if !layout.language.isEmpty {
                let badgeAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10.5 * theme.zoom, weight: .semibold),
                    .foregroundColor: theme.textTertiary
                ]
                let label = layout.language.uppercased() as NSString
                label.draw(at: NSPoint(x: rect.minX + 16 * theme.zoom, y: rect.minY + 8 * theme.zoom), withAttributes: badgeAttrs)
            }
            if let frame = layout.textFrame {
                let innerRect = CGRect(
                    x: rect.minX + layout.textInsets.left,
                    y: rect.minY + layout.textInsets.top,
                    width: rect.width - layout.textInsets.left - layout.textInsets.right,
                    height: rect.height - layout.textInsets.top - layout.textInsets.bottom
                )
                drawCoreTextFrame(frame, in: innerRect, ctx: ctx)
            }

        case .quote:
            let depth = max(1, layout.depth)
            ctx.setFillColor(theme.quoteBarColor.cgColor)
            for d in 0..<depth {
                let barX = rect.minX + CGFloat(d) * 16 * theme.zoom
                let barRect = CGRect(x: barX, y: rect.minY + 2, width: 3 * theme.zoom, height: max(8, rect.height - 4))
                let barPath = CGPath(roundedRect: barRect, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
                ctx.addPath(barPath)
                ctx.fillPath()
            }
            if let frame = layout.textFrame {
                let innerRect = CGRect(
                    x: rect.minX + layout.textInsets.left,
                    y: rect.minY + layout.textInsets.top,
                    width: rect.width - layout.textInsets.left - layout.textInsets.right,
                    height: rect.height - layout.textInsets.top - layout.textInsets.bottom
                )
                drawCoreTextFrame(frame, in: innerRect, ctx: ctx)
            }

        case .listItem:
            let markerX = rect.minX + CGFloat(layout.depth) * 20 * theme.zoom
            let marker = layout.marker
            let isTaskUnchecked = marker == "☐"
            let isTaskChecked = marker == "☑"

            if isTaskUnchecked || isTaskChecked {
                let boxSize: CGFloat = 14 * theme.zoom
                let boxY = rect.minY + (theme.bodyFontSize * 0.25)
                let boxRect = CGRect(x: markerX + 2, y: boxY, width: boxSize, height: boxSize)
                let boxPath = CGPath(roundedRect: boxRect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
                ctx.addPath(boxPath)
                if isTaskChecked {
                    ctx.setFillColor(theme.accent.cgColor)
                    ctx.fillPath()
                    ctx.setStrokeColor(NSColor.white.cgColor)
                    ctx.setLineWidth(1.8)
                    ctx.move(to: CGPoint(x: boxRect.minX + boxSize * 0.22, y: boxRect.midY))
                    ctx.addLine(to: CGPoint(x: boxRect.midX - boxSize * 0.05, y: boxRect.maxY - boxSize * 0.25))
                    ctx.addLine(to: CGPoint(x: boxRect.maxX - boxSize * 0.22, y: boxRect.minY + boxSize * 0.28))
                    ctx.strokePath()
                } else {
                    ctx.setStrokeColor(theme.textTertiary.cgColor)
                    ctx.setLineWidth(1.3)
                    ctx.strokePath()
                }
            } else {
                let markerAttrs: [NSAttributedString.Key: Any] = [
                    .font: theme.proseFont(size: theme.bodyFontSize, bold: true),
                    .foregroundColor: theme.textSecondary
                ]
                (marker as NSString).draw(at: NSPoint(x: markerX + 2, y: rect.minY + 1), withAttributes: markerAttrs)
            }

            if let frame = layout.textFrame {
                let innerRect = CGRect(
                    x: rect.minX + layout.textInsets.left,
                    y: rect.minY + layout.textInsets.top,
                    width: rect.width - layout.textInsets.left - layout.textInsets.right,
                    height: rect.height - layout.textInsets.top - layout.textInsets.bottom
                )
                drawCoreTextFrame(frame, in: innerRect, ctx: ctx)
            }

        case .table:
            guard let table = layout.table else { return }
            let padX: CGFloat = 12 * theme.zoom
            let padY: CGFloat = 8 * theme.zoom
            let radius: CGFloat = 8 * theme.zoom
            let outerPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            let contentW = max(rect.width, layout.tableContentWidth)

            ctx.saveGState()
            ctx.addPath(outerPath)
            ctx.clip()

            var y = rect.minY
            for (rIdx, row) in table.rows.enumerated() {
                let rowH = layout.tableRowHeights[rIdx]
                if rIdx == 0 {
                    ctx.setFillColor(theme.tableHeaderBackground.cgColor)
                    ctx.fill(CGRect(x: rect.minX, y: y, width: rect.width, height: rowH))
                }
                if rIdx > 0 {
                    ctx.setStrokeColor(theme.ruleColor.cgColor)
                    ctx.setLineWidth(0.75)
                    ctx.move(to: CGPoint(x: rect.minX, y: y))
                    ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
                    ctx.strokePath()
                }
                var x = rect.minX - tableScrollOffsetX
                let font = theme.proseFont(size: theme.bodyFontSize * 0.92, bold: rIdx == 0)
                for (cIdx, cell) in row.enumerated() {
                    let colW = layout.tableColWidths[min(cIdx, layout.tableColWidths.count - 1)]
                    if cIdx > 0 {
                        ctx.setStrokeColor(theme.ruleColor.withAlphaComponent(0.5).cgColor)
                        ctx.setLineWidth(0.5)
                        ctx.move(to: CGPoint(x: x, y: y))
                        ctx.addLine(to: CGPoint(x: x, y: y + rowH))
                        ctx.strokePath()
                    }
                    let align: NSTextAlignment
                    switch table.aligns.indices.contains(cIdx) ? table.aligns[cIdx] : .none {
                    case .center: align = .center
                    case .right: align = .right
                    default: align = .left
                    }
                    let ps = NSMutableParagraphStyle()
                    ps.alignment = align
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: theme.textPrimary,
                        .paragraphStyle: ps
                    ]
                    let cellRect = CGRect(x: x + padX, y: y + padY, width: max(10, colW - padX * 2), height: rowH - padY * 2)
                    if let query = findQuery, !query.isEmpty {
                        let cellAttr = NSMutableAttributedString(string: cell, attributes: attrs)
                        highlightQuery(query, in: cellAttr, theme: theme, active: activeFindInBlock)
                        cellAttr.draw(in: cellRect)
                    } else {
                        (cell as NSString).draw(in: cellRect, withAttributes: attrs)
                    }
                    x += colW
                }
                y += rowH
            }
            ctx.restoreGState()

            ctx.addPath(outerPath)
            ctx.setStrokeColor(theme.ruleColor.cgColor)
            ctx.setLineWidth(1.0)
            ctx.strokePath()

            // Subtle scroll indicator if table overflows horizontally
            if contentW > rect.width + 2 {
                let thumbRatio = rect.width / contentW
                let trackW = rect.width - 24
                let thumbW = max(24, trackW * thumbRatio)
                let maxOffset = max(1, contentW - rect.width)
                let thumbX = rect.minX + 12 + (tableScrollOffsetX / maxOffset) * (trackW - thumbW)
                let trackRect = CGRect(x: thumbX, y: rect.maxY - 4.5, width: thumbW, height: 2.5)
                ctx.addPath(CGPath(roundedRect: trackRect, cornerWidth: 1.25, cornerHeight: 1.25, transform: nil))
                ctx.setFillColor(theme.accent.withAlphaComponent(0.55).cgColor)
                ctx.fillPath()
            }

        case .image:
            let radius: CGFloat = 10 * theme.zoom
            if let img = imageCache.image(for: layout.imageURL, relativeTo: docURL, onLoaded: onImageLoaded) {
                let aspect = img.size.width > 0 ? (img.size.height / img.size.width) : 0.6
                let drawW = min(rect.width, img.size.width)
                let drawH = min(rect.height, drawW * aspect)
                let imgRect = CGRect(x: rect.minX, y: rect.minY, width: drawW, height: drawH)
                ctx.saveGState()
                ctx.addPath(CGPath(roundedRect: imgRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.clip()
                img.draw(in: imgRect)
                ctx.restoreGState()
            } else {
                let card = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
                ctx.addPath(card)
                ctx.setFillColor(theme.codeBlockBackground.cgColor)
                ctx.fillPath()
                ctx.addPath(card)
                ctx.setStrokeColor(theme.codeBlockBorder.cgColor)
                ctx.setLineWidth(1.0)
                ctx.strokePath()

                let caption = layout.imageAlt.isEmpty ? layout.imageURL : layout.imageAlt
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 13 * theme.zoom, weight: .medium),
                    .foregroundColor: theme.textSecondary
                ]
                let label = "Image: \(caption)" as NSString
                label.draw(at: NSPoint(x: rect.minX + 16, y: rect.midY - 8), withAttributes: attrs)
            }

        default:
            if layout.kind == .heading && layout.level == 1 {
                let lineY = rect.maxY - 2
                ctx.setStrokeColor(theme.ruleColor.withAlphaComponent(0.7).cgColor)
                ctx.setLineWidth(1.0)
                ctx.move(to: CGPoint(x: rect.minX, y: lineY))
                ctx.addLine(to: CGPoint(x: rect.maxX, y: lineY))
                ctx.strokePath()
            }
            if let frame = layout.textFrame {
                let innerRect = CGRect(
                    x: rect.minX + layout.textInsets.left,
                    y: rect.minY + layout.textInsets.top,
                    width: rect.width - layout.textInsets.left - layout.textInsets.right,
                    height: rect.height - layout.textInsets.top - layout.textInsets.bottom
                )
                drawCoreTextFrame(frame, in: innerRect, ctx: ctx)
            }
        }
    }

    private static func drawCoreTextFrame(_ frame: CTFrame, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1.0, y: -1.0)

        // CoreText ignores NSAttributedString.Key.backgroundColor, so paint
        // inline code & Find highlight rectangles explicitly behind the glyphs.
        let lines = CTFrameGetLines(frame) as NSArray
        let lineCount = lines.count
        if lineCount > 0 {
            var origins = [CGPoint](repeating: .zero, count: lineCount)
            CTFrameGetLineOrigins(frame, CFRangeMake(0, lineCount), &origins)
            let bgKey = NSAttributedString.Key.backgroundColor as CFString
            for i in 0..<lineCount {
                let ctLine = lines[i] as! CTLine
                let origin = origins[i]
                let runs = CTLineGetGlyphRuns(ctLine) as NSArray
                for runObj in runs {
                    let run = runObj as! CTRun
                    let attrs = CTRunGetAttributes(run) as NSDictionary
                    guard let bgColor = attrs[bgKey] as? NSColor else { continue }
                    let range = CTRunGetStringRange(run)
                    let startX = CTLineGetOffsetForStringIndex(ctLine, range.location, nil)
                    let endX = CTLineGetOffsetForStringIndex(ctLine, range.location + range.length, nil)
                    var ascent: CGFloat = 0
                    var descent: CGFloat = 0
                    CTRunGetTypographicBounds(run, CFRangeMake(0, 0), &ascent, &descent, nil)
                    let hlRect = CGRect(
                        x: origin.x + startX - 1.5,
                        y: origin.y - descent - 1.5,
                        width: max(2, endX - startX + 3),
                        height: ascent + descent + 3
                    )
                    let path = CGPath(roundedRect: hlRect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
                    ctx.addPath(path)
                    ctx.setFillColor(bgColor.cgColor)
                    ctx.fillPath()
                }
            }
        }

        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }
}
