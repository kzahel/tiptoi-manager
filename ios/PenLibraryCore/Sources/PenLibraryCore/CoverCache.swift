import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

public let coverBuckets: [Int] = [192, 512, 1024]

/// Quantizes requested cover widths so tiles of similar sizes share one RAM entry.
public func coverBucket(pixels: Int) -> Int {
    if pixels <= 192 { return 192 }
    if pixels <= 512 { return 512 }
    return 1024
}

/// Lookup order for `bucket`: exact match first, then larger cached entries (sufficient),
/// then smaller cached entries (usable immediately as a placeholder while upgrading).
public func coverLookupOrder(bucket: Int) -> [(bucket: Int, sufficient: Bool)] {
    [(bucket, true)] +
        coverBuckets.filter { $0 > bucket }.map { ($0, true) } +
        coverBuckets.filter { $0 < bucket }.sorted(by: >).map { ($0, false) }
}

public enum CoverCacheError: Error, Equatable, Sendable {
    case disallowedUrl(String)
    case invalidImageData
}

/// Bounded in-memory (12 MiB) + disk (64 MiB) cover image cache using the allowlisted HTTPS transport.
/// Cache eviction affects cover artwork only, never pen files or audio downloads.
public final class CoverCache: @unchecked Sendable {
    public static let defaultMemoryBudgetBytes = 12 * 1024 * 1024
    public static let defaultDiskBudgetBytes: Int64 = 64 * 1024 * 1024
    public static let maxCoverDownloadBytes = 5_000_000

    public typealias ImageValidator = @Sendable (Data) -> Bool

    private struct MemoryEntry {
        let data: Data
        var lastAccessTick: UInt64
    }

    private struct CacheState {
        var memory: [String: MemoryEntry] = [:]
        var memoryBytes: Int = 0
        var tick: UInt64 = 0
        var failed: Set<String> = []
    }

    public let directory: URL
    public let memoryBudgetBytes: Int
    public let diskBudgetBytes: Int64
    private let transport: any HttpTransport
    private let validator: ImageValidator
    private let state = LockedBox(CacheState())
    private let diskLock = NSLock()

    public init(
        directory: URL,
        transport: any HttpTransport = SecureHttpTransport(),
        memoryBudgetBytes: Int = defaultMemoryBudgetBytes,
        diskBudgetBytes: Int64 = defaultDiskBudgetBytes,
        validator: @escaping ImageValidator = CoverCache.defaultValidateImage
    ) {
        self.directory = directory
        self.transport = transport
        self.memoryBudgetBytes = max(1, memoryBudgetBytes)
        self.diskBudgetBytes = max(1, diskBudgetBytes)
        self.validator = validator
    }

    public var currentMemoryBytes: Int {
        state.withLock { $0.memoryBytes }
    }

    public func fileURL(for url: String) -> URL {
        directory.appendingPathComponent(GmeFormat.sha256Hex(url) + ".img", isDirectory: false)
    }

    public func clearFailures() {
        state.withLock { $0.failed.removeAll() }
    }

    public func clearMemory() {
        state.withLock { s in
            s.memory.removeAll()
            s.memoryBytes = 0
        }
    }

    /// Returns cached image bytes already in RAM without performing disk or network I/O.
    public func cachedInMemory(url: String) -> Data? {
        guard PublisherUrls.image(url) else { return nil }
        return state.withLock { s in
            guard var entry = s.memory[url] else { return nil }
            s.tick &+= 1
            entry.lastAccessTick = s.tick
            s.memory[url] = entry
            return entry.data
        }
    }

    /// Returns validated cover image bytes from RAM, disk cache, or allowlisted HTTPS download.
    /// Returns `nil` for disallowed URLs or previously failed URLs (until `clearFailures()`).
    public func imageData(
        for url: String,
        cancel: any CancellationCheck = NoopCancellationCheck.none
    ) throws -> Data? {
        guard PublisherUrls.image(url) else {
            throw CoverCacheError.disallowedUrl(url)
        }
        if let hit = cachedInMemory(url: url) {
            return hit
        }
        if state.withLock({ $0.failed.contains(url) }) {
            return nil
        }

        let destination = fileURL(for: url)
        if let diskData = readValidDiskFile(at: destination) {
            storeInMemory(url: url, data: diskData)
            return diskData
        }

        do {
            let bytes = try transport.get(
                url: url,
                maxBytes: Self.maxCoverDownloadBytes,
                allowUrl: PublisherUrls.image,
                cancel: cancel
            )
            guard !bytes.isEmpty, validator(bytes) else {
                state.withLock { _ = $0.failed.insert(url) }
                throw CoverCacheError.invalidImageData
            }
            writeDiskAndEvict(destination: destination, data: bytes)
            storeInMemory(url: url, data: bytes)
            return bytes
        } catch let cancelError as TransferCancelledError {
            throw cancelError
        } catch {
            state.withLock { _ = $0.failed.insert(url) }
            throw error
        }
    }

