import Foundation

public enum BookmarkStoreError: Error, Equatable, Sendable, LocalizedError {
    case bookmarkCreationFailed(String)
    case bookmarkNotFound(String)
    case bookmarkResolutionFailed(String)
    case securityScopedAccessDenied(String)

    public var errorDescription: String? {
        switch self {
        case .bookmarkCreationFailed(let message):
            return "Could not persist folder bookmark: \(message)"
        case .bookmarkNotFound(let id):
            return "Saved folder bookmark '\(id)' was not found."
        case .bookmarkResolutionFailed(let message):
            return "Could not resolve saved folder bookmark: \(message)"
        case .securityScopedAccessDenied(let path):
            return "Security-scoped access was denied for \(path)."
        }
    }
}

/// Persisted metadata and opaque security-scoped bookmark blob for one granted USB volume folder.
/// Never contains raw pen serial numbers.
public struct SavedBookmark: Equatable, Hashable, Codable, Sendable {
    public let id: String
    public let displayName: String
    public let bookmarkData: Data
    public let savedAt: Int64
    public let lastResolvedAt: Int64?

    public init(
        id: String,
        displayName: String,
        bookmarkData: Data,
        savedAt: Int64,
        lastResolvedAt: Int64? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.bookmarkData = bookmarkData
        self.savedAt = savedAt
        self.lastResolvedAt = lastResolvedAt
    }
}

/// Platform bridge abstracting `URL.bookmarkData`, `URL(resolvingBookmarkData:)`, and
/// `startAccessingSecurityScopedResource` / `stopAccessingSecurityScopedResource`.
public protocol BookmarkPlatformBridge: Sendable {
    func createBookmarkData(for url: URL) throws -> Data
    func resolveBookmarkData(_ data: Data) throws -> (url: URL, isStale: Bool)
    func startAccessing(_ url: URL) -> Bool
    func stopAccessing(_ url: URL)
}

/// Real Foundation bookmark bridge matching Slice 1 verified iOS behavior (`url.bookmarkData(options: [])`).
public struct FoundationBookmarkBridge: BookmarkPlatformBridge, Sendable {
    public init() {}

    public func createBookmarkData(for url: URL) throws -> Data {
        do {
            return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            throw BookmarkStoreError.bookmarkCreationFailed(error.localizedDescription)
        }
    }

    public func resolveBookmarkData(_ data: Data) throws -> (url: URL, isStale: Bool) {
        do {
            var stale = false
            let url = try URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
            return (url, stale)
        } catch {
            throw BookmarkStoreError.bookmarkResolutionFailed(error.localizedDescription)
        }
    }

    public func startAccessing(_ url: URL) -> Bool {
        url.startAccessingSecurityScopedResource()
    }

    public func stopAccessing(_ url: URL) {
        url.stopAccessingSecurityScopedResource()
    }
}

/// RAII token guaranteeing balanced `stopAccessingSecurityScopedResource()` calls without double-stops.
public final class SecurityScopedAccess: @unchecked Sendable {
    public let url: URL
    public let didStartAccess: Bool
    private let bridge: any BookmarkPlatformBridge
    private let active: LockedBox<Bool>

    init(url: URL, didStartAccess: Bool, bridge: any BookmarkPlatformBridge) {
        self.url = url
        self.didStartAccess = didStartAccess
        self.bridge = bridge
        self.active = LockedBox(didStartAccess)
    }

    deinit {
        end()
    }

    public func end() {
        let shouldStop = active.withLock { isActive -> Bool in
            guard isActive else { return false }
            isActive = false
            return true
        }
        if shouldStop {
            bridge.stopAccessing(url)
        }
    }
}

/// Result of resolving one saved bookmark for zero-tap auto-reconnect.
public struct ResolvedBookmark: Sendable {
    public let id: String
    public let url: URL
    public let wasStale: Bool
    public let access: SecurityScopedAccess

    public init(id: String, url: URL, wasStale: Bool, access: SecurityScopedAccess) {
        self.id = id
        self.url = url
        self.wasStale = wasStale
        self.access = access
    }
}

/// App-private persistence and lifecycle manager for iOS security-scoped folder bookmarks.
/// Supports zero-tap reconnect on app relaunch and physical unplug/replug, stale bookmark refresh,
/// and balanced `startAccessingSecurityScopedResource` / `stopAccessingSecurityScopedResource`.
public final class BookmarkStore: @unchecked Sendable {
    private let fileURL: URL
    private let bridge: any BookmarkPlatformBridge
    private let clock: @Sendable () -> Int64
    private let state = LockedBox<[SavedBookmark]>([])
    private let ioLock = NSLock()

