import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum PhoneAudioError: Error, Equatable, Sendable {
    case outsideManagedRoot
    case unexpectedLinkInAudioStorage
    case notARegularFile
    case invalidLocalFilename(String)
}

public enum AudioRetention: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case keep = "KEEP"
    case transferOnly = "TRANSFER_ONLY"
}

public struct AudioUsage: Equatable, Hashable, Sendable {
    public let downloads: Int64
    public let backups: Int64
    public let temporary: Int64

    public var total: Int64 {
        downloads + backups + temporary
    }

    public init(downloads: Int64, backups: Int64, temporary: Int64) {
        self.downloads = downloads
        self.backups = backups
        self.temporary = temporary
    }
}

/// Only app-owned audio roots are reachable. Catalog, artwork, settings, and pen storage stay separate.
public final class PhoneAudioStore: @unchecked Sendable {
    public let downloads: URL
    public let temporary: URL
    public let backups: RemovalBackups

    public init(downloads: URL, temporary: URL, backups: RemovalBackups) {
        self.downloads = downloads
        self.temporary = temporary
        self.backups = backups
    }

    public func cacheURL(for entry: CatalogEntry) -> URL {
        downloads.appendingPathComponent(entry.cacheKey)
    }

    public func isCached(_ entry: CatalogEntry, demoMode: Bool = false) -> Bool {
        guard !demoMode else { return false }
        let file = cacheURL(for: entry)
        var st = stat()
        guard lstat(file.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              Int64(st.st_size) == entry.size
        else {
            return false
        }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 24),
              header.count == 24,
              let productId = try? GmeFormat.productId(header: header)
        else {
            return false
        }
        return productId == entry.id
    }

    public func downloadFiles() throws -> [URL] {
        try children(of: downloads)
            .filter { !isDirectory($0) }
            .sorted { $0.lastPathComponent.utf16LessThan($1.lastPathComponent) }
    }

    public func usage() throws -> AudioUsage {
        AudioUsage(
            downloads: try directoryBytes(downloads),
            backups: try directoryBytes(backups.directory),
            temporary: try directoryBytes(temporary)
        )
    }

