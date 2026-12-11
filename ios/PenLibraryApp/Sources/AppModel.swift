import Foundation
import Observation
import PenLibraryCore
import SwiftUI

// MARK: - Navigation & Filter Types

public enum AppTab: String, CaseIterable, Hashable, Sendable {
    case pen
    case library
    case more
}

public struct TitleRoute: Hashable, Sendable {
    public let filename: String
    public let audioId: Int?

    public init(filename: String, audioId: Int?) {
        self.filename = filename
        self.audioId = audioId
    }
}

public enum PenRoute: Hashable, Sendable {
    case connectWizard
    case storage
    case syncReview(profileId: String)
    case title(TitleRoute)
}

public enum LibraryRoute: Hashable, Sendable {
    case title(TitleRoute)
}

public enum MoreRoute: Hashable, Sendable {
    case phoneStorage
    case helpAbout
    case title(TitleRoute)
    #if DEBUG
    case debugDiagnostics
    #endif
}

public enum LibraryFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case onPen
    case games
    case books
    case queued
    case backups

    public var id: String { rawValue }
}

public struct LibraryRowItem: Identifiable, Hashable, Sendable {
    public let filename: String
    public let audioId: Int?
    public let title: String
    public let series: String?
    public let size: Int64
    public let productKind: ProductKind
    public let catalogEntry: CatalogEntry?
    public let penFile: SavedPenFile?
    public let backup: RemovalBackup?
    public let coverBook: BookInfo?
    public let isOnPen: Bool
    public let isQueued: Bool
    public let isTransferring: Bool
    public let isProtected: Bool

    public var id: String {
        "\(filename.lowercased())|\(audioId.map(String.init) ?? "none")"
    }

    public var route: TitleRoute {
        TitleRoute(filename: filename, audioId: audioId)
    }
}

public struct InspectedLocalGme: Identifiable, Sendable {
    public let id = UUID()
    public let stagedURL: URL
    public let filename: String
    public let gme: GmeResult?
    public let errorMessage: String?
    public let approvedSnapshot: PenVolumeSnapshot?
    public let expectedProfileId: String?
}

public enum LocalGmeInstallVerdict: Equatable, Sendable {
    case readyToInstall
    case demoReadOnly
    case invalidFile(String)
    case badFilename
    case unsupportedProductId(Int)
    case duplicateProductId(id: Int, existingName: String)
    case filenameAlreadyOnPen
    case insufficientSpace
    case penOfflineCanSaveCopy
}

private final class ObserverBag: @unchecked Sendable {
    private let lock = NSLock()
    private var cleanups: [@Sendable () -> Void] = []

    func add(_ cleanup: @escaping @Sendable () -> Void) {
        lock.lock()
        cleanups.append(cleanup)
        lock.unlock()
    }

    deinit {
        lock.lock()
        let items = cleanups
        cleanups.removeAll()
        lock.unlock()
        for cleanup in items {
            cleanup()
        }
    }
}

// MARK: - AppModel Coordinator

@MainActor
@Observable
public final class AppModel {
    public static let appLanguageKey = "appLanguage"
    public static let libraryGridKey = "libraryGrid"

    // MARK: Core dependencies
    public let storageRoot: URL
    public let preferences: any KeyValuePreferences
    public let posixVolume: PosixPenVolume
    public let storage: PenStorageCore
    public let profiles: PenProfilesStore
    public let session: PenSessionStore
    public let transport: any HttpTransport
    public let metadataStore: BookMetadataStore
    public let library: LibraryStore
    public let phone: PhoneStorageStore
    public let bookmarks: BookmarkStore
    public let transferQueue: TransferQueue
    public let coordinator: BookTransferCoordinator
    public let usageStats: LocalUsageStats
    public let foregroundTracker: ForegroundSessionTracker

    // MARK: Observed core snapshots
    public private(set) var sessionState: PenSessionState
    public private(set) var libraryState: LibraryState
    public private(set) var phoneState: PhoneStorageState
    public private(set) var transferSnapshot: TransferQueueSnapshot
    public private(set) var themePreference: ThemePreference
    public private(set) var catalogLanguages: Set<CatalogLanguage>
    public private(set) var coverOverridesRevision: Int64 = 0

    // MARK: App UI state & preferences
    public var appLanguage: AppLanguage {
        didSet {
            preferences.set(appLanguage.rawValue, forKey: Self.appLanguageKey)
            l10n = L10n(language: appLanguage)
        }
    }
    public private(set) var l10n: L10n

    public var selectedTab: AppTab = .pen
    public var penPath: [PenRoute] = []
    public var libraryPath: [LibraryRoute] = []
    public var morePath: [MoreRoute] = []

    public var showTransferSheet: Bool = false
    public var showPenSwitcherSheet: Bool = false
    public var showCatalogLanguagesSheet: Bool = false
    public var showAppLanguageSheet: Bool = false
    public var showRetentionSheet: Bool = false
    public var showFolderPicker: Bool = false
    public var showLocalGmeImporter: Bool = false

    public var inspectedLocalGme: InspectedLocalGme? = nil
    public var isInspectingLocalGme: Bool = false

    public var connectNeedsRetry: Bool = false
    public var connectErrorMessage: String? = nil
    public var isScanningPen: Bool = false
    public var isRefreshingCatalog: Bool = false

    public var bannerMessage: String? = nil
    public var bannerIsError: Bool = false

    public var libraryQuery: String = ""
    public var libraryFilter: LibraryFilter = .all
    public var libraryGridLayout: Bool {
        didSet {
            preferences.set(libraryGridLayout ? "grid" : "list", forKey: Self.libraryGridKey)
        }
    }
    public var penSearchQuery: String = ""
    public var penSort: PenSort = .title

    private var activeScopedAccess: SecurityScopedAccess?
    private nonisolated let observerBag = ObserverBag()
    private var started = false
    private var bannerDismissTask: Task<Void, Never>?
    private let bgQueue = DispatchQueue(label: "io.github.kzahel.tiptoimanager.app-bg", qos: .userInitiated)

