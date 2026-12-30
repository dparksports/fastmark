import Foundation
import Darwin

enum BlockKind: UInt8 {
    case heading   = 0
    case paragraph = 1
    case quote     = 2
    case listItem  = 3
    case code      = 4
    case html      = 5
    case table     = 6
    case image     = 7
    case rule      = 8
}

struct InlineStyle: OptionSet, Hashable {
    let rawValue: UInt8
    static let bold   = InlineStyle(rawValue: 1 << 0)
    static let italic = InlineStyle(rawValue: 1 << 1)
    static let mono   = InlineStyle(rawValue: 1 << 2)
    static let link   = InlineStyle(rawValue: 1 << 3)
    static let dim    = InlineStyle(rawValue: 1 << 4)
    static let strike = InlineStyle(rawValue: 1 << 5)
}

enum TableAlign: UInt8 {
    case none   = 0
    case left   = 1
    case center = 2
    case right  = 3
}

/// Compact per-block index entry pointing straight into the `MappedDocument` byte range.
/// Zero-copy: parsing a 100 MB Markdown file never duplicates the document text.
struct BlockMeta {
    let kind: BlockKind
    let level: UInt8      // Heading level (1...6)
    let depth: UInt8      // Quote / List nesting depth
    let byteStart: UInt32 // Start offset in MappedDocument (inclusive)
    let byteEnd: UInt32   // End offset in MappedDocument (exclusive)
    let lineCount: UInt32
    let textLen: UInt32
}

struct ParsedTocItem: Identifiable, Hashable {
    let id: Int
    let level: Int
    let blockIndex: Int
    let byteOffset: Int
    let title: String
}

struct ParsedMarkdownTable {
    let rows: [[String]]
    let aligns: [TableAlign]
}

struct ParsedImage {
    let url: String
    let alt: String
}

struct ParsedListItem {
    let marker: String
    let lines: [[(String, InlineStyle)]]
}

struct ParsedCodeBlock {
    let language: String
    let lines: [[(String, InlineStyle)]]
}

/// Streaming, single-pass, zero-copy Markdown parser written in pure Swift.
///
/// The index pass scans the `mmap` buffer using C `memchr` to locate block
/// boundaries and build flat `[BlockMeta]` + `[ParsedTocItem]` arrays.
/// Individual blocks are parsed into styled inline runs on demand ONLY when
/// they intersect the visible viewport.
enum MarkdownEngine {

