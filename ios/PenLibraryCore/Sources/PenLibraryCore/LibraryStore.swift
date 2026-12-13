import Foundation

public enum LibraryStoreError: Error, Equatable, Sendable, LocalizedError {
    case emptyCatalog

    public var errorDescription: String? {
        switch self {
        case .emptyCatalog:
            return "The catalog contained no supported content."
        }
    }
}

public struct LibraryState: Equatable, Sendable {
    public internal(set) var catalog: [CatalogEntry]
    public internal(set) var unavailableCatalogs: Set<CatalogLanguage>
    public internal(set) var pendingPublisherPages: Set<String>
    public internal(set) var demoMode: Bool
    public internal(set) var activeLanguages: Set<CatalogLanguage>
    public internal(set) var entryLanguages: [CatalogEntry: CatalogLanguage]
    /// Display language for cached entries, including inactive feeds.
    public internal(set) var cachedEntryLanguages: [CatalogEntry: CatalogLanguage]
    /// Cached feed entries before deduplication, including inactive feeds.
    public internal(set) var cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]]
    /// All known files, including inactive languages, for pen matching and title details.
    public internal(set) var cachedCatalog: [CatalogEntry]

    public init(
        catalog: [CatalogEntry] = [],
        unavailableCatalogs: Set<CatalogLanguage> = [],
        pendingPublisherPages: Set<String> = [],
        demoMode: Bool = false,
        activeLanguages: Set<CatalogLanguage> = CatalogLanguage.defaultSet,
        entryLanguages: [CatalogEntry: CatalogLanguage] = [:],
        cachedCatalog: [CatalogEntry] = [],
        cachedEntryLanguages: [CatalogEntry: CatalogLanguage] = [:],
        cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]] = [:]
    ) {
        self.catalog = catalog
        self.unavailableCatalogs = unavailableCatalogs
        self.pendingPublisherPages = pendingPublisherPages
        self.demoMode = demoMode
        self.activeLanguages = activeLanguages
        self.entryLanguages = entryLanguages
        self.cachedCatalog = cachedCatalog
        self.cachedEntryLanguages = cachedEntryLanguages
        self.cachedEntriesByLanguage = cachedEntriesByLanguage
    }
}

/// Manages offline catalog snapshots, publisher metadata and cover caches, and the read-only Demo library overlay.
public final class LibraryStore: @unchecked Sendable {
    public static let catalogTTL: Int64 = 24 * 60 * 60 * 1000
    private static let csvLimit = 5_000_000

    public let directory: URL
    public let metadata: BookMetadataStore
    public let covers: CoverCache
    public let coverOverrides: CoverOverrides
    public let state = ObservableValue(LibraryState())

    private struct CachedCatalog {
        let entries: [CatalogEntry]
        let sha256: String
        var checkedAtMs: Int64?
    }

    private struct Validator {
        let url: String
        var etag: String?
        var lastModified: String?
        let sha256: String
        var checkedAtMs: Int64
    }

    private let transport: any HttpTransport
    private let demoCopy: DemoCopy
    private let nowMs: @Sendable () -> Int64
    private let lock = NSRecursiveLock()
    private let refreshLock = NSLock()
    private var cachedByLanguage: [CatalogLanguage: CachedCatalog] = [:]

    public init(
        directory: URL,
        metadata: BookMetadataStore,
        transport: any HttpTransport = SecureHttpTransport(),
        covers: CoverCache? = nil,
        coverOverrides: CoverOverrides? = nil,
        demoCopy: DemoCopy = .english,
        nowMs: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.directory = directory
        self.metadata = metadata
        self.transport = transport
        self.covers = covers ?? CoverCache(directory: directory.appendingPathComponent("covers", isDirectory: true), transport: transport)
        self.coverOverrides = coverOverrides ?? CoverOverrides(directory: directory.appendingPathComponent("cover-overrides", isDirectory: true))
        self.demoCopy = demoCopy
        self.nowMs = nowMs
    }

    public var catalog: [CatalogEntry] { state.value.catalog }
    public var cachedCatalog: [CatalogEntry] { state.value.cachedCatalog }
    public var hasCachedCatalog: Bool { !cachedCatalog.isEmpty }

