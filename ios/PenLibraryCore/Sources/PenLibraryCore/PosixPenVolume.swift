import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Diagnostic breakdown of volume capacity from `URLResourceValues` and POSIX `statfs`.
/// Never reads `volumeAvailableCapacityForImportantUsageKey` (which returns `0` on external FAT32).
public struct VolumeCapacityReport: Equatable, Hashable, Sendable {
    public let totalBytes: Int64?
    public let availableBytes: Int64?
    public let urlTotalBytes: Int64?
    public let urlAvailableBytes: Int64?
    public let statfsTotalBytes: Int64?
    public let statfsAvailableBytes: Int64?

    public init(
        totalBytes: Int64?,
        availableBytes: Int64?,
        urlTotalBytes: Int64?,
        urlAvailableBytes: Int64?,
        statfsTotalBytes: Int64?,
        statfsAvailableBytes: Int64?
    ) {
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.urlTotalBytes = urlTotalBytes
        self.urlAvailableBytes = urlAvailableBytes
        self.statfsTotalBytes = statfsTotalBytes
        self.statfsAvailableBytes = statfsAvailableBytes
    }
}

/// Diagnostic counters recorded by `PosixPenVolume` for `F_NOCACHE` read-back verification.
public struct PosixReadBackDiagnostics: Equatable, Hashable, Sendable {
    public let noCacheAttempts: Int
    public let noCacheSuccesses: Int
    public let lastReadUsedNoCache: Bool?
    public let lastNoCacheErrno: Int32?

    public init(
        noCacheAttempts: Int = 0,
        noCacheSuccesses: Int = 0,
        lastReadUsedNoCache: Bool? = nil,
        lastNoCacheErrno: Int32? = nil
    ) {
        self.noCacheAttempts = noCacheAttempts
        self.noCacheSuccesses = noCacheSuccesses
        self.lastReadUsedNoCache = lastReadUsedNoCache
        self.lastNoCacheErrno = lastNoCacheErrno
    }
}

public enum PosixVolumeError: Error, Equatable, Sendable {
    case unknownTree(String)
    case invalidFilename(String)
    case notADirectory(String)
    case notARegularFile(String)
    case fileAlreadyExists(String)
    case posixFailure(operation: String, code: Int32)
}

/// Real filesystem `LocalStorageOps` implementation for app-private phone storage.
public final class PosixLocalStorageOps: LocalStorageOps, @unchecked Sendable {
    public init() {}

    public func availableBytes(directory: URL) throws -> Int64 {
        let report = PosixPenVolume.queryCapacity(at: directory)
        guard let available = report.availableBytes else {
            throw PosixVolumeError.posixFailure(operation: "statfs", code: errno)
        }
        return available
    }

    public func syncDirectory(_ directory: URL) throws {
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else {
            throw PosixVolumeError.posixFailure(operation: "open(dir)", code: errno)
        }
        defer { _ = close(fd) }
        while fsync(fd) != 0 {
            let err = errno
            if err == EINTR { continue }
            #if canImport(Darwin)
            if err == EINVAL || err == ENOTSUP || err == EOPNOTSUPP { return }
            #endif
            throw PosixVolumeError.posixFailure(operation: "fsync(dir)", code: err)
        }
    }
}

/// Real POSIX filesystem `PenVolume` built on Slice 1 physical USB hardware findings:
/// - Capacity via `URLResourceKey.volumeTotalCapacityKey` + `volumeAvailableCapacityKey`
///   cross-checked with POSIX `statfs` (never `volumeAvailableCapacityForImportantUsageKey`).
/// - Exclusive staging via `open(..., O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)` + `fsync(fd)`.
/// - True media read-back via `open(..., O_RDONLY | O_NOFOLLOW)` + `fcntl(fd, F_NOCACHE, 1)`,
///   handling `ENOTSUP` gracefully while recording diagnostics.
/// - Non-overwriting rename with `lstat` + case-insensitive directory scan + `renamex_np(RENAME_EXCL)`
///   with FAT32/userfsd fallback to `FileManager.moveItem`.
public final class PosixPenVolume: PenVolume, @unchecked Sendable {
    private struct MountRecord {
        let token: String
        let rootURL: URL
    }

