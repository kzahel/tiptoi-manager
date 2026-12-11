import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

public enum CoverOverridesError: Error, Equatable, Sendable, LocalizedError {
    case emptyFilename
    case storageUnavailable
    case unexpectedPath
    case photoTooLarge
    case photoEmpty
    case photoUnreadable
    case photoCouldNotFitBounds
    case saveFailed
    case deleteFailed

    public var errorDescription: String? {
        switch self {
        case .emptyFilename: return "A cover override needs a filename."
        case .storageUnavailable: return "Could not open cover storage."
        case .unexpectedPath: return "Unexpected cover override path."
        case .photoTooLarge: return "That photo is too large."
        case .photoEmpty: return "That photo is empty."
        case .photoUnreadable: return "That photo could not be read."
        case .photoCouldNotFitBounds: return "That photo could not be made small enough."
        case .saveFailed: return "That photo could not be saved."
        case .deleteFailed: return "Could not delete the cover photo."
        }
    }
}

/// Re-encodes one user-chosen photo to a JPEG whose longer side is at most `maxDimension`.
/// Injectable so `CoverOverrides` stays deterministically testable.
public protocol CoverPhotoCodec: Sendable {
    func encode(sourceURL: URL, maxDimension: Int, quality: Int) throws -> Data
}

/// Default Apple `ImageIO` + `CoreGraphics` cover photo codec: honors EXIF orientation,
/// scales to `maxDimension`, flattens transparency onto opaque white, and strips EXIF metadata.
public struct CoreGraphicsCoverPhotoCodec: CoverPhotoCodec, Sendable {
    public init() {}

    public func encode(sourceURL: URL, maxDimension: Int, quality: Int) throws -> Data {
        #if canImport(CoreGraphics) && canImport(ImageIO)
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              (1...20_000).contains(width),
              (1...20_000).contains(height)
        else {
            throw CoverOverridesError.photoUnreadable
        }

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            throw CoverOverridesError.photoUnreadable
        }

        let outW = max(1, cgImage.width)
        let outH = max(1, cgImage.height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw CoverOverridesError.saveFailed
        }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: outW, height: outH))

        guard let flattened = context.makeImage() else {
            throw CoverOverridesError.saveFailed
        }

        let outData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(outData, "public.jpeg" as CFString, 1, nil) else {
            throw CoverOverridesError.saveFailed
        }
        let compression = Double(min(max(quality, 1), 100)) / 100.0
        let destOptions: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: compression,
            kCGImagePropertyOrientation: 1,
        ]
        CGImageDestinationAddImage(destination, flattened, destOptions as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CoverOverridesError.saveFailed
        }
        return outData as Data
        #else
        throw CoverOverridesError.photoUnreadable
        #endif
    }
}

/// App-private local cover photos chosen by the user for custom or unmatched titles.
///
/// Hard boundaries: files live strictly under `directory` (`cover-overrides/`), are never
/// uploaded, never written to a pen, and live outside audio downloads and backups.
/// Keys are SHA-256 of `"cover-override-v1:" + trimmedLowercasedFilename`, bounded to <= 512 KiB.
public final class CoverOverrides: @unchecked Sendable {
    public static let defaultMaxDimension = 720
    public static let defaultMaxBytes = 512 * 1024
    public static let defaultMaxInputBytes = 40 * 1024 * 1024

    public let directory: URL
    public let maxDimension: Int
    public let maxBytes: Int
    public let maxInputBytes: Int
    public let revision = ObservableValue<Int64>(0)

    private let codec: any CoverPhotoCodec
    private let state = LockedBox<[String: Int64]>([:])
    private let ioLock = NSLock()
    private var nextRevision: Int64 = 0
    private let notifyCondition = NSCondition()
    private var pendingRevisions: [Int64] = []
    private var drainingNotifyThread: ObjectIdentifier? = nil

    public init(
        directory: URL,
        codec: any CoverPhotoCodec = CoreGraphicsCoverPhotoCodec(),
        maxDimension: Int = defaultMaxDimension,
        maxBytes: Int = defaultMaxBytes,
        maxInputBytes: Int = defaultMaxInputBytes
    ) {
        precondition((1...Self.defaultMaxDimension).contains(maxDimension) && maxBytes > 0 && maxInputBytes > 0)
        self.directory = directory
        self.codec = codec
        self.maxDimension = maxDimension
        self.maxBytes = maxBytes
        self.maxInputBytes = maxInputBytes
    }