    public func deleteDownload(_ file: URL) throws {
        let canonicalParent = downloads.resolvingSymlinksInPath().standardizedFileURL
        let fileParent = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let resolvedFileParent = file.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL
        guard fileParent == canonicalParent && resolvedFileParent == canonicalParent else {
            throw PhoneAudioError.outsideManagedRoot
        }
        var st = stat()
        guard lstat(file.path, &st) == 0 else {
            if errno == ENOENT { return }
            throw PhoneAudioError.notARegularFile
        }
        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            throw PhoneAudioError.unexpectedLinkInAudioStorage
        }
        guard fileType == S_IFREG else {
            throw PhoneAudioError.notARegularFile
        }
        if unlink(file.path) != 0 && errno != ENOENT {
            throw PhoneAudioError.notARegularFile
        }
    }

    /// Deletes ONLY the single specified backup directory, leaving all other backups for the
    /// same filename/audioId on other pens or dates intact.
    public func deleteBackup(_ backup: RemovalBackup) throws {
        try deleteBackupDirectory(id: backup.directory.lastPathComponent)
    }

    /// Deletes ONLY the single backup directory named `id` directly inside `backups.directory`.
    public func deleteBackupDirectory(id: String) throws {
        guard !id.isEmpty,
              id != ".",
              id != "..",
              id.unicodeScalars.allSatisfy({ $0 != "/" && $0 != "\\" && $0.value != 0 })
        else {
            throw PhoneAudioError.outsideManagedRoot
        }
        let target = backups.directory.appendingPathComponent(id, isDirectory: true)
        defer { backups.load() }
        try erase(parent: backups.directory, child: target, requireDirectory: true)
    }

    public func deleteBackups(filename: String) throws {
        try deleteMatchingBackups { $0.filename.caseInsensitiveEqual(filename) }
    }

    /// Deletes only backups for the confirmed title, including a catalog entry's verified legacy spelling.
    public func deleteTitleBackups(confirmed: RemovalBackup, entry: CatalogEntry?) throws {
        let matchingEntry: CatalogEntry?
        if let entry, entry.matchesTitleFile(name: confirmed.filename, audioId: confirmed.audioId) {
            matchingEntry = entry
        } else {
            matchingEntry = nil
        }
        try deleteMatchingBackups { candidate in
            candidate.audioId == confirmed.audioId &&
                (candidate.filename.caseInsensitiveEqual(confirmed.filename) ||
                    matchingEntry?.matchesTitleFile(name: candidate.filename, audioId: candidate.audioId) == true)
        }
    }

    public func clearDownloads() throws {
        try clear(directory: downloads)
    }

    public func clearTemporary() throws {
        try clear(directory: temporary)
    }

    public func clearAll() throws {
        defer { backups.load() }
        try clear(directory: downloads)
        try clear(directory: temporary)
        try clear(directory: backups.directory)
    }

    private func deleteMatchingBackups(_ predicate: (RemovalBackup) -> Bool) throws {
        defer { backups.load() }
        for backup in backups.all where predicate(backup) {
            try erase(parent: backups.directory, child: backup.directory, requireDirectory: true)
        }
    }

    private func children(of directory: URL) throws -> [URL] {
        var st = stat()
        guard lstat(directory.path, &st) == 0 else {
            if errno == ENOENT { return [] }
            throw PhoneAudioError.unexpectedLinkInAudioStorage
        }
        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            throw PhoneAudioError.unexpectedLinkInAudioStorage
        }
        guard fileType == S_IFDIR else {
            return []
        }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    }

    private func directoryBytes(_ directory: URL) throws -> Int64 {
        let canonicalParent = directory.resolvingSymlinksInPath().standardizedFileURL
        var total: Int64 = 0
        for child in try children(of: directory) {
            var st = stat()
            guard lstat(child.path, &st) == 0 else {
                if errno == ENOENT { continue }
                throw PhoneAudioError.unexpectedLinkInAudioStorage
            }
            let fileType = st.st_mode & S_IFMT
            if fileType == S_IFLNK {
                throw PhoneAudioError.unexpectedLinkInAudioStorage
            }
            let expectedChild = canonicalParent.appendingPathComponent(child.lastPathComponent).standardizedFileURL
            guard child.resolvingSymlinksInPath().standardizedFileURL == expectedChild else {
                throw PhoneAudioError.unexpectedLinkInAudioStorage
            }
            if fileType == S_IFDIR {
                total += try directoryBytes(child)
            } else if fileType == S_IFREG {
                total += Int64(st.st_size)
            }
        }
        return total
    }

    private func clear(directory: URL) throws {
        for child in try children(of: directory) {
            try erase(parent: directory, child: child, requireDirectory: false)
        }
    }

    private func erase(parent: URL, child: URL, requireDirectory: Bool = false) throws {
        let canonicalParent = parent.resolvingSymlinksInPath().standardizedFileURL
        let lexicalParent = child.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        guard lexicalParent == canonicalParent else {
            throw PhoneAudioError.outsideManagedRoot
        }
        var st = stat()
        guard lstat(child.path, &st) == 0 else {
            if errno == ENOENT { return }
            throw PhoneAudioError.unexpectedLinkInAudioStorage
        }
        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFLNK {
            throw PhoneAudioError.unexpectedLinkInAudioStorage
        }
        let expectedChild = canonicalParent.appendingPathComponent(child.lastPathComponent).standardizedFileURL
        guard child.resolvingSymlinksInPath().standardizedFileURL == expectedChild else {
            throw PhoneAudioError.unexpectedLinkInAudioStorage
        }
        if requireDirectory && fileType != S_IFDIR {
            throw PhoneAudioError.unexpectedLinkInAudioStorage
        }
        if fileType == S_IFDIR {
            try clear(directory: child)
            if rmdir(child.path) != 0 && errno != ENOENT {
                throw PhoneAudioError.unexpectedLinkInAudioStorage
            }
        } else if fileType == S_IFREG {
            if unlink(child.path) != 0 && errno != ENOENT {
                throw PhoneAudioError.notARegularFile
            }
        } else {
            throw PhoneAudioError.unexpectedLinkInAudioStorage
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }
}

/// Temporary transfer files are removed on failure too. Existing offline downloads survive failed installs.
public enum AudioTransfers {
    public static func temporary(_ source: URL, operation: (URL) throws -> Void) throws {
        var operationError: Error?
        do {
            try operation(source)
        } catch {
            operationError = error
        }
        if FileManager.default.fileExists(atPath: source.path) {
            try FileManager.default.removeItem(at: source)
        }
        if let operationError {
            throw operationError
        }
    }

    @discardableResult
    public static func install(
        _ source: URL,
        retention: AudioRetention,
        operation: (URL) throws -> Void
    ) throws -> Bool {
        try operation(source) // The caller must complete read-back verification before returning.
        if retention != .transferOnly { return true }
        if !FileManager.default.fileExists(atPath: source.path) { return true }
        do {
            try FileManager.default.removeItem(at: source)
            return true
        } catch {
            return false
        }
    }
}

/// Pure inspection helper for user-imported local `.gme` files.
public struct LocalGmeInspectionResult: Equatable, Hashable, Sendable {
    public let filename: String
    public let gme: GmeResult

    public init(filename: String, gme: GmeResult) {
        self.filename = filename
        self.gme = gme
    }
}

public enum LocalGmeInspector {
    public static func inspect(fileURL: URL, filename: String? = nil) throws -> LocalGmeInspectionResult {
        let resolvedName = filename ?? fileURL.lastPathComponent
        guard Catalog.safeFilename(resolvedName) else {
            throw PhoneAudioError.invalidLocalFilename(resolvedName)
        }
        let gme = try GmeFormat.inspect(fileURL: fileURL)
        return LocalGmeInspectionResult(filename: resolvedName, gme: gme)
    }

    public static func inspect(data: Data, filename: String) throws -> LocalGmeInspectionResult {
        guard Catalog.safeFilename(filename) else {
            throw PhoneAudioError.invalidLocalFilename(filename)
        }
        let gme = try GmeFormat.inspect(data: data)
        return LocalGmeInspectionResult(filename: filename, gme: gme)
    }
}
