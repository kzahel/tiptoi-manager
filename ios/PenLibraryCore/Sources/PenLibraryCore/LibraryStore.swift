import Foundation

public enum LibraryStoreError: Error, Equatable, Sendable, LocalizedError {
    case emptyCatalog
    case saveFailed

    public var errorDescription: String? {
        switch self {
        case .emptyCatalog:
            return "The catalog contained no supported content."
        case .saveFailed:
            return "Could not save the catalog."
        }
    }
}

public struct LibraryState: Equatable, Sendable {
    public let catalog: [CatalogEntry]
    public let metadataNotice: String?
    public let unavailableCatalogs: Set<CatalogLanguage>
    public let pendingPublisherPages: Set<String>
    public let demoMode: Bool

    public init(
        catalog: [CatalogEntry] = [],
        metadataNotice: String? = nil,
        unavailableCatalogs: Set<CatalogLanguage> = [],
        pendingPublisherPages: Set<String> = [],
        demoMode: Bool = false
    ) {
        self.catalog = catalog
        self.metadataNotice = metadataNotice
        self.unavailableCatalogs = unavailableCatalogs
        self.pendingPublisherPages = pendingPublisherPages
        self.demoMode = demoMode
    }
}

/// Manages the offline-cached `tiptoi2.csv` audio catalog, anonymous `de_DE` publisher metadata,
/// on-demand publisher detail pages (7-day freshness, attempt-once per session), cover caches,
/// local cover overrides, and the read-only Demo library overlay.
public final class LibraryStore: @unchecked Sendable {
    public let directory: URL
    public let metadata: BookMetadataStore
    public let covers: CoverCache
    public let coverOverrides: CoverOverrides
    public let state = ObservableValue(LibraryState())

    private let transport: any HttpTransport
    private let demoCopy: DemoCopy
    private let lock = NSRecursiveLock()
    private var realCatalog: [CatalogEntry] = []

    public init(
        directory: URL,
        metadata: BookMetadataStore,
        transport: any HttpTransport = SecureHttpTransport(),
        covers: CoverCache? = nil,
        coverOverrides: CoverOverrides? = nil,
        demoCopy: DemoCopy = .english
    ) {
        self.directory = directory
        self.metadata = metadata
        self.transport = transport
        self.covers = covers ?? CoverCache(directory: directory.appendingPathComponent("covers", isDirectory: true), transport: transport)
        self.coverOverrides = coverOverrides ?? CoverOverrides(directory: directory.appendingPathComponent("cover-overrides", isDirectory: true))
        self.demoCopy = demoCopy
    }

    public var catalog: [CatalogEntry] {
        state.value.catalog
    }

    private var catalogFile: URL {
        directory.appendingPathComponent("catalog.csv", isDirectory: false)
    }

    public func load() {
        coverOverrides.load()
        metadata.loadCached()
        if FileManager.default.fileExists(atPath: catalogFile.path),
           let data = try? Data(contentsOf: catalogFile),
           let parsed = try? Catalog.parse(data) {
            updateCatalog(parsed)
        }
    }

    public func setDemo(_ enabled: Bool) {
        withLock {
            let current = state.value
            state.publish(LibraryState(
                catalog: enabled ? DemoLibrary.entries : realCatalog,
                metadataNotice: current.metadataNotice,
                unavailableCatalogs: current.unavailableCatalogs,
                pendingPublisherPages: current.pendingPublisherPages,
                demoMode: enabled
            ))
        }
    }