    public func key(for filename: String) throws -> String {
        let normalized = filename.trimmingCharacters(in: .whitespacesAndNewlines).rootLowercased()
        guard !normalized.isEmpty else {
            throw CoverOverridesError.emptyFilename
        }
        return GmeFormat.sha256Hex("cover-override-v1:\(normalized)")
    }

    /// Returns the stored override file URL and its monotonic generation stamp, or `nil`.
    public func overridePhoto(for filename: String) -> (url: URL, generation: Int64)? {
        guard !filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let key = try? key(for: filename),
              let stamp = state.withLock({ $0[key] })
        else {
            return nil
        }
        let file = directory.appendingPathComponent("\(key).jpg", isDirectory: false)
        var st = stat()
        guard isOwnFile(file),
              lstat(file.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              Int64(st.st_size) >= 1,
              Int64(st.st_size) <= Int64(maxBytes)
        else {
            return nil
        }
        return (file, stamp)
    }

    public func overrideFile(for filename: String) -> URL? {
        overridePhoto(for: filename)?.url
    }

    public func hasOverride(for filename: String) -> Bool {
        overrideFile(for: filename) != nil
    }

    /// Indexes stored overrides and removes interrupted `.part` writes left by a previous process.
    public func load() {
        ioLock.lock()
        if isSymlink(directory) {
            state.withLock { $0 = [:] }
            _ = enqueueRevisionLocked()
            ioLock.unlock()
            flushRevisions()
            return
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var loaded: [String: Int64] = [:]
        let nextStamp = nextRevision + 1
        for file in files {
            let name = file.lastPathComponent
            if name.hasRawSuffix(".part") {
                try? removeRegularFileIfPresent(at: file)
                continue
            }
            if isKeyFilename(name), isOwnFile(file) {
                var st = stat()
                if lstat(file.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG {
                    let key = String(name.dropLast(4))
                    loaded[key] = nextStamp
                }
            }
        }
        state.withLock { $0 = loaded }
        _ = enqueueRevisionLocked()
        ioLock.unlock()
        flushRevisions()
    }

    /// Saves a user-chosen photo from raw data for `filename` (capped at `maxInputBytes`, encoded <= `maxBytes`).
    @discardableResult
    public func setOverride(filename: String, data: Data) throws -> URL {
        guard !data.isEmpty else { throw CoverOverridesError.photoEmpty }
        guard data.count <= maxInputBytes else { throw CoverOverridesError.photoTooLarge }
        return try setOverrideFromReader(filename: filename) { writeChunk in
            try writeChunk(data)
        }
    }

    /// Saves a user-chosen photo from a local file URL (e.g. photo picker export).
    @discardableResult
    public func setOverride(filename: String, sourceURL: URL) throws -> URL {
        let handle = try FileHandle(forReadingFrom: sourceURL)
        defer { try? handle.close() }
        return try setOverrideFromReader(filename: filename) { writeChunk in
            while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
                try writeChunk(chunk)
            }
        }
    }

    /// Deletes only this filename's override. Returns `true` when an existing file was removed.
    @discardableResult
    public func removeOverride(filename: String) throws -> Bool {
        var shouldNotify = false
        let result: Bool = try {
            ioLock.lock()
            defer { ioLock.unlock() }
            guard let key = try? key(for: filename) else { return false }
            let target = directory.appendingPathComponent("\(key).jpg", isDirectory: false)
            var st = stat()
            if lstat(target.path, &st) != 0 {
                if errno == ENOENT {
                    let removed = state.withLock { $0.removeValue(forKey: key) != nil }
                    if removed {
                        _ = enqueueRevisionLocked()
                        shouldNotify = true
                    }
                    return false
                }
                throw CoverOverridesError.deleteFailed
            }
            guard isOwnFile(target), (st.st_mode & S_IFMT) == S_IFREG else {
                throw CoverOverridesError.unexpectedPath
            }
            guard unlink(target.path) == 0 else {
                throw CoverOverridesError.deleteFailed
            }
            state.withLock { _ = $0.removeValue(forKey: key) }
            _ = enqueueRevisionLocked()
            shouldNotify = true
            return true
        }()
        if shouldNotify {
            flushRevisions()
        }
        return result
    }

    // MARK: - Helpers

    private func setOverrideFromReader(
        filename: String,
        streamInput: (_ writeChunk: (Data) throws -> Void) throws -> Void
    ) throws -> URL {
        let destination: URL = try {
            ioLock.lock()
            defer { ioLock.unlock() }

            let fileKey = try key(for: filename)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            } catch {
                throw CoverOverridesError.storageUnavailable
            }

            let destination = directory.appendingPathComponent("\(fileKey).jpg", isDirectory: false)
            guard isOwnFile(destination) else {
                throw CoverOverridesError.unexpectedPath
            }

            let inputTemp = directory.appendingPathComponent("cover-input-\(UUID().uuidString).part", isDirectory: false)
            defer { _ = unlink(inputTemp.path) }

            let fd = open(inputTemp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw CoverOverridesError.storageUnavailable }
            var totalRead = 0
            do {
                defer { _ = close(fd) }
                try streamInput { chunk in
                    guard !chunk.isEmpty else { return }
                    totalRead += chunk.count
                    guard totalRead <= self.maxInputBytes else {
                        throw CoverOverridesError.photoTooLarge
                    }
                    try chunk.withUnsafeBytes { raw in
                        guard let base = raw.baseAddress else { return }
                        var offset = 0
                        var remaining = raw.count
                        while remaining > 0 {
                            let n = write(fd, base.advanced(by: offset), remaining)
                            if n < 0 {
                                if errno == EINTR { continue }
                                throw CoverOverridesError.saveFailed
                            }
                            if n == 0 { throw CoverOverridesError.saveFailed }
                            offset += n
                            remaining -= n
                        }
                    }
                }
            }
            guard totalRead > 0 else {
                throw CoverOverridesError.photoEmpty
            }

            let encoded = try encodeWithinBounds(sourceURL: inputTemp)
            do {
                try atomicWriteFile(data: encoded, to: destination)
            } catch {
                throw CoverOverridesError.saveFailed
            }

            // Update the generation stamp BEFORE queuing the revision notification under ioLock
            // so no concurrent drainer can publish the new revision while the old stamp is still visible.
            let nextStamp = nextRevision + 1
            state.withLock { $0[fileKey] = nextStamp }
            _ = enqueueRevisionLocked()
            return destination
        }()
        flushRevisions()
        return destination
    }

    private func encodeWithinBounds(sourceURL: URL) throws -> Data {
        var dimensions: [Int] = []
        for candidate in [maxDimension, maxDimension * 3 / 4, maxDimension / 2, maxDimension / 3] {
            if (candidate == maxDimension || candidate >= 64), !dimensions.contains(candidate) {
                dimensions.append(candidate)
            }
        }
        for dimension in dimensions {
            for quality in [85, 70, 55] {
                let encoded = try codec.encode(sourceURL: sourceURL, maxDimension: dimension, quality: quality)
                guard !encoded.isEmpty else {
                    throw CoverOverridesError.photoUnreadable
                }
                if encoded.count <= maxBytes {
                    return encoded
                }
            }
        }
        throw CoverOverridesError.photoCouldNotFitBounds
    }

    private func enqueueRevisionLocked() -> Int64 {
        nextRevision += 1
        let rev = nextRevision
        notifyCondition.lock()
        pendingRevisions.append(rev)
        notifyCondition.unlock()
        return rev
    }

    /// Publishes queued revision updates strictly AFTER releasing `ioLock` and in exact mutation order,
    /// allowing reentrant observer calls to `load()` / `removeOverride()` / `setOverride()` without deadlock.
    private func flushRevisions() {
        let currentThread = ObjectIdentifier(Thread.current)
        notifyCondition.lock()
        if drainingNotifyThread == currentThread {
            notifyCondition.unlock()
            return
        }
        while drainingNotifyThread != nil {
            notifyCondition.wait()
        }
        drainingNotifyThread = currentThread
        notifyCondition.unlock()

        defer {
            notifyCondition.lock()
            drainingNotifyThread = nil
            notifyCondition.broadcast()
            notifyCondition.unlock()
        }

        while true {
            notifyCondition.lock()
            let next: Int64? = pendingRevisions.isEmpty ? nil : pendingRevisions.removeFirst()
            notifyCondition.unlock()
            guard let rev = next else { return }
            revision.publish(rev)
        }
    }

    private func isSymlink(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    private func isOwnFile(_ file: URL) -> Bool {
        guard !isSymlink(directory), !isSymlink(file) else { return false }
        let canonicalDir = directory.resolvingSymlinksInPath().standardizedFileURL
        let resolvedParent = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        return resolvedParent == canonicalDir
    }

    private func isKeyFilename(_ name: String) -> Bool {
        guard name.count == 68, name.hasRawSuffix(".jpg") else { return false }
        return name.unicodeScalars.prefix(64).allSatisfy { s in
            (s.value >= 48 && s.value <= 57) || (s.value >= 97 && s.value <= 102)
        }
    }
}