    public func entryLanguage(_ entry: CatalogEntry) -> CatalogLanguage? {
        state.value.entryLanguages[entry]
    }

    private var catalogFile: URL { directory.appendingPathComponent("catalog.csv") }

    private func hostedFile(_ language: CatalogLanguage) -> URL {
        directory.appendingPathComponent("catalog-v1-\(language.code).json")
    }

    private func validatorFile(_ language: CatalogLanguage) -> URL {
        directory.appendingPathComponent("catalog-v1-meta-\(language.code).json")
    }

    public func load(languages: Set<CatalogLanguage> = CatalogLanguage.defaultSet) {
        refreshLock.lock()
        defer { refreshLock.unlock() }
        coverOverrides.load()

        var loaded: [CatalogLanguage: CachedCatalog] = [:]
        var books: [CatalogLanguage: [BookInfo]] = [:]
        for language in CatalogLanguage.allCases {
            guard let bytes = readCache(hostedFile(language), limit: BookMetadataStore.catalogLimit),
                  let payload = try? BookMetadataParser.parseCatalogV1(
                    String(decoding: bytes, as: UTF8.self), expectedLocale: language.code, deduplicate: false
                  )
            else { continue }
            let hash = GmeFormat.sha256Hex(bytes)
            let validator = readValidator(language, url: PublisherUrls.catalogIndexUrl(for: language), hash: hash)
            loaded[language] = CachedCatalog(entries: payload.entries, sha256: hash, checkedAtMs: validator?.checkedAtMs)
            books[language] = payload.books
        }

        let hasHostedGerman = loaded[.de] != nil
        metadata.loadCached(publishGerman: !hasHostedGerman)
        for language in CatalogLanguage.allCases where language != .de || hasHostedGerman {
            metadata.publish(language: language, parsed: books[language] ?? [])
        }
        if !hasHostedGerman, let bytes = readCache(catalogFile, limit: Self.csvLimit),
           let entries = try? Catalog.parse(bytes, deduplicate: false), !entries.isEmpty {
            let hash = GmeFormat.sha256Hex(bytes)
            let validator = readValidator(.de, url: Catalog.url, hash: hash)
            loaded[.de] = CachedCatalog(entries: entries, sha256: hash, checkedAtMs: validator?.checkedAtMs)
        }
        withLock {
            cachedByLanguage = loaded
            var current = state.value
            current.activeLanguages = CatalogLanguage.onlySelectable(languages)
            updateCachedProjection(&current)
            publishProjection(current)
        }
    }

    public func setDemo(_ enabled: Bool) {
        withLock {
            var current = state.value
            current.demoMode = enabled
            publishProjection(current)
        }
    }

    public func setActiveLanguages(_ languages: Set<CatalogLanguage>) {
        withLock {
            let selected = CatalogLanguage.onlySelectable(languages)
            var current = state.value
            guard current.activeLanguages != selected else { return }
            current.activeLanguages = selected
            publishProjection(current)
        }
    }

    /// With no explicit selection, uses the active languages when the refresh starts.
    @discardableResult
    public func refresh(
        languages: Set<CatalogLanguage>? = nil,
        force: Bool = true,
        cancel: any CancellationCheck = NoopCancellationCheck.none
    ) throws -> CatalogRefresh {
        try cancel.checkCancelled()
        let selection = languages.map(CatalogLanguage.onlySelectable)
        if let selection { setActiveLanguages(selection) }
        return try refreshSelected(force: force, languages: selection, reportFailures: true, cancel: cancel)
    }

    /// Checks the requested active feeds and warms inactive feeds without changing the selection.
    @discardableResult
    public func refreshIfStale(
        languages: Set<CatalogLanguage>? = nil,
        cancel: any CancellationCheck = NoopCancellationCheck.none
    ) throws -> CatalogRefresh {
        try refreshSelected(force: false, languages: languages, reportFailures: false, cancel: cancel)
    }