    /// Default platform image validator using `ImageIO` (available on both iOS 17 and macOS 14).
    public static func defaultValidateImage(_ data: Data) -> Bool {
        guard !data.isEmpty else { return false }
        #if canImport(ImageIO)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int
        else {
            return false
        }
        return (1...10_000).contains(width) && (1...10_000).contains(height)
        #else
        return true
        #endif
    }

    // MARK: - Internal helpers

    private func storeInMemory(url: String, data: Data) {
        let cost = data.count
        guard cost <= memoryBudgetBytes else { return }
        state.withLock { s in
            if let existing = s.memory.removeValue(forKey: url) {
                s.memoryBytes -= existing.data.count
            }
            while s.memoryBytes + cost > memoryBudgetBytes,
                  let victim = s.memory.min(by: { $0.value.lastAccessTick < $1.value.lastAccessTick })?.key {
                if let removed = s.memory.removeValue(forKey: victim) {
                    s.memoryBytes -= removed.data.count
                }
            }
            s.tick &+= 1
            s.memory[url] = MemoryEntry(data: data, lastAccessTick: s.tick)
            s.memoryBytes += cost
        }
    }

    private func readValidDiskFile(at url: URL) -> Data? {
        diskLock.lock()
        defer { diskLock.unlock() }
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url)
        else {
            return nil
        }
        guard validator(data) else {
            try? removeRegularFileIfPresent(at: url)
            return nil
        }
        if Int64(data.count) > diskBudgetBytes {
            try? removeRegularFileIfPresent(at: url)
            evictDiskLocked(preserving: nil)
            return data
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        evictDiskLocked(preserving: url)
        return data
    }

    private func writeDiskAndEvict(destination: URL, data: Data) {
        diskLock.lock()
        defer { diskLock.unlock() }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if Int64(data.count) > diskBudgetBytes {
                // Never persist a single image that exceeds the configured disk budget,
                // and evict any oversized or excess files already on disk.
                try? removeRegularFileIfPresent(at: destination)
                evictDiskLocked(preserving: nil)
                return
            }
            let shouldWrite: Bool
            if !FileManager.default.fileExists(atPath: destination.path) {
                shouldWrite = true
            } else if let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path),
                      let existingSize = (attrs[.size] as? NSNumber)?.int64Value,
                      existingSize > diskBudgetBytes {
                shouldWrite = true
            } else {
                shouldWrite = false
            }
            if shouldWrite {
                try atomicWriteFile(data: data, to: destination)
            }
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
            evictDiskLocked(preserving: destination)
        } catch {
            // Disk cache failure is non-fatal; RAM cache still serves the cover.
        }
    }

    private func evictDiskLocked(preserving keep: URL?) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        ) else { return }

        struct DiskEntry {
            let url: URL
            let size: Int64
            let modified: Date
        }

        var entries: [DiskEntry] = []
        for url in urls where url.pathExtension == "img" {
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
                  vals.isRegularFile == true
            else { continue }
            entries.append(DiskEntry(
                url: url,
                size: Int64(vals.fileSize ?? 0),
                modified: vals.contentModificationDate ?? .distantPast
            ))
        }

        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        // First evict any single oversized file already on disk that exceeds diskBudgetBytes.
        var remaining: [DiskEntry] = []
        for entry in entries {
            if entry.size > diskBudgetBytes {
                if (try? removeRegularFileIfPresent(at: entry.url)) != nil {
                    total -= entry.size
                } else {
                    remaining.append(entry)
                }
            } else {
                remaining.append(entry)
            }
        }

        remaining.sort { $0.modified < $1.modified }
        let keepPath = keep?.standardizedFileURL.path
        for old in remaining {
            if total <= diskBudgetBytes { break }
            if let keepPath, old.url.standardizedFileURL.path == keepPath { continue }
            if (try? removeRegularFileIfPresent(at: old.url)) != nil {
                total -= old.size
            }
        }
        if total > diskBudgetBytes, let keep {
            _ = try? removeRegularFileIfPresent(at: keep)
        }
    }
}