    // MARK: Fast Pass-1 Indexer (Zero-Copy)
    static func parseIndex(document: MappedDocument) -> (metas: [BlockMeta], toc: [ParsedTocItem]) {
        document.withBytes { buf in
            guard let base = buf.baseAddress, buf.count > 0 else {
                return ([], [])
            }
            let n = buf.count
            var metas: [BlockMeta] = []
            var toc: [ParsedTocItem] = []
            metas.reserveCapacity(max(64, n / 120))

            var pos = 0
            while pos < n {
                let lineStart = pos
                let lineEnd = findNewline(base: base, from: pos, count: n)
                let nextPos = min(n, lineEnd + 1)

                let trimmed = trimRange(base: base, start: lineStart, end: lineEnd)
                if trimmed.start == trimmed.end {
                    pos = nextPos
                    continue
                }

                // 1. Fenced code block (``` or ~~~)
                if let (fenceChar, fenceLen) = detectFence(base: base, start: trimmed.start, end: trimmed.end) {
                    var scan = nextPos
                    var codeLines: UInt32 = 0
                    var closedEnd = n
                    while scan < n {
                        let ls = scan
                        let le = findNewline(base: base, from: scan, count: n)
                        let tr = trimRange(base: base, start: ls, end: le)
                        if isClosingFence(base: base, start: tr.start, end: tr.end, char: fenceChar, minLen: fenceLen) {
                            closedEnd = min(n, le + 1)
                            break
                        }
                        codeLines += 1
                        scan = min(n, le + 1)
                    }
                    let blockEnd = closedEnd
                    metas.append(BlockMeta(
                        kind: .code,
                        level: 0,
                        depth: 0,
                        byteStart: UInt32(clamping: lineStart),
                        byteEnd: UInt32(clamping: blockEnd),
                        lineCount: max(1, codeLines),
                        textLen: UInt32(clamping: blockEnd - lineStart)
                    ))
                    pos = blockEnd
                    continue
                }

                // 2. ATX Heading (# ... ######)
                if let (level, textStart, textEnd) = parseATXHeading(base: base, start: trimmed.start, end: trimmed.end) {
                    let blockIndex = metas.count
                    metas.append(BlockMeta(
                        kind: .heading,
                        level: UInt8(level),
                        depth: 0,
                        byteStart: UInt32(clamping: lineStart),
                        byteEnd: UInt32(clamping: lineEnd),
                        lineCount: 1,
                        textLen: UInt32(clamping: max(0, textEnd - textStart))
                    ))
                    let rawTitle = stringFrom(base: base, start: textStart, end: textEnd)
                    let plainTitle = stripInlineMarkup(rawTitle)
                    toc.append(ParsedTocItem(
                        id: toc.count,
                        level: level,
                        blockIndex: blockIndex,
                        byteOffset: lineStart,
                        title: plainTitle.isEmpty ? rawTitle : plainTitle
                    ))
                    pos = nextPos
                    continue
                }

                // 3. Horizontal Rule (---, ***, ___)
                if isHorizontalRule(base: base, start: trimmed.start, end: trimmed.end) {
                    metas.append(BlockMeta(
                        kind: .rule,
                        level: 0,
                        depth: 0,
                        byteStart: UInt32(clamping: lineStart),
                        byteEnd: UInt32(clamping: lineEnd),
                        lineCount: 1,
                        textLen: 0
                    ))
                    pos = nextPos
                    continue
                }

                // 4. Standalone block image (![alt](url))
                if isBlockImage(base: base, start: trimmed.start, end: trimmed.end) {
                    metas.append(BlockMeta(
                        kind: .image,
                        level: 0,
                        depth: 0,
                        byteStart: UInt32(clamping: lineStart),
                        byteEnd: UInt32(clamping: lineEnd),
                        lineCount: 3,
                        textLen: 64
                    ))
                    pos = nextPos
                    continue
                }

                // 5. Blockquote (>)
                if base[trimmed.start] == 0x3E /* > */ {
                    let depth = quoteDepth(base: base, start: trimmed.start, end: trimmed.end)
                    var scan = nextPos
                    var lines: UInt32 = 1
                    var blockEnd = lineEnd
                    while scan < n {
                        let ls = scan
                        let le = findNewline(base: base, from: scan, count: n)
                        let tr = trimRange(base: base, start: ls, end: le)
                        if tr.start < tr.end && base[tr.start] == 0x3E {
                            lines += 1
                            blockEnd = le
                            scan = min(n, le + 1)
                        } else {
                            break
                        }
                    }
                    metas.append(BlockMeta(
                        kind: .quote,
                        level: 0,
                        depth: UInt8(min(depth, 8)),
                        byteStart: UInt32(clamping: lineStart),
                        byteEnd: UInt32(clamping: blockEnd),
                        lineCount: lines,
                        textLen: UInt32(clamping: max(0, blockEnd - lineStart))
                    ))
                    pos = min(n, blockEnd + 1)
                    continue
                }

                // 6. List item (-, *, +, 1., task list)
                if let listInfo = detectListItem(base: base, start: lineStart, end: lineEnd) {
                    var scan = nextPos
                    var lines: UInt32 = 1
                    var blockEnd = lineEnd
                    // Gather lazy continuation lines indented at least 2 spaces beyond marker
                    while scan < n {
                        let ls = scan
                        let le = findNewline(base: base, from: scan, count: n)
                        let tr = trimRange(base: base, start: ls, end: le)
                        if tr.start == tr.end { break }
                        if detectListItem(base: base, start: ls, end: le) != nil { break }
                        if parseATXHeading(base: base, start: tr.start, end: tr.end) != nil { break }
                        if detectFence(base: base, start: tr.start, end: tr.end) != nil { break }
                        if isHorizontalRule(base: base, start: tr.start, end: tr.end) { break }
                        if base[tr.start] == 0x3E { break }
                        let leadingSpaces = countLeadingIndent(base: base, start: ls, end: le)
                        if leadingSpaces >= (listInfo.depth * 2 + 2) {
                            lines += 1
                            blockEnd = le
                            scan = min(n, le + 1)
                        } else {
                            break
                        }
                    }
                    metas.append(BlockMeta(
                        kind: .listItem,
                        level: 0,
                        depth: UInt8(min(listInfo.depth, 8)),
                        byteStart: UInt32(clamping: lineStart),
                        byteEnd: UInt32(clamping: blockEnd),
                        lineCount: lines,
                        textLen: UInt32(clamping: max(0, blockEnd - listInfo.contentStart))
                    ))
                    pos = min(n, blockEnd + 1)
                    continue
                }

                // 7. GFM Table (header row + delimiter row with | and -)
                if lineContainsByte(base: base, start: trimmed.start, end: trimmed.end, byte: 0x7C /* | */),
                   nextPos < n {
                    let delimStart = nextPos
                    let delimEnd = findNewline(base: base, from: delimStart, count: n)
                    let delimTrim = trimRange(base: base, start: delimStart, end: delimEnd)
                    if isTableDelimiterRow(base: base, start: delimTrim.start, end: delimTrim.end) {
                        var rows: UInt32 = 2
                        var blockEnd = delimEnd
                        var scan = min(n, delimEnd + 1)
                        while scan < n {
                            let rs = scan
                            let re = findNewline(base: base, from: scan, count: n)
                            let rt = trimRange(base: base, start: rs, end: re)
                            if rt.start == rt.end { break }
                            if !lineContainsByte(base: base, start: rt.start, end: rt.end, byte: 0x7C) { break }
                            rows += 1
                            blockEnd = re
                            scan = min(n, re + 1)
                        }
                        metas.append(BlockMeta(
                            kind: .table,
                            level: 0,
                            depth: 0,
                            byteStart: UInt32(clamping: lineStart),
                            byteEnd: UInt32(clamping: blockEnd),
                            lineCount: rows,
                            textLen: UInt32(clamping: max(0, blockEnd - lineStart))
                        ))
                        pos = min(n, blockEnd + 1)
                        continue
                    }
                }

                // 8. HTML block (starts with <tag or <!--)
                if base[trimmed.start] == 0x3C /* < */,
                   trimmed.end - trimmed.start >= 2,
                   isHTMLBlockStart(base: base, start: trimmed.start, end: trimmed.end) {
                    var scan = nextPos
                    var lines: UInt32 = 1
                    var blockEnd = lineEnd
                    while scan < n {
                        let ls = scan
                        let le = findNewline(base: base, from: scan, count: n)
                        let tr = trimRange(base: base, start: ls, end: le)
                        if tr.start == tr.end { break }
                        lines += 1
                        blockEnd = le
                        scan = min(n, le + 1)
                    }
                    metas.append(BlockMeta(
                        kind: .html,
                        level: 0,
                        depth: 0,
                        byteStart: UInt32(clamping: lineStart),
                        byteEnd: UInt32(clamping: blockEnd),
                        lineCount: lines,
                        textLen: UInt32(clamping: max(0, blockEnd - lineStart))
                    ))
                    pos = min(n, blockEnd + 1)
                    continue
                }

                // 9. Paragraph (consecutive non-blank, non-block-start lines)
                var scan = nextPos
                var lines: UInt32 = 1
                var blockEnd = lineEnd
                while scan < n {
                    let ls = scan
                    let le = findNewline(base: base, from: scan, count: n)
                    let tr = trimRange(base: base, start: ls, end: le)
                    if tr.start == tr.end { break }
                    if detectFence(base: base, start: tr.start, end: tr.end) != nil { break }
                    if parseATXHeading(base: base, start: tr.start, end: tr.end) != nil { break }
                    if isHorizontalRule(base: base, start: tr.start, end: tr.end) { break }
                    if isBlockImage(base: base, start: tr.start, end: tr.end) { break }
                    if base[tr.start] == 0x3E { break }
                    if detectListItem(base: base, start: ls, end: le) != nil { break }
                    lines += 1
                    blockEnd = le
                    scan = min(n, le + 1)
                }
                metas.append(BlockMeta(
                    kind: .paragraph,
                    level: 0,
                    depth: 0,
                    byteStart: UInt32(clamping: lineStart),
                    byteEnd: UInt32(clamping: blockEnd),
                    lineCount: lines,
                    textLen: UInt32(clamping: max(0, blockEnd - lineStart))
                ))
                pos = min(n, blockEnd + 1)
            }

            return (metas, toc)
        }
    }