    private func refreshSelected(
        force: Bool, languages: Set<CatalogLanguage>?, reportFailures: Bool, cancel: any CancellationCheck
    ) throws -> CatalogRefresh {
        refreshLock.lock()
        defer { refreshLock.unlock() }

        let active = state.value.activeLanguages
        let selected = languages?.intersection(active) ?? active
        var refreshed = Set<CatalogLanguage>()
        var failed = Set<CatalogLanguage>()
        for language in CatalogLanguage.allCases where selected.contains(language) {
            try cancel.checkCancelled()
            if state.value.demoMode { break }
            if !force && isFresh(language) { continue }
            do {
                do {
                    try refreshHosted(language, cancel: cancel)
                } catch {
                    guard language == .de, !Self.isCancellation(error), !state.value.demoMode else { throw error }
                    try cancel.checkCancelled()
                    try refreshGermanFallback(cancel: cancel)
                }
                refreshed.insert(language)
            } catch {
                if Self.isCancellation(error) { throw TransferCancelledError() }
                try cancel.checkCancelled()
                failed.insert(language)
            }
        }
        try cancel.checkCancelled()
        if !refreshed.isEmpty { covers.clearFailures() }
        withLock {
            var latest = state.value
            let previous = latest.unavailableCatalogs
            latest.unavailableCatalogs.subtract(refreshed)
            if reportFailures { latest.unavailableCatalogs.formUnion(failed.intersection(latest.activeLanguages)) }
            if latest.unavailableCatalogs != previous { state.publish(latest) }
        }
        for language in CatalogLanguage.allCases where language.liveSupported && !active.contains(language) {
            try cancel.checkCancelled()
            let current = state.value
            if current.demoMode { break }
            guard !current.activeLanguages.contains(language), !isFresh(language) else { continue }
            do {
                try refreshHosted(language, cancel: cancel)
                covers.clearFailures()
            } catch {
                try cancel.checkCancelled()
                // An unavailable inactive feed does not change the active refresh result.
            }
        }
        return CatalogRefresh(refreshed: refreshed, unavailable: failed)
    }

    public func hasStaleCatalog(languages: Set<CatalogLanguage>? = nil) -> Bool {
        let active = state.value.activeLanguages
        let selected = languages?.intersection(active) ?? active
        return CatalogLanguage.allCases.contains {
            $0.liveSupported && (selected.contains($0) || !active.contains($0)) && !isFresh($0)
        }
    }

    private func isFresh(_ language: CatalogLanguage) -> Bool {
        guard let checked = withLock({ cachedByLanguage[language]?.checkedAtMs }) else { return false }
        let (age, overflow) = nowMs().subtractingReportingOverflow(checked)
        return !overflow && age >= 0 && age < Self.catalogTTL
    }

    private func refreshHosted(_ language: CatalogLanguage, cancel: any CancellationCheck) throws {
        let url = PublisherUrls.catalogIndexUrl(for: language)
        let path = strictHttpsComponents(url)?.percentEncodedPath
        let file = hostedFile(language)
        let cached = withLock { cachedByLanguage[language] }
        let validator = cached.flatMap { cached -> Validator? in
            guard let bytes = readCache(file, limit: BookMetadataStore.catalogLimit),
                  GmeFormat.sha256Hex(bytes) == cached.sha256
            else { return nil }
            return readValidator(language, url: url, hash: cached.sha256)
        }
        let response = try transport.conditionalGet(
            url: url,
            maxBytes: BookMetadataStore.catalogLimit,
            allowUrl: { PublisherUrls.catalogIndex($0) && strictHttpsComponents($0)?.percentEncodedPath == path },
            ifModifiedSince: validator?.lastModified,
            ifNoneMatch: validator?.etag,
            cancel: cancel
        )
        try cancel.checkCancelled()
        let etag = response.etag.flatMap { PublisherUrls.validEtag($0) ? $0 : nil }
        let lastModified = response.lastModified.flatMap { PublisherUrls.validHttpDate($0) ? $0 : nil }
        if response.notModified {
            guard var validator, validator.etag != nil || validator.lastModified != nil else {
                throw BookMetadataError.unexpectedNotModified
            }
            validator.etag = etag ?? validator.etag
            validator.lastModified = lastModified ?? validator.lastModified
            validator.checkedAtMs = nowMs()
            saveValidator(validator, language: language)
            withLock { cachedByLanguage[language]?.checkedAtMs = validator.checkedAtMs }
            metadata.clearPageAttempts()
            return
        }

        guard response.body.count <= BookMetadataStore.catalogLimit else { throw BookMetadataError.responseTooLarge }
        let payload = try BookMetadataParser.parseCatalogV1(
            String(decoding: response.body, as: UTF8.self), expectedLocale: language.code, deduplicate: false
        )
        try cancel.checkCancelled()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try removeRegularFileIfPresent(at: validatorFile(language))
        try atomicWriteFile(data: response.body, to: file)
        let validatorToSave = Validator(
            url: url, etag: etag, lastModified: lastModified,
            sha256: GmeFormat.sha256Hex(response.body), checkedAtMs: nowMs()
        )
        saveValidator(validatorToSave, language: language)
        publishCatalog(language, entries: payload.entries, books: payload.books, validator: validatorToSave)
    }

