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

/// Diagnostics for synced writes, `F_NOCACHE` read-back, rename verification, and the latest storage failure.
public struct PosixReadBackDiagnostics: Equatable, Hashable, Sendable {
    public let noCacheAttempts: Int
    public let noCacheSuccesses: Int
    public let lastReadUsedNoCache: Bool?
    public let lastNoCacheErrno: Int32?
    public let lastWriteUpdatedInode: Bool?
    public let renameUsedExclusivePrimitive: Bool?
    public let lastRenameUsedLinkAt: Bool?
    public let lastRenameFallbackUsedCoordinator: Bool?
    public let lastError: String?

    public init(
        noCacheAttempts: Int = 0,
        noCacheSuccesses: Int = 0,
        lastReadUsedNoCache: Bool? = nil,
        lastNoCacheErrno: Int32? = nil,
        renameUsedExclusivePrimitive: Bool? = nil,
        lastRenameUsedLinkAt: Bool? = nil,
        lastRenameFallbackUsedCoordinator: Bool? = nil,
        lastError: String? = nil,
        lastWriteUpdatedInode: Bool? = nil
    ) {
        self.noCacheAttempts = noCacheAttempts
        self.noCacheSuccesses = noCacheSuccesses
        self.lastReadUsedNoCache = lastReadUsedNoCache
        self.lastNoCacheErrno = lastNoCacheErrno
        self.lastWriteUpdatedInode = lastWriteUpdatedInode
        self.renameUsedExclusivePrimitive = renameUsedExclusivePrimitive
        self.lastRenameUsedLinkAt = lastRenameUsedLinkAt
        self.lastRenameFallbackUsedCoordinator = lastRenameFallbackUsedCoordinator
        self.lastError = lastError
    }
}

public enum PosixVolumeError: Error, Equatable, Sendable, LocalizedError {
    case unknownTree(String)
    case invalidFilename(String)
    case notADirectory(String)
    case notARegularFile(String)
    case fileAlreadyExists(String)
    case fileIdentityChanged(String)
    case posixFailure(operation: String, code: Int32)

    public var errorDescription: String? {
        switch self {
        case .unknownTree:
            return "Unknown pen volume."
        case .invalidFilename:
            return "Invalid pen filename."
        case .notADirectory:
            return "The pen volume is not an accessible directory."
        case .notARegularFile:
            return "The pen entry is not a regular file."
        case .fileAlreadyExists:
            return "The pen file already exists."
        case .fileIdentityChanged:
            return "The pen file changed during the operation."
        case let .posixFailure(operation, code):
            let detail = String(cString: strerror(code))
            return "Storage error in \(operation): errno \(code) (\(detail))"
        }
    }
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
/// - Pins the volume root directory descriptor (`open(root, O_RDONLY | O_DIRECTORY)`) and executes
///   `openat`/`fstatat`/`renameatx_np`/`unlinkat` strictly relative to the pinned `dirfd`.
/// - Binds every document ID to `(mountToken, st_dev, st_ino, name)` and re-verifies file identity
///   before truncating, reading, finalizing rename, or deleting. A synced write refreshes the inode
///   from the same verified descriptor to account for FAT32 first-cluster allocation.
/// - Capacity via `URLResourceKey.volumeTotalCapacityKey` + `volumeAvailableCapacityKey`
///   cross-checked with POSIX `fstatfs`/`statfs` (never `volumeAvailableCapacityForImportantUsageKey`).
/// - Exclusive staging via `openat(..., O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)` + `fsync(fd)`.
/// - True media read-back via `openat(..., O_RDONLY | O_NOFOLLOW)` + `fcntl(fd, F_NOCACHE, 1)`,
///   retrying `EINTR`, allowing cached fallback only for known unsupported-FS errnos, and surfacing unexpected errors.
/// - Non-overwriting rename uses `renameatx_np(..., RENAME_EXCL)` as the atomic primary primitive
///   (refusing `EEXIST` without fallback). When `RENAME_EXCL` returns `ENOTSUP` or `EINVAL`, tries
///   atomic `linkat` + `unlinkat` (atomic `EEXIST` refusal on any filesystem including APFS).
///   Only when BOTH `RENAME_EXCL` and `linkat` fail with unsupported errors AND `fstatfs` confirms a
///   non-local mount, `msdos`/`exfat` filesystem, or `lifs`/`userfs` with `MNT_REMOVABLE` set,
///   falls back under `mutationLock` + `NSFileCoordinator` after `fstatat(ENOENT)`, a case-insensitive
///   scan, and a stage `(st_dev, st_ino)` recheck. Other local mounts fail closed.
public final class PosixPenVolume: PenVolume, @unchecked Sendable {
    private final class PinnedDirectory: @unchecked Sendable {
        let fd: Int32
        let revoked = LockedBox(false)
        let closed = DispatchGroup()
        #if canImport(Darwin)
        // Mount and unmount wait for registration and close, including from foreground callers.
        private static let watchQueue = DispatchQueue(
            label: "PenLibraryCore.mount-watch",
            qos: .userInteractive,
            attributes: .concurrent
        )
        private var watcher: (any DispatchSourceFileSystemObject)?

        func watchForRevocation(notify: @escaping @Sendable () -> Void) {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.revoke, .delete],
                queue: Self.watchQueue
            )
            let fd = self.fd
            let registered = DispatchSemaphore(value: 0)
            let closed = self.closed
            let revoked = self.revoked
            source.setEventHandler {
                let firstEvent = revoked.withLock { value in
                    guard !value else { return false }
                    value = true
                    return true
                }
                // Run notifications off the watch queue so unmount can wait for the cancel handler.
                if firstEvent { DispatchQueue.global().async(execute: notify) }
            }
            source.setRegistrationHandler { registered.signal() }
            source.setCancelHandler {
                _ = Darwin.close(fd)
                closed.leave()
            }
            watcher = source
            source.activate()
            registered.wait()
        }
        #endif

        init(fd: Int32) {
            self.fd = fd
            closed.enter()
        }