    public init(
        fileURL: URL,
        bridge: any BookmarkPlatformBridge = FoundationBookmarkBridge(),
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.fileURL = fileURL
        self.bridge = bridge
        self.clock = clock
    }

    public var all: [SavedBookmark] {
        state.withLock { $0 }
    }

    public func load() {
        ioLock.lock()
        defer { ioLock.unlock() }
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SavedBookmark].self, from: data)
        else {
            state.withLock { $0 = [] }
            return
        }
        state.withLock { $0 = decoded }
    }

    /// Creates and persists a security-scoped bookmark for `url` under `id` (or a new UUID).
    @discardableResult
    public func saveBookmark(
        for url: URL,
        id: String? = nil,
        displayName: String? = nil
    ) throws -> SavedBookmark {
        ioLock.lock()
        defer { ioLock.unlock() }
        let data = try bridge.createBookmarkData(for: url)
        let now = clock()
        let resolvedId = id ?? UUID().uuidString.lowercased()
        let name = displayName ?? (url.lastPathComponent.isEmpty ? "tiptoi" : url.lastPathComponent)
        let record = SavedBookmark(
            id: resolvedId,
            displayName: name,
            bookmarkData: data,
            savedAt: now,
            lastResolvedAt: now
        )
        var current = state.withLock { $0 }
        current.removeAll { $0.id == resolvedId }
        current.insert(record, at: 0) // Most recently granted first for zero-tap reconnect priority.
        try persistLocked(current)
        state.withLock { $0 = current }
        return record
    }

    public func removeBookmark(id: String) throws {
        ioLock.lock()
        defer { ioLock.unlock() }
        var current = state.withLock { $0 }
        current.removeAll { $0.id == id }
        try persistLocked(current)
        state.withLock { $0 = current }
    }

    /// Resolves a specific saved bookmark and acquires balanced security-scoped access.
    /// Automatically refreshes and persists the bookmark data if the OS reports it as stale.
    public func resolve(
        id: String,
        requireSecurityScopedAccess: Bool = false
    ) throws -> ResolvedBookmark {
        ioLock.lock()
        defer { ioLock.unlock() }
        guard let existing = state.withLock({ $0.first(where: { $0.id == id }) }) else {
            throw BookmarkStoreError.bookmarkNotFound(id)
        }
        return try resolveLocked(existing, requireSecurityScopedAccess: requireSecurityScopedAccess)
    }

    /// Executes `body` while holding balanced security-scoped access for the resolved bookmark,
    /// guaranteeing `stopAccessingSecurityScopedResource()` even if `body` throws.
    public func withScopedAccess<T>(
        id: String,
        requireSecurityScopedAccess: Bool = false,
        _ body: (URL) throws -> T
    ) throws -> T {
        let resolved = try resolve(id: id, requireSecurityScopedAccess: requireSecurityScopedAccess)
        defer { resolved.access.end() }
        return try body(resolved.url)
    }

    /// Attempts to resolve saved bookmarks in most-recent-first order for zero-tap auto-reconnect.
    /// Unmounted or temporarily unavailable bookmarks are skipped cleanly without deleting them,
    /// so replugging a pen later can still reconnect without re-prompting. A registered mount
    /// must use `ActivePenMountRegistry.prepareReconnectMount` to serialize scope replacement.
    public func resolveAvailableForReconnect(requireSecurityScopedAccess: Bool = false) -> [ResolvedBookmark] {
        ioLock.lock()
        defer { ioLock.unlock() }
        let saved = state.withLock { $0 }
        var resolved: [ResolvedBookmark] = []
        for record in saved {
            if let item = try? resolveLocked(record, requireSecurityScopedAccess: requireSecurityScopedAccess) {
                resolved.append(item)
            }
        }
        return resolved
    }

    // MARK: - Internal helpers

    private func resolveLocked(
        _ record: SavedBookmark,
        requireSecurityScopedAccess: Bool
    ) throws -> ResolvedBookmark {
        let (url, isStale) = try bridge.resolveBookmarkData(record.bookmarkData)
        let didStart = bridge.startAccessing(url)
        if requireSecurityScopedAccess && !didStart {
            throw BookmarkStoreError.securityScopedAccessDenied(url.path)
        }
        let access = SecurityScopedAccess(url: url, didStartAccess: didStart, bridge: bridge)

        if isStale, let refreshedData = try? bridge.createBookmarkData(for: url) {
            let now = clock()
            let updated = SavedBookmark(
                id: record.id,
                displayName: record.displayName,
                bookmarkData: refreshedData,
                savedAt: record.savedAt,
                lastResolvedAt: now
            )
            var current = state.withLock { $0 }
            if let idx = current.firstIndex(where: { $0.id == record.id }) {
                current[idx] = updated
                try? persistLocked(current)
                state.withLock { $0 = current }
            }
        }

        return ResolvedBookmark(id: record.id, url: url, wasStale: isStale, access: access)
    }

    private func persistLocked(_ bookmarks: [SavedBookmark]) throws {
        let data = try JSONEncoder().encode(bookmarks)
        try atomicWriteFile(data: data, to: fileURL)
    }
}

