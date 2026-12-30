import Foundation
import Darwin

struct SearchMatch: Hashable {
    let byte: UInt32
    let length: UInt32
}

struct FileSearchMatch: Hashable {
    let byte: UInt32
    let length: UInt32
    let lineNumber: Int
    let snippet: String
}

/// Fast line-by-line byte search over `MappedDocument` using C `memchr` and
/// ASCII case folding — never allocates a full lowercased copy of a 100 MB file.
enum DocumentSearch {

    static func find(
        in document: MappedDocument,
        query: String,
        caseInsensitive: Bool = true,
        limit: Int = 10_000
    ) -> (hits: [SearchMatch], truncated: Bool) {
        guard !query.isEmpty else { return ([], false) }
        let needleBytes = Array(query.utf8)
        let needleLower = caseInsensitive ? needleBytes.map(asciiLower) : needleBytes
        let nLen = needleLower.count
        guard nLen > 0 else { return ([], false) }

        return document.withBytes { buf in
            guard let base = buf.baseAddress, buf.count >= nLen else {
                return ([], false)
            }
            var hits: [SearchMatch] = []
            var truncated = false
            let total = buf.count
            var lineStart = 0

            outer: while lineStart < total {
                let lineEnd: Int
                if let nl = Darwin.memchr(base.advanced(by: lineStart), 0x0A, total - lineStart) {
                    lineEnd = base.distance(to: nl.assumingMemoryBound(to: UInt8.self))
                } else {
                    lineEnd = total
                }

                let lineLen = lineEnd - lineStart
                if lineLen >= nLen {
                    var i = lineStart
                    let lastStart = lineEnd - nLen
                    let firstNeedle = needleLower[0]

                    while i <= lastStart {
                        let b = caseInsensitive ? asciiLower(base[i]) : base[i]
                        if b == firstNeedle {
                            var matched = true
                            var k = 1
                            while k < nLen {
                                let cb = caseInsensitive ? asciiLower(base[i + k]) : base[i + k]
                                if cb != needleLower[k] {
                                    matched = false
                                    break
                                }
                                k += 1
                            }
                            if matched {
                                if hits.count >= limit {
                                    truncated = true
                                    break outer
                                }
                                hits.append(SearchMatch(byte: UInt32(clamping: i), length: UInt32(clamping: nLen)))
                                i += nLen
                                continue
                            }
                        }
                        i += 1
                    }
                }

                lineStart = lineEnd + 1
            }

            return (hits, truncated)
        }
    }

    static func snippet(in document: MappedDocument, atByte byte: Int) -> (line: Int, text: String) {
        document.withBytes { buf in
            guard let base = buf.baseAddress, buf.count > 0 else {
                return (1, "")
            }
            let pos = max(0, min(byte, buf.count))

            // Find start of line and count preceding newlines
            var lineStart = 0
            var lineNo = 1
            var scan = 0
            while scan < pos {
                if let nl = Darwin.memchr(base.advanced(by: scan), 0x0A, pos - scan) {
                    let nlIdx = base.distance(to: nl.assumingMemoryBound(to: UInt8.self))
                    lineNo += 1
                    lineStart = nlIdx + 1
                    scan = nlIdx + 1
                } else {
                    break
                }
            }

            let lineEnd: Int
            if let nl = Darwin.memchr(base.advanced(by: lineStart), 0x0A, buf.count - lineStart) {
                lineEnd = base.distance(to: nl.assumingMemoryBound(to: UInt8.self))
            } else {
                lineEnd = buf.count
            }

            var lo = max(lineStart, pos - 40)
            var hi = min(lineEnd, pos + 96)
            while lo > lineStart && (base[lo] & 0xC0) == 0x80 { lo -= 1 }
            while hi < lineEnd && (base[hi] & 0xC0) == 0x80 { hi += 1 }

            let slice = String(decoding: UnsafeBufferPointer(start: base.advanced(by: lo), count: max(0, hi - lo)), as: UTF8.self)
            var cleaned = slice
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
            if lo > lineStart { cleaned = "…" + cleaned }
            if hi < lineEnd { cleaned += "…" }
            return (lineNo, cleaned)
        }
    }

    static func searchFile(url: URL, query: String, limit: Int = 25) -> [FileSearchMatch] {
        guard let doc = try? MappedDocument(url: url) else { return [] }
        let (hits, _) = find(in: doc, query: query, caseInsensitive: true, limit: limit)
        return hits.map { hit in
            let s = snippet(in: doc, atByte: Int(hit.byte))
            return FileSearchMatch(
                byte: hit.byte,
                length: hit.length,
                lineNumber: s.line,
                snippet: s.text
            )
        }
    }

    @inline(__always)
    private static func asciiLower(_ b: UInt8) -> UInt8 {
        (b >= 0x41 && b <= 0x5A) ? (b &+ 0x20) : b
    }
}
