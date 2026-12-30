import Foundation

typealias FastmarkTocItem = ParsedTocItem

struct FastmarkSearchResult: Hashable {
    let byte: UInt32
    let length: UInt32
    let blockIndex: Int
}

/// Pure-Swift, zero-copy Markdown document backed by `MappedDocument` (POSIX `mmap`)
/// and `MarkdownEngine` (streaming flat-block index).
final class FastmarkDocument: @unchecked Sendable {
    let url: URL
    let mapped: MappedDocument
    let metas: [BlockMeta]
    let toc: [FastmarkTocItem]

    var encoding: String { mapped.encoding }
    var byteLength: Int { mapped.byteCount }
    var blockCount: Int { metas.count }

    init(url: URL) throws {
        self.url = url
        let mapped = try MappedDocument(url: url)
        let parsed = MarkdownEngine.parseIndex(document: mapped)
        self.mapped = mapped
        self.metas = parsed.metas
        self.toc = parsed.toc
    }

    func blockAtByte(_ byte: UInt32) -> Int {
        guard !metas.isEmpty else { return 0 }
        var lo = 0
        var hi = metas.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if metas[mid].byteStart <= byte {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return max(0, min(lo - 1, metas.count - 1))
    }

    func search(query: String, caseInsensitive: Bool = true, limit: Int = 10_000) -> ([FastmarkSearchResult], Bool) {
        let (hits, truncated) = DocumentSearch.find(
            in: mapped,
            query: query,
            caseInsensitive: caseInsensitive,
            limit: limit
        )
        let results = hits.map { hit in
            FastmarkSearchResult(
                byte: hit.byte,
                length: hit.length,
                blockIndex: blockAtByte(hit.byte)
            )
        }
        return (results, truncated)
    }

    func snippet(atByte byte: UInt32) -> (line: Int, text: String) {
        DocumentSearch.snippet(in: mapped, atByte: Int(byte))
    }
}