    #if DEBUG
    private var syntheticPenDir: URL?
    #endif

    // MARK: Initialization

    public convenience init() {
        let appSupport = Self.defaultStorageRoot()
        let prefs = UserDefaultsPreferences()
        self.init(
            storageRoot: appSupport,
            preferences: prefs,
            transport: SecureHttpTransport(),
            executionHooks: UIKitExecutionHooks(),
            bookmarkBridge: FoundationBookmarkBridge(),
            processArguments: ProcessInfo.processInfo.arguments
        )
    }

    public init(
        storageRoot: URL,
        preferences: any KeyValuePreferences,
        transport: any HttpTransport = SecureHttpTransport(),
        executionHooks: any TransferExecutionHooks = NoopTransferExecutionHooks(),
        bookmarkBridge: any BookmarkPlatformBridge = FoundationBookmarkBridge(),
        processArguments: [String] = []
    ) {
        self.storageRoot = storageRoot
        self.preferences = preferences

        #if DEBUG
        if processArguments.contains("--reset-state") {
            Self.resetState(storageRoot: storageRoot, preferences: preferences)
        }
        #endif

        try? FileManager.default.createDirectory(at: storageRoot, withIntermediateDirectories: true)
        Self.excludeCachesFromBackup(root: storageRoot)

        let gate = StorageOperationGate()
        let volume = PosixPenVolume()
        let storageCore = PenStorageCore(volume: volume, localOps: PosixLocalStorageOps(), operationGate: gate)
        let profilesStore = PenProfilesStore(fileURL: storageRoot.appendingPathComponent("pens.json"))
        let savedLang = AppLanguage.parse(preferences.string(forKey: Self.appLanguageKey))
        let initialL10n = L10n(language: savedLang)

        let sessionStore = PenSessionStore(
            profiles: profilesStore,
            preferences: preferences,
            demoCopy: initialL10n.demoCopy()
        )
        let metaStore = BookMetadataStore(
            directory: storageRoot.appendingPathComponent("metadata", isDirectory: true),
            transport: transport
        )
        let libraryStore = LibraryStore(
            directory: storageRoot,
            metadata: metaStore,
            transport: transport,
            demoCopy: initialL10n.demoCopy()
        )
        let hasExisting = FileManager.default.fileExists(atPath: storageRoot.appendingPathComponent("pens.json").path)
        let phoneStore = PhoneStorageStore(
            directory: storageRoot,
            preferences: preferences,
            hasExistingUserState: hasExisting,
            operationGate: gate
        )
        let bookmarkStore = BookmarkStore(
            fileURL: storageRoot.appendingPathComponent("bookmarks.json"),
            bridge: bookmarkBridge
        )
        let stats = LocalUsageStats(fileURL: storageRoot.appendingPathComponent("usage-stats.json"))
        let tracker = ForegroundSessionTracker()

        let queue = TransferQueue(
            executionHooks: executionHooks,
            cancelOnBackgroundExpiry: true,
            onFinished: { item in
                if let kind = transferKindFor(action: item.action, automatic: item.automatic) {
                    let outcome: UsageOutcome
                    switch item.state {
                    case .completed: outcome = .success
                    case .canceled: outcome = .canceled
                    case .failed, .queued, .running: outcome = .failure
                    }
                    stats.recordTransfer(kind: kind, outcome: outcome)
                }
            }
        )
        let bookCoordinator = BookTransferCoordinator(
            storage: storageCore,
            session: sessionStore,
            library: libraryStore,
            phone: phoneStore,
            transport: transport,
            queue: queue,
            onSyncBookInstalled: {
                stats.recordSyncBookInstalled()
            }
        )

        self.posixVolume = volume
        self.storage = storageCore
        self.profiles = profilesStore
        self.session = sessionStore
        self.transport = transport
        self.metadataStore = metaStore
        self.library = libraryStore
        self.phone = phoneStore
        self.bookmarks = bookmarkStore
        self.transferQueue = queue
        self.coordinator = bookCoordinator
        self.usageStats = stats
        self.foregroundTracker = tracker

        self.appLanguage = savedLang
        self.l10n = initialL10n
        self.libraryGridLayout = preferences.string(forKey: Self.libraryGridKey) != "list"

        self.sessionState = sessionStore.state.value
        self.libraryState = libraryStore.state.value
        self.phoneState = phoneStore.state.value
        self.transferSnapshot = queue.state.value
        self.themePreference = sessionStore.themePreference.value
        self.catalogLanguages = sessionStore.catalogLanguages.value

        bindObservers()
        #if DEBUG
        applyDebugLaunchArguments(processArguments)
        #endif
    }

    // MARK: - Lifecycle

    public func start() {
        guard !started else { return }
        started = true

        try? session.load()
        library.load()
        phone.load()
        bookmarks.load()
        usageStats.load()
        usageStats.recordKnownPenCount(profiles.all.count)

        if foregroundTracker.onForeground() {
            let buildNumber = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
            usageStats.recordLaunch(versionCode: buildNumber)
        }

        // Sync snapshots immediately after initial load.
        sessionState = session.state.value
        libraryState = library.state.value
        phoneState = phone.state.value
        transferSnapshot = transferQueue.state.value
        coverOverridesRevision = library.coverOverrides.revision.value

        if !sessionState.demoMode {
            reconnectSavedBookmarks()
        }
    }

    public func onScenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            if foregroundTracker.onForeground() {
                let buildNumber = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
                usageStats.recordLaunch(versionCode: buildNumber)
            }
            if !sessionState.demoMode {
                reconnectSavedBookmarks()
            }
        case .background:
            foregroundTracker.onBackground()
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    // MARK: - Pen Connection & Bookmarks

    public var connectStep: ConnectStep {
        resolveConnectStep(
            volumeMounted: false,
            reading: isScanningPen,
            needsRetry: connectNeedsRetry,
            penReady: sessionState.viewedPen != nil
        )
    }

