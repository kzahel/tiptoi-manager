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
    let catalogEntry: CatalogEntry?

    public init(filename: String, audioId: Int?, catalogEntry: CatalogEntry? = nil) {
        self.filename = filename
        self.audioId = audioId
        self.catalogEntry = catalogEntry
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

#if DEBUG
enum DebugUsbConnectorOverride: String {
    case automatic, lightning, unknown
    case usbC = "usbc"

    var connector: DeviceUsbConnector {
        switch self {
        case .automatic: return .current
        case .lightning: return .lightning
        case .usbC: return .usbC
        case .unknown: return .unknown
        }
    }
}
#endif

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
    /// Every language of a 1-to-1 book this single row stands for (empty for ordinary titles).
    public var languageVariants: [CatalogEntry] = []
    /// Language of the variant on the viewed pen, when this row is a 1-to-1 book.
    public var installedLanguage: CatalogLanguage? = nil
    /// Language whose title, cover, kind and size this row shows, when it is a 1-to-1 book.
    public var displayLanguage: CatalogLanguage? = nil
    /// A language other than the shown one is queued, so the language must be picked in Book details.
    public var needsLanguageChoice: Bool = false
    var variantRoute: TitleRoute? = nil

    public enum ID: Hashable, Sendable {
        case catalog(CatalogEntry)
        case file(filename: String, audioId: Int?)
        case languageVariants(audioId: Int)
    }

    public var id: ID {
        if !languageVariants.isEmpty, let audioId { return .languageVariants(audioId: audioId) }
        if let catalogEntry { return .catalog(catalogEntry) }
        return .file(filename: filename.lowercased(), audioId: audioId)
    }

    /// For a 1-to-1 book: the language on the pen, else a single queued language, else the shown one.
    public var route: TitleRoute {
        variantRoute ?? TitleRoute(filename: filename, audioId: audioId, catalogEntry: catalogEntry)
    }
}

/// Case- and diacritic-insensitive search, so "decouverte" and "découverte" find the same title.
func searchMatches(_ text: String?, _ query: String) -> Bool {
    guard let text, !query.isEmpty else { return false }
    return text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
}

/// Captured target pen snapshot & connection epoch bound when a confirmation sheet or
/// custom `.gme` picker is opened so actions cannot execute against a different or reconnected pen.
public struct PenConfirmationTarget: Equatable, Hashable, Sendable {
    public let profileId: String
    public let profileDisplayName: String
    public let connectionId: String
    public let connectionEpoch: UInt64
    public let approvedSnapshot: PenVolumeSnapshot

    public init(
        profileId: String,
        profileDisplayName: String,
        connectionId: String,
        connectionEpoch: UInt64,
        approvedSnapshot: PenVolumeSnapshot
    ) {
        self.profileId = profileId
        self.profileDisplayName = profileDisplayName
        self.connectionId = connectionId
        self.connectionEpoch = connectionEpoch
        self.approvedSnapshot = approvedSnapshot
    }
}

/// Resolved identity and action targets for `TitleDetailView`, strictly keyed by filename + audio ID.
public struct TitleDetailResolution: Sendable {
    public let entry: CatalogEntry?
    public let canonicalFilename: String
    public let resolvedAudioId: Int?
    public let matchedPenFile: SavedPenFile?
    public let livePenFile: PenVolumeFile?
    public let backup: RemovalBackup?
    public let isDownloaded: Bool
    public let isQueued: Bool
    public let removable: Bool
    public let catalogLanguage: CatalogLanguage?
    public let languageVariants: [CatalogLanguageVariants.Variant]
    public let installedLanguages: Set<CatalogLanguage>
    let languageSwitch: TitleLanguageSwitch?
    let hasLanguageCollision: Bool
}

struct TitleLanguageSwitch: Sendable {
    let oldLanguage: CatalogLanguage
    let newLanguage: CatalogLanguage
    let oldFile: PenVolumeFile
    let newEntry: CatalogEntry
}

public struct InspectedLocalGme: Identifiable, Sendable {
    public let id = UUID()
    public let stagedURL: URL
    public let filename: String
    public let gme: GmeResult?
    public let errorMessage: String?
    public let confirmationTarget: PenConfirmationTarget?

    public var approvedSnapshot: PenVolumeSnapshot? {
        confirmationTarget?.approvedSnapshot
    }

    public var expectedProfileId: String? {
        confirmationTarget?.profileId
    }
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
    case penChanged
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
    public let mountRegistry: ActivePenMountRegistry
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

    // Monotonic revisions applied on MainActor so stale async observer deliveries cannot clobber newer snapshots.
    private var appliedSessionRevision: UInt64 = 0
    private var appliedLibraryRevision: UInt64 = 0
    private var appliedPhoneRevision: UInt64 = 0
    private var appliedTransferRevision: UInt64 = 0
    private var notifiedFinishedTransferIDs: Set<Int64>
    private var appliedThemeRevision: UInt64 = 0
    private var appliedCatalogLangRevision: UInt64 = 0
    private var appliedCoverOverridesRevision: UInt64 = 0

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
    public var isSavingLocalGmeOffline: Bool = false
    public var localGmeOfflineError: String? = nil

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

    public private(set) var activePhoneStorageOperations: Int = 0
    private var pendingLocalGmeTarget: PenConfirmationTarget? = nil
    private var handedOffLocalGmeIds: Set<UUID> = []
    private var deferredReconnectPending: Bool = false
    private nonisolated let observerBag = ObserverBag()
    private var started = false
    private var foregroundCatalogCheckPending = false
    private var bannerDismissTask: Task<Void, Never>?
    internal let bgQueue = DispatchQueue(label: "io.github.kzahel.tiptoimanager.app-bg", qos: .userInitiated)
    private let catalogQueue = DispatchQueue(label: "io.github.kzahel.tiptoimanager.catalog", qos: .userInitiated)
    private let publisherDetailsQueue = DispatchQueue(label: "io.github.kzahel.tiptoimanager.publisher-details", qos: .utility)

