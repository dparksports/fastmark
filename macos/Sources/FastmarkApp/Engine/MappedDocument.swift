import Foundation
import Darwin

enum MappedDocumentError: LocalizedError {
    case openFailed(String, Int32)
    case statFailed(String, Int32)
    case mapFailed(String, Int32)
    case readFailed(String)

    var errorDescription: String? {
        switch self {
        case .openFailed(let path, let err):
            return "Could not open \(path): \(String(cString: strerror(err)))"
        case .statFailed(let path, let err):
            return "Could not inspect \(path): \(String(cString: strerror(err)))"
        case .mapFailed(let path, let err):
            return "Could not map \(path): \(String(cString: strerror(err)))"
        case .readFailed(let path):
            return "Could not read \(path)"
        }
    }
}

/// Zero-copy read-only document backing store.
///
/// - UTF-8 files >= 64 KB are mapped directly via POSIX `mmap(PROT_READ, MAP_PRIVATE)`
///   so the macOS unified buffer cache owns the memory and can evict pages under pressure.
/// - Legacy encodings (UTF-16LE/BE with BOM, Windows-1252 fallback) are transcoded once
///   to UTF-8 so the streaming parser and search engine run on a single fast byte path.
final class MappedDocument: @unchecked Sendable {
    private static let smallFileThreshold = 64 * 1024

    let url: URL
    let encoding: String

    private var mappedPtr: UnsafeMutableRawPointer?
    private var mappedLength: Int = 0
    private var ownedData: Data?
    private let contentOffset: Int
    private let contentLength: Int

    var byteCount: Int { contentLength }