    /// Refreshes `tiptoi2.csv` and publisher metadata for selected live `CatalogLanguage`s.
    /// Languages without an anonymous feed are never requested and are returned in the unavailable set.
    @discardableResult
    public func refresh(
        languages: Set<CatalogLanguage> = CatalogLanguage.defaultSet,
        cancel: any CancellationCheck = NoopCancellationCheck.none
    ) throws -> Set<CatalogLanguage> {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let partial = directory.appendingPathComponent("catalog-\(UUID().uuidString).part", isDirectory: false)
        defer { _ = try? FileManager.default.removeItem(at: partial) }

        try transport.downloadToFile(
            url: Catalog.url,
            destination: partial,
            expectedSize: nil,
            maxBytes: 5_000_000,
            allowUrl: Catalog.allowedUrl,
            cancel: cancel,
            progress: { _ in }
        )

        let csvData = try Data(contentsOf: partial)
        let parsed = try Catalog.parse(csvData)
        guard !parsed.isEmpty else {
            throw LibraryStoreError.emptyCatalog
        }
        try cancel.checkCancelled()
        try atomicWriteFile(data: csvData, to: catalogFile)
        updateCatalog(parsed)

        let unavailable = Set(languages.filter { !$0.liveSupported })
        var notice: String? = nil
        do {
            try cancel.checkCancelled()
            _ = try metadata.refresh(languages: languages, cancel: cancel)
        } catch is TransferCancelledError {
            throw TransferCancelledError()
        } catch HttpTransportError.cancelled {
            throw TransferCancelledError()
        } catch {
            notice = error.localizedDescription
        }
        try cancel.checkCancelled()
        covers.clearFailures()

        withLock {
            let current = state.value
            state.publish(LibraryState(
                catalog: current.catalog,
                metadataNotice: notice,
                unavailableCatalogs: unavailable,
                pendingPublisherPages: current.pendingPublisherPages,
                demoMode: current.demoMode
            ))
        }
        return unavailable
    }

