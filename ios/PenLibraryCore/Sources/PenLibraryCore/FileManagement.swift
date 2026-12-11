import CryptoKit
import Foundation

public enum FileManagementError: Error, Equatable, Sendable {
    case negativeExpectedSize
    case fileGrewBeyondExpectedSize
    case fileEndedEarly(expected: Int64, actual: Int64)
    case cancelled
}

/// Sort modes for installed pen files. Dates are filesystem modification dates,
/// never playback history or inferred installation dates.
public enum PenSort: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case title = "TITLE"
    case oldest = "OLDEST"
    case newest = "NEWEST"
    case largest = "LARGEST"

    public func order<T>(
        _ items: [T],
        title: (T) -> String,
        size: (T) -> Int64,
        date: (T) -> Int64?
    ) -> [T] {
        items.sorted { a, b in
            switch self {
            case .title:
                return title(a).rootLowercased() < title(b).rootLowercased()
            case .oldest:
                let da = date(a)
                let db = date(b)
                if (da == nil) != (db == nil) { return da != nil }
                if let da, let db, da != db { return da < db }
                return title(a).rootLowercased() < title(b).rootLowercased()
            case .newest:
                let da = date(a)
                let db = date(b)
                if (da == nil) != (db == nil) { return da != nil }
                if let da, let db, da != db { return da > db }
                return title(a).rootLowercased() < title(b).rootLowercased()
            case .largest:
                let sa = size(a)
                let sb = size(b)
                if sa != sb { return sa > sb }
                return title(a).rootLowercased() < title(b).rootLowercased()
            }
        }
    }
}

public enum BookPrimaryAction: String, Equatable, Hashable, Codable, Sendable {
    case none = "NONE"
    case remove = "REMOVE"
    case restore = "RESTORE"
    case install = "INSTALL"
    case download = "DOWNLOAD"
    case downloadInstall = "DOWNLOAD_INSTALL"
    case connect = "CONNECT"
    case makeSpace = "MAKE_SPACE"
}

public enum BookActions {
    public static let supportAudioId = 14999
    public static let supportFilename = "WissenManage.gme"
    public static let defaultSpaceMargin: Int64 = 1_048_576

    public static func primary(
        onPen: Bool,
        removable: Bool,
        backup: Bool,
        downloaded: Bool,
        connected: Bool,
        inCatalog: Bool,
        free: Int64?,
        bytes: Int64,
        transferOnly: Bool = false
    ) -> BookPrimaryAction {
        if onPen {
            return removable ? .remove : .none
        }
        if (backup || downloaded) && !connected { return .connect }
        if (backup || downloaded), let free, free < bytes + defaultSpaceMargin { return .makeSpace }
        if backup { return .restore }
        if downloaded { return .install }
        if inCatalog && transferOnly && !connected { return .connect }
        if inCatalog && transferOnly, let free, free < bytes + defaultSpaceMargin { return .makeSpace }
        if inCatalog && transferOnly { return .downloadInstall }
        if inCatalog { return .download }
        return .none
    }

    public static func removable(filename: String, id: Int?) -> Bool {
        Catalog.safeFilename(filename) &&
            id != supportAudioId &&
            !filename.caseInsensitiveEqual(supportFilename)
    }
}

public struct FileDigest: Equatable, Hashable, Sendable {
    public let bytes: Int64
    public let sha256: String

    public init(bytes: Int64, sha256: String) {
        self.bytes = bytes
        self.sha256 = sha256
    }
}

public enum RawIntegrity {
    public static func inspect(data: Data, expectedSize: Int64) throws -> FileDigest {
        var offset = 0
        let chunkSize = 64 * 1024
        return try copyStream(
            readChunk: {
                guard offset < data.count else { return nil }
                let end = min(offset + chunkSize, data.count)
                let slice = Data(data[offset..<end])
                offset = end
                return slice
            },
            writeChunk: nil,
            expectedSize: expectedSize
        )
    }

    public static func copyStream(
        readChunk: () throws -> Data?,
        writeChunk: ((Data) throws -> Void)?,
        expectedSize: Int64,
        isCancelled: () -> Bool = { false },
        progress: (Int64) -> Void = { _ in }
    ) throws -> FileDigest {
        guard expectedSize >= 0 else {
            throw FileManagementError.negativeExpectedSize
        }
        var hasher = SHA256()
        var total: Int64 = 0

        while true {
            if isCancelled() { throw FileManagementError.cancelled }
            guard let chunk = try readChunk(), !chunk.isEmpty else { break }
            if isCancelled() { throw FileManagementError.cancelled }
            total += Int64(chunk.count)
            guard total <= expectedSize else {
                throw FileManagementError.fileGrewBeyondExpectedSize
            }
            if let writeChunk {
                try writeChunk(chunk)
            }
            hasher.update(data: chunk)
            progress(total)
        }

        guard total == expectedSize else {
            throw FileManagementError.fileEndedEarly(expected: expectedSize, actual: total)
        }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return FileDigest(bytes: total, sha256: hex)
    }
}