        deinit {
            #if canImport(Darwin)
            if let watcher {
                // The cancel handler closes the descriptor after libdispatch stops watching it.
                watcher.cancel()
                return
            }
            _ = Darwin.close(fd)
            #elseif canImport(Glibc)
            _ = Glibc.close(fd)
            #endif
            closed.leave()
        }
    }

    private struct FileIdentity: Equatable, Hashable {
        let dev: dev_t
        let ino: ino_t

        init(_ st: stat, inode: ino_t? = nil) {
            self.dev = st.st_dev
            self.ino = inode ?? st.st_ino
        }
    }

    private struct MountRecord {
        let token: String
        let rootURL: URL
        let dir: PinnedDirectory?
        let openErrno: Int32?
    }

    private struct DocRecord {
        let treeId: String
        let mountToken: String
        var name: String
        var identity: FileIdentity

        func matchesLocation(treeId: String, mountToken: String, name: String) -> Bool {
            self.treeId == treeId && self.mountToken == mountToken && self.name.rawScalarEqual(name)
        }
    }

    private struct State {
        var onMountRevoked: (@Sendable (String) -> Void)?
        var mounts: [String: MountRecord] = [:]
        var docs: [String: DocRecord] = [:]
        var noCacheAttempts: Int = 0
        var noCacheSuccesses: Int = 0
        var lastReadUsedNoCache: Bool? = nil
        var lastNoCacheErrno: Int32? = nil
        var lastWriteUpdatedInode: Bool? = nil
        var renameUsedExclusivePrimitive: Bool? = nil
        var lastRenameUsedLinkAt: Bool? = nil
        var lastRenameFallbackUsedCoordinator: Bool? = nil
        var lastError: String? = nil
    }

    private static let fat32FallbackAllowedFilesystemTypes: Set<String> = [
        "msdos",
        "exfat",
    ]

    private let state = LockedBox(State())
    private let mutationLock = NSLock()
    private let forceNoCacheErrno: Int32?
    private let forceRenameExclErrno: Int32?
    private let forceLinkAtErrno: Int32?
    private let forceFilesystemTypeName: String?
    private let forceMountFlags: UInt32?
    private let onAfterConflictScanBeforeSourceStat: (@Sendable () -> Void)?
    private let onBeforePostRenameStat: (@Sendable () -> Void)?
    #if DEBUG
    private let simulatedInode: (@Sendable (stat) -> ino_t)?
    #endif

    /// - Parameters:
    ///   - forceNoCacheErrno: Test-only hook to simulate `fcntl(F_NOCACHE)` returning an errno (e.g. `ENOTSUP` or `EIO`).
    ///   - forceRenameExclErrno: Test-only hook to simulate `renameatx_np(RENAME_EXCL)` returning an errno (e.g. `ENOTSUP` or `EIO`).
    public convenience init(
        forceNoCacheErrno: Int32? = nil,
        forceRenameExclErrno: Int32? = nil
    ) {
        self.init(
            forceNoCacheErrno: forceNoCacheErrno,
            forceRenameExclErrno: forceRenameExclErrno,
            forceLinkAtErrno: nil,
            forceFilesystemTypeName: nil,
            forceMountFlags: nil,
            onAfterConflictScanBeforeSourceStat: nil,
            onBeforePostRenameStat: nil
        )
    }

    internal init(
        forceNoCacheErrno: Int32? = nil,
        forceRenameExclErrno: Int32? = nil,
        forceLinkAtErrno: Int32? = nil,
        forceFilesystemTypeName: String? = nil,
        forceMountFlags: UInt32? = nil,
        onAfterConflictScanBeforeSourceStat: (@Sendable () -> Void)? = nil,
        onBeforePostRenameStat: (@Sendable () -> Void)? = nil,
        simulatedInode: (@Sendable (stat) -> ino_t)? = nil
    ) {
        self.forceNoCacheErrno = forceNoCacheErrno
        self.forceRenameExclErrno = forceRenameExclErrno
        self.forceLinkAtErrno = forceLinkAtErrno
        self.forceFilesystemTypeName = forceFilesystemTypeName
        self.forceMountFlags = forceMountFlags
        self.onAfterConflictScanBeforeSourceStat = onAfterConflictScanBeforeSourceStat
        self.onBeforePostRenameStat = onBeforePostRenameStat
        #if DEBUG
        self.simulatedInode = simulatedInode
        #endif
    }

    deinit {
        state.withLock { s in
            s.mounts.removeAll()
            s.docs.removeAll()
        }
    }

    public var readBackDiagnostics: PosixReadBackDiagnostics {
        state.withLock { s in
            PosixReadBackDiagnostics(
                noCacheAttempts: s.noCacheAttempts,
                noCacheSuccesses: s.noCacheSuccesses,
                lastReadUsedNoCache: s.lastReadUsedNoCache,
                lastNoCacheErrno: s.lastNoCacheErrno,
                renameUsedExclusivePrimitive: s.renameUsedExclusivePrimitive,
                lastRenameUsedLinkAt: s.lastRenameUsedLinkAt,
                lastRenameFallbackUsedCoordinator: s.lastRenameFallbackUsedCoordinator,
                lastError: s.lastError,
                lastWriteUpdatedInode: s.lastWriteUpdatedInode
            )
        }
    }

    /// Read-only filesystem type, flags, local bit, and removable bit for a mounted `treeId`.
    public func volumeFilesystemSummary(treeId: String) -> String? {
        guard let dir = state.withLock({ $0.mounts[treeId]?.dir }),
              let info = try? filesystemInfo(dirfd: dir.fd, recordDiagnostic: false)
        else {
            return nil
        }
        let isLocal = (info.flags & UInt32(MNT_LOCAL)) != 0
        let isRemovable = (info.flags & UInt32(MNT_REMOVABLE)) != 0
        let flagsHex = String(info.flags, radix: 16)
        return "\(info.typeName) (flags=0x\(flagsHex), local=\(isLocal), removable=\(isRemovable))"
    }

    /// Notifies the caller on a background queue when a pinned mount receives a vnode revoke or delete.
    public var onMountRevoked: (@Sendable (String) -> Void)? {
        get { state.withLock { $0.onMountRevoked } }
        set { state.withLock { $0.onMountRevoked = newValue } }
    }

    public func isMountRevoked(treeId: String) -> Bool {
        state.withLock { $0.mounts[treeId]?.dir?.revoked.withLock { $0 } ?? false }
    }

    /// Registers and pins a mounted pen root directory under `treeId`. Re-mounting under the same `treeId`
    /// rotates the mount token and re-pins the directory descriptor so stale document IDs cannot match.
    public func mount(treeId: String, at rootURL: URL) {
        let normalized = rootURL.standardizedFileURL
        let token = UUID().uuidString.lowercased()
        let (dir, openErr) = Self.openPinnedDirectory(at: normalized)
        if let openErr { posixFailure("open(root)", code: openErr) }
        state.withLock { s in
            s.mounts[treeId] = MountRecord(token: token, rootURL: normalized, dir: dir, openErrno: openErr)
            #if canImport(Darwin)
            dir?.watchForRevocation { [weak self] in
                let notify = self?.state.withLock { s in
                    s.mounts[treeId]?.token == token ? s.onMountRevoked : nil
                }
                notify?(treeId)
            }
            #endif
        }
    }

    /// Returns `true` when `treeId` is already mounted with a live pinned directory descriptor
    /// matching `expectedURL` (when provided) so callers can reuse the existing mount without
    /// rotating its mount token or invalidating in-flight document IDs.
    public func isMountHealthy(treeId: String, expectedURL: URL? = nil) -> Bool {
        guard let mount = state.withLock({ $0.mounts[treeId] }),
              let dir = mount.dir,
              !dir.revoked.withLock({ $0 })
        else {
            return false
        }
        var pinnedStat = stat()
        guard fstat(dir.fd, &pinnedStat) == 0,
              (pinnedStat.st_mode & S_IFMT) == S_IFDIR
        else {
            return false
        }
        let targetURL = (expectedURL ?? mount.rootURL).standardizedFileURL
        var pathStat = stat()
        guard stat(targetURL.path, &pathStat) == 0,
              (pathStat.st_mode & S_IFMT) == S_IFDIR,
              FileIdentity(pathStat) == FileIdentity(pinnedStat)
        else {
            return false
        }
        // Probe the same relative open used by inventory, without enumerating the directory.
        let probe = openAtRetryingEINTR(dir.fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard probe >= 0 else { return false }
        _ = close(probe)
        return !dir.revoked.withLock { $0 }
    }

    /// Returns the currently mounted token for `treeId`, if mounted.
    public func mountToken(for treeId: String) -> String? {
        state.withLock { $0.mounts[treeId]?.token }
    }

    /// Returns all currently mounted `treeId`s.
    public var mountedTreeIds: Set<String> {
        state.withLock { Set($0.mounts.keys) }
    }

    public func unmount(treeId: String) {
        unmount(treeId: treeId, ifTokenMatches: nil)
    }

    /// Unmounts `treeId` only when its currently mounted token matches `expectedToken`
    /// (or unconditionally when `expectedToken == nil`), preventing a retired lease from
    /// unmounting a newer mount registered under the same `treeId`.
    public func unmount(treeId: String, ifTokenMatches expectedToken: String?) {
        let closed: DispatchGroup? = state.withLock { s in
            if let expectedToken, let current = s.mounts[treeId], current.token != expectedToken {
                s.lastError = "unmount(identityMismatch)"
                return nil
            }
            let closed = s.mounts.removeValue(forKey: treeId)?.dir?.closed
            s.docs = s.docs.filter { $0.value.treeId != treeId }
            return closed
        }
        // Existing filesystem operations may still hold the directory. Wait outside the volume
        // lock for the last reference and the source's cancel handler before ending its scope.
        closed?.wait()
    }

    /// Queries volume total and available capacity using `URLResourceValues`
    /// (`volumeTotalCapacityKey`, `volumeAvailableCapacityKey`) cross-checked with POSIX `statfs`.
    /// Never uses `volumeAvailableCapacityForImportantUsageKey`.
    public static func queryCapacity(at url: URL) -> VolumeCapacityReport {
        queryCapacity(at: url, dirfd: nil)
    }

    private static func queryCapacity(
        at url: URL,
        dirfd: Int32?,
        onStatfsFailure: (Int32) -> Void = { _ in }
    ) -> VolumeCapacityReport {
        var freshURL = url
        freshURL.removeAllCachedResourceValues()
        let resourceValues = try? freshURL.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
        ])
        let urlTotal: Int64? = resourceValues?.volumeTotalCapacity.flatMap { $0 > 0 ? Int64($0) : nil }
        let urlAvailable: Int64? = resourceValues?.volumeAvailableCapacity.flatMap { $0 >= 0 ? Int64($0) : nil }

        var statfsTotal: Int64? = nil
        var statfsAvailable: Int64? = nil
        var fs = statfs()
        let statfsOk: Bool
        if let dirfd, dirfd >= 0 {
            statfsOk = fstatfs(dirfd, &fs) == 0
        } else {
            statfsOk = statfs(url.path, &fs) == 0
        }
        if statfsOk {
            let blockSize = UInt64(fs.f_bsize)
            let (rawTotal, totalOverflow) = blockSize.multipliedReportingOverflow(by: UInt64(fs.f_blocks))
            let totalClamped = totalOverflow ? Int64.max : Int64(min(rawTotal, UInt64(Int64.max)))
            if totalClamped > 0 {
                statfsTotal = totalClamped
            }
            let (rawAvail, availOverflow) = blockSize.multipliedReportingOverflow(by: UInt64(fs.f_bavail))
            let availClamped = availOverflow ? Int64.max : Int64(min(rawAvail, UInt64(Int64.max)))
            statfsAvailable = max(0, availClamped)
        } else {
            onStatfsFailure(errno)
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
        let (_, token, dir) = try resolveMount(treeId: treeId)
        let names = try readDirectoryNames(dirfd: dir.fd)

        var entries: [VolumeEntry] = []
        for name in names {
            var st = stat()
            guard fstatat(dir.fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
                posixFailure("fstatat(list)", code: errno)
                continue
            }
            guard (st.st_mode & S_IFMT) == S_IFREG else { continue }

            let docId = registerDoc(treeId: treeId, mountToken: token, name: name, statInfo: st)
            entries.append(makeEntry(docId: docId, name: name, statInfo: st))
        }
        return entries
    }

    public func containsDestination(treeId: String, entry: CatalogEntry) throws -> Bool {
        let (_, _, dir) = try resolveMount(treeId: treeId)
        // FAT filesystems may resolve aliases that are absent from directory listings.
        for name in [entry.filename, entry.legacyFilename].compactMap({ $0 }) {
            try validatePlainFilename(name, operation: "checkDestination")
            var info = stat()
            if fstatat(dir.fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return true }
            if errno != ENOENT { throw posixFailure("fstatat(checkDestination)", code: errno) }
        }
        let names = try readDirectoryNames(dirfd: dir.fd)
        return names.contains { entry.occupiesDestination(name: $0) }
    }

    public func openRead(docId: String, bypassCache: Bool) throws -> (any PenVolumeReader)? {
        guard let (record, dir) = resolveDoc(docId: docId, operation: "openRead") else { return nil }
        let fd = openAtRetryingEINTR(dir.fd, record.name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            let err = errno
            let failure = posixFailure("openat(read)", code: err)
            if err == ENOENT || err == ELOOP {
                return nil
            }
            throw failure
        }

        var st = stat()
        guard fstat(fd, &st) == 0 else {
            let err = errno
            _ = close(fd)
            posixFailure("fstat(read)", code: err)
            return nil
        }
        guard (st.st_mode & S_IFMT) == S_IFREG,
              documentIdentity(st) == record.identity
        else {
            _ = close(fd)
            recordFailure("openRead(identityMismatch)")
            return nil
        }

        var usedNoCache = false
        if bypassCache {
            var recordedErrno: Int32? = nil
            #if canImport(Darwin)
            if let forced = forceNoCacheErrno {
                if Self.isUnsupportedNoCacheErrno(forced) {
                    usedNoCache = false
                    recordedErrno = forced
                } else {
                    state.withLock { s in
                        s.noCacheAttempts += 1
                        s.lastReadUsedNoCache = false
                        s.lastNoCacheErrno = forced
                    }
                    _ = close(fd)
                    throw posixFailure("fcntl(F_NOCACHE)", code: forced)
                }
            } else {
                while true {
                    if fcntl(fd, F_NOCACHE, 1) != -1 {
                        usedNoCache = true
                        break
                    }
                    let err = errno
                    if err == EINTR { continue }
                    if Self.isUnsupportedNoCacheErrno(err) {
                        usedNoCache = false
                        recordedErrno = err
                        break
                    }
                    state.withLock { s in
                        s.noCacheAttempts += 1
                        s.lastReadUsedNoCache = false
                        s.lastNoCacheErrno = err
                    }
                    _ = close(fd)
                    throw posixFailure("fcntl(F_NOCACHE)", code: err)
                }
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

        return PosixFileReader(fd: fd, usedNoCache: usedNoCache) { [weak self] operation, code in
            self?.posixFailure(operation, code: code)
        }
    }

    public func createTemp(treeId: String, name: String) throws -> VolumeEntry {
        try validatePlainFilename(name, operation: "createTemp")
        return try withMutationLock {
            let (_, token, dir) = try resolveMount(treeId: treeId)

            if try hasCaseInsensitiveChild(in: dir.fd, named: name) {
                posixFailure("createTemp", code: EEXIST)
                throw PosixVolumeError.fileAlreadyExists(name)
            }

            let fd = openAtRetryingEINTR(dir.fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode: 0o644)
            guard fd >= 0 else {
                let err = errno
                let failure = posixFailure("openat(createTemp)", code: err)
                if err == EEXIST {
                    throw PosixVolumeError.fileAlreadyExists(name)
                }
                throw failure
            }
            var st = stat()
            let statResult = fstat(fd, &st)
            let statErr = statResult == 0 ? 0 : errno
            let closeResult = close(fd)
            let closeErr = closeResult == 0 ? 0 : errno
            guard statResult == 0, closeResult == 0, (st.st_mode & S_IFMT) == S_IFREG else {
                _ = unlinkat(dir.fd, name, 0)
                let code = statResult != 0 ? statErr : (closeResult != 0 ? closeErr : EIO)
                let operation = statResult == 0 && closeResult != 0 ? "close(createTemp)" : "fstat(createTemp)"
                throw posixFailure(operation, code: code)
            }

            let docId = registerDoc(treeId: treeId, mountToken: token, name: name, statInfo: st)
            return makeEntry(docId: docId, name: name, statInfo: st)
        }
    }

    public func writeSynced(docId: String, writer: (_ writeChunk: (Data) throws -> Void) throws -> Void) throws {
        guard let (record, dir) = resolveDoc(docId: docId, operation: "writeSynced") else {
            throw PosixVolumeError.notARegularFile(docId)
        }
        // Open WITHOUT O_TRUNC so we never truncate a replaced file before verifying (st_dev, st_ino).
        let fd = openAtRetryingEINTR(dir.fd, record.name, O_WRONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            throw posixFailure("openat(write)", code: errno)
        }

        var closed = false
        var verifiedForWrite = false
        var refreshedIdentity = false
        defer {
            if !closed {
                if verifiedForWrite && !refreshedIdentity {
                    // Best-effort refresh from the already-verified open descriptor on error/cancel
                    // so FAT32 first-cluster inode reallocation does not strand the staged .part file.
                    refreshIdentityFromVerifiedDescriptorBestEffort(fd: fd, docId: docId, expected: record)
                }
                _ = close(fd)
            }
        }

        var st = stat()
        guard fstat(fd, &st) == 0 else {
            posixFailure("fstat(write)", code: errno)
            throw PosixVolumeError.notARegularFile(record.name)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            recordFailure("writeSynced(identityMismatch)")
            throw PosixVolumeError.notARegularFile(record.name)
        }
        guard documentIdentity(st) == record.identity else {
            recordFailure("writeSynced(identityMismatch)")
            throw PosixVolumeError.fileIdentityChanged(record.name)
        }
        verifiedForWrite = true

        while ftruncate(fd, 0) != 0 {
            let err = errno
            if err == EINTR { continue }
            throw posixFailure("ftruncate", code: err)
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
                        throw posixFailure("write", code: err)
                    }
                    if written == 0 {
                        throw posixFailure("write", code: EIO)
                    }
                    offset += written
                    remaining -= written
                }
            }
        }

        while fsync(fd) != 0 {
            let err = errno
            if err == EINTR { continue }
            throw posixFailure("fsync", code: err)
        }

        // FAT32 can assign a new inode when the first cluster is allocated. Only the
        // descriptor we verified before truncating can authorize this identity change.
        var postStat = stat()
        guard fstat(fd, &postStat) == 0 else {
            throw posixFailure("fstat(afterWrite)", code: errno)
        }
        guard (postStat.st_mode & S_IFMT) == S_IFREG, postStat.st_dev == record.identity.dev else {
            recordFailure("writeSynced(identityMismatch)")
            throw PosixVolumeError.fileIdentityChanged(record.name)
        }
        let newIdentity = documentIdentity(postStat)
        try state.withLock { s in
            guard var current = s.docs[docId],
                  current.matchesLocation(treeId: record.treeId, mountToken: record.mountToken, name: record.name),
                  current.identity == record.identity,
                  s.mounts[record.treeId]?.token == record.mountToken
            else {
                s.lastError = "writeSynced(identityMismatch)"
                throw PosixVolumeError.fileIdentityChanged(record.name)
            }
            let inodeChanged = newIdentity != record.identity
            if inodeChanged {
                // A concurrent list may have seen the new inode before fsync completed.
                s.docs = s.docs.filter { id, candidate in
                    id == docId || candidate.identity != newIdentity ||
                        !candidate.matchesLocation(treeId: record.treeId, mountToken: record.mountToken, name: record.name)
                }
            }
            current.identity = newIdentity
            s.docs[docId] = current
            s.lastWriteUpdatedInode = inodeChanged
        }
        refreshedIdentity = true

        closed = true
        guard close(fd) == 0 else {
            throw posixFailure("close", code: errno)
        }
    }

    private func refreshIdentityFromVerifiedDescriptorBestEffort(fd: Int32, docId: String, expected record: DocRecord) {
        var postStat = stat()
        guard fstat(fd, &postStat) == 0,
              (postStat.st_mode & S_IFMT) == S_IFREG,
              postStat.st_dev == record.identity.dev
        else { return }
        let newIdentity = documentIdentity(postStat)
        state.withLock { s in
            guard var current = s.docs[docId],
                  current.matchesLocation(treeId: record.treeId, mountToken: record.mountToken, name: record.name),
                  current.identity == record.identity,
                  s.mounts[record.treeId]?.token == record.mountToken
            else { return }
            let inodeChanged = newIdentity != record.identity
            if inodeChanged {
                s.docs = s.docs.filter { id, candidate in
                    id == docId || candidate.identity != newIdentity ||
                        !candidate.matchesLocation(treeId: record.treeId, mountToken: record.mountToken, name: record.name)
                }
            }
            current.identity = newIdentity
            s.docs[docId] = current
            s.lastWriteUpdatedInode = inodeChanged
        }
    }

    public func rename(docId: String, newName: String) throws -> VolumeEntry? {
        try validatePlainFilename(newName, operation: "rename")
        return try withMutationLock {
            guard let (record, dir) = resolveDoc(docId: docId, operation: "rename") else {
                return nil
            }
            if record.name.rawScalarEqual(newName) {
                posixFailure("rename", code: EEXIST)
                return nil
            }

            // Scan for case-variant collisions across case-sensitive & FAT32 filesystems FIRST.
            // Exact-name collisions proceed to renameatx_np(..., RENAME_EXCL) so the kernel refuses them atomically.
            if try hasCaseInsensitiveVariant(in: dir.fd, named: newName, excludingExactNames: [record.name, newName]) {
                posixFailure("rename", code: EEXIST)
                return nil
            }

            onAfterConflictScanBeforeSourceStat?()

            // Re-verify source is still the exact regular file (st_dev, st_ino) right before renameatx_np(RENAME_EXCL).
            var srcStat = stat()
            guard fstatat(dir.fd, record.name, &srcStat, AT_SYMLINK_NOFOLLOW) == 0 else {
                posixFailure("fstatat(rename)", code: errno)
                return nil
            }
            guard (srcStat.st_mode & S_IFMT) == S_IFREG,
                  documentIdentity(srcStat) == record.identity
            else {
                recordFailure("rename(identityMismatch)")
                return nil
            }

            #if canImport(Darwin)
            let rc: Int32
            let err: Int32
            if let forced = forceRenameExclErrno {
                rc = -1
                err = forced
            } else {
                rc = renameatx_np(dir.fd, record.name, dir.fd, newName, UInt32(RENAME_EXCL))
                err = rc == 0 ? 0 : errno
            }

            if rc == 0 {
                state.withLock {
                    $0.renameUsedExclusivePrimitive = true
                    $0.lastRenameUsedLinkAt = false
                    $0.lastRenameFallbackUsedCoordinator = nil
                }
            } else if err == EEXIST {
                // Atomic kernel refusal: never fall back on EEXIST!
                posixFailure("renameatx_np", code: err)
                state.withLock {
                    $0.renameUsedExclusivePrimitive = true
                    $0.lastRenameUsedLinkAt = false
                    $0.lastRenameFallbackUsedCoordinator = nil
                }
                return nil
            } else if err == ENOTSUP || err == EINVAL {
                // Step 1: Try atomic hard-link (`linkat`) + `unlinkat`.
                // `linkat` atomically fails with EEXIST if `newName` already exists without ever overwriting.
                let linkRc: Int32
                let linkErr: Int32
                #if DEBUG
                if let forcedLink = forceLinkAtErrno {
                    linkRc = -1
                    linkErr = forcedLink
                } else {
                    linkRc = linkat(dir.fd, record.name, dir.fd, newName, 0)
                    linkErr = linkRc == 0 ? 0 : errno
                }
                #else
                linkRc = linkat(dir.fd, record.name, dir.fd, newName, 0)
                linkErr = linkRc == 0 ? 0 : errno
                #endif

                if linkRc == 0 {
                    while unlinkat(dir.fd, record.name, 0) != 0 {
                        let unlinkErr = errno
                        if unlinkErr == EINTR { continue }
                        if unlinkErr == ENOENT { break }
                        throw RenamedEntryUnavailable(underlying: posixFailure("unlinkat(linkatFallback)", code: unlinkErr))
                    }
                    state.withLock {
                        $0.renameUsedExclusivePrimitive = true
                        $0.lastRenameUsedLinkAt = true
                        $0.lastRenameFallbackUsedCoordinator = false
                    }
                } else if linkErr == EEXIST {
                    posixFailure("linkat", code: linkErr)
                    state.withLock {
                        $0.renameUsedExclusivePrimitive = true
                        $0.lastRenameUsedLinkAt = true
                        $0.lastRenameFallbackUsedCoordinator = false
                    }
                    return nil
                } else if linkErr == ENOTSUP || linkErr == EPERM || linkErr == EINVAL {
                    // Step 2: Hard links are unsupported by this filesystem (e.g. FAT32/exFAT/userfs).
                    // Require a non-local mount, msdos/exfat, or removable lifs/userfs.
                    guard try isEligibleForCoordinatedFat32Fallback(dirfd: dir.fd) else {
                        throw posixFailure("renameatx_np", code: err)
                    }

                    let mountRootURL = state.withLock { $0.mounts[record.treeId]?.rootURL }
                    guard let rootURL = mountRootURL else {
                        recordFailure("rename(identityMismatch)")
                        throw PosixVolumeError.unknownTree(record.treeId)
                    }

                    // Coordinate writing both stage and destination URLs with Files/userfsd alongside
                    // mutationLock, fstatat(ENOENT), case-insensitive directory scan, stage (st_dev, st_ino)
                    // recheck, and renameat.
                    let stageURL = rootURL.appendingPathComponent(record.name, isDirectory: false)
                    let destURL = rootURL.appendingPathComponent(newName, isDirectory: false)
                    let coordinator = NSFileCoordinator(filePresenter: nil)
                    var coordError: NSError?
                    var fallbackOutcome: Result<Bool, Error> = .success(false)
                    var coordinatorRan = false

                    coordinator.coordinate(
                        writingItemAt: stageURL,
                        options: .forMoving,
                        writingItemAt: destURL,
                        options: .forReplacing,
                        error: &coordError
                    ) { _, _ in
                        coordinatorRan = true
                        do {
                            var dstStat = stat()
                            if fstatat(dir.fd, newName, &dstStat, AT_SYMLINK_NOFOLLOW) == 0 {
                                self.posixFailure("renameFallback", code: EEXIST)
                                fallbackOutcome = .success(false)
                                return
                            }
                            let statErr = errno
                            guard statErr == ENOENT else {
                                fallbackOutcome = .failure(self.posixFailure("fstatat(renameFallback)", code: statErr))
                                return
                            }
                            if try self.hasCaseInsensitiveChild(in: dir.fd, named: newName, excludingExact: record.name) {
                                self.posixFailure("renameFallback", code: EEXIST)
                                fallbackOutcome = .success(false)
                                return
                            }
                            var recheckSrc = stat()
                            guard fstatat(dir.fd, record.name, &recheckSrc, AT_SYMLINK_NOFOLLOW) == 0 else {
                                self.posixFailure("fstatat(renameFallback)", code: errno)
                                fallbackOutcome = .success(false)
                                return
                            }
                            guard (recheckSrc.st_mode & S_IFMT) == S_IFREG,
                                  self.documentIdentity(recheckSrc) == record.identity
                            else {
                                self.recordFailure("rename(identityMismatch)")
                                fallbackOutcome = .success(false)
                                return
                            }
                            guard renameat(dir.fd, record.name, dir.fd, newName) == 0 else {
                                let renameErr = errno
                                let failure = self.posixFailure("renameat", code: renameErr)
                                if renameErr == EEXIST {
                                    fallbackOutcome = .success(false)
                                    return
                                }
                                fallbackOutcome = .failure(failure)
                                return
                            }
                            fallbackOutcome = .success(true)
                        } catch {
                            fallbackOutcome = .failure(error)
                        }
                    }

                    if let coordError {
                        throw posixFailure("NSFileCoordinator(renameFallback)", code: Int32(coordError.code))
                    }
                    guard coordinatorRan else {
                        throw posixFailure("NSFileCoordinator(renameFallback)", code: ECANCELED)
                    }
                    state.withLock {
                        $0.renameUsedExclusivePrimitive = false
                        $0.lastRenameUsedLinkAt = false
                        $0.lastRenameFallbackUsedCoordinator = true
                    }
                    let moved = try fallbackOutcome.get()
                    guard moved else { return nil }
                } else {
                    // Unexpected linkat failure (e.g. EIO, ENOSPC, EACCES) -> fail closed!
                    throw posixFailure("linkat", code: linkErr)
                }
            } else {
                // Never fall back for unexpected errors (e.g. EIO, EACCES, EXDEV).
                throw posixFailure("renameatx_np", code: err)
            }
            #else
            var dstStat = stat()
            if fstatat(dir.fd, newName, &dstStat, AT_SYMLINK_NOFOLLOW) == 0 {
                posixFailure("rename", code: EEXIST)
                return nil
            }
            if errno != ENOENT {
                posixFailure("fstatat(rename)", code: errno)
                return nil
            }
            if try hasCaseInsensitiveChild(in: dir.fd, named: newName, excludingExact: record.name) {
                posixFailure("rename", code: EEXIST)
                return nil
            }
            guard renameat(dir.fd, record.name, dir.fd, newName) == 0 else {
                let renameErr = errno
                let failure = posixFailure("renameat", code: renameErr)
                if renameErr == EEXIST { return nil }
                throw failure
            }
            state.withLock { $0.renameUsedExclusivePrimitive = false }
            #endif

            // Best-effort parent directory sync on pinned dirfd (ignore non-fatal EINVAL/ENOTSUP on FAT32).
            bestEffortSyncDirectory(dirfd: dir.fd)

            onBeforePostRenameStat?()

            var finalStat = stat()
            guard fstatat(dir.fd, newName, &finalStat, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw RenamedEntryUnavailable(underlying: posixFailure("fstatat(renamed)", code: errno))
            }
            guard (finalStat.st_mode & S_IFMT) == S_IFREG else {
                recordFailure("rename(identityMismatch)")
                throw RenamedEntryUnavailable(underlying: PosixVolumeError.notARegularFile(newName))
            }

            let newIdentity = documentIdentity(finalStat)
            guard newIdentity == record.identity else {
                recordFailure("rename(identityMismatch)")
                throw RenamedEntryUnavailable(underlying: PosixVolumeError.fileIdentityChanged(newName))
            }
            state.withLock { s in
                if var updated = s.docs[docId] {
                    updated.name = newName
                    updated.identity = newIdentity
                    s.docs[docId] = updated
                }
            }
            return makeEntry(docId: docId, name: newName, statInfo: finalStat)
        }
    }

    public func delete(docId: String) throws -> Bool {
        withMutationLock { deleteLocked(docId: docId) }
    }

    private func deleteLocked(docId: String) -> Bool {
        guard let (record, dir) = resolveDoc(docId: docId, operation: "delete") else {
            return false
        }
        var st = stat()
        guard fstatat(dir.fd, record.name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
            posixFailure("fstatat(delete)", code: errno)
            return false
        }
        // Strictly refuse deleting symlinks, directories, special files, or a different inode.
        guard (st.st_mode & S_IFMT) == S_IFREG,
              documentIdentity(st) == record.identity
        else {
            recordFailure("delete(identityMismatch)")
            return false
        }
        guard unlinkat(dir.fd, record.name, 0) == 0 else {
            posixFailure("unlinkat(delete)", code: errno)
            return false
        }
        bestEffortSyncDirectory(dirfd: dir.fd)
        state.withLock { _ = $0.docs.removeValue(forKey: docId) }
        return true
    }

    #if DEBUG
    public enum DebugStagingCleanupError: Error {
        case busy
    }

    public func debugOrphanedStagingFileCount(treeId: String, mountToken: String) throws -> Int {
        try debugStagingFiles(treeId: treeId, mountToken: mountToken).count
    }

    /// The caller holds the storage operation gate and provides a live transfer-busy check.
    public func debugRemoveOrphanedStagingFiles(
        treeId: String,
        mountToken: String,
        isBusy: () -> Bool
    ) throws -> Int {
        try withMutationLock {
            guard !isBusy() else { throw DebugStagingCleanupError.busy }
            let files = try debugStagingFiles(treeId: treeId, mountToken: mountToken)
            var removed = 0
            for file in files {
                let docId = registerDoc(treeId: treeId, mountToken: mountToken, name: file.name, statInfo: file.status)
                if deleteLocked(docId: docId) { removed += 1 }
            }
            return removed
        }
    }

    private func debugStagingFiles(treeId: String, mountToken: String) throws -> [(name: String, status: stat)] {
        guard let mount = state.withLock({ $0.mounts[treeId] }),
              mount.token == mountToken,
              let dir = mount.dir
        else {
            throw PosixVolumeError.unknownTree(treeId)
        }

        var files: [(name: String, status: stat)] = []
        for name in try readDirectoryNames(dirfd: dir.fd)
            where name.hasRawPrefix(".tiptoi-manager-") && name.hasRawSuffix(".part") {
            var st = stat()
            if fstatat(dir.fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0, (st.st_mode & S_IFMT) == S_IFREG {
                files.append((name, st))
            }
        }
        return files
    }
    #endif

    public func freeBytes(treeId: String, entries _: [VolumeEntry]) throws -> Int64? {
        let (root, _, dir) = try resolveMount(treeId: treeId)
        return Self.queryCapacity(at: root, dirfd: dir.fd) {
            posixFailure("fstatfs(capacity)", code: $0)
        }.availableBytes
    }

    public func totalBytes(treeId: String, entries _: [VolumeEntry]) throws -> Int64? {
        let (root, _, dir) = try resolveMount(treeId: treeId)
        return Self.queryCapacity(at: root, dirfd: dir.fd) {
            posixFailure("fstatfs(capacity)", code: $0)
        }.totalBytes
    }

    public func readSystemFile(treeId: String, relativePath: String) throws -> Data? {
        guard let segments = systemPathSegments(relativePath) else { return nil }
        let (_, _, rootDir) = try resolveMount(treeId: treeId)

        var currentFd = rootDir.fd
        var ownedFds: [Int32] = []
        defer {
            for fd in ownedFds {
                _ = close(fd)
            }
        }

        for (index, segment) in segments.enumerated() {
            let isLast = index == segments.count - 1
            guard let matchedName = try findCaseInsensitiveEntry(in: currentFd, named: segment) else {
                return nil
            }
            var st = stat()
            guard fstatat(currentFd, matchedName, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
                posixFailure("fstatat(readSystemFile)", code: errno)
                return nil
            }
            let fileType = st.st_mode & S_IFMT
            // Strictly refuse symlinks anywhere in `system/`.
            guard fileType != S_IFLNK else { return nil }
            if isLast {
                guard fileType == S_IFREG else { return nil }
                guard Int64(st.st_size) <= Int64(PendingTapRequests.maxLogBytes) else { return nil }
                let fd = openAtRetryingEINTR(currentFd, matchedName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                guard fd >= 0 else {
                    posixFailure("openat(readSystemFile)", code: errno)
                    return nil
                }
                defer { _ = close(fd) }
                var openStat = stat()
                guard fstat(fd, &openStat) == 0 else {
                    posixFailure("fstat(readSystemFile)", code: errno)
                    return nil
                }
                guard (openStat.st_mode & S_IFMT) == S_IFREG,
                      Int64(openStat.st_size) <= Int64(PendingTapRequests.maxLogBytes)
                else { return nil }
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
                        let err = errno
                        if err == EINTR { continue }
                        posixFailure("read(systemFile)", code: err)
                        return nil
                    }
                    if n == 0 { break }
                    total += n
                }
                guard total <= limit else { return nil }
                return Data(buffer[0..<total])
            } else {
                guard fileType == S_IFDIR else { return nil }
                let nextFd = openAtRetryingEINTR(currentFd, matchedName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard nextFd >= 0 else {
                    posixFailure("openat(readSystemFile directory)", code: errno)
                    return nil
                }
                ownedFds.append(nextFd)
                currentFd = nextFd
            }
        }
        return nil
    }

    // MARK: - Helpers

    // Keep diagnostic context limited to fixed operation names and POSIX error codes.
    private func recordFailure(_ summary: String) {
        state.withLock { $0.lastError = summary }
    }

    @discardableResult
    private func posixFailure(_ operation: String, code: Int32) -> PosixVolumeError {
        let failure = PosixVolumeError.posixFailure(operation: operation, code: code)
        recordFailure(failure.localizedDescription)
        return failure
    }

    private static func isUnsupportedNoCacheErrno(_ code: Int32) -> Bool {
        code == ENOTSUP
    }

    private func filesystemInfo(dirfd: Int32, recordDiagnostic: Bool = true) throws -> (typeName: String, flags: UInt32) {
        var sfs = statfs()
        guard fstatfs(dirfd, &sfs) == 0 else {
            let err = errno
            if recordDiagnostic {
                throw posixFailure("fstatfs", code: err)
            }
            throw PosixVolumeError.posixFailure(operation: "fstatfs", code: err)
        }
        let realType = withUnsafePointer(to: &sfs.f_fstypename) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) {
                String(cString: $0).lowercased()
            }
        }
        let realFlags = sfs.f_flags
        #if DEBUG
        let typeName = forceFilesystemTypeName?.lowercased() ?? realType
        let flags = forceMountFlags ?? realFlags
        return (typeName, flags)
        #else
        return (realType, realFlags)
        #endif
    }

    private func isEligibleForCoordinatedFat32Fallback(dirfd: Int32) throws -> Bool {
        let info = try filesystemInfo(dirfd: dirfd)
        let isNonLocal = (info.flags & UInt32(MNT_LOCAL)) == 0
        let isFatFilesystem = Self.fat32FallbackAllowedFilesystemTypes.contains(info.typeName)
        let isRemovable = (info.flags & UInt32(MNT_REMOVABLE)) != 0
        let isRemovableUserFilesystem = isRemovable && (info.typeName == "lifs" || info.typeName == "userfs")
        return isNonLocal || isFatFilesystem || isRemovableUserFilesystem
    }

    private static func openPinnedDirectory(at url: URL) -> (PinnedDirectory?, Int32?) {
        while true {
            let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if fd < 0 {
                let err = errno
                if err == EINTR { continue }
                return (nil, err)
            }
            var st = stat()
            let statResult = fstat(fd, &st)
            guard statResult == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
                let err = statResult == 0 ? ENOTDIR : errno
                _ = close(fd)
                return (nil, err)
            }
            return (PinnedDirectory(fd: fd), nil)
        }
    }

    private func resolveMount(treeId: String) throws -> (URL, String, PinnedDirectory) {
        if let mount = state.withLock({ $0.mounts[treeId] }) {
            if let dir = mount.dir {
                return (mount.rootURL, mount.token, dir)
            }
            let err = mount.openErrno ?? ENOTDIR
            let failure = posixFailure("open(root)", code: err)
            if err == ENOTDIR || err == ELOOP || err == ENOENT {
                throw PosixVolumeError.notADirectory(mount.rootURL.path)
            }
            throw failure
        }

        let implicit: (URL, String)?
        if treeId.hasRawPrefix("file://"), let url = URL(string: treeId), url.isFileURL {
            let normalized = url.standardizedFileURL
            implicit = (normalized, "url:\(normalized.path)")
        } else if treeId.hasRawPrefix("/") {
            let normalized = URL(fileURLWithPath: treeId).standardizedFileURL
            implicit = (normalized, "path:\(normalized.path)")
        } else {
            implicit = nil
        }

        guard let (url, token) = implicit else {
            recordFailure("resolveMount(unknownTree)")
            throw PosixVolumeError.unknownTree(treeId)
        }
        let (dir, openErr) = Self.openPinnedDirectory(at: url)
        guard let dir else {
            let err = openErr ?? ENOTDIR
            let failure = posixFailure("open(root)", code: err)
            if err == ENOTDIR || err == ELOOP || err == ENOENT {
                throw PosixVolumeError.notADirectory(url.path)
            }
            throw failure
        }
        return state.withLock { s in
            if let existing = s.mounts[treeId], let existingDir = existing.dir {
                return (existing.rootURL, existing.token, existingDir)
            }
            s.mounts[treeId] = MountRecord(token: token, rootURL: url, dir: dir, openErrno: nil)
            return (url, token, dir)
        }
    }

    private func documentIdentity(_ st: stat) -> FileIdentity {
        #if DEBUG
        return FileIdentity(st, inode: simulatedInode?(st))
        #else
        return FileIdentity(st)
        #endif
    }

    private func registerDoc(treeId: String, mountToken: String, name: String, statInfo st: stat) -> String {
        let identity = documentIdentity(st)
        let baseId = "\(mountToken)\u{0}\(identity.dev):\(identity.ino)\u{0}\(name)"
        return state.withLock { s in
            func matches(_ record: DocRecord) -> Bool {
                record.identity == identity && record.matchesLocation(treeId: treeId, mountToken: mountToken, name: name)
            }
            if let existing = s.docs[baseId], matches(existing) {
                return baseId
            }
            if let existing = s.docs.first(where: { matches($0.value) }) {
                return existing.key
            }

            // A refreshed record can still own the ID formed from its old inode.
            let docId = s.docs[baseId] == nil ? baseId : "\(baseId)\u{0}\(UUID())"
            s.docs[docId] = DocRecord(treeId: treeId, mountToken: mountToken, name: name, identity: identity)
            return docId
        }
    }

    private func resolveDoc(docId: String, operation: String) -> (DocRecord, PinnedDirectory)? {
        state.withLock { s in
            guard let record = s.docs[docId],
                  let mount = s.mounts[record.treeId],
                  mount.token == record.mountToken,
                  let dir = mount.dir
            else {
                s.lastError = "\(operation)(identityMismatch)"
                return nil
            }
            return (record, dir)
        }
    }

    private func openAtRetryingEINTR(_ dirfd: Int32, _ name: String, _ flags: Int32, mode: mode_t = 0) -> Int32 {
        while true {
            let fd: Int32
            if (flags & O_CREAT) != 0 {
                fd = openat(dirfd, name, flags, mode)
            } else {
                fd = openat(dirfd, name, flags)
            }
            if fd < 0 && errno == EINTR { continue }
            return fd
        }
    }

    private func readDirectoryNames(dirfd: Int32) throws -> [String] {
        // Open an independent open file description for "." on the pinned dirfd so concurrent
        // directory scans never share a seek cursor or traverse paths from `/`.
        let scanFd = openAtRetryingEINTR(dirfd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard scanFd >= 0 else {
            throw posixFailure("openat(.)", code: errno)
        }
        guard let dir = fdopendir(scanFd) else {
            let err = errno
            _ = close(scanFd)
            throw posixFailure("fdopendir", code: err)
        }
        defer { _ = closedir(dir) }

        var names: [String] = []
        while true {
            errno = 0
            guard let direntPtr = readdir(dir) else {
                let err = errno
                if err != 0 { posixFailure("readdir", code: err) }
                break
            }
            let name = withUnsafePointer(to: &direntPtr.pointee.d_name) { namePtr in
                namePtr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." { continue }
            names.append(name)
        }
        return names
    }

    private func validatePlainFilename(_ name: String, operation: String) throws {
        guard !name.isEmpty,
              name != ".",
              name != "..",
              name.unicodeScalars.allSatisfy({ $0 != "/" && $0 != "\\" && $0.value != 0 })
        else {
            recordFailure("\(operation)(invalidFilename)")
            throw PosixVolumeError.invalidFilename(name)
        }
    }

    private func hasCaseInsensitiveChild(in dirfd: Int32, named target: String, excludingExact: String? = nil) throws -> Bool {
        for entryName in try readDirectoryNames(dirfd: dirfd) {
            if let excludingExact, entryName.rawScalarEqual(excludingExact) { continue }
            if entryName.caseInsensitiveEqual(target) {
                return true
            }
        }
        return false
    }

    private func hasCaseInsensitiveVariant(in dirfd: Int32, named target: String, excludingExactNames: [String]) throws -> Bool {
        for entryName in try readDirectoryNames(dirfd: dirfd) {
            if excludingExactNames.contains(where: { entryName.rawScalarEqual($0) }) { continue }
            if entryName.caseInsensitiveEqual(target) {
                return true
            }
        }
        return false
    }

    private func findCaseInsensitiveEntry(in dirfd: Int32, named target: String) throws -> String? {
        guard let names = try? readDirectoryNames(dirfd: dirfd) else { return nil }
        for entryName in names {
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

    private func bestEffortSyncDirectory(dirfd: Int32) {
        guard dirfd >= 0 else { return }
        while fsync(dirfd) != 0 {
            let err = errno
            if err == EINTR { continue }
            if err != EINVAL && err != ENOTSUP { posixFailure("fsync(dir)", code: err) }
            break
        }
    }

    private func withMutationLock<R>(_ body: () throws -> R) rethrows -> R {
        mutationLock.lock()
        defer { mutationLock.unlock() }
        return try body()
    }

    private final class PosixFileReader: PenVolumeReader {
        let usedNoCache: Bool
        private var fd: Int32
        private let onFailure: (String, Int32) -> Void

        init(fd: Int32, usedNoCache: Bool, onFailure: @escaping (String, Int32) -> Void) {
            self.fd = fd
            self.usedNoCache = usedNoCache
            self.onFailure = onFailure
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
                    onFailure("read", err)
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
                if Darwin.close(fd) != 0 { onFailure("close(read)", errno) }
                fd = -1
            }
        }
    }
}