// MARK: - Active Pen Mount Registry & Reference-Counted Leases

/// Reference-counted lease keeping a mounted `PosixPenVolume` and its `SecurityScopedAccess` alive
/// while an admitted transfer is queued or executing. Idempotent on `release()` and safe on `deinit`.
public final class PenMountLease: @unchecked Sendable {
    private let releaseAction: LockedBox<(@Sendable () -> Void)?>

    init(_ releaseAction: @escaping @Sendable () -> Void) {
        self.releaseAction = LockedBox(releaseAction)
    }

    public func release() {
        let action = releaseAction.withLock { current -> (@Sendable () -> Void)? in
            let next = current
            current = nil
            return next
        }
        action?()
    }

    deinit {
        release()
    }
}

/// Coordinates mounted `PosixPenVolume` instances and their `SecurityScopedAccess` tokens across
/// foreground bookmark reconnects, folder picker grants, pen switches, and in-flight transfers.
/// - Reuses an already-healthy mount for the same `treeId` + URL without rotating document IDs.
/// - Keeps retired mounts + security scopes alive until every in-flight transfer lease finishes,
///   then unmounts the pinned `dirfd` and ends the security scope cleanly.
public final class ActivePenMountRegistry: @unchecked Sendable {
    private struct MountEntry {
        let id: UUID
        let treeId: String
        let mountToken: String?
        let url: URL
        var access: SecurityScopedAccess?
        var inFlightCount: Int
        var retired: Bool
    }

    private struct State {
        var currentTreeId: String? = nil
        var entries: [String: MountEntry] = [:]
        var retiredEntries: [UUID: MountEntry] = [:]
    }

    /// Result of atomically preparing a mount for bookmark reconnect under the registry lock.
    public enum ReconnectMountOutcome: Equatable, Sendable {
        case reusedHealthy
        case mountedFresh(mountToken: String?)
        case deferredBusy
    }

    public let volume: PosixPenVolume
    private let state = LockedBox(State())
    private let onAllLeasesDrained: LockedBox<(@Sendable () -> Void)?> = LockedBox(nil)

    public init(volume: PosixPenVolume) {
        self.volume = volume
    }

    public func setOnAllLeasesDrained(_ handler: (@Sendable () -> Void)?) {
        onAllLeasesDrained.withLock { $0 = handler }
    }

    public var currentTreeId: String? {
        state.withLock { $0.currentTreeId }
    }

    public func hasActiveTransfers(for treeId: String? = nil) -> Bool {
        state.withLock { s in
            hasActiveTransfersLocked(for: treeId, state: s)
        }
    }

    public func inFlightTransferCount(for treeId: String) -> Int {
        state.withLock { s in
            let activeCount = s.entries[treeId]?.inFlightCount ?? 0
            let retiredCount = s.retiredEntries.values
                .filter { $0.treeId == treeId }
                .reduce(0) { $0 + $1.inFlightCount }
            return activeCount + retiredCount
        }
    }

    public var trackedTreeIds: Set<String> {
        state.withLock { s in
            var ids = Set(s.entries.keys)
            for entry in s.retiredEntries.values {
                ids.insert(entry.treeId)
            }
            return ids
        }
    }

    /// Returns `true` if `treeId` is already tracked and its underlying POSIX mount is healthy at `url`.
    public func isTrackedAndHealthy(treeId: String, expectedURL: URL? = nil) -> Bool {
        let isTracked = state.withLock { $0.entries[treeId] != nil }
        guard isTracked else { return false }
        return volume.isMountHealthy(treeId: treeId, expectedURL: expectedURL)
    }