    /// Marks the start of an on-demand publisher detail page fetch. Enforces 7-day freshness and
    /// attempt-once per session (reset on catalog refresh) and blocks fetches in demo mode.
    public func beginPublisherDetails(
        for book: BookInfo,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Bool {
        withLock {
            let current = state.value
            guard !current.demoMode,
                  !metadata.pageFresh(article: book.article, now: now),
                  !current.pendingPublisherPages.contains(book.article),
                  metadata.tryMarkPageAttempted(book.article)
            else {
                return false
            }
            var pending = current.pendingPublisherPages
            pending.insert(book.article)
            state.publish(LibraryState(
                catalog: current.catalog,
                metadataNotice: current.metadataNotice,
                unavailableCatalogs: current.unavailableCatalogs,
                pendingPublisherPages: pending,
                demoMode: current.demoMode
            ))
            return true
        }
    }

    public func endPublisherDetails(for book: BookInfo) {
        withLock {
            let current = state.value
            var pending = current.pendingPublisherPages
            pending.remove(book.article)
            state.publish(LibraryState(
                catalog: current.catalog,
                metadataNotice: current.metadataNotice,
                unavailableCatalogs: current.unavailableCatalogs,
                pendingPublisherPages: pending,
                demoMode: current.demoMode
            ))
        }
    }

    /// Fetches publisher details on demand if missing/stale (> 7 days) and not yet attempted this session.
    @discardableResult
    public func fetchPublisherDetailsIfNeeded(
        for book: BookInfo,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> PublisherDetails? {
        if let existing = metadata.page(article: book.article),
           metadata.pageFresh(article: book.article, now: now) {
            return existing
        }
        guard beginPublisherDetails(for: book, now: now) else {
            return metadata.page(article: book.article)
        }
        defer { endPublisherDetails(for: book) }
        return (try? metadata.fetchPage(book: book, now: now)) ?? metadata.page(article: book.article)
    }

    /// Action/identity catalog lookup keyed by BOTH filename and audio ID.
    /// Never returns a catalog entry whose audio ID conflicts with an observed header `id`.
    /// When `id` is `nil`, only matches if there is an unambiguous single exact filename entry.
    public func catalogEntry(filename: String, id: Int?) -> CatalogEntry? {
        let entries = catalog
        if let id {
            return entries.first(where: { $0.id == id && $0.filename.caseInsensitiveEqual(filename) })
                ?? entries.first(where: { $0.matchesLegacyFile(name: filename, audioId: id) })
        }
        let exactMatches = entries.filter { $0.filename.caseInsensitiveEqual(filename) }
        return exactMatches.count == 1 ? exactMatches.first : nil
    }

    /// Filename-only catalog entries used strictly to detect contradicting header audio IDs
    /// for publisher metadata filtering (never used for action/install/backup identity resolution).
    private func filenameCatalogEntries(filename: String) -> [CatalogEntry] {
        catalog.filter { $0.filename.caseInsensitiveEqual(filename) }
    }

    /// All publisher editions sharing `filename`. Excludes shared support content (`14999` / `WissenManage.gme`)
    /// and any file whose observed header audio ID contradicts the CSV entry for that filename.
    public func books(filename: String, id: Int?) -> [BookInfo] {
        if Self.isSupport(filename: filename, id: id) { return [] }
        let exactByName = filenameCatalogEntries(filename: filename)
        if let id, !exactByName.isEmpty, !exactByName.contains(where: { $0.id == id }) {
            return []
        }
        let entry = catalogEntry(filename: filename, id: id)
        let metadataName = filename.unicodeScalars.contains("\u{FFFD}") ? (entry?.filename ?? filename) : filename
        if Self.isSupport(filename: metadataName, id: entry?.id ?? id) { return [] }
        return metadata.forFile(filename: metadataName, audioId: id)
    }

    /// Returns publisher metadata only when every matching edition agrees on the title.
    public func book(filename: String, id: Int?) -> BookInfo? {
        if state.value.demoMode {
            return DemoLibrary.book(filename: filename, copy: demoCopy)
        }
        let candidates = books(filename: filename, id: id)
        let distinctTitles = Set(candidates.map(\.title))
        guard distinctTitles.count == 1 else { return nil }
        return Self.representative(candidates)
    }

    /// Artwork edition: unambiguous book when titles agree, otherwise the first image-bearing edition
    /// ordered deterministically by numeric article number.
    public func coverBook(filename: String, id: Int?) -> BookInfo? {
        if state.value.demoMode {
            return DemoLibrary.book(filename: filename, copy: demoCopy)
        }
        let candidates = books(filename: filename, id: id)
        let distinctTitles = Set(candidates.map(\.title))
        if distinctTitles.count == 1 {
            return Self.representative(candidates)
        }
        return Self.ordered(candidates).first(where: Self.hasCover)
    }

    public func title(for entry: CatalogEntry) -> String {
        book(filename: entry.filename, id: entry.id)?.title ?? entry.title
    }

    // MARK: - Helpers

    private func updateCatalog(_ entries: [CatalogEntry]) {
        withLock {
            realCatalog = entries
            let current = state.value
            if !current.demoMode {
                state.publish(LibraryState(
                    catalog: entries,
                    metadataNotice: current.metadataNotice,
                    unavailableCatalogs: current.unavailableCatalogs,
                    pendingPublisherPages: current.pendingPublisherPages,
                    demoMode: false
                ))
            }
        }
    }

    private func withLock<R>(_ body: () throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private static func isSupport(filename: String, id: Int?) -> Bool {
        id == BookActions.supportAudioId || filename.caseInsensitiveEqual(BookActions.supportFilename)
    }

    private static func hasCover(_ book: BookInfo) -> Bool {
        book.thumbUrl != nil || book.coverUrl != nil
    }

    private static func ordered(_ books: [BookInfo]) -> [BookInfo] {
        books.sorted { a, b in
            let na = Int64(a.article) ?? Int64.max
            let nb = Int64(b.article) ?? Int64.max
            if na != nb { return na < nb }
            return a.article.utf16LessThan(b.article)
        }
    }

    private static func representative(_ books: [BookInfo]) -> BookInfo? {
        let sorted = ordered(books)
        return sorted.first(where: hasCover) ?? sorted.first
    }
}