    // MARK: On-Demand Block Parsers (Called Only for Visible Viewport Blocks)

    static func parseProseLines(document: MappedDocument, meta: BlockMeta) -> [[(String, InlineStyle)]] {
        let raw = document.sliceString(start: Int(meta.byteStart), end: Int(meta.byteEnd))
        switch meta.kind {
        case .heading:
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            // Strip optional closing # sequence
            while line.hasSuffix("#") { line.removeLast() }
            line = line.trimmingCharacters(in: .whitespaces)
            return [parseInline(line)]

        case .quote:
            let lines = raw.split(separator: "\n", omittingEmptySubsequences: false).map { sub -> [(String, InlineStyle)] in
                var s = String(sub).trimmingCharacters(in: .whitespaces)
                while s.hasPrefix(">") {
                    s.removeFirst()
                    if s.hasPrefix(" ") { s.removeFirst() }
                }
                return parseInline(s)
            }
            return lines.isEmpty ? [[]] : lines

        case .html:
            let lines = raw.split(separator: "\n", omittingEmptySubsequences: false).map { sub -> [(String, InlineStyle)] in
                [(String(sub), .mono)]
            }
            return lines.isEmpty ? [[]] : lines

        default: // Paragraph
            let joined = raw
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .joined(separator: " ")
            return [parseInline(joined)]
        }
    }

