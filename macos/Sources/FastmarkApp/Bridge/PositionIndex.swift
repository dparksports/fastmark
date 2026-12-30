import Foundation

/// Prefix-sum scroll position index supporting O(log N) viewport lookup
/// over hundreds of thousands of variable-height Markdown blocks.
final class PositionIndex {
    private(set) var heights: [CGFloat]
    private(set) var margins: [CGFloat]
    private var measured: [Bool]
    private var prefix: [CGFloat]
    private var cachedTotal: CGFloat = 0
    private var dirty: Bool = true

    init(count: Int) {
        heights = [CGFloat](repeating: 0, count: count)
        margins = [CGFloat](repeating: 0, count: count)
        measured = [Bool](repeating: false, count: count)
        prefix = [CGFloat](repeating: 0, count: count + 1)
    }

    var count: Int { heights.count }

    var totalHeight: CGFloat {
        rebuildIfNeeded()
        return cachedTotal
    }

    func resetMeasured() {
        for i in measured.indices {
            measured[i] = false
        }
        dirty = true
    }

    func fillEstimates(estimator: (Int) -> (height: CGFloat, margin: CGFloat)) {
        for i in heights.indices where !measured[i] {
            let est = estimator(i)
            heights[i] = max(est.height, 1)
            margins[i] = max(est.margin, 0)
        }
        dirty = true
    }

    func setMeasured(_ index: Int, height: CGFloat) {
        guard index >= 0, index < heights.count else { return }
        let clamped = max(height, 1)
        if !measured[index] || abs(heights[index] - clamped) > 0.25 {
            heights[index] = clamped
            measured[index] = true
            dirty = true
        }
    }

    func frame(for index: Int) -> (y: CGFloat, contentHeight: CGFloat, margin: CGFloat) {
        rebuildIfNeeded()
        guard index >= 0, index < heights.count else { return (0, 0, 0) }
        return (prefix[index], heights[index], margins[index])
    }

    func offset(of index: Int) -> CGFloat {
        rebuildIfNeeded()
        guard !heights.isEmpty else { return 0 }
        let clamped = max(0, min(index, heights.count - 1))
        return prefix[clamped]
    }

    /// Binary search for the first block whose visual range intersects `y`.
    func firstBlock(at y: CGFloat) -> Int {
        rebuildIfNeeded()
        guard !heights.isEmpty else { return 0 }
        var lo = 0
        var hi = heights.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if prefix[mid] <= y {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return max(0, min(lo - 1, heights.count - 1))
    }

    func rebuildIfNeeded() {
        guard dirty else { return }
        var acc: CGFloat = 0
        for i in heights.indices {
            prefix[i] = acc
            acc += heights[i] + margins[i]
        }
        prefix[heights.count] = acc
        cachedTotal = acc
        dirty = false
    }
}
