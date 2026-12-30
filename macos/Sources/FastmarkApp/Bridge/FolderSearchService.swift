import Foundation

struct FolderSearchHit: Identifiable, Hashable {
    let id = UUID()
    let fileURL: URL
    let relativePath: String
    let byte: UInt32
    let length: UInt32
    let lineNumber: Int
    let snippet: String
}

/// Cancellable background search over every Markdown file in a folder,
/// powered by pure-Swift `DocumentSearch` (`mmap` + `memchr`).
final class FolderSearchService {
    private var currentTask: DispatchWorkItem?
    private let queue = DispatchQueue(label: "io.fastmark.folder-search", qos: .userInitiated)

    static let markdownExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mkdn", "mdx", "txt"
    ]

    func cancel() {
        currentTask?.cancel()
        currentTask = nil
    }

    func search(
        folder: URL,
        files: [URL],
        query: String,
        perFileLimit: Int = 25,
        totalLimit: Int = 500,
        completion: @escaping ([FolderSearchHit]) -> Void
    ) {
        cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !files.isEmpty else {
            completion([])
            return
        }

        let basePath = folder.standardizedFileURL.path
        var workItem: DispatchWorkItem?
        workItem = DispatchWorkItem { [weak workItem] in
            var hits: [FolderSearchHit] = []
            hits.reserveCapacity(64)

            for fileURL in files {
                if workItem?.isCancelled == true || hits.count >= totalLimit {
                    break
                }
                let full = fileURL.standardizedFileURL.path
                let rel = full.hasPrefix(basePath + "/")
                    ? String(full.dropFirst(basePath.count + 1))
                    : fileURL.lastPathComponent

                let remaining = min(perFileLimit, totalLimit - hits.count)
                let fileMatches = DocumentSearch.searchFile(url: fileURL, query: trimmed, limit: remaining)
                for m in fileMatches {
                    hits.append(
                        FolderSearchHit(
                            fileURL: fileURL,
                            relativePath: rel,
                            byte: m.byte,
                            length: m.length,
                            lineNumber: m.lineNumber,
                            snippet: m.snippet
                        )
                    )
                }
            }

            if workItem?.isCancelled == true { return }
            DispatchQueue.main.async {
                completion(hits)
            }
        }

        if let workItem {
            currentTask = workItem
            queue.async(execute: workItem)
        }
    }
}