    init(url: URL) throws {
        self.url = url
        let path = url.path

        let fd = Darwin.open(path, O_RDONLY)
        guard fd >= 0 else {
            throw MappedDocumentError.openFailed(path, errno)
        }
        defer { Darwin.close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0 else {
            throw MappedDocumentError.statFailed(path, errno)
        }
        let fileLen = Int(st.st_size)

        if fileLen == 0 {
            self.encoding = "UTF-8"
            self.contentOffset = 0
            self.contentLength = 0
            return
        }

        let rawPtr: UnsafePointer<UInt8>
        if fileLen >= Self.smallFileThreshold {
            let ptr = mmap(nil, fileLen, PROT_READ, MAP_PRIVATE, fd, 0)
            guard ptr != MAP_FAILED, let validPtr = ptr else {
                throw MappedDocumentError.mapFailed(path, errno)
            }
            // Hint sequential scan for the initial streaming parse
            madvise(validPtr, fileLen, MADV_SEQUENTIAL)
            self.mappedPtr = validPtr
            self.mappedLength = fileLen
            rawPtr = UnsafePointer(validPtr.assumingMemoryBound(to: UInt8.self))
        } else {
            guard let data = try? Data(contentsOf: url, options: []) else {
                throw MappedDocumentError.readFailed(path)
            }
            self.ownedData = data
            let (enc, skip, transcoded) = Self.detectAndDecode(data: data)
            self.encoding = enc
            if let transcoded {
                self.ownedData = transcoded
                self.contentOffset = 0
                self.contentLength = transcoded.count
            } else {
                self.contentOffset = skip
                self.contentLength = max(0, data.count - skip)
            }
            return
        }

        let rawBuf = UnsafeBufferPointer(start: rawPtr, count: fileLen)
        let (enc, skip, transcoded) = Self.detectAndDecode(buffer: rawBuf)
        self.encoding = enc

        if let transcoded {
            // Release mapping immediately since we transcoded legacy encoding once.
            if let p = self.mappedPtr {
                munmap(p, self.mappedLength)
                self.mappedPtr = nil
                self.mappedLength = 0
            }
            self.ownedData = transcoded
            self.contentOffset = 0
            self.contentLength = transcoded.count
        } else {
            self.contentOffset = skip
            self.contentLength = max(0, fileLen - skip)
        }
    }

    deinit {
        if let ptr = mappedPtr, mappedLength > 0 {
            munmap(ptr, mappedLength)
        }
    }

    /// Calls `body` with a read-only pointer over the normalized UTF-8 bytes (BOM excluded).
    @inline(__always)
    func withBytes<R>(_ body: (UnsafeBufferPointer<UInt8>) throws -> R) rethrows -> R {
        if let ptr = mappedPtr {
            let start = ptr.assumingMemoryBound(to: UInt8.self).advanced(by: contentOffset)
            return try body(UnsafeBufferPointer(start: start, count: contentLength))
        }
        if let data = ownedData {
            return try data.withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                    return try body(UnsafeBufferPointer(start: nil, count: 0))
                }
                return try body(UnsafeBufferPointer(start: base.advanced(by: contentOffset), count: contentLength))
            }
        }
        return try body(UnsafeBufferPointer(start: nil, count: 0))
    }

    /// Slices a UTF-8 range straight out of the mapping/buffer without copying the whole file.
    @inline(__always)
    func sliceString(start: Int, end: Int) -> String {
        withBytes { buf in
            let lo = max(0, min(start, buf.count))
            let hi = max(lo, min(end, buf.count))
            guard lo < hi, let base = buf.baseAddress else { return "" }
            return String(decoding: UnsafeBufferPointer(start: base.advanced(by: lo), count: hi - lo), as: UTF8.self)
        }
    }

    // MARK: Encoding Detection

    private static func detectAndDecode(data: Data) -> (encoding: String, skip: Int, transcoded: Data?) {
        data.withUnsafeBytes { raw in
            let buf = raw.bindMemory(to: UInt8.self)
            return detectAndDecode(buffer: buf)
        }
    }

    private static func detectAndDecode(buffer: UnsafeBufferPointer<UInt8>) -> (encoding: String, skip: Int, transcoded: Data?) {
        let count = buffer.count
        guard count > 0, let base = buffer.baseAddress else {
            return ("UTF-8", 0, nil)
        }

        // UTF-8 BOM
        if count >= 3, base[0] == 0xEF, base[1] == 0xBB, base[2] == 0xBF {
            return ("UTF-8", 3, nil)
        }

        // UTF-16LE BOM
        if count >= 2, base[0] == 0xFF, base[1] == 0xFE {
            let data = Data(bytes: base.advanced(by: 2), count: count - 2)
            let str = String(data: data, encoding: .utf16LittleEndian) ?? ""
            return ("UTF-16LE", 0, Data(str.utf8))
        }

        // UTF-16BE BOM
        if count >= 2, base[0] == 0xFE, base[1] == 0xFF {
            let data = Data(bytes: base.advanced(by: 2), count: count - 2)
            let str = String(data: data, encoding: .utf16BigEndian) ?? ""
            return ("UTF-16BE", 0, Data(str.utf8))
        }

        // Fast ASCII / UTF-8 validation.
        if isValidUTF8(buffer) {
            return ("UTF-8", 0, nil)
        }

        // Fallback: Windows-1252 (legacy ANSI files).
        let data = Data(bytes: base, count: count)
        let str = String(data: data, encoding: .windowsCP1252) ?? String(decoding: buffer, as: UTF8.self)
        return ("Windows-1252", 0, Data(str.utf8))
    }

    /// Fast single-pass UTF-8 validator with ASCII fast-path.
    private static func isValidUTF8(_ buffer: UnsafeBufferPointer<UInt8>) -> Bool {
        guard let base = buffer.baseAddress else { return true }
        let n = buffer.count
        var i = 0
        while i < n {
            let b = base[i]
            if b < 0x80 {
                i += 1
                continue
            }
            if (b & 0xE0) == 0xC0 {
                guard i + 1 < n, (base[i + 1] & 0xC0) == 0x80, b >= 0xC2 else { return false }
                i += 2
            } else if (b & 0xF0) == 0xE0 {
                guard i + 2 < n, (base[i + 1] & 0xC0) == 0x80, (base[i + 2] & 0xC0) == 0x80 else { return false }
                i += 3
            } else if (b & 0xF8) == 0xF0 {
                guard i + 3 < n,
                      (base[i + 1] & 0xC0) == 0x80,
                      (base[i + 2] & 0xC0) == 0x80,
                      (base[i + 3] & 0xC0) == 0x80,
                      b <= 0xF4 else { return false }
                i += 4
            } else {
                return false
            }
        }
        return true
    }
}