    static func parseListItem(document: MappedDocument, meta: BlockMeta) -> ParsedListItem {
        let raw = document.sliceString(start: Int(meta.byteStart), end: Int(meta.byteEnd))
        let split = raw.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = split.first else {
            return ParsedListItem(marker: "•", lines: [[]])
        }

        let trimmed = String(first).trimmingCharacters(in: .whitespaces)
        var marker = "•"
        var rest = trimmed

        if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") || trimmed.hasPrefix("+ [ ] ") {
            marker = "☐"
            rest = String(trimmed.dropFirst(6))
        } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ")
                    || trimmed.hasPrefix("* [x] ") || trimmed.hasPrefix("* [X] ")
                    || trimmed.hasPrefix("+ [x] ") || trimmed.hasPrefix("+ [X] ") {
            marker = "☑"
            rest = String(trimmed.dropFirst(6))
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            marker = "•"
            rest = String(trimmed.dropFirst(2))
        } else if let dot = trimmed.firstIndex(of: "."), dot > trimmed.startIndex {
            let prefix = trimmed[..<dot]
            if prefix.allSatisfy({ $0.isASCII && $0.isNumber }) {
                marker = "\(prefix)."
                let afterDot = trimmed.index(after: dot)
                rest = String(trimmed[afterDot...]).trimmingCharacters(in: .whitespaces)
            }
        }