    /// Reuses a healthy mount or tears down an idle stale mount before resolving its bookmark.
    /// Keep the lease check, scope teardown, and replacement mount serialized so a retiring scope
    /// cannot revoke a fresh userfsd mount at the same path.
    public func prepareReconnectMount(
        treeId: String,
        resolve: () throws -> ResolvedBookmark
    ) rethrows -> ReconnectMountOutcome {
        try state.withLock { s in
            if let existing = s.entries[treeId], !existing.retired,
               volume.isMountHealthy(treeId: treeId, expectedURL: existing.url) {
                return .reusedHealthy
            }
            guard !hasActiveTransfersLocked(for: treeId, state: s) else { return .deferredBusy }

            if s.currentTreeId == treeId { s.currentTreeId = nil }
            if let stale = s.entries.removeValue(forKey: treeId) {
                tearDown(stale)
            }
            let resolved = try resolve()
            let entry = mount(treeId: treeId, url: resolved.url, access: resolved.access)
            s.entries[treeId] = entry
            return .mountedFresh(mountToken: entry.mountToken)
        }
    }

    /// Tears down idle mounts that a folder pick replaces before the caller opens the picker scope
    /// or resolves the new bookmark. The caller serializes folder picks and reconnects on its worker.
    /// A lease at the picked URL must drain before the new scope can be opened at that URL.
    public func prepareForFolderPick(at url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return state.withLock { s in
            let sameURL = s.entries.values.filter { $0.url.path == path }
            guard sameURL.allSatisfy({ $0.inFlightCount == 0 }),
                  !s.retiredEntries.values.contains(where: { $0.url.path == path })
            else { return false }

            var idleTrees = Set(sameURL.map(\.treeId))
            if let current = s.currentTreeId, s.entries[current]?.inFlightCount == 0 {
                idleTrees.insert(current)
            }
            for treeId in idleTrees {
                if s.currentTreeId == treeId { s.currentTreeId = nil }
                retireLocked(treeId: treeId, state: &s)
            }
            return true
        }
    }

    /// Promotes an already-prepared `treeId` to current, preserving leases on the previous mount.
    public func promoteCurrent(treeId: String) {
        state.withLock { s in
            guard s.entries[treeId] != nil else { return }
            if let previous = s.currentTreeId, previous != treeId {
                retireLocked(treeId: previous, state: &s)
            }
            s.currentTreeId = treeId
        }
    }

    /// Registers a `treeId` that the caller has already mounted on `volume` (e.g. immediately after
    /// probing a fresh bookmark) without rotating its `mountToken`, retiring any previous `currentTreeId`.
    /// If an existing entry for `treeId` still holds active leases, it is moved into pending-release
    /// retired storage so its lease count and security scope remain intact until its last lease releases.
    public func adoptMounted(treeId: String, url: URL, access: SecurityScopedAccess?) {
        let newToken = volume.mountToken(for: treeId)
        state.withLock { s in
            if let previous = s.currentTreeId, previous != treeId {
                retireLocked(treeId: previous, state: &s)
            }
            if var staleSame = s.entries.removeValue(forKey: treeId) {
                if staleSame.inFlightCount == 0 {
                    staleSame.access?.end()
                } else {
                    staleSame.retired = true
                    s.retiredEntries[staleSame.id] = staleSame
                }
            }
            s.entries[treeId] = MountEntry(
                id: UUID(),
                treeId: treeId,
                mountToken: newToken,
                url: url.standardizedFileURL,
                access: access,
                inFlightCount: 0,
                retired: false
            )
            s.currentTreeId = treeId
        }
    }

    /// Result of activating a pen folder mount.
    public enum ActivationOutcome: Equatable, Sendable {
        case reusedHealthyMount
        case mountedFresh
        case deferredBusySameTree
    }

