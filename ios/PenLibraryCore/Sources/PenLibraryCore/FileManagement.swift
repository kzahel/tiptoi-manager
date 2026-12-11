import CryptoKit
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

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
                return title(a).rootLowercased().utf16LessThan(title(b).rootLowercased())
            case .oldest:
                let da = date(a)
                let db = date(b)
                if (da == nil) != (db == nil) { return da != nil }
                if let da, let db, da != db { return da < db }
                return title(a).rootLowercased().utf16LessThan(title(b).rootLowercased())
            case .newest:
                let da = date(a)
                let db = date(b)
                if (da == nil) != (db == nil) { return da != nil }
                if let da, let db, da != db { return da > db }
                return title(a).rootLowercased().utf16LessThan(title(b).rootLowercased())
            case .largest:
                let sa = size(a)
                let sb = size(b)
                if sa != sb { return sa > sb }
                return title(a).rootLowercased().utf16LessThan(title(b).rootLowercased())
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
        var cursor = data.startIndex
        let endIndex = data.endIndex
        let chunkSize = 64 * 1024
        return try copyStream(
            readChunk: {
                guard cursor < endIndex else { return nil }
                let next = min(cursor + chunkSize, endIndex)
                let slice = Data(data[cursor..<next])
                cursor = next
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

public enum BackupSourceKind: String, Equatable, Hashable, Codable, Sendable {
    case penRemoval = "pen_removal"
    case customImport = "custom_import"
}

public struct RemovalBackup: Equatable, Hashable, Sendable {
    public static let localImportLegacyFingerprint = GmeFormat.sha256Hex("local-import-v1")

    public let directory: URL
    public let filename: String
    public let size: Int64
    public let audioId: Int?
    public let sourceDate: Int64?
    public let fingerprint: String
    public let sha256: String
    public let savedAt: Int64
    public let identityKey: String?
    public let sourceKind: BackupSourceKind

    public var isCustomImport: Bool {
        sourceKind == .customImport
    }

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
        identityKey: String? = nil,
        sourceKind: BackupSourceKind = .penRemoval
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
        self.sourceKind = sourceKind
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
            "sourceKind": sourceKind.rawValue,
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
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        )) ?? []

        var loaded: [RemovalBackup] = []
        for folder in folders {
            if (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                continue
            }
            var folderStat = stat()
            guard lstat(folder.path, &folderStat) == 0,
                  (folderStat.st_mode & S_IFMT) == S_IFDIR
            else {
                continue
            }
            let manifestURL = folder.appendingPathComponent("backup.json")
            let contentURL = folder.appendingPathComponent("content.gme")
            var manifestStat = stat()
            guard lstat(manifestURL.path, &manifestStat) == 0,
                  (manifestStat.st_mode & S_IFMT) == S_IFREG
            else {
                continue
            }
            guard let data = try? Data(contentsOf: manifestURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = json["filename"] as? String,
                  let size = strictJsonInt64(json["size"]),
                  let sha = json["sha256"] as? String,
                  let fingerprint = json["fingerprint"] as? String,
                  let savedAt = strictJsonInt64(json["savedAt"])
            else { continue }

            guard Catalog.safeFilename(name),
                  size >= 0,
                  Self.isLowerHex64(sha),
                  Self.isLowerHex64(fingerprint)
            else { continue }

            let audioId: Int?
            if let rawAudioId = json["audioId"], !(rawAudioId is NSNull) {
                guard let parsedAudioId = strictJsonInt(rawAudioId), parsedAudioId >= 0 else { continue }
                audioId = parsedAudioId
            } else {
                audioId = nil
            }

            let sourceDate: Int64?
            if let rawSourceDate = json["sourceDate"], !(rawSourceDate is NSNull) {
                guard let parsedSourceDate = strictJsonInt64(rawSourceDate) else { continue }
                sourceDate = parsedSourceDate
            } else {
                sourceDate = nil
            }

            let identityKey: String?
            if let rawIdentityKey = json["identityKey"], !(rawIdentityKey is NSNull) {
                guard let parsedIdentityKey = rawIdentityKey as? String else { continue }
                identityKey = parsedIdentityKey
            } else {
                identityKey = nil
            }

            let sourceKind: BackupSourceKind
            if let rawKind = json["sourceKind"], !(rawKind is NSNull) {
                guard let rawString = rawKind as? String,
                      let parsedKind = BackupSourceKind(rawValue: rawString)
                else { continue }
                sourceKind = parsedKind
            } else if fingerprint == RemovalBackup.localImportLegacyFingerprint && identityKey == nil {
                sourceKind = .customImport
            } else {
                sourceKind = .penRemoval
            }

            var contentStat = stat()
            guard lstat(contentURL.path, &contentStat) == 0,
                  (contentStat.st_mode & S_IFMT) == S_IFREG,
                  Int64(contentStat.st_size) == size
            else { continue }

            loaded.append(RemovalBackup(
                directory: folder,
                filename: name,
                size: size,
                audioId: audioId,
                sourceDate: sourceDate,
                fingerprint: fingerprint,
                sha256: sha,
                savedAt: savedAt,
                identityKey: identityKey,
                sourceKind: sourceKind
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
        catalogEntry: CatalogEntry? = nil,
        audioId: Int? = nil,
        requireExactAudioId: Bool = false
    ) -> RemovalBackup? {
        latestBackup(
            backups: all,
            filename: filename,
            fingerprint: fingerprint,
            identityKey: identityKey,
            fingerprints: fingerprints,
            catalogEntry: catalogEntry,
            audioId: audioId,
            requireExactAudioId: requireExactAudioId
        )
    }

    private struct BackupCopyKey: Hashable {
        let filename: RawStringKey
        let audioId: Int?
    }

    /// Returns the newest verified backup per `(filename, audioId)` identity so two unlisted backups
    /// sharing a filename with different audio IDs are never collapsed together.
    public func latestCopies() -> [RemovalBackup] {
        var result: [RemovalBackup] = []
        var seen = Set<BackupCopyKey>()
        for backup in all {
            let key = BackupCopyKey(
                filename: RawStringKey(backup.filename.rootLowercased()),
                audioId: backup.audioId
            )
            if seen.insert(key).inserted {
                result.append(backup)
            }
        }
        return result
    }

    private static func isLowerHex64(_ value: String) -> Bool {
        guard value.unicodeScalars.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57) || (s.value >= 97 && s.value <= 102)
        }
    }
}

/// The newest verified backup of `filename` (or of `catalogEntry`'s legacy spelling) in `backups`,
/// which are ordered newest first. Prefers this pen's identity, then a known fingerprint.
/// When `catalogEntry` or `audioId` is supplied, matching backups must also match the audio ID.
/// When `requireExactAudioId` is `true`, even a `nil` `audioId` matches only backups with `audioId == nil`.
public func latestBackup(
    backups: [RemovalBackup],
    filename: String,
    fingerprint: String? = nil,
    identityKey: String? = nil,
    fingerprints: Set<String> = [],
    catalogEntry: CatalogEntry? = nil,
    audioId: Int? = nil,
    requireExactAudioId: Bool = false
) -> RemovalBackup? {
    if let catalogEntry, let audioId, audioId != catalogEntry.id {
        return nil
    }
    let requiredAudioId = audioId ?? catalogEntry?.id
    let matches = backups.filter { backup in
        if let requiredAudioId {
            guard backup.audioId == requiredAudioId else { return false }
        } else if requireExactAudioId {
            guard backup.audioId == nil else { return false }
        }
        return backup.filename.caseInsensitiveEqual(filename) ||
            (catalogEntry?.matchesTitleFile(name: backup.filename, audioId: backup.audioId) == true)
    }
    if let identityKey, let match = matches.first(where: { $0.identityKey == identityKey }) {
        return match
    }
    if let match = matches.first(where: { $0.fingerprint == fingerprint || fingerprints.contains($0.fingerprint) }) {
        return match
    }
    return matches.first
}