public struct RemovalBackup: Equatable, Hashable, Sendable {
    public let directory: URL
    public let filename: String
    public let size: Int64
    public let audioId: Int?
    public let sourceDate: Int64?
    public let fingerprint: String
    public let sha256: String
    public let savedAt: Int64
    public let identityKey: String?

    public var file: URL {
        directory.appendingPathComponent("content.gme")
    }

    public var manifestFile: URL {
        directory.appendingPathComponent("backup.json")
    }

    public init(
        directory: URL,
        filename: String,
        size: Int64,
        audioId: Int?,
        sourceDate: Int64?,
        fingerprint: String,
        sha256: String,
        savedAt: Int64,
        identityKey: String? = nil
    ) {
        self.directory = directory
        self.filename = filename
        self.size = size
        self.audioId = audioId
        self.sourceDate = sourceDate
        self.fingerprint = fingerprint
        self.sha256 = sha256
        self.savedAt = savedAt
        self.identityKey = identityKey
    }

    public func saveManifest() throws {
        let json: [String: Any] = [
            "filename": filename,
            "size": size,
            "audioId": audioId ?? NSNull(),
            "sourceDate": sourceDate ?? NSNull(),
            "fingerprint": fingerprint,
            "sha256": sha256,
            "savedAt": savedAt,
            "identityKey": identityKey ?? NSNull(),
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        try atomicWriteFile(data: data, to: manifestFile)
    }
}

public final class RemovalBackups: @unchecked Sendable {
    public let directory: URL
    private let state = LockedBox<[RemovalBackup]>([])

    public init(directory: URL) {
        self.directory = directory
    }

    public var all: [RemovalBackup] {
        state.withLock { $0 }
    }

    public func load() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []

        var loaded: [RemovalBackup] = []
        for folder in folders {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            let manifestURL = folder.appendingPathComponent("backup.json")
            let contentURL = folder.appendingPathComponent("content.gme")
            guard let data = try? Data(contentsOf: manifestURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = json["filename"] as? String,
                  let size = (json["size"] as? NSNumber)?.int64Value,
                  let sha = json["sha256"] as? String,
                  let fingerprint = json["fingerprint"] as? String,
                  let savedAt = (json["savedAt"] as? NSNumber)?.int64Value
            else { continue }

            guard Catalog.safeFilename(name),
                  size >= 0,
                  Self.isLowerHex64(sha),
                  Self.isLowerHex64(fingerprint)
            else { continue }

            var contentIsDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: contentURL.path, isDirectory: &contentIsDir),
                  !contentIsDir.boolValue,
                  let attrs = try? FileManager.default.attributesOfItem(atPath: contentURL.path),
                  let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
                  fileSize == size
            else { continue }

            let audioId = (json["audioId"] as? NSNumber)?.intValue
            let sourceDate = (json["sourceDate"] as? NSNumber)?.int64Value
            let identityKey = json["identityKey"] as? String
            loaded.append(RemovalBackup(
                directory: folder,
                filename: name,
                size: size,
                audioId: audioId,
                sourceDate: sourceDate,
                fingerprint: fingerprint,
                sha256: sha,
                savedAt: savedAt,
                identityKey: identityKey
            ))
        }

        let sorted = loaded.sorted { $0.savedAt > $1.savedAt }
        state.withLock { $0 = sorted }
    }

    public func latest(
        filename: String,
        fingerprint: String? = nil,
        identityKey: String? = nil,
        fingerprints: Set<String> = [],
        catalogEntry: CatalogEntry? = nil
    ) -> RemovalBackup? {
        latestBackup(
            backups: all,
            filename: filename,
            fingerprint: fingerprint,
            identityKey: identityKey,
            fingerprints: fingerprints,
            catalogEntry: catalogEntry
        )
    }

    public func latestCopies() -> [RemovalBackup] {
        var result: [RemovalBackup] = []
        var seen = Set<String>()
        for backup in all {
            if seen.insert(backup.filename.rootLowercased()).inserted {
                result.append(backup)
            }
        }
        return result
    }

    private static func isLowerHex64(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57) || (s.value >= 97 && s.value <= 102)
        }
    }
}

/// The newest verified backup of `filename` (or of `catalogEntry`'s legacy spelling) in `backups`,
/// which are ordered newest first. Prefers this pen's identity, then a known fingerprint.
public func latestBackup(
    backups: [RemovalBackup],
    filename: String,
    fingerprint: String? = nil,
    identityKey: String? = nil,
    fingerprints: Set<String> = [],
    catalogEntry: CatalogEntry? = nil
) -> RemovalBackup? {
    let matches = backups.filter {
        $0.filename.caseInsensitiveEqual(filename) ||
            (catalogEntry?.matchesFile(name: $0.filename, audioId: $0.audioId) == true)
    }
    if let identityKey, let match = matches.first(where: { $0.identityKey == identityKey }) {
        return match
    }
    if let match = matches.first(where: { $0.fingerprint == fingerprint || fingerprints.contains($0.fingerprint) }) {
        return match
    }
    return matches.first
}