    private struct DocRecord {
        let treeId: String
        let mountToken: String
        var rootURL: URL
        var name: String
    }

    private struct State {
        var mounts: [String: MountRecord] = [:]
        var docs: [String: DocRecord] = [:]
        var noCacheAttempts: Int = 0
        var noCacheSuccesses: Int = 0
        var lastReadUsedNoCache: Bool? = nil
        var lastNoCacheErrno: Int32? = nil
    }

    private let state = LockedBox(State())
    private let forceNoCacheErrno: Int32?

    /// - Parameter forceNoCacheErrno: Test-only hook to simulate `fcntl(F_NOCACHE)` returning an errno (e.g. `ENOTSUP`).
    public init(forceNoCacheErrno: Int32? = nil) {
        self.forceNoCacheErrno = forceNoCacheErrno
    }

    public var readBackDiagnostics: PosixReadBackDiagnostics {
        state.withLock { s in
            PosixReadBackDiagnostics(
                noCacheAttempts: s.noCacheAttempts,
                noCacheSuccesses: s.noCacheSuccesses,
                lastReadUsedNoCache: s.lastReadUsedNoCache,
                lastNoCacheErrno: s.lastNoCacheErrno
            )
        }
    }

    /// Registers a mounted pen root directory under `treeId`. Re-mounting under the same `treeId`
    /// rotates the mount token so stale document IDs from a previously attached volume cannot match.
    public func mount(treeId: String, at rootURL: URL) {
        let normalized = rootURL.standardizedFileURL
        let token = UUID().uuidString.lowercased()
        state.withLock { s in
            s.mounts[treeId] = MountRecord(token: token, rootURL: normalized)
        }
    }

    public func unmount(treeId: String) {
        state.withLock { s in
            s.mounts.removeValue(forKey: treeId)
            s.docs = s.docs.filter { $0.value.treeId != treeId }
        }
    }