    #if DEBUG
    private nonisolated static let syntheticPenTreeId = "debug-synthetic-pen"
    private var syntheticPenDir: URL?
    var debugUsbConnectorOverride: DebugUsbConnectorOverride = .automatic
    private(set) var debugBatteryStateOverride: ExternalPowerState?
    public private(set) var isCleaningOrphanedStagingFiles = false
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
        let registry = ActivePenMountRegistry(volume: volume)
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
            mountRegistry: registry,
            onSyncBookInstalled: {
                stats.recordSyncBookInstalled()
            }
        )

        self.posixVolume = volume
        self.mountRegistry = registry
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

        let initialSession = sessionStore.state.snapshotWithRevision()
        let initialLibrary = libraryStore.state.snapshotWithRevision()
        let initialPhone = phoneStore.state.snapshotWithRevision()
        let initialQueue = queue.state.snapshotWithRevision()
        let initialTheme = sessionStore.themePreference.snapshotWithRevision()
        let initialLangs = sessionStore.catalogLanguages.snapshotWithRevision()
        let initialOverrides = libraryStore.coverOverrides.revision.snapshotWithRevision()

        self.sessionState = initialSession.value
        self.appliedSessionRevision = initialSession.revision
        self.libraryState = initialLibrary.value
        self.appliedLibraryRevision = initialLibrary.revision
        self.phoneState = initialPhone.value
        self.appliedPhoneRevision = initialPhone.revision
        self.transferSnapshot = initialQueue.value
        self.notifiedFinishedTransferIDs = Set(initialQueue.value.recent.map(\.id))
        self.appliedTransferRevision = initialQueue.revision
        self.themePreference = initialTheme.value
        self.appliedThemeRevision = initialTheme.revision
        self.catalogLanguages = initialLangs.value
        self.appliedCatalogLangRevision = initialLangs.revision
        self.coverOverridesRevision = initialOverrides.value
        self.appliedCoverOverridesRevision = initialOverrides.revision

        bindObservers()
        volume.onMountRevoked = { [weak self, weak registry] treeId in
            guard registry?.currentTreeId == treeId else { return }
            Task { @MainActor [weak self] in
                guard let self, self.posixVolume.isMountRevoked(treeId: treeId) else { return }
                self.deferredReconnectPending = true
                self.retryDeferredReconnectIfReady()
            }
        }
        registry.setOnAllLeasesDrained { [weak self] in
            Task { @MainActor [weak self] in
                self?.retryDeferredReconnectIfReady()
            }
        }
        #if DEBUG
        applyDebugLaunchArguments(processArguments)
        #endif
    }

    // MARK: - Lifecycle

    public func start() {
        guard !started else { return }
        started = true

        try? session.load()
        library.load(languages: session.catalogLanguages.value)
        phone.load()
        bookmarks.load()
        usageStats.load()
        usageStats.recordKnownPenCount(profiles.all.count)

        if foregroundTracker.onForeground() {
            let buildNumber = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
            usageStats.recordLaunch(versionCode: buildNumber)
        }

        // Sync snapshots atomically with their revisions immediately after initial load.
        syncSnapshotsFromStores()
        scheduleCatalogCheck()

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
            scheduleCatalogCheck()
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
        let registryRef = mountRegistry
        let storageRef = storage
        let sessionRef = session
        let statsRef = usageStats

        bgQueue.async { [weak self] in
            let previous = sessionRef.state.value
            guard registryRef.prepareForFolderPick(at: url) else {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isScanningPen = false
                    self.connectNeedsRetry = true
                    self.connectErrorMessage = self.l10n.s("app_wait_for_transfer")
                    self.retryDeferredReconnectIfReady()
                }
                return
            }
            if let treeId = previous.pen?.treeId, volumeRef.mountToken(for: treeId) == nil {
                sessionRef.clearConnection(expectedConnectionId: previous.connectionId)
            }

            do {
                let saved: SavedBookmark
                do {
                    let didStart = url.startAccessingSecurityScopedResource()
                    defer { if didStart { url.stopAccessingSecurityScopedResource() } }
                    saved = try bookmarksRef.saveBookmark(for: url)
                }
                let treeId = saved.id
                let resolved = try bookmarksRef.resolve(id: treeId)
                volumeRef.mount(treeId: treeId, at: resolved.url)
                let mountToken = volumeRef.mountToken(for: treeId)
                do {
                    let snapshot = try storageRef.scanPen(treeId: treeId, details: true)
                    registryRef.adoptMounted(treeId: treeId, url: resolved.url, access: resolved.access)
                    _ = try sessionRef.record(snapshot: snapshot, select: true, mountToken: mountToken)
                    statsRef.recordPenConnected(knownPenCount: sessionRef.knownProfiles.count)
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isScanningPen = false
                        self.connectNeedsRetry = false
                        self.connectErrorMessage = nil
                        self.penPath.removeAll { if case .connectWizard = $0 { return true }; return false }
                        self.showBanner(self.l10n.plural("msg_1_s_scanned_2_d_files", self.displayName(for: self.sessionState.viewedProfile), snapshot.files.count))
                        self.handleScannedMount(treeId: snapshot.treeId)
                    }
                } catch {
                    if registryRef.currentTreeId == treeId {
                        registryRef.retire(treeId: treeId)
                    } else {
                        volumeRef.unmount(treeId: treeId)
                        resolved.access.end()
                    }
                    try? bookmarksRef.removeBookmark(id: saved.id)
                    statsRef.recordPenScanFailed()
                    let isMissingLog = (error as? PenStorageError) == .missingTiptoiLog
                    let msg = error.localizedDescription
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isScanningPen = false
                        self.connectNeedsRetry = true
                        self.connectErrorMessage = isMissingLog ? self.l10n.s("pen_not_a_pen") : msg
                        self.retryDeferredReconnectIfReady()
                    }
                }
            } catch {
                statsRef.recordPickerFailed()
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isScanningPen = false
                    self.connectNeedsRetry = true
                    self.connectErrorMessage = msg
                    self.retryDeferredReconnectIfReady()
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
        if bookmarks.all.isEmpty && sessionState.pen == nil {
            return
        }

        // Wait for admitted operations to finish before probing or replacing mounts.
        guard !mountRegistry.hasActiveTransfers(), !transferQueue.state.value.isBusy else {
            deferredReconnectPending = true
            return
        }
        deferredReconnectPending = false

        let bookmarksRef = bookmarks
        let volumeRef = posixVolume
        let registryRef = mountRegistry
        let storageRef = storage
        let sessionRef = session
        let statsRef = usageStats
        let queueRef = transferQueue
        let hadConnection = sessionState.pen != nil
        let existingConnId = sessionState.connectionId

        isScanningPen = true
        bgQueue.async { [weak self] in
            guard !registryRef.hasActiveTransfers(), !queueRef.state.value.isBusy else {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isScanningPen = false
                    self.deferredReconnectPending = true
                    self.retryDeferredReconnectIfReady()
                }
                return
            }

            var candidates = bookmarksRef.all.map(\.id)
            if let activeTree = registryRef.currentTreeId,
               let index = candidates.firstIndex(of: activeTree) {
                candidates.remove(at: index)
                candidates.insert(activeTree, at: 0)
            }
            var matched: (treeId: String, snapshot: PenVolumeSnapshot, reusedExisting: Bool, mountToken: String?)?
            var deferredDueToBusy = false

            for treeId in candidates {
                guard let outcome = try? registryRef.prepareReconnectMount(treeId: treeId, resolve: {
                    try bookmarksRef.resolve(id: treeId)
                }) else { continue }

                let reusedExisting: Bool
                let token: String?
                switch outcome {
                case .deferredBusy:
                    deferredDueToBusy = true
                    continue
                case .reusedHealthy:
                    reusedExisting = true
                    token = volumeRef.mountToken(for: treeId)
                case .mountedFresh(let mountToken):
                    reusedExisting = false
                    token = mountToken
                }

                guard let snapshot = try? storageRef.scanPen(treeId: treeId, details: true) else {
                    if !reusedExisting || !volumeRef.isMountHealthy(treeId: treeId) {
                        registryRef.retire(treeId: treeId)
                    }
                    continue
                }
                matched = (treeId, snapshot, reusedExisting, token)
                break
            }

            if let match = matched {
                do {
                    guard !sessionRef.state.value.demoMode else {
                        if !match.reusedExisting {
                            registryRef.retire(treeId: match.treeId)
                        }
                        Task { @MainActor [weak self] in
                            self?.isScanningPen = false
                        }
                        return
                    }
                    registryRef.promoteCurrent(treeId: match.treeId)
                    _ = try sessionRef.record(snapshot: match.snapshot, select: nil, mountToken: match.mountToken)
                    if !hadConnection {
                        statsRef.recordPenConnected(knownPenCount: sessionRef.knownProfiles.count)
                    }
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isScanningPen = false
                        self.connectNeedsRetry = false
                        self.connectErrorMessage = nil
                        self.handleScannedMount(treeId: match.treeId)
                    }
                } catch {
                    if !match.reusedExisting {
                        registryRef.retire(treeId: match.treeId)
                    }
                    Task { @MainActor [weak self] in
                        self?.isScanningPen = false
                        self?.retryDeferredReconnectIfReady()
                    }
                }
            } else {
                let current = sessionRef.state.value
                #if DEBUG
                let isSynthetic = current.pen?.treeId == Self.syntheticPenTreeId
                #else
                let isSynthetic = false
                #endif
                if !deferredDueToBusy, hadConnection, current.connectionId == existingConnId, !isSynthetic {
                    registryRef.retire()
                    sessionRef.clearConnection(expectedConnectionId: existingConnId)
                }

                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isScanningPen = false
                    if deferredDueToBusy {
                        self.deferredReconnectPending = true
                        self.retryDeferredReconnectIfReady()
                        return
                    }
                    self.deferredReconnectPending = false
                }
            }
        }
    }

    private func retryDeferredReconnectIfReady() {
        guard deferredReconnectPending else { return }
        guard !sessionState.demoMode else { return }
        guard !isScanningPen else { return }
        guard !transferQueue.state.value.isBusy else { return }
        guard !mountRegistry.hasActiveTransfers() else { return }
        deferredReconnectPending = false
        reconnectSavedBookmarks()
    }

    private func handleScannedMount(treeId: String) {
        if posixVolume.isMountRevoked(treeId: treeId) {
            deferredReconnectPending = true
        } else if let pen = session.state.value.pen, pen.treeId == treeId, !session.state.value.demoMode {
            if session.adoptPenLanguageIfDefault(pen.identity.language) {
                let selected = session.catalogLanguages.value
                library.setActiveLanguages(selected)
                scheduleCatalogCheck(languages: selected)
            }
            if session.state.value.writablePen?.treeId == treeId {
                let current = library.state.value
                let picks = session.claimAutoInstallsIfReady(
                    catalog: current.catalog, entryLanguages: current.entryLanguages,
                    cachedEntriesByLanguage: current.cachedEntriesByLanguage
                )
                enqueueAutoInstalls(picks)
            }
        }
        retryDeferredReconnectIfReady()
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
                expectedConnectionEpoch: sessionState.connectionEpoch,
                requiredReserve: autoInstallReserve,
                automatic: true
            )
        }
    }

    // MARK: - Demo Mode & Preferences

    public var hasActiveRealOperations: Bool {
        #if DEBUG
        if isCleaningOrphanedStagingFiles { return true }
        #endif
        return transferQueue.state.value.isBusy ||
            isSavingLocalGmeOffline ||
            isInspectingLocalGme ||
            activePhoneStorageOperations > 0
    }

    @discardableResult
    public func setDemoMode(_ enabled: Bool) -> Bool {
        if enabled && hasActiveRealOperations {
            showBanner(l10n.s("app_wait_for_transfer"), isError: true)
            return false
        }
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
        return true
    }

    public func setThemePreference(_ pref: ThemePreference) {
        session.setThemePreference(pref)
    }

    public func setCatalogLanguages(_ languages: Set<CatalogLanguage>) {
        let selected = CatalogLanguage.onlySelectable(languages)
        let previous = session.catalogLanguages.value
        session.setCatalogLanguages(selected)
        library.setActiveLanguages(selected)
        let added = selected.subtracting(previous)
        if !added.isEmpty { scheduleCatalogCheck(languages: added) }
    }

    public func setAdaptForeignLanguageAudio(_ enabled: Bool) {
        guard !session.state.value.demoMode else { return }
        phone.setAdaptForeignLanguageAudio(enabled)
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

    private func scheduleCatalogCheck(languages: Set<CatalogLanguage>? = nil) {
        guard started, !sessionState.demoMode, languages != nil || library.hasCachedCatalog,
              library.hasStaleCatalog(languages: languages) else { return }
        if languages == nil {
            guard !foregroundCatalogCheckPending else { return }
            foregroundCatalogCheckPending = true
        }
        let libraryRef = library
        catalogQueue.async { [weak self] in
            _ = try? libraryRef.refreshIfStale(languages: languages)
            if languages == nil {
                Task { @MainActor [weak self] in self?.foregroundCatalogCheckPending = false }
            }
        }
    }

    public func refreshCatalog() {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard !isRefreshingCatalog else { return }
        isRefreshingCatalog = true
        let libraryRef = library
        let statsRef = usageStats
        catalogQueue.async { [weak self] in
            do {
                let result = try libraryRef.refresh(force: true)
                let unavailable = result.unavailable
                let allFailed = result.refreshed.isEmpty && !unavailable.isEmpty
                if !libraryRef.state.value.demoMode { statsRef.recordCatalogRefresh(success: !allFailed) }
                let count = libraryRef.catalog.count
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isRefreshingCatalog = false
                    guard !self.sessionState.demoMode else { return }
                    let refreshed = self.l10n.plural("msg_catalog_refreshed_1_d_content_files_including_companion_files", count)
                    let message: String
                    if unavailable.isEmpty {
                        message = refreshed
                    } else {
                        let failure = self.l10n.catalogUnavailableMessage(unavailable)
                        message = allFailed ? failure : self.l10n.f("ui_two_sentences", refreshed, failure)
                    }
                    self.showBanner(message, isError: allFailed)
                }
            } catch {
                statsRef.recordCatalogRefresh(success: false)
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isRefreshingCatalog = false
                    guard !self.sessionState.demoMode else { return }
                    self.showBanner(msg, isError: true)
                }
            }
        }
    }

    public func fetchPublisherDetailsIfNeeded(for books: [BookInfo]) {
        guard !sessionState.demoMode else { return }
        let subset = books.prefix(5).filter { $0.publisherUrl != nil }
        guard !subset.isEmpty else { return }
        let libraryRef = library
        publisherDetailsQueue.async {
            for book in subset {
                _ = libraryRef.fetchPublisherDetailsIfNeeded(for: book)
            }
        }
    }

    // MARK: - Cover Overrides

    public func setCoverOverride(filename: String, data: Data) {
        let libraryRef = library
        let statsRef = usageStats
        let failTemplate = l10n.s("app_cover_failed_1_s")
        runPhoneStorageMutation(
            successBanner: l10n.s("app_cover_saved"),
            errorMessage: { error in String(format: failTemplate, error.localizedDescription) }
        ) {
            _ = try libraryRef.coverOverrides.setOverride(filename: filename, data: data)
            statsRef.recordCoverOverride()
        }
    }

    public func removeCoverOverride(filename: String) {
        let libraryRef = library
        runPhoneStorageMutation(successBanner: l10n.s("app_cover_removed")) {
            _ = try libraryRef.coverOverrides.removeOverride(filename: filename)
        }
    }

    public func clearCoverCache() {
        let covers = library.covers
        runPhoneStorageMutation(successBanner: l10n.s("ios_storage_cache_cleared")) {
            covers.clearMemory()
            covers.clearFailures()
            if let urls = try? FileManager.default.contentsOfDirectory(at: covers.directory, includingPropertiesForKeys: nil) {
                for url in urls where url.pathExtension == "img" {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    // MARK: - Confirmation Targets & Pen Actions

    public func capturePenTarget() -> PenConfirmationTarget? {
        guard !sessionState.demoMode,
              let profileId = sessionState.selectedProfileId,
              let live = sessionState.writablePen,
              let connectionId = live.connectionId
        else {
            return nil
        }
        return PenConfirmationTarget(
            profileId: profileId,
            profileDisplayName: displayName(for: sessionState.viewedProfile),
            connectionId: connectionId,
            connectionEpoch: sessionState.connectionEpoch,
            approvedSnapshot: live
        )
    }

    public func isConfirmationTargetValid(_ target: PenConfirmationTarget) -> Bool {
        guard !sessionState.demoMode,
              sessionState.selectedProfileId == target.profileId,
              sessionState.connectionEpoch == target.connectionEpoch,
              sessionState.connectionId == target.connectionId,
              let live = sessionState.writablePen,
              live.connectionId == target.connectionId,
              live.identity.key == target.approvedSnapshot.identity.key,
              live.fingerprint == target.approvedSnapshot.fingerprint,
              live.treeId == target.approvedSnapshot.treeId
        else {
            return false
        }
        return true
    }

    private func canStartPenTransfer() -> Bool {
        guard let treeId = sessionState.writablePen?.treeId else { return true }
        guard posixVolume.isMountHealthy(treeId: treeId) else {
            deferredReconnectPending = true
            retryDeferredReconnectIfReady()
            showBanner(l10n.s("error_the_pen_disconnected"), isError: true)
            return false
        }
        return true
    }

    public func putOnPen(entry: CatalogEntry, target: PenConfirmationTarget? = nil) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard canStartPenTransfer() else { return }
        let resolvedTarget: PenConfirmationTarget
        if let target {
            guard isConfirmationTargetValid(target) else {
                showBanner(l10n.s("error_the_selected_pen_changed_review_the_destination_again"), isError: true)
                return
            }
            resolvedTarget = target
        } else if let captured = capturePenTarget() {
            resolvedTarget = captured
        } else {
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
                expectedProfileId: resolvedTarget.profileId,
                approved: resolvedTarget.approvedSnapshot,
                expectedConnectionEpoch: resolvedTarget.connectionEpoch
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

    @discardableResult
    public func syncPen(plan: PenPlan, target: PenConfirmationTarget? = nil) -> Bool {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return false
        }
        guard canStartPenTransfer() else { return false }
        let resolvedTarget: PenConfirmationTarget
        if let target {
            guard isConfirmationTargetValid(target), target.profileId == plan.profileId else {
                showBanner(l10n.s("error_the_selected_pen_changed_review_the_destination_again"), isError: true)
                return false
            }
            resolvedTarget = target
        } else if let captured = capturePenTarget(), captured.profileId == plan.profileId {
            resolvedTarget = captured
        } else {
            showBanner(l10n.s("sync_blocked_unverified"), isError: true)
            return false
        }
        do {
            _ = try coordinator.enqueueApplySelection(
                plan: plan,
                approved: resolvedTarget.approvedSnapshot,
                expectedConnectionEpoch: resolvedTarget.connectionEpoch
            )
            return true
        } catch {
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    @discardableResult
    public func removeFromPen(file: PenVolumeFile, target: PenConfirmationTarget? = nil) -> Bool {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return false
        }
        guard canStartPenTransfer() else { return false }
        guard BookActions.removable(filename: file.name, id: file.id) else {
            showBanner(l10n.s("error_shared_support_files_cannot_be_removed_here"), isError: true)
            return false
        }
        let resolvedTarget: PenConfirmationTarget
        if let target {
            guard isConfirmationTargetValid(target) else {
                showBanner(l10n.s("error_the_selected_pen_changed_review_the_destination_again"), isError: true)
                return false
            }
            resolvedTarget = target
        } else if let captured = capturePenTarget() {
            resolvedTarget = captured
        } else {
            showBanner(l10n.s("error_the_pen_disconnected"), isError: true)
            return false
        }
        do {
            _ = try coordinator.enqueueRemove(
                file: file,
                expectedProfileId: resolvedTarget.profileId,
                approved: resolvedTarget.approvedSnapshot,
                expectedConnectionEpoch: resolvedTarget.connectionEpoch
            )
            return true
        } catch {
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    func switchBookLanguage(_ option: TitleLanguageSwitch, target: PenConfirmationTarget) {
        guard isConfirmationTargetValid(target) else {
            showBanner(l10n.s("error_the_selected_pen_changed_review_the_destination_again"), isError: true)
            return
        }
        guard canStartPenTransfer() else { return }
        do {
            _ = try coordinator.switchBookLanguage(
                oldFile: option.oldFile, newEntry: option.newEntry, expectedProfileId: target.profileId,
                approved: target.approvedSnapshot, expectedConnectionEpoch: target.connectionEpoch
            )
        } catch {
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func backupHasLanguageCollision(_ backup: RemovalBackup) -> Bool {
        guard !backup.isCustomImport, let pen = sessionState.writablePen else { return false }
        return CatalogLanguageVariants.hasCollision(
            filename: backup.filename, audioId: backup.audioId,
            cachedEntriesByLanguage: libraryState.cachedEntriesByLanguage, penFiles: pen.files.map { $0.toSavedPenFile() }
        )
    }

    @discardableResult
    public func restoreBackup(_ backup: RemovalBackup, target: PenConfirmationTarget? = nil) -> Bool {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return false
        }
        guard canStartPenTransfer() else { return false }
        let resolvedTarget: PenConfirmationTarget
        if let target {
            guard isConfirmationTargetValid(target) else {
                showBanner(l10n.s("error_the_selected_pen_changed_review_the_destination_again"), isError: true)
                return false
            }
            resolvedTarget = target
        } else if let captured = capturePenTarget() {
            resolvedTarget = captured
        } else {
            showBanner(l10n.s("error_the_pen_disconnected"), isError: true)
            return false
        }
        guard !backupHasLanguageCollision(backup) else {
            showBanner(l10n.s("ios_other_audio_language_on_pen"), isError: true)
            return false
        }
        do {
            _ = try coordinator.enqueueRestore(
                backup: backup,
                expectedProfileId: resolvedTarget.profileId,
                approved: resolvedTarget.approvedSnapshot,
                expectedConnectionEpoch: resolvedTarget.connectionEpoch
            )
            return true
        } catch {
            showBanner(error.localizedDescription, isError: true)
            return false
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
        let url = phone.cacheURL(for: entry)
        let phoneRef = phone
        runPhoneStorageMutation(successBanner: l10n.s("msg_phone_download_deleted")) {
            try phoneRef.deleteDownload(url)
        }
    }

    public func deleteBackup(_ backup: RemovalBackup) {
        let phoneRef = phone
        runPhoneStorageMutation(successBanner: l10n.s("msg_phone_backups_deleted")) {
            try phoneRef.deleteBackup(backup)
        }
    }

    public func deleteTitleBackups(confirmed: RemovalBackup, entry: CatalogEntry?) {
        let phoneRef = phone
        runPhoneStorageMutation(successBanner: l10n.s("msg_phone_backups_deleted")) {
            try phoneRef.deleteTitleBackups(confirmed: confirmed, entry: entry)
        }
    }

    public func clearPhoneDownloads() {
        let phoneRef = phone
        runPhoneStorageMutation(successBanner: l10n.s("msg_phone_downloads_deleted_pen_backups_kept")) {
            try phoneRef.clearDownloads()
        }
    }

    public func clearAllPhoneAudio() {
        let phoneRef = phone
        runPhoneStorageMutation(successBanner: l10n.s("msg_all_phone_audio_deleted")) {
            try phoneRef.clearAll()
        }
    }

    /// Runs a local phone-storage mutation serialized with `phone.operationGate` and `session.withNonDemoGuard`
    /// while incrementing `activePhoneStorageOperations` so entering Demo mode is blocked until cleanup finishes,
    /// and any already-queued mutation aborts safely if Demo mode became active.
    private func runPhoneStorageMutation(
        successBanner: String,
        errorMessage: (@Sendable (Error) -> String)? = nil,
        _ work: @escaping @Sendable () throws -> Void
    ) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        activePhoneStorageOperations += 1
        let phoneRef = phone
        let sessionRef = session
        bgQueue.async { [weak self] in
            do {
                try phoneRef.operationGate.withGate {
                    try sessionRef.withNonDemoGuard {
                        try work()
                    }
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.activePhoneStorageOperations = max(0, self.activePhoneStorageOperations - 1)
                    self.showBanner(successBanner)
                }
            } catch {
                let isDemo = (error as? PenSessionError) == .demoReadOnly
                let msg = errorMessage?(error) ?? error.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.activePhoneStorageOperations = max(0, self.activePhoneStorageOperations - 1)
                    if isDemo {
                        self.showDemoReadOnlyNotice()
                    } else {
                        self.showBanner(msg, isError: true)
                    }
                }
            }
        }
    }

    public func cancelTransfer(id: Int64) {
        transferQueue.cancel(id: id)
    }

    // MARK: - Custom .gme Import

    /// Captures the currently connected pen target at the moment the custom `.gme` picker is opened
    /// so a pen swap while the picker is open cannot redirect an import to a different pen.
    public func beginLocalGmeImport() {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        pendingLocalGmeTarget = capturePenTarget()
        showLocalGmeImporter = true
    }

    public func cancelLocalGmePicker() {
        pendingLocalGmeTarget = nil
        showLocalGmeImporter = false
    }

    /// Consumes the `.fileImporter` completion result while preserving the pen target captured
    /// when the picker opened (SwiftUI flips `isPresented` to `false` BEFORE calling `onCompletion`).
    public func handleLocalGmePickerResult(_ result: Result<[URL], any Error>) {
        showLocalGmeImporter = false
        switch result {
        case .success(let urls):
            if let url = urls.first {
                inspectLocalGme(url: url)
            } else {
                cancelLocalGmePicker()
            }
        case .failure(let error):
            cancelLocalGmePicker()
            showBanner(error.localizedDescription, isError: true)
        }
    }

    public func inspectLocalGme(url: URL, capturedTarget: PenConfirmationTarget? = nil) {
        if sessionState.demoMode {
            pendingLocalGmeTarget = nil
            showDemoReadOnlyNotice()
            return
        }
        let target = capturedTarget ?? pendingLocalGmeTarget
        pendingLocalGmeTarget = nil

        let filename = url.lastPathComponent
        let forbidden = CharacterSet(charactersIn: ":*?\"<>|")
        let validFilename = Catalog.safeFilename(filename) &&
            filename.unicodeScalars.allSatisfy({ !forbidden.contains($0) && $0.value != 127 })

        // Validate filename BEFORE opening or copying any bytes from the picker input.
        guard validFilename else {
            let dummyURL = phone.temporary.appendingPathComponent("invalid-\(UUID().uuidString).gme")
            localGmeOfflineError = nil
            inspectedLocalGme = InspectedLocalGme(
                stagedURL: dummyURL,
                filename: filename,
                gme: nil,
                errorMessage: l10n.s("more_local_bad_name"),
                confirmationTarget: target
            )
            return
        }

        isInspectingLocalGme = true
        localGmeOfflineError = nil
        let tempDir = phone.temporary
        let maxBytes = BookTransferCoordinator.maxLocalGmeBytes
        let tooLargeMsg = l10n.s("error_local_gme_too_large")

        bgQueue.async { [weak self] in
            let didStart = url.startAccessingSecurityScopedResource()
            defer {
                if didStart { url.stopAccessingSecurityScopedResource() }
            }
            let stagedURL = tempDir.appendingPathComponent("inspect-\(UUID().uuidString).gme")
            do {
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                guard FileManager.default.createFile(atPath: stagedURL.path, contents: nil) else {
                    throw BookTransferError.invalidLocalGmeFile
                }
                let readHandle = try FileHandle(forReadingFrom: url)
                let writeHandle = try FileHandle(forWritingTo: stagedURL)
                let gme: GmeResult
                do {
                    defer {
                        try? readHandle.close()
                        try? writeHandle.close()
                    }
                    var copiedBytes: Int64 = 0
                    gme = try GmeFormat.inspectStream(
                        readChunk: { try readHandle.read(upToCount: 64 * 1024) },
                        copyTo: { chunk in
                            copiedBytes += Int64(chunk.count)
                            guard copiedBytes <= maxBytes else {
                                throw BookTransferError.localGmeTooLarge
                            }
                            try writeHandle.write(contentsOf: chunk)
                        }
                    )
                }
                guard gme.size <= maxBytes else {
                    throw BookTransferError.localGmeTooLarge
                }
                let inspected = InspectedLocalGme(
                    stagedURL: stagedURL,
                    filename: filename,
                    gme: gme,
                    errorMessage: nil,
                    confirmationTarget: target
                )
                Task { @MainActor [weak self] in
                    guard let self else {
                        try? FileManager.default.removeItem(at: stagedURL)
                        return
                    }
                    self.isInspectingLocalGme = false
                    self.inspectedLocalGme = inspected
                }
            } catch {
                try? FileManager.default.removeItem(at: stagedURL)
                let msg = (error as? BookTransferError) == .localGmeTooLarge
                    ? tooLargeMsg
                    : error.localizedDescription
                let inspected = InspectedLocalGme(
                    stagedURL: stagedURL,
                    filename: filename,
                    gme: nil,
                    errorMessage: msg,
                    confirmationTarget: target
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
        guard let target = inspected.confirmationTarget else {
            return .penOfflineCanSaveCopy
        }
        guard isConfirmationTargetValid(target), let live = sessionState.writablePen else {
            return .penChanged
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

    @discardableResult
    public func installInspectedLocalGme(_ inspected: InspectedLocalGme) -> Bool {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return false
        }
        guard canStartPenTransfer() else { return false }
        guard let gme = inspected.gme else { return false }
        guard let target = inspected.confirmationTarget, isConfirmationTargetValid(target) else {
            showBanner(l10n.s("error_the_selected_pen_changed_review_the_destination_again"), isError: true)
            return false
        }
        do {
            _ = try coordinator.enqueueInstallLocal(
                sourceURL: inspected.stagedURL,
                filename: inspected.filename,
                expectedSha256: gme.sha256,
                expectedProfileId: target.profileId,
                approved: target.approvedSnapshot,
                expectedConnectionEpoch: target.connectionEpoch,
                deleteSourceOnFinish: true
            )
            // Ownership of `inspected.stagedURL` is now exclusively held by the admitted queue item.
            handedOffLocalGmeIds.insert(inspected.id)
            localGmeOfflineError = nil
            inspectedLocalGme = nil
            return true
        } catch {
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    public func saveInspectedLocalGmeOffline(_ inspected: InspectedLocalGme) {
        if sessionState.demoMode {
            showDemoReadOnlyNotice()
            return
        }
        guard !isSavingLocalGmeOffline else { return }
        guard let gme = inspected.gme else { return }
        guard (0...999).contains(gme.id) else {
            localGmeOfflineError = l10n.s("error_unsupported_custom_product_id")
            return
        }

        // Transfer exclusive ownership of `inspected.stagedURL` to this operation BEFORE
        // starting background work so sheet dismissal can never race staged-file cleanup.
        handedOffLocalGmeIds.insert(inspected.id)
        isSavingLocalGmeOffline = true
        localGmeOfflineError = nil

        let phoneRef = phone
        let sessionRef = session
        let staged = inspected.stagedURL
        let filename = inspected.filename
        let inspectedId = inspected.id

        bgQueue.async { [weak self] in
            defer {
                try? FileManager.default.removeItem(at: staged)
            }
            do {
                try phoneRef.operationGate.withGate {
                    guard !sessionRef.state.value.demoMode else {
                        throw PenSessionError.demoReadOnly
                    }
                    let folder = phoneRef.backups.directory.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
                    var committed = false
                    defer {
                        if !committed {
                            try? FileManager.default.removeItem(at: folder)
                        }
                    }
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let destFile = folder.appendingPathComponent("content.gme")
                    try FileManager.default.copyItem(at: staged, to: destFile)
                    let verified = try GmeFormat.inspect(fileURL: destFile, expectedSize: gme.size, expectedId: gme.id)
                    guard verified.sha256 == gme.sha256 else {
                        throw BookTransferError.localGmeHashChanged
                    }
                    let backup = RemovalBackup(
                        directory: folder,
                        filename: filename,
                        size: gme.size,
                        audioId: gme.id,
                        sourceDate: nil,
                        fingerprint: RemovalBackup.localImportLegacyFingerprint,
                        sha256: verified.sha256,
                        savedAt: Int64(Date().timeIntervalSince1970 * 1000),
                        identityKey: nil,
                        sourceKind: .customImport
                    )
                    // Recheck authoritative Demo state under the session lock before committing.
                    // Remove the staged temporary file BEFORE refreshing usage so temporary bytes
                    // never inflate the published phone storage total.
                    try sessionRef.withNonDemoGuard {
                        try backup.saveManifest()
                        committed = true
                        try? FileManager.default.removeItem(at: staged)
                        phoneRef.backups.load()
                        phoneRef.updateUsage()
                    }
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isSavingLocalGmeOffline = false
                    self.localGmeOfflineError = nil
                    if self.inspectedLocalGme?.id == inspectedId {
                        self.inspectedLocalGme = nil
                    }
                    self.showBanner(self.l10n.s("ios_local_gme_saved_offline"))
                }
            } catch {
                let msg = error.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.isSavingLocalGmeOffline = false
                    self.localGmeOfflineError = msg
                    self.showBanner(msg, isError: true)
                }
            }
        }
    }

    public func dismissInspectedLocalGme() {
        guard !isSavingLocalGmeOffline else { return }
        if let inspected = inspectedLocalGme {
            // Only delete the staged file when ownership was NOT transferred to an admitted operation.
            if !handedOffLocalGmeIds.contains(inspected.id) {
                try? FileManager.default.removeItem(at: inspected.stagedURL)
            }
        }
        localGmeOfflineError = nil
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
        if item.actionKind == .installLocal && item.audioId == nil {
            return true
        }
        return item.audioId == audioId
    }

    /// The Library card's `+`/queue quick action opens Book details instead of acting, because
    /// another language is on the pen or queued and the user must pick the language explicitly.
    func libraryQuickActionNeedsReview(_ item: LibraryRowItem) -> Bool {
        if item.needsLanguageChoice { return true }
        guard let entry = item.catalogEntry else { return false }
        return needsLanguageSwitchReview(for: entry)
    }

    func needsLanguageSwitchReview(for entry: CatalogEntry) -> Bool {
        let state = sessionState
        guard !state.demoMode else { return false }
        let files = state.viewedPen?.files.map { $0.toSavedPenFile() } ?? state.viewedProfile?.files ?? []
        let sameId = files.filter { $0.id == entry.id }
        guard !sameId.isEmpty, !sameId.contains(where: { entry.matchesTitleFile(name: $0.name, audioId: $0.id) }) else {
            return false
        }
        return CatalogLanguageVariants.variants(
            audioId: entry.id, cachedEntriesByLanguage: libraryState.cachedEntriesByLanguage
        ).contains { $0.entry.matchesTitleFile(name: entry.filename, audioId: entry.id) }
    }

    /// Resolves catalog entry, installed pen file, live pen file, and verified phone backup for a
    /// `TitleRoute` strictly by filename + audio ID so conflicting audio IDs are never conflated.
    public func resolveTitleDetail(for route: TitleRoute) -> TitleDetailResolution {
        let state = sessionState
        let profile = state.viewedProfile
        let livePen = state.viewedPen
        let current = libraryState
        let exactEntry = route.catalogEntry.flatMap { requested in
            current.catalog.first { $0 == requested }
                ?? (current.demoMode ? nil : current.cachedCatalog.first { $0 == requested })
        }
        let entry = exactEntry ?? library.catalogEntry(filename: route.filename, id: route.audioId)
        let canonicalFilename = entry?.filename ?? route.filename
        let resolvedAudioId = entry?.id ?? route.audioId

        let penFiles = livePen?.files.map { $0.toSavedPenFile() } ?? profile?.files ?? []
        let matchedPenFile = penFiles.first { file in
            if let entry {
                return file.id == entry.id && entry.matchesFile(name: file.name, audioId: file.id)
            }
            return file.name.lowercased() == route.filename.lowercased() && file.id == resolvedAudioId
        }
        let livePenFile = livePen?.files.first { file in
            guard let matchedPenFile else { return false }
            return file.name == matchedPenFile.name && file.id == matchedPenFile.id
        }
        let backup = phone.backup(
            filename: canonicalFilename,
            audioId: resolvedAudioId,
            entry: entry,
            profile: profile,
            demoMode: state.demoMode
        )
        let isDownloaded = entry.map { phone.isCached($0, demoMode: state.demoMode) } ?? false
        let isQueued: Bool = {
            guard let profile, let entry, matchedPenFile == nil else { return false }
            return session.targets(for: profile).contains { sameSelection($0, entry) }
        }()
        let removable = BookActions.removable(filename: canonicalFilename, id: resolvedAudioId)
        let cachedLanguages = state.demoMode ? [:] : current.cachedEntryLanguages
        let cachedFeeds = state.demoMode ? [:] : current.cachedEntriesByLanguage
        let catalogLanguage = entry.flatMap { cachedLanguages[$0] ?? current.entryLanguages[$0] }
        let variants = CatalogLanguageVariants.variants(audioId: entry?.id, cachedEntriesByLanguage: cachedFeeds)
        let installedLanguages = Set(variants.compactMap { variant in
            penFiles.contains { variant.entry.matchesTitleFile(name: $0.name, audioId: $0.id) }
                ? variant.language : nil
        })
        let hasLanguageCollision = !variants.isEmpty && matchedPenFile == nil &&
            penFiles.contains { $0.id == resolvedAudioId }
        let languageSwitch: TitleLanguageSwitch?
        if let entry, let catalogLanguage, let writable = state.writablePen,
           let other = CatalogLanguageVariants.otherLanguageOnPen(
               viewing: entry, cachedEntriesByLanguage: cachedFeeds, penFiles: penFiles
           ),
           let oldLanguage = other.language, oldLanguage != catalogLanguage,
           let oldFile = writable.files.first(where: { $0.toSavedPenFile() == other.file }),
           BookActions.removable(filename: oldFile.name, id: oldFile.id) {
            languageSwitch = TitleLanguageSwitch(
                oldLanguage: oldLanguage, newLanguage: catalogLanguage, oldFile: oldFile, newEntry: entry
            )
        } else {
            languageSwitch = nil
        }
        return TitleDetailResolution(
            entry: entry,
            canonicalFilename: canonicalFilename,
            resolvedAudioId: resolvedAudioId,
            matchedPenFile: matchedPenFile,
            livePenFile: livePenFile,
            backup: backup,
            isDownloaded: isDownloaded,
            isQueued: isQueued,
            removable: removable,
            catalogLanguage: catalogLanguage,
            languageVariants: variants,
            installedLanguages: installedLanguages,
            languageSwitch: languageSwitch,
            hasLanguageCollision: hasLanguageCollision
        )
    }

    // MARK: - Library Row Construction (Zero Item Cap)

    public func buildLibraryRows() -> (rows: [LibraryRowItem], queuedCount: Int, backupsCount: Int) {
        let profile = sessionState.viewedProfile
        let penFiles = sessionState.viewedPen?.files.map { $0.toSavedPenFile() } ?? profile?.files ?? []
        let targets = profile.map { session.targets(for: $0) } ?? []

        var items: [LibraryRowItem] = []
        var coveredKeys = Set<String>()
        var variantIndex = languageVariantIndex()
        // Several languages of one book side by side on the pen (copied by hand): keep every
        // installed file visible as its own row instead of hiding all but one.
        for (audioId, variants) in variantIndex {
            let installed = Set(penFiles.compactMap {
                CatalogLanguageVariants.matching(variants, name: $0.name, audioId: $0.id)?.language
            })
            if installed.count > 1 { variantIndex[audioId] = nil }
        }
        var emittedVariantIds = Set<Int>()

        func makeKey(_ filename: String, _ id: Int?) -> String {
            "\(filename.lowercased())|\(id.map(String.init) ?? "none")"
        }

        /// One row per 1-to-1 book: the first time any of its languages appears (active catalog,
        /// viewed pen, or phone backup) emits the unified row; later appearances are covered by it.
        /// Returns `true` when `filename` + `audioId` belongs to such a book.
        func coverLanguageVariant(filename: String, audioId: Int?) -> Bool {
            guard let audioId, let variants = variantIndex[audioId],
                  CatalogLanguageVariants.matching(variants, name: filename, audioId: audioId) != nil
            else { return false }
            if emittedVariantIds.insert(audioId).inserted {
                items.append(languageVariantRow(
                    audioId: audioId, variants: variants, penFiles: penFiles, profile: profile, targets: targets
                ))
            }
            return true
        }

        for entry in libraryState.catalog {
            if coverLanguageVariant(filename: entry.filename, audioId: entry.id) { continue }
            let matchedPenFile = penFiles.first { $0.id == entry.id && entry.matchesFile(name: $0.name, audioId: $0.id) }
            let backup = phone.backup(filename: entry.filename, audioId: entry.id, entry: entry, profile: profile, demoMode: sessionState.demoMode)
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

        // Unlisted pen files stay visible even when no live catalog is loaded.
        for file in penFiles {
            let key = makeKey(file.name, file.id)
            if coveredKeys.contains(key) { continue }
            if coverLanguageVariant(filename: file.name, audioId: file.id) { continue }
            let entry = library.catalogEntry(filename: file.name, id: file.id)
            let book = displayBook(filename: file.name, audioId: file.id)
            let cover = displayCoverBook(filename: file.name, audioId: file.id)
            let kind = classifyProductKind(book: book ?? cover, filename: file.name, audioId: file.id, inCatalog: entry != nil)
            let backup = phone.backup(filename: file.name, audioId: file.id, entry: entry, profile: profile, demoMode: sessionState.demoMode)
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
                if !backup.isCustomImport && coverLanguageVariant(filename: backup.filename, audioId: backup.audioId) {
                    continue
                }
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

        let q = libraryQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let searched: [LibraryRowItem]
        if q.isEmpty {
            searched = filteredByChip
        } else {
            searched = filteredByChip.filter { item in
                if searchMatches(item.title, q) || searchMatches(item.series, q) || searchMatches(item.filename, q) {
                    return true
                }
                if let id = item.audioId, String(id) == q { return true }
                if let entry = item.catalogEntry, searchMatches(entry.title, q) { return true }
                if editionsMatch(filename: item.filename, audioId: item.audioId, query: q) { return true }
                // A 1-to-1 book is found by the title of any of its languages.
                return item.languageVariants.contains { variant in
                    variant.filename != item.filename && variantMatches(variant, query: q)
                }
            }
        }

        return (searched, queuedCount, backupsCount)
    }

    /// Cached 1-to-1 language variants per audio ID (never in Demo mode).
    func languageVariantIndex() -> [Int: [CatalogLanguageVariants.Variant]] {
        guard !sessionState.demoMode else { return [:] }
        return CatalogLanguageVariants.variantsByAudioId(cachedEntriesByLanguage: libraryState.cachedEntriesByLanguage)
    }

    private func editionsMatch(filename: String, audioId: Int?, query: String) -> Bool {
        displayBooks(filename: filename, audioId: audioId).contains {
            searchMatches($0.title, query) || searchMatches($0.series, query)
        }
    }

    private func variantMatches(_ entry: CatalogEntry, query: String) -> Bool {
        searchMatches(entry.filename, query) || searchMatches(entry.title, query) ||
            editionsMatch(filename: entry.filename, audioId: entry.id, query: query)
    }

    private func titleSearchMatches(filename: String, audioId: Int?, query: String) -> Bool {
        if searchMatches(filename, query) { return true }
        let entry = library.catalogEntry(filename: filename, id: audioId)
        if searchMatches(displayTitle(filename: filename, audioId: audioId, entry: entry), query) { return true }
        return editionsMatch(filename: filename, audioId: audioId, query: query)
    }

    /// Pen Home search: title, filename and audio ID of the file, plus the titles of the other
    /// languages of a 1-to-1 book, so a book switched to French is still found by its German title.
    public func penFileMatchesSearch(
        _ file: SavedPenFile, query: String, variantIndex: [Int: [CatalogLanguageVariants.Variant]]? = nil
    ) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        if titleSearchMatches(filename: file.name, audioId: file.id, query: q) { return true }
        if let id = file.id, String(id) == q { return true }
        guard let id = file.id, let variants = (variantIndex ?? languageVariantIndex())[id],
              CatalogLanguageVariants.matching(variants, name: file.name, audioId: id) != nil
        else { return false }
        return variants.contains { variantMatches($0.entry, query: q) }
    }

    /// Display-language preference for 1-to-1 books: the resolved app UI language, when it is a catalog language.
    var uiCatalogLanguage: CatalogLanguage? {
        CatalogLanguage(rawValue: l10n.languageCode.prefix(2).uppercased())
    }

    /// A single Library row for a 1-to-1 book: shown in the preferred language, opened in the
    /// language that is on the pen, and covering every language's pen file and phone backup.
    private func languageVariantRow(
        audioId: Int,
        variants: [CatalogLanguageVariants.Variant],
        penFiles: [SavedPenFile],
        profile: PenProfile?,
        targets: [CatalogEntry]
    ) -> LibraryRowItem {
        let demo = sessionState.demoMode
        let penLanguage = sessionState.viewedPen?.identity.language ?? profile?.identity.language
        let onPen = penFiles.compactMap { file in
            CatalogLanguageVariants.matching(variants, name: file.name, audioId: file.id).map { (variant: $0, file: file) }
        }
        // `buildLibraryRows` never unifies a book with more than one language on the pen.
        let installed = onPen.first
        let backups: [(language: CatalogLanguage, backup: RemovalBackup)] = variants.compactMap { variant in
            phone.backup(
                filename: variant.entry.filename, audioId: audioId, entry: variant.entry, profile: profile, demoMode: demo
            ).map { (variant.language, $0) }
        }
        let display = CatalogLanguageVariants.displayVariant(
            variants,
            activeLanguages: libraryState.activeLanguages,
            uiLanguage: uiCatalogLanguage,
            penLanguage: penLanguage,
            installed: installed?.variant.language,
            backedUp: backups.first?.language
        ) ?? variants[0]
        let backup = backups.first { $0.language == display.language }?.backup
            ?? backups.first { $0.language == installed?.variant.language }?.backup
            ?? backups.first?.backup
        let queued = variants.filter { variant in targets.contains { sameSelection($0, variant.entry) } }
        let routeVariant = installed?.variant ?? (queued.count == 1 ? queued[0] : display)
        // The card shows `display`; a quick action on it must never queue or install another
        // language silently, so a queued language other than the shown one needs Book details.
        let queuedOtherLanguage = installed == nil && queued.contains { $0.language != display.language }
        let entry = display.entry
        let book = displayBook(filename: entry.filename, audioId: audioId)
        let cover = displayCoverBook(filename: entry.filename, audioId: audioId)
        return LibraryRowItem(
            filename: entry.filename,
            audioId: audioId,
            title: book?.title ?? entry.title,
            series: book?.series,
            size: entry.size,
            productKind: classifyProductKind(book: book ?? cover, filename: entry.filename, audioId: audioId, inCatalog: true),
            catalogEntry: entry,
            penFile: installed?.file,
            backup: backup,
            coverBook: cover,
            isOnPen: installed != nil,
            isQueued: installed == nil && !queued.isEmpty,
            isTransferring: variants.contains { activeTransfer(filename: $0.entry.filename, audioId: audioId) != nil },
            isProtected: !BookActions.removable(filename: entry.filename, id: audioId),
            languageVariants: variants.map(\.entry),
            installedLanguage: installed?.variant.language,
            displayLanguage: display.language,
            needsLanguageChoice: queuedOtherLanguage,
            variantRoute: TitleRoute(filename: routeVariant.entry.filename, audioId: audioId, catalogEntry: routeVariant.entry)
        )
    }

    // MARK: - Plan & Tap Helpers

    public func currentPlan(for profile: PenProfile) -> PenPlan {
        PenPlan.create(
            profile: profile, targets: session.targets(for: profile),
            cachedEntriesByLanguage: sessionState.demoMode ? [:] : libraryState.cachedEntriesByLanguage
        )
    }

    public func resolvedTapRequests() -> [ResolvedTapRequest] {
        let current = libraryState
        return session.resolvedTapRequests(
            catalog: current.catalog, entryLanguages: current.entryLanguages,
            cachedEntriesByLanguage: current.cachedEntriesByLanguage
        )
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
            try? await Task.sleep(for: .seconds(isError ? 8 : 4))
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

    private func syncSnapshotsFromStores() {
        let s = session.state.snapshotWithRevision()
        if s.revision >= appliedSessionRevision {
            appliedSessionRevision = s.revision
            sessionState = s.value
        }
        let l = library.state.snapshotWithRevision()
        if l.revision >= appliedLibraryRevision {
            appliedLibraryRevision = l.revision
            libraryState = l.value
        }
        let p = phone.state.snapshotWithRevision()
        if p.revision >= appliedPhoneRevision {
            appliedPhoneRevision = p.revision
            phoneState = p.value
        }
        let q = transferQueue.state.snapshotWithRevision()
        applyTransferSnapshot(q.value, revision: q.revision)
        let o = library.coverOverrides.revision.snapshotWithRevision()
        if o.revision >= appliedCoverOverridesRevision {
            appliedCoverOverridesRevision = o.revision
            coverOverridesRevision = o.value
        }
    }

    private func applyTransferSnapshot(_ snapshot: TransferQueueSnapshot, revision: UInt64) {
        guard revision > appliedTransferRevision else { return }
        appliedTransferRevision = revision
        transferSnapshot = snapshot

        // Recent history is newest-first. If several outcomes arrive together, show the newest
        // failure so it gets the full banner duration. The history retains the other outcomes.
        let finished = snapshot.recent.filter { notifiedFinishedTransferIDs.insert($0.id).inserted }
        if let interrupted = finished.first(where: {
            $0.state == .failed || ($0.state == .canceled && $0.stageInfo?.code == .languageSwitchInterruptedAfterRemoval)
        }) {
            showBanner(l10n.transferRecentSubtitle(interrupted), isError: true)
        } else if let completed = finished.first(where: { $0.state == .completed && !$0.automatic }) {
            showBanner(l10n.transferRecentSubtitle(completed))
        }
    }

    private func bindObservers() {
        @Sendable func deliverOnMain(_ work: @escaping @MainActor @Sendable () -> Void) {
            if Thread.isMainThread {
                MainActor.assumeIsolated { work() }
            } else {
                Task { @MainActor in work() }
            }
        }

        let sId = session.state.addRevisionedListener { [weak self] next, rev in
            deliverOnMain {
                guard let self, rev > self.appliedSessionRevision else { return }
                self.appliedSessionRevision = rev
                self.sessionState = next
            }
        }
        let tId = session.themePreference.addRevisionedListener { [weak self] next, rev in
            deliverOnMain {
                guard let self, rev > self.appliedThemeRevision else { return }
                self.appliedThemeRevision = rev
                self.themePreference = next
            }
        }
        let cId = session.catalogLanguages.addRevisionedListener { [weak self] next, rev in
            deliverOnMain {
                guard let self, rev > self.appliedCatalogLangRevision else { return }
                self.appliedCatalogLangRevision = rev
                self.catalogLanguages = next
            }
        }
        let lId = library.state.addRevisionedListener { [weak self] next, rev in
            deliverOnMain {
                guard let self, rev > self.appliedLibraryRevision else { return }
                self.appliedLibraryRevision = rev
                self.libraryState = next
            }
        }
        let pId = phone.state.addRevisionedListener { [weak self] next, rev in
            deliverOnMain {
                guard let self, rev > self.appliedPhoneRevision else { return }
                self.appliedPhoneRevision = rev
                self.phoneState = next
            }
        }
        let qId = transferQueue.state.addRevisionedListener { [weak self] next, rev in
            deliverOnMain {
                guard let self, rev > self.appliedTransferRevision else { return }
                self.applyTransferSnapshot(next, revision: rev)
                if !next.isBusy {
                    self.retryDeferredReconnectIfReady()
                }
            }
        }
        let oId = library.coverOverrides.revision.addRevisionedListener { [weak self] next, rev in
            deliverOnMain {
                guard let self, rev > self.appliedCoverOverridesRevision else { return }
                self.appliedCoverOverridesRevision = rev
                self.coverOverridesRevision = next
            }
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
    func debugOrphanedStagingFileCount() async -> Int? {
        guard !sessionState.demoMode, let treeId = sessionState.pen?.treeId,
              mountRegistry.currentTreeId == treeId,
              let token = posixVolume.mountToken(for: treeId)
        else { return nil }

        let volume = posixVolume
        return await withCheckedContinuation { continuation in
            bgQueue.async {
                let count = try? volume.debugOrphanedStagingFileCount(treeId: treeId, mountToken: token)
                continuation.resume(returning: count)
            }
        }
    }

    func cleanDebugOrphanedStagingFiles(connectionId: String, connectionEpoch: UInt64) {
        guard !hasActiveRealOperations else {
            showBanner(l10n.s("app_wait_for_transfer"), isError: true)
            return
        }
        guard !isScanningPen, !sessionState.demoMode,
              sessionState.connectionId == connectionId,
              sessionState.connectionEpoch == connectionEpoch,
              let treeId = sessionState.pen?.treeId,
              mountRegistry.currentTreeId == treeId,
              let token = posixVolume.mountToken(for: treeId)
        else {
            showBanner("The connected pen changed. Reopen Debug Diagnostics.", isError: true)
            return
        }

        isCleaningOrphanedStagingFiles = true
        let registry = mountRegistry
        let volume = posixVolume
        let session = session
        let gate = storage.operationGate
        let queue = transferQueue
        bgQueue.async { [weak self] in
            let result = Result {
                guard !queue.state.value.isBusy else { throw PosixPenVolume.DebugStagingCleanupError.busy }
                return try gate.withGate {
                    try session.withNonDemoGuard {
                        let lease = registry.acquireLease(for: treeId)
                        defer { lease.release() }
                        let current = session.state.value
                        guard registry.currentTreeId == treeId,
                              current.connectionId == connectionId,
                              current.connectionEpoch == connectionEpoch,
                              volume.mountToken(for: treeId) == token,
                              volume.isMountHealthy(treeId: treeId)
                        else {
                            throw PosixVolumeError.unknownTree(treeId)
                        }
                        return try volume.debugRemoveOrphanedStagingFiles(treeId: treeId, mountToken: token) {
                            queue.state.value.isBusy
                        }
                    }
                }
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isCleaningOrphanedStagingFiles = false
                switch result {
                case .success(let removed):
                    self.showBanner("Orphaned staging files removed: \(removed)")
                case .failure(PosixPenVolume.DebugStagingCleanupError.busy):
                    self.showBanner(self.l10n.s("app_wait_for_transfer"), isError: true)
                case .failure(let error):
                    self.showBanner(error.localizedDescription, isError: true)
                }
            }
        }
    }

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
        if let idx = args.firstIndex(of: "--usb-connector"), idx + 1 < args.count,
           let override = DebugUsbConnectorOverride(rawValue: args[idx + 1].lowercased()) {
            debugUsbConnectorOverride = override
        }
        if let idx = args.firstIndex(of: "--battery-state"), idx + 1 < args.count {
            switch args[idx + 1] {
            case "unplugged": debugBatteryStateOverride = .unplugged
            case "connected": debugBatteryStateOverride = .connected
            case "unknown": debugBatteryStateOverride = .unknown
            default: break
            }
        }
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
    public func mountSyntheticDebugPen(serial: String = "DEBUGPEN0001") async {
        guard !isScanningPen else { return }
        guard !sessionState.demoMode else {
            showDemoReadOnlyNotice()
            return
        }
        isScanningPen = true
        defer { isScanningPen = false }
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

            let treeId = Self.syntheticPenTreeId
            let registry = mountRegistry
            let storage = storage
            let prepared: (PenVolumeSnapshot, String?)? = try await withCheckedThrowingContinuation { continuation in
                bgQueue.async {
                    continuation.resume(with: Result {
                        guard registry.activate(treeId: treeId, url: dir, access: nil) != .deferredBusySameTree else {
                            return nil
                        }
                        let snapshot = try storage.scanPen(treeId: treeId, details: true)
                        return (snapshot, registry.volume.mountToken(for: treeId))
                    })
                }
            }
            guard let (snapshot, mountToken) = prepared else {
                try? FileManager.default.removeItem(at: dir)
                showBanner(l10n.s("app_wait_for_transfer"), isError: true)
                return
            }
            _ = try session.record(snapshot: snapshot, select: true, mountToken: mountToken)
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
        guard !isScanningPen else { return }
        let treeId = Self.syntheticPenTreeId
        let dir = syntheticPenDir
        let registry = mountRegistry
        syntheticPenDir = nil
        bgQueue.async {
            registry.retire(treeId: treeId)
            if let dir { try? FileManager.default.removeItem(at: dir) }
        }
        if sessionState.pen?.treeId == treeId {
            session.clearConnection(expectedConnectionId: sessionState.connectionId)
        }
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