        var combined = rest
        if split.count > 1 {
            let cont = split.dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            if !cont.isEmpty { combined += " " + cont }
        }
        return ParsedListItem(marker: marker, lines: [parseInline(combined)])
    }

    static func parseCodeBlock(document: MappedDocument, meta: BlockMeta) -> ParsedCodeBlock {
        let raw = document.sliceString(start: Int(meta.byteStart), end: Int(meta.byteEnd))
        let rawLines = raw.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = rawLines.first else {
            return ParsedCodeBlock(language: "", lines: [[]])
        }
        let header = String(first).trimmingCharacters(in: .whitespaces)
        let fenceChar: Character = header.hasPrefix("~") ? "~" : "`"
        var lang = header
        while lang.first == fenceChar { lang.removeFirst() }
        lang = lang.trimmingCharacters(in: .whitespaces)
        if let space = lang.firstIndex(of: " ") {
            lang = String(lang[..<space])
        }

        var bodySlice = rawLines.dropFirst()
        if let last = bodySlice.last {
            let lt = String(last).trimmingCharacters(in: .whitespaces)
            if !lt.isEmpty && lt.allSatisfy({ $0 == fenceChar }) && lt.count >= 3 {
                bodySlice = bodySlice.dropLast()
            }
        }

        let lines = bodySlice.map { sub -> [(String, InlineStyle)] in
            [(String(sub).replacingOccurrences(of: "\r", with: ""), .mono)]
        }
        return ParsedCodeBlock(language: lang, lines: lines.isEmpty ? [[("", .mono)]] : lines)
    }

    static func parseTable(document: MappedDocument, meta: BlockMeta) -> ParsedMarkdownTable {
        let raw = document.sliceString(start: Int(meta.byteStart), end: Int(meta.byteEnd))
        let rawLines = raw.split(separator: "\n", omittingEmptySubsequences: true)
        guard rawLines.count >= 2 else {
            return ParsedMarkdownTable(rows: [], aligns: [])
        }

        func splitCells(_ line: Substring) -> [String] {
            var s = String(line).trimmingCharacters(in: .whitespaces)
            if s.hasPrefix("|") { s.removeFirst() }
            if s.hasSuffix("|") { s.removeLast() }
            return s.split(separator: "|", omittingEmptySubsequences: false).map {
                stripInlineMarkup(String($0).trimmingCharacters(in: .whitespaces))
            }
        }

        let header = splitCells(rawLines[0])
        let delim = splitCells(rawLines[1])
        let aligns: [TableAlign] = delim.map { cell in
            let left = cell.hasPrefix(":")
            let right = cell.hasSuffix(":")
            if left && right { return .center }
            if right { return .right }
            if left { return .left }
            return .none
        }

        var rows: [[String]] = [header]
        for line in rawLines.dropFirst(2) {
            rows.append(splitCells(line))
        }
        return ParsedMarkdownTable(rows: rows, aligns: aligns)
    }

    static func parseImage(document: MappedDocument, meta: BlockMeta) -> ParsedImage {
        let raw = document.sliceString(start: Int(meta.byteStart), end: Int(meta.byteEnd)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.hasPrefix("![") else { return ParsedImage(url: "", alt: raw) }
        guard let closeBracket = raw.firstIndex(of: "]"),
              let openParen = raw[closeBracket...].firstIndex(of: "("),
              let closeParen = raw[openParen...].lastIndex(of: ")") else {
            return ParsedImage(url: "", alt: raw)
        }
        let altStart = raw.index(raw.startIndex, offsetBy: 2)
        let alt = String(raw[altStart..<closeBracket])
        let urlStart = raw.index(after: openParen)
        var url = String(raw[urlStart..<closeParen]).trimmingCharacters(in: .whitespaces)
        if let space = url.firstIndex(of: " ") {
            url = String(url[..<space])
        }
        return ParsedImage(url: url, alt: alt)
    }

    // MARK: Lightweight Inline Span Scanner

    static func parseInline(_ input: String) -> [(String, InlineStyle)] {
        var result: [(String, InlineStyle)] = []
        let chars = Array(input)
        let n = chars.count
        var i = 0
        var buffer = ""

        func flush(_ style: InlineStyle = []) {
            if !buffer.isEmpty {
                result.append((buffer, style))
                buffer = ""
            }
        }

        while i < n {
            let c = chars[i]

            // Escape sequence
            if c == "\\" && i + 1 < n {
                buffer.append(chars[i + 1])
                i += 2
                continue
            }

            // Inline code `...`
            if c == "`" {
                var tickEnd = i
                while tickEnd < n && chars[tickEnd] == "`" { tickEnd += 1 }
                let tickCount = tickEnd - i
                if let closeIdx = findClosingTicks(chars: chars, from: tickEnd, count: tickCount) {
                    flush()
                    let codeText = String(chars[tickEnd..<closeIdx])
                    result.append((codeText, .mono))
                    i = closeIdx + tickCount
                    continue
                }
            }

            // Link [text](url)
            if c == "[" {
                if let closeBracket = chars[i..<n].firstIndex(of: "]"),
                   closeBracket + 1 < n,
                   chars[closeBracket + 1] == "(",
                   let closeParen = chars[(closeBracket + 2)..<n].firstIndex(of: ")") {
                    flush()
                    let label = String(chars[(i + 1)..<closeBracket])
                    result.append((label, .link))
                    i = closeParen + 1
                    continue
                }
            }

            // Strikethrough ~~...~~
            if c == "~" && i + 1 < n && chars[i + 1] == "~" {
                if let close = findPair(chars: chars, from: i + 2, char: "~") {
                    flush()
                    let inner = String(chars[(i + 2)..<close])
                    result.append((inner, .strike))
                    i = close + 2
                    continue
                }
            }

            // Bold **...** or __...__
            if (c == "*" || c == "_") && i + 1 < n && chars[i + 1] == c {
                if let close = findPair(chars: chars, from: i + 2, char: c) {
                    flush()
                    let inner = String(chars[(i + 2)..<close])
                    let nested = parseInline(inner).map { ($0.0, $0.1.union(.bold)) }
                    result.append(contentsOf: nested)
                    i = close + 2
                    continue
                }
            }

            // Italic *...* or _..._
            if c == "*" || c == "_" {
                if let close = chars[(i + 1)..<n].firstIndex(of: c), close > i + 1 {
                    let nextIsSpace = chars[i + 1] == " "
                    let prevIsSpace = chars[close - 1] == " "
                    if !nextIsSpace && !prevIsSpace {
                        flush()
                        let inner = String(chars[(i + 1)..<close])
                        result.append((inner, .italic))
                        i = close + 1
                        continue
                    }
                }
            }

            buffer.append(c)
            i += 1
        }
        flush()
        return result.isEmpty ? [("", [])] : result
    }

    private static func stripInlineMarkup(_ s: String) -> String {
        parseInline(s).map(\.0).joined()
    }

    private static func findClosingTicks(chars: [Character], from: Int, count: Int) -> Int? {
        var i = from
        let n = chars.count
        while i < n {
            if chars[i] == "`" {
                var j = i
                while j < n && chars[j] == "`" { j += 1 }
                if j - i == count { return i }
                i = j
            } else {
                i += 1
            }
        }
        return nil
    }

    private static func findPair(chars: [Character], from: Int, char: Character) -> Int? {
        var i = from
        let n = chars.count
        while i + 1 < n {
            if chars[i] == char && chars[i + 1] == char {
                return i
            }
            i += 1
        }
        return nil
    }

    // MARK: Byte-Level Helpers (Zero Allocation)

    @inline(__always)
    private static func findNewline(base: UnsafePointer<UInt8>, from: Int, count: Int) -> Int {
        guard from < count else { return count }
        if let found = Darwin.memchr(base.advanced(by: from), 0x0A, count - from) {
            return base.distance(to: found.assumingMemoryBound(to: UInt8.self))
        }
        return count
    }

    @inline(__always)
    private static func trimRange(base: UnsafePointer<UInt8>, start: Int, end: Int) -> (start: Int, end: Int) {
        var s = start
        var e = end
        while s < e && (base[s] == 0x20 || base[s] == 0x09 || base[s] == 0x0D) { s += 1 }
        while e > s && (base[e - 1] == 0x20 || base[e - 1] == 0x09 || base[e - 1] == 0x0D) { e -= 1 }
        return (s, e)
    }

    @inline(__always)
    private static func countLeadingIndent(base: UnsafePointer<UInt8>, start: Int, end: Int) -> Int {
        var count = 0
        var i = start
        while i < end {
            if base[i] == 0x20 { count += 1; i += 1 }
            else if base[i] == 0x09 { count += 2; i += 1 }
            else { break }
        }
        return count
    }

    @inline(__always)
    private static func lineContainsByte(base: UnsafePointer<UInt8>, start: Int, end: Int, byte: UInt8) -> Bool {
        guard start < end else { return false }
        return Darwin.memchr(base.advanced(by: start), Int32(byte), end - start) != nil
    }

    private static func detectFence(base: UnsafePointer<UInt8>, start: Int, end: Int) -> (UInt8, Int)? {
        let len = end - start
        guard len >= 3 else { return nil }
        let c = base[start]
        guard c == 0x60 /* ` */ || c == 0x7E /* ~ */ else { return nil }
        var i = start
        while i < end && base[i] == c { i += 1 }
        let count = i - start
        return count >= 3 ? (c, count) : nil
    }

    private static func isClosingFence(base: UnsafePointer<UInt8>, start: Int, end: Int, char: UInt8, minLen: Int) -> Bool {
        var i = start
        while i < end && base[i] == char { i += 1 }
        return (i - start) >= minLen && i == end
    }

    private static func parseATXHeading(base: UnsafePointer<UInt8>, start: Int, end: Int) -> (level: Int, textStart: Int, textEnd: Int)? {
        guard start < end, base[start] == 0x23 /* # */ else { return nil }
        var i = start
        while i < end && base[i] == 0x23 { i += 1 }
        let level = i - start
        guard level >= 1 && level <= 6 else { return nil }
        guard i == end || base[i] == 0x20 || base[i] == 0x09 else { return nil }
        let trimmed = trimRange(base: base, start: i, end: end)
        var te = trimmed.end
        while te > trimmed.start && base[te - 1] == 0x23 { te -= 1 }
        let final = trimRange(base: base, start: trimmed.start, end: te)
        return (level, final.start, final.end)
    }

    private static func isHorizontalRule(base: UnsafePointer<UInt8>, start: Int, end: Int) -> Bool {
        guard end - start >= 3 else { return false }
        let c = base[start]
        guard c == 0x2D /* - */ || c == 0x2A /* * */ || c == 0x5F /* _ */ else { return false }
        var count = 0
        for i in start..<end {
            let b = base[i]
            if b == c { count += 1 }
            else if b == 0x20 || b == 0x09 { continue }
            else { return false }
        }
        return count >= 3
    }

    private static func isBlockImage(base: UnsafePointer<UInt8>, start: Int, end: Int) -> Bool {
        guard end - start >= 5, base[start] == 0x21 /* ! */, base[start + 1] == 0x5B /* [ */ else {
            return false
        }
        return base[end - 1] == 0x29 /* ) */
            && lineContainsByte(base: base, start: start, end: end, byte: 0x5D)
            && lineContainsByte(base: base, start: start, end: end, byte: 0x28)
    }

    private static func quoteDepth(base: UnsafePointer<UInt8>, start: Int, end: Int) -> Int {
        var depth = 0
        var i = start
        while i < end {
            if base[i] == 0x3E /* > */ { depth += 1; i += 1 }
            else if base[i] == 0x20 || base[i] == 0x09 { i += 1 }
            else { break }
        }
        return max(1, depth)
    }

    private static func detectListItem(base: UnsafePointer<UInt8>, start: Int, end: Int) -> (depth: Int, contentStart: Int)? {
        let indent = countLeadingIndent(base: base, start: start, end: end)
        let tr = trimRange(base: base, start: start, end: end)
        guard tr.end - tr.start >= 2 else { return nil }
        let c = base[tr.start]
        let depth = indent / 2
        if (c == 0x2D || c == 0x2A || c == 0x2B) && base[tr.start + 1] == 0x20 {
            return (depth, tr.start + 2)
        }
        // Ordered list: digits followed by '.' and ' '
        var i = tr.start
        while i < tr.end && base[i] >= 0x30 && base[i] <= 0x39 { i += 1 }
        if i > tr.start && i + 1 < tr.end && base[i] == 0x2E && base[i + 1] == 0x20 {
            return (depth, i + 2)
        }
        return nil
    }

    private static func isTableDelimiterRow(base: UnsafePointer<UInt8>, start: Int, end: Int) -> Bool {
        guard end - start >= 3 else { return false }
        var hasDash = false
        var hasPipe = false
        for i in start..<end {
            let b = base[i]
            if b == 0x2D { hasDash = true }
            else if b == 0x7C { hasPipe = true }
            else if b == 0x3A || b == 0x20 || b == 0x09 { continue }
            else { return false }
        }
        return hasDash && hasPipe
    }

    private static func isHTMLBlockStart(base: UnsafePointer<UInt8>, start: Int, end: Int) -> Bool {
        guard end - start >= 3 else { return false }
        let next = base[start + 1]
        // Comments `<!--`, closing tags `</`, or known block tag starts `<div`, `<p`, `<details`, etc.
        return next == 0x21 || next == 0x2F || (next >= 0x61 && next <= 0x7A) || (next >= 0x41 && next <= 0x5A)
    }

    private static func stringFrom(base: UnsafePointer<UInt8>, start: Int, end: Int) -> String {
        guard start < end else { return "" }
        return String(decoding: UnsafeBufferPointer(start: base.advanced(by: start), count: end - start), as: UTF8.self)
    }
}