    /// Queries volume total and available capacity using `URLResourceValues`
    /// (`volumeTotalCapacityKey`, `volumeAvailableCapacityKey`) cross-checked with POSIX `statfs`.
    /// Never uses `volumeAvailableCapacityForImportantUsageKey`.
    public static func queryCapacity(at url: URL) -> VolumeCapacityReport {
        let resourceValues = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
        ])
        let urlTotal: Int64? = resourceValues?.volumeTotalCapacity.flatMap { $0 > 0 ? Int64($0) : nil }
        let urlAvailable: Int64? = resourceValues?.volumeAvailableCapacity.flatMap { $0 >= 0 ? Int64($0) : nil }

        var statfsTotal: Int64? = nil
        var statfsAvailable: Int64? = nil
        var fs = statfs()
        if statfs(url.path, &fs) == 0 {
            let blockSize = UInt64(fs.f_bsize)
            let (rawTotal, totalOverflow) = blockSize.multipliedReportingOverflow(by: UInt64(fs.f_blocks))
            let totalClamped = totalOverflow ? Int64.max : Int64(min(rawTotal, UInt64(Int64.max)))
            if totalClamped > 0 {
                statfsTotal = totalClamped
            }
            let (rawAvail, availOverflow) = blockSize.multipliedReportingOverflow(by: UInt64(fs.f_bavail))
            let availClamped = availOverflow ? Int64.max : Int64(min(rawAvail, UInt64(Int64.max)))
            statfsAvailable = max(0, availClamped)
        }

        let resolvedTotal: Int64?
        if let u = urlTotal, let s = statfsTotal {
            resolvedTotal = min(u, s) > 0 ? u : s
        } else {
            resolvedTotal = urlTotal ?? statfsTotal
        }

        let resolvedAvailable: Int64?
        if let u = urlAvailable, let s = statfsAvailable {
            // Take the conservative minimum when both report valid space so we never over-report free space.
            resolvedAvailable = min(u, s)
        } else {
            resolvedAvailable = urlAvailable ?? statfsAvailable
        }

        return VolumeCapacityReport(
            totalBytes: resolvedTotal,
            availableBytes: resolvedAvailable,
            urlTotalBytes: urlTotal,
            urlAvailableBytes: urlAvailable,
            statfsTotalBytes: statfsTotal,
            statfsAvailableBytes: statfsAvailable
        )
    }

    public func list(treeId: String) throws -> [VolumeEntry] {
        let (root, token) = try resolveRoot(treeId: treeId)
        try ensureDirectory(root)

        guard let dir = opendir(root.path) else {
            throw PosixVolumeError.posixFailure(operation: "opendir", code: errno)
        }
        defer { _ = closedir(dir) }

        var entries: [VolumeEntry] = []
        while let direntPtr = readdir(dir) {
            let name = withUnsafePointer(to: &direntPtr.pointee.d_name) { namePtr in
                namePtr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }
            let childURL = root.appendingPathComponent(name, isDirectory: false)
            var st = stat()
            guard lstat(childURL.path, &st) == 0 else { continue }
            guard (st.st_mode & S_IFMT) == S_IFREG else { continue }

            let docId = registerDoc(treeId: treeId, mountToken: token, rootURL: root, name: name)
            entries.append(makeEntry(docId: docId, name: name, statInfo: st))
        }
        return entries
    }

    public func openRead(docId: String, bypassCache: Bool) throws -> (any PenVolumeReader)? {
        guard let record = resolveDoc(docId: docId) else { return nil }
        let fileURL = record.rootURL.appendingPathComponent(record.name, isDirectory: false)
        let fd = open(fileURL.path, O_RDONLY | O_NOFOLLOW)
        if fd < 0 {
            if errno == ENOENT || errno == ELOOP {
                return nil
            }
            throw PosixVolumeError.posixFailure(operation: "open(read)", code: errno)
        }

        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            _ = close(fd)
            return nil
        }

        var usedNoCache = false
        if bypassCache {
            var recordedErrno: Int32? = nil
            #if canImport(Darwin)
            if let forced = forceNoCacheErrno {
                usedNoCache = false
                recordedErrno = forced
            } else if fcntl(fd, F_NOCACHE, 1) != -1 {
                usedNoCache = true
            } else {
                usedNoCache = false
                recordedErrno = errno
            }
            #else
            usedNoCache = false
            recordedErrno = ENOTSUP
            #endif
            state.withLock { s in
                s.noCacheAttempts += 1
                if usedNoCache { s.noCacheSuccesses += 1 }
                s.lastReadUsedNoCache = usedNoCache
                s.lastNoCacheErrno = recordedErrno
            }
        }

        return PosixFileReader(fd: fd, usedNoCache: usedNoCache)
    }

    public func createTemp(treeId: String, name: String) throws -> VolumeEntry {
        try validatePlainFilename(name)
        let (root, token) = try resolveRoot(treeId: treeId)
        try ensureDirectory(root)

        if try hasCaseInsensitiveChild(in: root, named: name) {
            throw PosixVolumeError.fileAlreadyExists(name)
        }

        let targetURL = root.appendingPathComponent(name, isDirectory: false)
        let fd = open(targetURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        guard fd >= 0 else {
            let err = errno
            if err == EEXIST {
                throw PosixVolumeError.fileAlreadyExists(name)
            }
            throw PosixVolumeError.posixFailure(operation: "open(createTemp)", code: err)
        }
        var st = stat()
        let statResult = fstat(fd, &st)
        let closeResult = close(fd)
        guard statResult == 0, closeResult == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            _ = unlink(targetURL.path)
            throw PosixVolumeError.posixFailure(operation: "fstat(createTemp)", code: errno)
        }

        let docId = registerDoc(treeId: treeId, mountToken: token, rootURL: root, name: name)
        return makeEntry(docId: docId, name: name, statInfo: st)
    }

    public func writeSynced(docId: String, writer: (_ writeChunk: (Data) throws -> Void) throws -> Void) throws {
        guard let record = resolveDoc(docId: docId) else {
            throw PosixVolumeError.notARegularFile(docId)
        }
        let fileURL = record.rootURL.appendingPathComponent(record.name, isDirectory: false)
        let fd = open(fileURL.path, O_WRONLY | O_TRUNC | O_NOFOLLOW)
        guard fd >= 0 else {
            throw PosixVolumeError.posixFailure(operation: "open(write)", code: errno)
        }

        var closed = false
        defer {
            if !closed {
                _ = close(fd)
            }
        }

        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            throw PosixVolumeError.notARegularFile(record.name)
        }

        try writer { chunk in
            guard !chunk.isEmpty else { return }
            try chunk.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return }
                var offset = 0
                var remaining = rawBuffer.count
                while remaining > 0 {
                    let written = write(fd, base.advanced(by: offset), remaining)
                    if written < 0 {
                        let err = errno
                        if err == EINTR { continue }
                        throw PosixVolumeError.posixFailure(operation: "write", code: err)
                    }
                    if written == 0 {
                        throw PosixVolumeError.posixFailure(operation: "write", code: EIO)
                    }
                    offset += written
                    remaining -= written
                }
            }
        }

        while fsync(fd) != 0 {
            let err = errno
            if err == EINTR { continue }
            throw PosixVolumeError.posixFailure(operation: "fsync", code: err)
        }

        closed = true
        guard close(fd) == 0 else {
            throw PosixVolumeError.posixFailure(operation: "close", code: errno)
        }
    }

    public func rename(docId: String, newName: String) throws -> VolumeEntry? {
        try validatePlainFilename(newName)
        guard let record = resolveDoc(docId: docId) else {
            return nil
        }

        let srcURL = record.rootURL.appendingPathComponent(record.name, isDirectory: false)
        let dstURL = record.rootURL.appendingPathComponent(newName, isDirectory: false)

        // Source must be a regular file (never rename a symlink or directory).
        var srcStat = stat()
        guard lstat(srcURL.path, &srcStat) == 0, (srcStat.st_mode & S_IFMT) == S_IFREG else {
            return nil
        }

        // Refuse overwrite: check both lstat AND case-insensitive directory entries (FAT32 semantics).
        var dstStat = stat()
        if lstat(dstURL.path, &dstStat) == 0 || errno != ENOENT {
            return nil
        }
        if try hasCaseInsensitiveChild(in: record.rootURL, named: newName, excludingExact: record.name) {
            return nil
        }

        // Attempt kernel-atomic non-overwriting rename first (APFS/HFS+), falling back to
        // FileManager.moveItem on filesystems where RENAME_EXCL is unsupported (e.g. FAT32/userfsd).
        #if canImport(Darwin)
        let rc = renamex_np(srcURL.path, dstURL.path, UInt32(RENAME_EXCL))
        if rc != 0 {
            let err = errno
            if err == EEXIST {
                return nil
            }
            if err == ENOTSUP || err == EINVAL || err == EOPNOTSUPP {
                // Re-check destination absence right before non-overwriting FileManager.moveItem.
                var recheck = stat()
                if lstat(dstURL.path, &recheck) == 0 || errno != ENOENT {
                    return nil
                }
                do {
                    try FileManager.default.moveItem(at: srcURL, to: dstURL)
                } catch let nsError as NSError where nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteFileExistsError {
                    return nil
                }
            } else {
                throw PosixVolumeError.posixFailure(operation: "renamex_np", code: err)
            }
        }
        #else
        do {
            try FileManager.default.moveItem(at: srcURL, to: dstURL)
        } catch {
            return nil
        }
        #endif

        // Best-effort parent directory sync (ignore non-fatal EINVAL/ENOTSUP on external FAT32).
        bestEffortSyncDirectory(record.rootURL)

        // Update internal doc record and inspect renamed entry.
        var finalStat = stat()
        guard lstat(dstURL.path, &finalStat) == 0, (finalStat.st_mode & S_IFMT) == S_IFREG else {
            throw RenamedEntryUnavailable(underlying: PosixVolumeError.posixFailure(operation: "lstat(renamed)", code: errno))
        }

        state.withLock { s in
            if var updated = s.docs[docId] {
                updated.name = newName
                s.docs[docId] = updated
            }
        }
        return makeEntry(docId: docId, name: newName, statInfo: finalStat)
    }

    public func delete(docId: String) throws -> Bool {
        guard let record = resolveDoc(docId: docId) else {
            return false
        }
        let fileURL = record.rootURL.appendingPathComponent(record.name, isDirectory: false)
        var st = stat()
        guard lstat(fileURL.path, &st) == 0 else {
            return false
        }
        // Strictly refuse deleting symlinks, directories, or special files.
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            return false
        }
        guard unlink(fileURL.path) == 0 else {
            return false
        }
        state.withLock { _ = $0.docs.removeValue(forKey: docId) }
        return true
    }

    public func freeBytes(treeId: String, entries _: [VolumeEntry]) throws -> Int64? {
        let (root, _) = try resolveRoot(treeId: treeId)
        try ensureDirectory(root)
        return Self.queryCapacity(at: root).availableBytes
    }

    public func totalBytes(treeId: String, entries _: [VolumeEntry]) throws -> Int64? {
        let (root, _) = try resolveRoot(treeId: treeId)
        try ensureDirectory(root)
        return Self.queryCapacity(at: root).totalBytes
    }

    public func readSystemFile(treeId: String, relativePath: String) throws -> Data? {
        guard let segments = systemPathSegments(relativePath) else { return nil }
        let (root, _) = try resolveRoot(treeId: treeId)
        try ensureDirectory(root)

        var current = root
        for (index, segment) in segments.enumerated() {
            let isLast = index == segments.count - 1
            guard let matchedName = try findCaseInsensitiveEntry(in: current, named: segment) else {
                return nil
            }
            let next = current.appendingPathComponent(matchedName)
            var st = stat()
            guard lstat(next.path, &st) == 0 else { return nil }
            let fileType = st.st_mode & S_IFMT
            // Strictly refuse symlinks anywhere in `system/`.
            guard fileType != S_IFLNK else { return nil }
            if isLast {
                guard fileType == S_IFREG else { return nil }
                guard Int64(st.st_size) <= Int64(PendingTapRequests.maxLogBytes) else { return nil }
                let fd = open(next.path, O_RDONLY | O_NOFOLLOW)
                guard fd >= 0 else { return nil }
                defer { _ = close(fd) }
                let limit = PendingTapRequests.maxLogBytes
                var buffer = [UInt8](repeating: 0, count: limit + 1)
                var total = 0
                while total < buffer.count {
                    let remaining = buffer.count - total
                    let n = buffer.withUnsafeMutableBytes { raw -> Int in
                        guard let base = raw.baseAddress else { return 0 }
                        return read(fd, base.advanced(by: total), remaining)
                    }
                    if n < 0 {
                        if errno == EINTR { continue }
                        return nil
                    }
                    if n == 0 { break }
                    total += n
                }
                guard total <= limit else { return nil }
                return Data(buffer[0..<total])
            } else {
                guard fileType == S_IFDIR else { return nil }
                current = next
            }
        }
        return nil
    }

    // MARK: - Helpers

    private func resolveRoot(treeId: String) throws -> (URL, String) {
        if let mount = state.withLock({ $0.mounts[treeId] }) {
            return (mount.rootURL, mount.token)
        }
        if treeId.hasRawPrefix("file://"), let url = URL(string: treeId), url.isFileURL {
            return (url.standardizedFileURL, "url:\(url.standardizedFileURL.path)")
        }
        if treeId.hasRawPrefix("/") {
            let url = URL(fileURLWithPath: treeId).standardizedFileURL
            return (url, "path:\(url.path)")
        }
        throw PosixVolumeError.unknownTree(treeId)
    }

    private func registerDoc(treeId: String, mountToken: String, rootURL: URL, name: String) -> String {
        let docId = "\(mountToken)\u{0}\(name)"
        state.withLock { s in
            s.docs[docId] = DocRecord(treeId: treeId, mountToken: mountToken, rootURL: rootURL, name: name)
        }
        return docId
    }

    private func resolveDoc(docId: String) -> DocRecord? {
        state.withLock { s in
            guard let record = s.docs[docId] else { return nil }
            // If treeId was explicitly mounted, ensure the mount is still active with the same token.
            if let mount = s.mounts[record.treeId] {
                guard mount.token == record.mountToken else { return nil }
            } else if !record.mountToken.hasRawPrefix("url:") && !record.mountToken.hasRawPrefix("path:") {
                // Explicitly mounted tree was unmounted.
                return nil
            }
            return record
        }
    }

    private func ensureDirectory(_ url: URL) throws {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            throw PosixVolumeError.notADirectory(url.path)
        }
    }

    private func validatePlainFilename(_ name: String) throws {
        guard !name.isEmpty,
              name != ".",
              name != "..",
              name.unicodeScalars.allSatisfy({ $0 != "/" && $0 != "\\" && $0.value != 0 })
        else {
            throw PosixVolumeError.invalidFilename(name)
        }
    }

    private func hasCaseInsensitiveChild(in directory: URL, named target: String, excludingExact: String? = nil) throws -> Bool {
        guard let dir = opendir(directory.path) else {
            throw PosixVolumeError.posixFailure(operation: "opendir", code: errno)
        }
        defer { _ = closedir(dir) }
        while let direntPtr = readdir(dir) {
            let entryName = withUnsafePointer(to: &direntPtr.pointee.d_name) { namePtr in
                namePtr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                    String(cString: $0)
                }
            }
            if entryName == "." || entryName == ".." { continue }
            if let excludingExact, entryName.rawScalarEqual(excludingExact) { continue }
            if entryName.caseInsensitiveEqual(target) {
                return true
            }
        }
        return false
    }

    private func findCaseInsensitiveEntry(in directory: URL, named target: String) throws -> String? {
        guard let dir = opendir(directory.path) else { return nil }
        defer { _ = closedir(dir) }
        while let direntPtr = readdir(dir) {
            let entryName = withUnsafePointer(to: &direntPtr.pointee.d_name) { namePtr in
                namePtr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                    String(cString: $0)
                }
            }
            if entryName == "." || entryName == ".." { continue }
            if entryName.caseInsensitiveEqual(target) {
                return entryName
            }
        }
        return nil
    }

    private func makeEntry(docId: String, name: String, statInfo st: stat) -> VolumeEntry {
        #if canImport(Darwin)
        let sec = Int64(st.st_mtimespec.tv_sec)
        let nsec = Int64(st.st_mtimespec.tv_nsec)
        #else
        let sec = Int64(st.st_mtim.tv_sec)
        let nsec = Int64(st.st_mtim.tv_nsec)
        #endif
        let modifiedMs: Int64? = sec > 0 ? (sec &* 1000 &+ nsec / 1_000_000) : nil
        return VolumeEntry(
            id: docId,
            name: name,
            size: Int64(st.st_size),
            supportsRename: true,
            modifiedAt: modifiedMs
        )
    }

    private func bestEffortSyncDirectory(_ directory: URL) {
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { return }
        defer { _ = close(fd) }
        while fsync(fd) != 0 {
            if errno != EINTR { break }
        }
    }

    private final class PosixFileReader: PenVolumeReader {
        let usedNoCache: Bool
        private var fd: Int32

        init(fd: Int32, usedNoCache: Bool) {
            self.fd = fd
            self.usedNoCache = usedNoCache
        }

        deinit {
            close()
        }

        func read(maxBytes: Int) throws -> Data? {
            guard fd >= 0 else { return nil }
            let count = max(1, maxBytes)
            var buffer = [UInt8](repeating: 0, count: count)
            while true {
                let n = buffer.withUnsafeMutableBytes { raw -> Int in
                    guard let base = raw.baseAddress else { return 0 }
                    return Darwin.read(fd, base, count)
                }
                if n < 0 {
                    let err = errno
                    if err == EINTR { continue }
                    throw PosixVolumeError.posixFailure(operation: "read", code: err)
                }
                if n == 0 {
                    return nil
                }
                return Data(buffer[0..<n])
            }
        }

        func close() {
            if fd >= 0 {
                _ = Darwin.close(fd)
                fd = -1
            }
        }
    }
}