    /// Activates `treeId` at `url` with optional `access`.
    /// - If `treeId` is already mounted and healthy at `url`, reuses the existing mount without
    ///   rotating `mountToken` or dropping its active `SecurityScopedAccess` (ending the duplicate `access`).
    /// - If `treeId` is unhealthy but still has in-flight transfers, returns `.deferredBusySameTree`
    ///   (and ends the unused `access`) so in-flight transfers are never interrupted.
    /// - If switching from another pen `oldTreeId != treeId`, retires `oldTreeId` immediately when
    ///   idle (unmount + end access), or defers unmount + access end until its active leases drain.
    @discardableResult
    public func activate(
        treeId: String,
        url: URL,
        access: SecurityScopedAccess?
    ) -> ActivationOutcome {
        let normalized = url.standardizedFileURL

        return state.withLock { s in
            if var existing = s.entries[treeId],
               volume.isMountHealthy(treeId: treeId, expectedURL: normalized) {
                if existing.access == nil {
                    existing.access = access
                } else {
                    access?.end()
                }
                existing.retired = false
                s.entries[treeId] = existing
                if let previous = s.currentTreeId, previous != treeId {
                    retireLocked(treeId: previous, state: &s)
                }
                s.currentTreeId = treeId
                return .reusedHealthyMount
            }

            guard !hasActiveTransfersLocked(for: treeId, state: s) else {
                access?.end()
                return .deferredBusySameTree
            }

            if let previous = s.currentTreeId, previous != treeId {
                retireLocked(treeId: previous, state: &s)
            }
            if let stale = s.entries.removeValue(forKey: treeId) {
                tearDown(stale)
            }
            s.entries[treeId] = mount(treeId: treeId, url: normalized, access: access)
            s.currentTreeId = treeId
            return .mountedFresh
        }
    }

    /// Retires the specified `treeId` (or all tracked mounts when `treeId == nil`).
    /// Idle mounts are unmounted and their `SecurityScopedAccess` ended immediately;
    /// mounts with active transfer leases remain alive until those leases release.
    public func retire(treeId: String? = nil) {
        state.withLock { s in
            if let treeId {
                if s.currentTreeId == treeId { s.currentTreeId = nil }
                retireLocked(treeId: treeId, state: &s)
            } else {
                s.currentTreeId = nil
                for target in Array(s.entries.keys) {
                    retireLocked(treeId: target, state: &s)
                }
            }
        }
    }

    /// Acquires a reference-counted transfer lease for `treeId`, keeping its pinned `dirfd` and
    /// `SecurityScopedAccess` alive until the returned `PenMountLease` is released or deallocated.
    public func acquireLease(for treeId: String) -> PenMountLease {
        let entryId: UUID? = state.withLock { s in
            guard var entry = s.entries[treeId] else { return nil }
            entry.inFlightCount += 1
            s.entries[treeId] = entry
            return entry.id
        }
        guard let entryId else {
            return PenMountLease {}
        }
        return PenMountLease { [weak self] in
            self?.releaseLease(entryId: entryId, treeId: treeId)
        }
    }

    private func releaseLease(entryId: UUID, treeId: String) {
        let allDrained = state.withLock { s in
            if var entry = s.entries[treeId], entry.id == entryId {
                entry.inFlightCount -= 1
                if entry.inFlightCount == 0 && entry.retired {
                    s.entries.removeValue(forKey: treeId)
                    tearDown(entry)
                } else {
                    s.entries[treeId] = entry
                }
            } else if var retired = s.retiredEntries[entryId] {
                retired.inFlightCount -= 1
                if retired.inFlightCount == 0 {
                    s.retiredEntries.removeValue(forKey: entryId)
                    retired.access?.end()
                } else {
                    s.retiredEntries[entryId] = retired
                }
            } else {
                return false
            }

            return !hasActiveTransfersLocked(for: nil, state: s)
        }
        if allDrained {
            onAllLeasesDrained.withLock { $0 }?()
        }
    }

    private func hasActiveTransfersLocked(for treeId: String?, state s: State) -> Bool {
        if let treeId {
            if (s.entries[treeId]?.inFlightCount ?? 0) > 0 {
                return true
            }
            return s.retiredEntries.values.contains { $0.treeId == treeId && $0.inFlightCount > 0 }
        }
        if s.entries.values.contains(where: { $0.inFlightCount > 0 }) {
            return true
        }
        return s.retiredEntries.values.contains(where: { $0.inFlightCount > 0 })
    }

    private func retireLocked(treeId: String, state s: inout State) {
        guard var entry = s.entries[treeId] else { return }
        if entry.inFlightCount == 0 {
            s.entries.removeValue(forKey: treeId)
            tearDown(entry)
        } else {
            entry.retired = true
            s.entries[treeId] = entry
        }
    }

    private func tearDown(_ entry: MountEntry) {
        volume.unmount(treeId: entry.treeId, ifTokenMatches: entry.mountToken)
        entry.access?.end()
    }

    private func mount(treeId: String, url: URL, access: SecurityScopedAccess?) -> MountEntry {
        volume.mount(treeId: treeId, at: url)
        return MountEntry(
            id: UUID(),
            treeId: treeId,
            mountToken: volume.mountToken(for: treeId),
            url: url.standardizedFileURL,
            access: access,
            inFlightCount: 0,
            retired: false
        )
    }
}