    private func refreshGermanFallback(cancel: any CancellationCheck) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let partial = directory.appendingPathComponent("catalog-\(UUID().uuidString).part")
        defer { try? FileManager.default.removeItem(at: partial) }
        try transport.downloadToFile(
            url: Catalog.url, destination: partial, expectedSize: nil, maxBytes: Int64(Self.csvLimit),
            allowUrl: Catalog.allowedCsvUrl, cancel: cancel, progress: { _ in }
        )
        try cancel.checkCancelled()
        guard let bytes = readCache(partial, limit: Self.csvLimit) else { throw LibraryStoreError.emptyCatalog }
        let entries = try Catalog.parse(bytes, deduplicate: false)
        guard !entries.isEmpty else { throw LibraryStoreError.emptyCatalog }
        let books = try metadata.refreshGerman(cancel: cancel)

        // Complete the fallback commit once its metadata has been saved.
        try removeRegularFileIfPresent(at: validatorFile(.de))
        try atomicWriteFile(data: bytes, to: catalogFile)
        // Keep the hosted snapshot on disk until both fallback files have been saved.
        try removeRegularFileIfPresent(at: hostedFile(.de))
        let validator = Validator(
            url: Catalog.url, etag: nil, lastModified: nil, sha256: GmeFormat.sha256Hex(bytes), checkedAtMs: nowMs()
        )
        saveValidator(validator, language: .de)
        publishCatalog(.de, entries: entries, books: books, validator: validator)
    }

    private func publishCatalog(
        _ language: CatalogLanguage, entries: [CatalogEntry], books: [BookInfo], validator: Validator
    ) {
        withLock {
            cachedByLanguage[language] = CachedCatalog(
                entries: entries, sha256: validator.sha256, checkedAtMs: validator.checkedAtMs
            )
            metadata.publish(language: language, parsed: books)
            metadata.clearPageAttempts()
            var current = state.value
            updateCachedProjection(&current)
            publishProjection(current)
        }
    }

    private func readCache(_ file: URL, limit: Int) -> Data? {
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, (1...limit).contains(size),
              let data = try? Data(contentsOf: file), (1...limit).contains(data.count)
        else { return nil }
        return data
    }

    private func readValidator(_ language: CatalogLanguage, url: String, hash: String) -> Validator? {
        guard let data = readCache(validatorFile(language), limit: 8_192),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["url"] as? String) == url, (json["sha256"] as? String) == hash,
              let checked = strictJsonInt64(json["checkedAtMs"]), checked >= 0
        else { return nil }
        return Validator(
            url: url,
            etag: (json["etag"] as? String).flatMap { PublisherUrls.validEtag($0) ? $0 : nil },
            lastModified: (json["lastModified"] as? String).flatMap { PublisherUrls.validHttpDate($0) ? $0 : nil },
            sha256: hash,
            checkedAtMs: checked
        )
    }

    private func saveValidator(_ validator: Validator, language: CatalogLanguage) {
        let json: [String: Any] = [
            "url": validator.url, "etag": validator.etag ?? NSNull(), "lastModified": validator.lastModified ?? NSNull(),
            "sha256": validator.sha256, "checkedAtMs": validator.checkedAtMs,
        ]
        // If this save fails, the payload still works and a restart can check it again.
        if let data = try? JSONSerialization.data(withJSONObject: json) {
            try? atomicWriteFile(data: data, to: validatorFile(language))
        }
    }

    private func updateCachedProjection(_ state: inout LibraryState) {
        var seen = Set<CatalogFileKey>()
        state.cachedCatalog = []
        state.cachedEntryLanguages = [:]
        state.cachedEntriesByLanguage = cachedByLanguage.mapValues(\.entries)
        for language in CatalogLanguage.allCases {
            for entry in cachedByLanguage[language]?.entries ?? [] {
                if seen.insert(entry.fileKey).inserted { state.cachedCatalog.append(entry) }
                if state.cachedEntryLanguages[entry] == nil { state.cachedEntryLanguages[entry] = language }
            }
        }
    }

    private func publishProjection(_ state: LibraryState) {
        var next = state
        var active: [CatalogEntry] = []
        var languages: [CatalogEntry: CatalogLanguage] = [:]
        var seen = Set<CatalogFileKey>()
        if !next.demoMode {
            for language in CatalogLanguage.allCases where next.activeLanguages.contains(language) {
                for entry in cachedByLanguage[language]?.entries ?? [] where seen.insert(entry.fileKey).inserted {
                    active.append(entry)
                    languages[entry] = language
                }
            }
        }
        next.catalog = next.demoMode ? DemoLibrary.entries : active
        next.entryLanguages = languages
        next.unavailableCatalogs.formIntersection(next.activeLanguages)
        self.state.publish(next)
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        error is TransferCancelledError || (error as? HttpTransportError) == .cancelled
    }

    /// Marks the start of an on-demand publisher detail page fetch. Enforces 7-day freshness and
    /// attempt-once per session (reset on catalog refresh) and blocks fetches in demo mode.
    public func beginPublisherDetails(
        for book: BookInfo,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Bool {
        withLock {
            var current = state.value
            guard let key = metadata.pageKey(for: book), !current.demoMode,
                  !metadata.pageFresh(article: key, now: now),
                  !current.pendingPublisherPages.contains(key),
                  metadata.tryMarkPageAttempted(key)
            else { return false }
            current.pendingPublisherPages.insert(key)
            state.publish(current)
            return true
        }
    }

    public func endPublisherDetails(for book: BookInfo) {
        withLock {
            guard let key = metadata.pageKey(for: book) else { return }
            var current = state.value
            current.pendingPublisherPages.remove(key)
            state.publish(current)
        }
    }

    /// Fetches publisher details on demand if missing/stale (> 7 days) and not yet attempted this session.
    @discardableResult
    public func fetchPublisherDetailsIfNeeded(
        for book: BookInfo,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> PublisherDetails? {
        guard let key = metadata.pageKey(for: book) else { return nil }
        if let existing = metadata.page(article: key), metadata.pageFresh(article: key, now: now) {
            return existing
        }
        guard beginPublisherDetails(for: book, now: now) else {
            return metadata.page(for: book)
        }
        defer { endPublisherDetails(for: book) }
        return (try? metadata.fetchPage(book: book, now: now)) ?? metadata.page(for: book)
    }

    /// Action/identity catalog lookup keyed strictly by BOTH filename and audio ID.
    /// Never returns a catalog entry when `id == nil` (e.g. unreadable/corrupt GME header)
    /// or when the observed header audio ID conflicts with the catalog entry.
    public func catalogEntry(filename: String, id: Int?) -> CatalogEntry? {
        guard let id else { return nil }
        return Self.findCatalogEntry(knownEntries, filename: filename, id: id)
    }

    private var knownEntries: [CatalogEntry] {
        let current = state.value
        return current.demoMode ? current.catalog : current.cachedCatalog
    }

    private static func findCatalogEntry(_ entries: [CatalogEntry], filename: String, id: Int) -> CatalogEntry? {
        entries.first { $0.id == id && $0.filename.caseInsensitiveEqual(filename) }
            ?? entries.first { $0.matchesLegacyFile(name: filename, audioId: id) }
    }

    /// All publisher editions sharing `filename`. Excludes shared support content (`14999` / `WissenManage.gme`)
    /// and any file whose observed header audio ID contradicts the catalog entries for that filename.
    public func books(filename: String, id: Int?) -> [BookInfo] {
        if Self.isSupport(filename: filename, id: id) { return [] }
        let entries = knownEntries
        let entry = id.flatMap { Self.findCatalogEntry(entries, filename: filename, id: $0) }
        if id != nil, entry == nil, entries.contains(where: { $0.filename.caseInsensitiveEqual(filename) }) {
            return []
        }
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
