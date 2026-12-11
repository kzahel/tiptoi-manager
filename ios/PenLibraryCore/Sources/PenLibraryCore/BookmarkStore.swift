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
    /// so replugging a pen later can still reconnect without re-prompting.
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