    public func handlePickedPenFolder(_ url: URL) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        isScanningPen = true
        connectErrorMessage = nil
        connectNeedsRetry = false

        let bookmarksRef = bookmarks
        let volumeRef = posixVolume
        let storageRef = storage
        let sessionRef = session
        let statsRef = usageStats
        let libraryRef = library

        bgQueue.async { [weak self] in
            let didStart = url.startAccessingSecurityScopedResource()
            do {
                let saved = try bookmarksRef.saveBookmark(for: url)
                let resolved = try bookmarksRef.resolve(id: saved.id, requireSecurityScopedAccess: false)
                if didStart {
                    url.stopAccessingSecurityScopedResource()
                }
                let treeId = saved.id
                volumeRef.mount(treeId: treeId, at: resolved.url)
                do {
                    let snapshot = try storageRef.scanPen(treeId: treeId, details: true)
                    _ = try sessionRef.record(snapshot: snapshot, select: true)
                    statsRef.recordPenConnected(knownPenCount: sessionRef.knownProfiles.count)
                    let autoPicks = sessionRef.claimAutoInstallsIfReady(catalog: libraryRef.catalog)
                    Task { @MainActor [weak self] in
                        guard let self else {
                            resolved.access.end()
                            return
                        }
                        self.activeScopedAccess?.end()
                        self.activeScopedAccess = resolved.access
                        self.isScanningPen = false
                        self.connectNeedsRetry = false
                        self.connectErrorMessage = nil
                        self.penPath.removeAll { if case .connectWizard = $0 { return true }; return false }
                        self.showBanner(self.l10n.plural("msg_1_s_scanned_2_d_files", self.displayName(for: self.sessionState.viewedProfile), snapshot.files.count))
                        self.enqueueAutoInstalls(autoPicks)
                    }
                } catch {
                    volumeRef.unmount(treeId: treeId)
                    resolved.access.end()
                    try? bookmarksRef.removeBookmark(id: saved.id)
                    statsRef.recordPenScanFailed()
                    let isMissingLog = (error as? PenStorageError) == .missingTiptoiLog
                    let msg = error.localizedDescription
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isScanningPen = false
                        self.connectNeedsRetry = true
                        self.connectErrorMessage = isMissingLog ? self.l10n.s("pen_not_a_pen") : msg
                    }
                }
            } catch {
                if didStart {
                    url.stopAccessingSecurityScopedResource()
                }
                statsRef.recordPickerFailed()
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isScanningPen = false
                    self.connectNeedsRetry = true
                    self.connectErrorMessage = msg
                }
            }
        }
    }

    public func handlePickerCanceled() {
        usageStats.recordPickerCanceled()
        connectNeedsRetry = true
        connectErrorMessage = l10n.s("connect_canceled")
    }

    public func reconnectSavedBookmarks() {
        guard !sessionState.demoMode else { return }
        guard !isScanningPen else { return }
        let bookmarksRef = bookmarks
        let volumeRef = posixVolume
        let storageRef = storage
        let sessionRef = session
        let libraryRef = library
        let statsRef = usageStats
        let hadConnection = sessionState.pen != nil
        let existingConnId = sessionState.connectionId

        isScanningPen = true
        bgQueue.async { [weak self] in
            let available = bookmarksRef.resolveAvailableForReconnect(requireSecurityScopedAccess: false)
            var matched: (ResolvedBookmark, PenVolumeSnapshot)?
            for item in available {
                volumeRef.mount(treeId: item.id, at: item.url)
                if let snapshot = try? storageRef.scanPen(treeId: item.id, details: true) {
                    matched = (item, snapshot)
                    break
                } else {
                    volumeRef.unmount(treeId: item.id)
                    item.access.end()
                }
            }
            for item in available where item.id != matched?.0.id {
                item.access.end()
            }

            if let (resolved, snapshot) = matched {
                do {
                    _ = try sessionRef.record(snapshot: snapshot, select: nil)
                    if !hadConnection {
                        statsRef.recordPenConnected(knownPenCount: sessionRef.knownProfiles.count)
                    }
                    let autoPicks = sessionRef.claimAutoInstallsIfReady(catalog: libraryRef.catalog)
                    Task { @MainActor [weak self] in
                        guard let self else {
                            resolved.access.end()
                            return
                        }
                        self.activeScopedAccess?.end()
                        self.activeScopedAccess = resolved.access
                        self.isScanningPen = false
                        self.connectNeedsRetry = false
                        self.connectErrorMessage = nil
                        self.enqueueAutoInstalls(autoPicks)
                    }
                } catch {
                    resolved.access.end()
                    Task { @MainActor [weak self] in
                        self?.isScanningPen = false
                    }
                }
            } else {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isScanningPen = false
                    #if DEBUG
                    if self.syntheticPenDir != nil {
                        return
                    }
                    #endif
                    if hadConnection {
                        self.activeScopedAccess?.end()
                        self.activeScopedAccess = nil
                        self.session.clearConnection(expectedConnectionId: existingConnId)
                    }
                }
            }
        }
    }

    private func enqueueAutoInstalls(_ picks: [AutoInstallPick]) {
        guard !picks.isEmpty, !sessionState.demoMode else { return }
        guard let profileId = sessionState.selectedProfileId,
              let approved = sessionState.writablePen
        else { return }
        for pick in picks {
            _ = try? coordinator.enqueuePutOnPen(
                entry: pick.entry,
                expectedProfileId: profileId,
                approved: approved,
                requiredReserve: autoInstallReserve,
                automatic: true
            )
        }
    }

    // MARK: - Demo Mode & Preferences

    public func setDemoMode(_ enabled: Bool) {
        if enabled {
            usageStats.recordDemoEntered()
        }
        session.setDemo(enabled)
        library.setDemo(enabled)
        penPath.removeAll()
        libraryPath.removeAll()
        if !enabled {
            reconnectSavedBookmarks()
        }
    }

    public func setThemePreference(_ pref: ThemePreference) {
        session.setThemePreference(pref)
    }

    public func setCatalogLanguages(_ languages: Set<CatalogLanguage>) {
        let safe = languages.isEmpty ? CatalogLanguage.defaultSet : languages
        session.setCatalogLanguages(safe)
    }

    public func setAudioRetention(_ retention: AudioRetention) {
        phone.setRetention(retention)
    }

    public func selectProfile(id: String) {
        try? session.selectProfile(id: id)
    }

    public func renamePen(profileId: String, newName: String) -> String? {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return l10n.s("ui_demo_readonly")
        }
        do {
            try session.editProfiles { store in
                try store.rename(id: profileId, name: newName)
            }
            return nil
        } catch PenProfilesError.invalidPenName {
            return l10n.s("error_use_a_name_with_1_40_characters")
        } catch {
            return error.localizedDescription
        }
    }

    public func forgetPen(profileId: String) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        do {
            let treeToForget = sessionState.knownProfiles.first(where: { $0.id == profileId })?.tree
            try session.forgetProfile(id: profileId)
            if let treeToForget {
                try? bookmarks.removeBookmark(id: treeToForget)
            }
            penPath.removeAll()
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func setAutoInstallQueued(profileId: String, enabled: Bool) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        do {
            try session.editProfiles { store in
                try store.setAutoInstallQueued(id: profileId, enabled: enabled)
            }
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func setAutoInstallTapped(profileId: String, enabled: Bool) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        do {
            try session.editProfiles { store in
                try store.setAutoInstallTapped(id: profileId, enabled: enabled)
            }
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func dismissTapRequest(audioId: Int) {
        session.dismissTapRequest(audioId: audioId)
    }

    // MARK: - Catalog & Metadata

    public func refreshCatalog() {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard !isRefreshingCatalog else { return }
        isRefreshingCatalog = true
        let languages = catalogLanguages
        let libraryRef = library
        let statsRef = usageStats
        bgQueue.async { [weak self] in
            do {
                let unavailable = try libraryRef.refresh(languages: languages)
                statsRef.recordCatalogRefresh(success: true)
                let count = libraryRef.catalog.count
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isRefreshingCatalog = false
                    if !unavailable.isEmpty {
                        let names = CatalogLanguage.allCases
                            .filter { unavailable.contains($0) }
                            .map { self.l10n.catalogLanguageName($0) }
                            .joined(separator: ", ")
                        self.showBanner(self.l10n.plural("catalog_feeds_unavailable_1_s_2_d", names, unavailable.count))
                    } else {
                        self.showBanner(self.l10n.plural("msg_catalog_refreshed_1_d_content_files_including_companion_files", count))
                    }
                }
            } catch {
                statsRef.recordCatalogRefresh(success: false)
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isRefreshingCatalog = false
                    self.showBanner(msg, isError: true)
                }
            }
        }
    }

    public func fetchPublisherDetailsIfNeeded(for books: [BookInfo]) {
        guard !sessionState.demoMode else { return }
        let subset = Array(books.prefix(5))
        guard !subset.isEmpty else { return }
        let libraryRef = library
        bgQueue.async {
            for book in subset {
                _ = libraryRef.fetchPublisherDetailsIfNeeded(for: book)
            }
        }
    }

    // MARK: - Cover Overrides

    public func setCoverOverride(filename: String, data: Data) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        let libraryRef = library
        let statsRef = usageStats
        bgQueue.async { [weak self] in
            do {
                _ = try libraryRef.coverOverrides.setOverride(filename: filename, data: data)
                statsRef.recordCoverOverride()
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.showBanner(self.l10n.s("app_cover_saved"))
                }
            } catch {
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.showBanner(self.l10n.f("app_cover_failed_1_s", msg), isError: true)
                }
            }
        }
    }

    public func removeCoverOverride(filename: String) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        let libraryRef = library
        bgQueue.async { [weak self] in
            do {
                _ = try libraryRef.coverOverrides.removeOverride(filename: filename)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.showBanner(self.l10n.s("app_cover_removed"))
                }
            } catch {
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.showBanner(msg, isError: true)
                }
            }
        }
    }

    public func clearCoverCache() {
        let covers = library.covers
        bgQueue.async { [weak self] in
            covers.clearMemory()
            covers.clearFailures()
            if let urls = try? FileManager.default.contentsOfDirectory(at: covers.directory, includingPropertiesForKeys: nil) {
                for url in urls where url.pathExtension == "img" {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.showBanner(self.l10n.s("ios_storage_cache_cleared"))
            }
        }
    }

    // MARK: - Transfers & Pen Actions

    public func putOnPen(entry: CatalogEntry) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard let profileId = sessionState.selectedProfileId,
              let approved = sessionState.writablePen
        else {
            if sessionState.viewedProfile != nil {
                toggleQueueForViewedPen(entry: entry, forceSelect: true)
            } else {
                showBanner(l10n.s("lib_no_pen_body"), isError: true)
            }
            return
        }
        do {
            _ = try coordinator.enqueuePutOnPen(
                entry: entry,
                expectedProfileId: profileId,
                approved: approved
            )
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func toggleQueueForViewedPen(entry: CatalogEntry, forceSelect: Bool? = nil) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard let profile = sessionState.viewedProfile else {
            showBanner(l10n.s("lib_no_pen_body"), isError: true)
            return
        }
        let currentlySelected = session.targets(for: profile).contains { sameSelection($0, entry) }
        let nextSelected = forceSelect ?? !currentlySelected
        do {
            try session.editProfiles { store in
                try store.setPenSelection(entry: entry, profileId: profile.id, selected: nextSelected)
            }
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func setPenSelection(entry: CatalogEntry, profileId: String, selected: Bool) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        do {
            try session.editProfiles { store in
                try store.setPenSelection(entry: entry, profileId: profileId, selected: selected)
            }
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func setAllPensSelection(entry: CatalogEntry, selected: Bool) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        do {
            try session.editProfiles { store in
                try store.setAllPensSelection(entry: entry, selected: selected)
            }
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func syncPen(plan: PenPlan) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard let approved = sessionState.writablePen else {
            showBanner(l10n.s("sync_blocked_unverified"), isError: true)
            return
        }
        do {
            _ = try coordinator.enqueueApplySelection(plan: plan, approved: approved)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func removeFromPen(file: PenVolumeFile) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard BookActions.removable(filename: file.name, id: file.id) else {
            showBanner(l10n.s("error_shared_support_files_cannot_be_removed_here"), isError: true)
            return
        }
        guard let profileId = sessionState.selectedProfileId,
              let approved = sessionState.writablePen
        else {
            showBanner(l10n.s("error_the_pen_disconnected"), isError: true)
            return
        }
        do {
            _ = try coordinator.enqueueRemove(file: file, expectedProfileId: profileId, approved: approved)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func restoreBackup(_ backup: RemovalBackup) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard let profileId = sessionState.selectedProfileId,
              let approved = sessionState.writablePen
        else {
            showBanner(l10n.s("error_the_pen_disconnected"), isError: true)
            return
        }
        do {
            _ = try coordinator.enqueueRestore(backup: backup, expectedProfileId: profileId, approved: approved)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func downloadToPhone(entry: CatalogEntry) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        do {
            _ = try coordinator.enqueueDownload(entry: entry)
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func deletePhoneDownload(entry: CatalogEntry) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        let url = phone.cacheURL(for: entry)
        let phoneRef = phone
        bgQueue.async { [weak self] in
            do {
                try phoneRef.deleteDownload(url)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.showBanner(self.l10n.s("msg_phone_download_deleted"))
                }
            } catch {
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    self?.showBanner(msg, isError: true)
                }
            }
        }
    }

    public func deleteTitleBackups(confirmed: RemovalBackup, entry: CatalogEntry?) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        let phoneRef = phone
        bgQueue.async { [weak self] in
            do {
                try phoneRef.deleteTitleBackups(confirmed: confirmed, entry: entry)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.showBanner(self.l10n.s("msg_phone_backups_deleted"))
                }
            } catch {
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    self?.showBanner(msg, isError: true)
                }
            }
        }
    }

    public func clearPhoneDownloads() {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        let phoneRef = phone
        bgQueue.async { [weak self] in
            do {
                try phoneRef.clearDownloads()
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.showBanner(self.l10n.s("msg_phone_downloads_deleted_pen_backups_kept"))
                }
            } catch {
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    self?.showBanner(msg, isError: true)
                }
            }
        }
    }

    public func clearAllPhoneAudio() {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        let phoneRef = phone
        bgQueue.async { [weak self] in
            do {
                try phoneRef.clearAll()
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.showBanner(self.l10n.s("msg_all_phone_audio_deleted"))
                }
            } catch {
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    self?.showBanner(msg, isError: true)
                }
            }
        }
    }

    public func cancelTransfer(id: Int64) {
        transferQueue.cancel(id: id)
    }

    // MARK: - Custom .gme Import

    public func inspectLocalGme(url: URL) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        isInspectingLocalGme = true
        let approved = sessionState.writablePen
        let profileId = sessionState.selectedProfileId
        let tempDir = phone.temporary

        bgQueue.async { [weak self] in
            let didStart = url.startAccessingSecurityScopedResource()
            defer {
                if didStart { url.stopAccessingSecurityScopedResource() }
            }
            let filename = url.lastPathComponent
            let stagedURL = tempDir.appendingPathComponent("inspect-\(UUID().uuidString).gme")
            do {
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: stagedURL)
                let result = try LocalGmeInspector.inspect(fileURL: stagedURL, filename: filename)
                let inspected = InspectedLocalGme(
                    stagedURL: stagedURL,
                    filename: result.filename,
                    gme: result.gme,
                    errorMessage: nil,
                    approvedSnapshot: approved,
                    expectedProfileId: profileId
                )
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isInspectingLocalGme = false
                    self.inspectedLocalGme = inspected
                }
            } catch {
                try? FileManager.default.removeItem(at: stagedURL)
                let msg = error.localizedDescription
                let inspected = InspectedLocalGme(
                    stagedURL: stagedURL,
                    filename: filename,
                    gme: nil,
                    errorMessage: msg,
                    approvedSnapshot: approved,
                    expectedProfileId: profileId
                )
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isInspectingLocalGme = false
                    self.inspectedLocalGme = inspected
                }
            }
        }
    }

    public func verdictForLocalGme(_ inspected: InspectedLocalGme) -> LocalGmeInstallVerdict {
        if sessionState.demoMode { return .demoReadOnly }
        guard let gme = inspected.gme else {
            return .invalidFile(inspected.errorMessage ?? l10n.s("more_local_failed"))
        }
        let forbidden = CharacterSet(charactersIn: ":*?\"<>|")
        guard Catalog.safeFilename(inspected.filename),
              inspected.filename.unicodeScalars.allSatisfy({ !forbidden.contains($0) && $0.value != 127 })
        else {
            return .badFilename
        }
        guard (0...999).contains(gme.id) else {
            return .unsupportedProductId(gme.id)
        }
        guard let live = sessionState.writablePen,
              live.connectionId == inspected.approvedSnapshot?.connectionId
        else {
            return .penOfflineCanSaveCopy
        }
        if live.files.contains(where: { $0.name.lowercased() == inspected.filename.lowercased() }) {
            return .filenameAlreadyOnPen
        }
        if let clash = live.files.first(where: { $0.id == gme.id }) {
            return .duplicateProductId(id: gme.id, existingName: clash.name)
        }
        if !hasInstallSpace(free: live.free, size: gme.size) {
            return .insufficientSpace
        }
        return .readyToInstall
    }

    public func installInspectedLocalGme(_ inspected: InspectedLocalGme) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard let gme = inspected.gme else { return }
        do {
            _ = try coordinator.enqueueInstallLocal(
                sourceURL: inspected.stagedURL,
                filename: inspected.filename,
                expectedSha256: gme.sha256,
                expectedProfileId: inspected.expectedProfileId,
                approved: inspected.approvedSnapshot
            )
            inspectedLocalGme = nil
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func saveInspectedLocalGmeOffline(_ inspected: InspectedLocalGme) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard let gme = inspected.gme else { return }
        let phoneRef = phone
        let staged = inspected.stagedURL
        let filename = inspected.filename
        bgQueue.async { [weak self] in
            do {
                try phoneRef.operationGate.withGate {
                    let folder = phoneRef.backups.directory.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let destFile = folder.appendingPathComponent("content.gme")
                    try FileManager.default.copyItem(at: staged, to: destFile)
                    let verified = try GmeFormat.inspect(fileURL: destFile, expectedSize: gme.size, expectedId: gme.id)
                    guard verified.sha256 == gme.sha256 else {
                        try? FileManager.default.removeItem(at: folder)
                        throw BookTransferError.localGmeHashChanged
                    }
                    let backup = RemovalBackup(
                        directory: folder,
                        filename: filename,
                        size: gme.size,
                        audioId: gme.id,
                        sourceDate: nil,
                        fingerprint: GmeFormat.sha256Hex("local-import-v1"),
                        sha256: verified.sha256,
                        savedAt: Int64(Date().timeIntervalSince1970 * 1000),
                        identityKey: nil
                    )
                    try backup.saveManifest()
                    phoneRef.backups.load()
                    phoneRef.updateUsage()
                }
                try? FileManager.default.removeItem(at: staged)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.inspectedLocalGme = nil
                    self.showBanner(self.l10n.s("ios_local_gme_saved_offline"))
                }
            } catch {
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    self?.showBanner(msg, isError: true)
                }
            }
        }
    }

    public func dismissInspectedLocalGme() {
        if let staged = inspectedLocalGme?.stagedURL {
            try? FileManager.default.removeItem(at: staged)
        }
        inspectedLocalGme = nil
    }

    // MARK: - Localized Display Helpers

    public func displayName(for profile: PenProfile?) -> String {
        guard let profile else { return l10n.s("pen_my_pen") }
        if sessionState.demoMode {
            let copy = l10n.demoCopy()
            if profile.id == "00000000-0000-4000-8000-000000000001" { return copy.homePenName }
            if profile.id == "00000000-0000-4000-8000-000000000002" { return copy.travelPenName }
        }
        return profile.name
    }

    public func displayBook(filename: String, audioId: Int?) -> BookInfo? {
        if sessionState.demoMode {
            return DemoLibrary.book(filename: filename, copy: l10n.demoCopy())
        }
        return library.book(filename: filename, id: audioId)
    }

    public func displayCoverBook(filename: String, audioId: Int?) -> BookInfo? {
        if sessionState.demoMode {
            return DemoLibrary.book(filename: filename, copy: l10n.demoCopy())
        }
        return library.coverBook(filename: filename, id: audioId)
    }

    public func displayBooks(filename: String, audioId: Int?) -> [BookInfo] {
        if sessionState.demoMode {
            return DemoLibrary.book(filename: filename, copy: l10n.demoCopy()).map { [$0] } ?? []
        }
        return library.books(filename: filename, id: audioId)
    }

    public func displayTitle(filename: String, audioId: Int?, entry: CatalogEntry? = nil) -> String {
        if let book = displayBook(filename: filename, audioId: audioId) {
            return book.title
        }
        if let entry {
            return entry.title
        }
        let stem = filename.lowercased().hasSuffix(".gme") ? String(filename.dropLast(4)) : filename
        return stem.replacingOccurrences(of: "_", with: " ")
    }

    public func activeTransfer(filename: String, audioId: Int?) -> (item: TransferItem, queuePosition: Int?)? {
        if let active = transferSnapshot.active,
           matchesTransfer(active, filename: filename, audioId: audioId) {
            return (active, nil)
        }
        if let idx = transferSnapshot.queued.firstIndex(where: { matchesTransfer($0, filename: filename, audioId: audioId) }) {
            return (transferSnapshot.queued[idx], idx + 1)
        }
        return nil
    }

    private func matchesTransfer(_ item: TransferItem, filename: String, audioId: Int?) -> Bool {
        guard item.filename.lowercased() == filename.lowercased() else { return false }
        if let a = item.audioId, let b = audioId {
            return a == b
        }
        return true
    }

    // MARK: - Library Row Construction (Zero Item Cap)

    public func buildLibraryRows() -> (rows: [LibraryRowItem], queuedCount: Int, backupsCount: Int) {
        let profile = sessionState.viewedProfile
        let penFiles = sessionState.viewedPen?.files.map { $0.toSavedPenFile() } ?? profile?.files ?? []
        let targets = profile.map { session.targets(for: $0) } ?? []
        let liveSelected = catalogLanguages.contains(where: \.liveSupported)

        var items: [LibraryRowItem] = []
        var coveredKeys = Set<String>()

        func makeKey(_ filename: String, _ id: Int?) -> String {
            "\(filename.lowercased())|\(id.map(String.init) ?? "none")"
        }

        if liveSelected || sessionState.demoMode {
            for entry in libraryState.catalog {
                let matchedPenFile = penFiles.first { $0.id == entry.id && entry.matchesFile(name: $0.name, audioId: $0.id) }
                let backup = phone.backup(filename: entry.filename, entry: entry, profile: profile, demoMode: sessionState.demoMode)
                let book = displayBook(filename: entry.filename, audioId: entry.id)
                let cover = displayCoverBook(filename: entry.filename, audioId: entry.id)
                let kind = classifyProductKind(book: book ?? cover, filename: entry.filename, audioId: entry.id, inCatalog: true)
                let isQueued = matchedPenFile == nil && targets.contains { sameSelection($0, entry) }
                let transferring = activeTransfer(filename: entry.filename, audioId: entry.id) != nil
                items.append(LibraryRowItem(
                    filename: entry.filename,
                    audioId: entry.id,
                    title: book?.title ?? entry.title,
                    series: book?.series,
                    size: entry.size,
                    productKind: kind,
                    catalogEntry: entry,
                    penFile: matchedPenFile,
                    backup: backup,
                    coverBook: cover,
                    isOnPen: matchedPenFile != nil,
                    isQueued: isQueued,
                    isTransferring: transferring,
                    isProtected: !BookActions.removable(filename: entry.filename, id: entry.id)
                ))
                coveredKeys.insert(makeKey(entry.filename, entry.id))
                if let matchedPenFile {
                    coveredKeys.insert(makeKey(matchedPenFile.name, matchedPenFile.id))
                }
            }
        }

        // Unlisted pen files stay visible even when no live catalog is loaded.
        for file in penFiles {
            let key = makeKey(file.name, file.id)
            if coveredKeys.contains(key) { continue }
            let entry = library.catalogEntry(filename: file.name, id: file.id)
            let book = displayBook(filename: file.name, audioId: file.id)
            let cover = displayCoverBook(filename: file.name, audioId: file.id)
            let kind = classifyProductKind(book: book ?? cover, filename: file.name, audioId: file.id, inCatalog: entry != nil)
            let backup = phone.backup(filename: file.name, entry: entry, profile: profile, demoMode: sessionState.demoMode)
            items.append(LibraryRowItem(
                filename: file.name,
                audioId: file.id,
                title: displayTitle(filename: file.name, audioId: file.id, entry: entry),
                series: book?.series,
                size: file.size,
                productKind: kind,
                catalogEntry: entry,
                penFile: file,
                backup: backup,
                coverBook: cover,
                isOnPen: true,
                isQueued: false,
                isTransferring: activeTransfer(filename: file.name, audioId: file.id) != nil,
                isProtected: !BookActions.removable(filename: file.name, id: file.id)
            ))
            coveredKeys.insert(key)
        }

        // Unlisted phone backups
        if !sessionState.demoMode {
            for backup in phone.backups.latestCopies() {
                let key = makeKey(backup.filename, backup.audioId)
                if coveredKeys.contains(key) { continue }
                let entry = library.catalogEntry(filename: backup.filename, id: backup.audioId)
                let book = displayBook(filename: backup.filename, audioId: backup.audioId)
                let cover = displayCoverBook(filename: backup.filename, audioId: backup.audioId)
                let kind = classifyProductKind(book: book ?? cover, filename: backup.filename, audioId: backup.audioId, inCatalog: entry != nil)
                items.append(LibraryRowItem(
                    filename: backup.filename,
                    audioId: backup.audioId,
                    title: displayTitle(filename: backup.filename, audioId: backup.audioId, entry: entry),
                    series: book?.series,
                    size: backup.size,
                    productKind: kind,
                    catalogEntry: entry,
                    penFile: nil,
                    backup: backup,
                    coverBook: cover,
                    isOnPen: false,
                    isQueued: false,
                    isTransferring: activeTransfer(filename: backup.filename, audioId: backup.audioId) != nil,
                    isProtected: !BookActions.removable(filename: backup.filename, id: backup.audioId)
                ))
                coveredKeys.insert(key)
            }
        }

        let queuedCount = items.filter(\.isQueued).count
        let backupsCount = items.filter { $0.backup != nil }.count

        let filteredByChip: [LibraryRowItem] = items.filter { item in
            switch libraryFilter {
            case .all: return true
            case .onPen: return item.isOnPen
            case .games: return item.productKind == .game
            case .books: return item.productKind == .book
            case .queued: return item.isQueued
            case .backups: return item.backup != nil
            }
        }

        let q = libraryQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let searched: [LibraryRowItem]
        if q.isEmpty {
            searched = filteredByChip
        } else {
            searched = filteredByChip.filter { item in
                if item.title.lowercased().contains(q) { return true }
                if let s = item.series, s.lowercased().contains(q) { return true }
                if item.filename.lowercased().contains(q) { return true }
                if let id = item.audioId, String(id) == q { return true }
                if let entry = item.catalogEntry, entry.title.lowercased().contains(q) { return true }
                let editions = displayBooks(filename: item.filename, audioId: item.audioId)
                return editions.contains { $0.title.lowercased().contains(q) || ($0.series?.lowercased().contains(q) ?? false) }
            }
        }

        return (searched, queuedCount, backupsCount)
    }

    // MARK: - Plan & Tap Helpers

    public func currentPlan(for profile: PenProfile) -> PenPlan {
        PenPlan.create(profile: profile, targets: session.targets(for: profile))
    }

    public func resolvedTapRequests() -> [ResolvedTapRequest] {
        session.resolvedTapRequests(catalog: libraryState.catalog)
    }

    // MARK: - Notices

    public func showDemoReadOnlyNotice() {
        showBanner(l10n.s("ui_demo_readonly"), isError: false)
    }

    public func showBanner(_ message: String, isError: Bool = false) {
        bannerMessage = message
        bannerIsError = isError
        bannerDismissTask?.cancel()
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.bannerMessage = nil
        }
    }

    public func dismissBanner() {
        bannerDismissTask?.cancel()
        bannerMessage = nil
    }

    // MARK: - Bundled Legal Notices

    public func loadThirdPartyNotices() -> String {
        if let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return "Pen Library for tiptoi — MIT License."
    }

    // MARK: - Private wiring

    private func bindObservers() {
        @Sendable func deliverOnMain(_ work: @escaping @MainActor @Sendable () -> Void) {
            if Thread.isMainThread {
                MainActor.assumeIsolated { work() }
            } else {
                Task { @MainActor in work() }
            }
        }

        let sId = session.state.addListener { [weak self] next in
            deliverOnMain { self?.sessionState = next }
        }
        let tId = session.themePreference.addListener { [weak self] next in
            deliverOnMain { self?.themePreference = next }
        }
        let cId = session.catalogLanguages.addListener { [weak self] next in
            deliverOnMain { self?.catalogLanguages = next }
        }
        let lId = library.state.addListener { [weak self] next in
            deliverOnMain { self?.libraryState = next }
        }
        let pId = phone.state.addListener { [weak self] next in
            deliverOnMain { self?.phoneState = next }
        }
        let qId = transferQueue.state.addListener { [weak self] next in
            deliverOnMain { self?.transferSnapshot = next }
        }
        let oId = library.coverOverrides.revision.addListener { [weak self] next in
            deliverOnMain { self?.coverOverridesRevision = next }
        }

        let sessionRef = session
        let libraryRef = library
        let phoneRef = phone
        let queueRef = transferQueue
        observerBag.add { sessionRef.state.removeListener(sId) }
        observerBag.add { sessionRef.themePreference.removeListener(tId) }
        observerBag.add { sessionRef.catalogLanguages.removeListener(cId) }
        observerBag.add { libraryRef.state.removeListener(lId) }
        observerBag.add { phoneRef.state.removeListener(pId) }
        observerBag.add { queueRef.state.removeListener(qId) }
        observerBag.add { libraryRef.coverOverrides.revision.removeListener(oId) }
    }

    private static func defaultStorageRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("PenLibrary", isDirectory: true)
    }

    private static func excludeCachesFromBackup(root: URL) {
        for name in ["covers", "downloads", "transfer-audio", "metadata"] {
            var dir = root.appendingPathComponent(name, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
        }
    }

    // MARK: - DEBUG-Only Launch Arguments & Synthetic Pen Helper

    #if DEBUG
    private static func resetState(storageRoot: URL, preferences: any KeyValuePreferences) {
        try? FileManager.default.removeItem(at: storageRoot)
        for key in [
            PenSessionStore.treeKey,
            PenSessionStore.selectedProfileKey,
            PenSessionStore.themePreferenceKey,
            PenSessionStore.catalogLanguagesKey,
            PhoneStorageStore.audioRetentionKey,
            Self.appLanguageKey,
            Self.libraryGridKey,
        ] {
            preferences.set(nil, forKey: key)
        }
    }

    private func applyDebugLaunchArguments(_ args: [String]) {
        if let idx = args.firstIndex(of: "--language"), idx + 1 < args.count {
            let lang = AppLanguage.parse(args[idx + 1])
            self.appLanguage = lang
        }
        if let idx = args.firstIndex(of: "--theme"), idx + 1 < args.count {
            let pref = ThemePreference.parse(args[idx + 1])
            session.setThemePreference(pref)
            self.themePreference = pref
        }
        if args.contains("--demo") {
            session.setDemo(true)
            library.setDemo(true)
            self.sessionState = session.state.value
            self.libraryState = library.state.value
        }
    }

    /// Creates a real temporary POSIX folder with a valid 64-byte `.tiptoi.log` and optional valid `.gme` files
    /// so Simulator and physical-device QA can exercise the full `PosixPenVolume` / `PenStorageCore` stack
    /// without bypassing any safety invariant (`.part` staging, `fsync`, `F_NOCACHE` read-back, backup-before-delete).
    public func mountSyntheticDebugPen(serial: String = "DEBUGPEN0001") {
        guard !sessionState.demoMode else {
            showDemoReadOnlyNotice()
            return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pen-debug-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var logBytes = Data(repeating: 0, count: 64)
            let sData = Data(serial.utf8.prefix(16))
            logBytes.replaceSubrange(0..<sData.count, with: sData)
            let fw = Data("V4.00".utf8)
            logBytes.replaceSubrange(16..<(16 + fw.count), with: fw)
            let lang = Data("GERMAN".utf8)
            logBytes.replaceSubrange(32..<(32 + lang.count), with: lang)
            try logBytes.write(to: dir.appendingPathComponent(".tiptoi.log"))

            try Self.makeValidSyntheticGme(productId: 14999).write(to: dir.appendingPathComponent("WissenManage.gme"))
            try Self.makeValidSyntheticGme(productId: 123).write(to: dir.appendingPathComponent("Debug_Book.gme"))

            let treeId = "debug-synthetic-pen"
            posixVolume.mount(treeId: treeId, at: dir)
            let snapshot = try storage.scanPen(treeId: treeId, details: true)
            _ = try session.record(snapshot: snapshot, select: true)
            if let old = syntheticPenDir {
                try? FileManager.default.removeItem(at: old)
            }
            syntheticPenDir = dir
            showBanner("Mounted synthetic debug pen (\(snapshot.files.count) files)")
        } catch {
            try? FileManager.default.removeItem(at: dir)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func unmountSyntheticDebugPen() {
        posixVolume.unmount(treeId: "debug-synthetic-pen")
        if let dir = syntheticPenDir {
            try? FileManager.default.removeItem(at: dir)
            syntheticPenDir = nil
        }
        session.clearConnection()
    }

    private static func makeValidSyntheticGme(productId: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: 64)
        // Magic 0x238b little-endian at offset 8
        bytes[8] = 0x8b
        bytes[9] = 0x23
        // Product ID little-endian at offset 20
        let pid = UInt32(productId)
        bytes[20] = UInt8(pid & 0xFF)
        bytes[21] = UInt8((pid >> 8) & 0xFF)
        bytes[22] = UInt8((pid >> 16) & 0xFF)
        bytes[23] = UInt8((pid >> 24) & 0xFF)
        // Trailing 4-byte checksum (sum of all preceding bytes mod 2^32)
        var sum: UInt32 = 0
        for i in 0..<(bytes.count - 4) {
            sum = sum &+ UInt32(bytes[i])
        }
        let tail = bytes.count - 4
        bytes[tail] = UInt8(sum & 0xFF)
        bytes[tail + 1] = UInt8((sum >> 8) & 0xFF)
        bytes[tail + 2] = UInt8((sum >> 16) & 0xFF)
        bytes[tail + 3] = UInt8((sum >> 24) & 0xFF)
        return Data(bytes)
    }
    #endif
}
