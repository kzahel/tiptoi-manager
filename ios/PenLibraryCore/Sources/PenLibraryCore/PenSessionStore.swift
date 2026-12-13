import Foundation

/// Dependency-free, thread-safe observable state container mirroring Android's `ObservableState`.
/// Listeners are invoked outside the lock so callbacks can inspect state or unsubscribe safely.
/// Each publication advances a monotonic `revision` so async observers can drop stale snapshots.
public final class ObservableValue<Value: Sendable>: @unchecked Sendable {
    private struct Storage {
        var value: Value
        var revision: UInt64 = 0
        var listeners: [(id: UUID, handler: @Sendable (Value, UInt64) -> Void)] = []
    }

    private let storage: LockedBox<Storage>

    public init(_ initial: Value) {
        self.storage = LockedBox(Storage(value: initial))
    }

    public var value: Value {
        storage.withLock { $0.value }
    }

    public var revision: UInt64 {
        storage.withLock { $0.revision }
    }

    public func snapshotWithRevision() -> (value: Value, revision: UInt64) {
        storage.withLock { ($0.value, $0.revision) }
    }

    public func publish(_ next: Value) {
        update { $0 = next }
    }

    func update(_ mutate: (inout Value) -> Void) {
        let (next, rev, snapshotListeners) = storage.withLock { s in
            mutate(&s.value)
            s.revision &+= 1
            return (s.value, s.revision, s.listeners.map(\.handler))
        }
        for listener in snapshotListeners {
            listener(next, rev)
        }
    }

    @discardableResult
    public func addListener(_ listener: @escaping @Sendable (Value) -> Void) -> UUID {
        addRevisionedListener { value, _ in listener(value) }
    }

    @discardableResult
    public func addRevisionedListener(_ listener: @escaping @Sendable (Value, UInt64) -> Void) -> UUID {
        let id = UUID()
        storage.withLock { $0.listeners.append((id, listener)) }
        return id
    }

    public func removeListener(_ id: UUID) {
        storage.withLock { s in
            s.listeners.removeAll { $0.id == id }
        }
    }
}

/// Minimal key-value preference abstraction so state stores are unit-testable without global UserDefaults.
public protocol KeyValuePreferences: Sendable {
    func string(forKey key: String) -> String?
    func set(_ value: String?, forKey key: String)
    func contains(key: String) -> Bool
}

public final class InMemoryPreferences: KeyValuePreferences, @unchecked Sendable {
    private let box = LockedBox<[String: String]>([:])

    public init(_ initial: [String: String] = [:]) {
        box.withLock { $0 = initial }
    }

    public func string(forKey key: String) -> String? {
        box.withLock { $0[key] }
    }

    public func set(_ value: String?, forKey key: String) {
        box.withLock { s in
            if let value {
                s[key] = value
            } else {
                s.removeValue(forKey: key)
            }
        }
    }

    public func contains(key: String) -> Bool {
        box.withLock { $0[key] != nil }
    }
}

public final class UserDefaultsPreferences: KeyValuePreferences, @unchecked Sendable {
    private let defaults: UserDefaults
    private let prefix: String

    public init(defaults: UserDefaults = .standard, prefix: String = "tiptoi.manager.") {
        self.defaults = defaults
        self.prefix = prefix
    }

    public func string(forKey key: String) -> String? {
        defaults.string(forKey: prefix + key)
    }

    public func set(_ value: String?, forKey key: String) {
        if let value {
            defaults.set(value, forKey: prefix + key)
        } else {
            defaults.removeObject(forKey: prefix + key)
        }
    }

    public func contains(key: String) -> Bool {
        defaults.object(forKey: prefix + key) != nil
    }
}

public enum PenSessionError: Error, Equatable, Sendable, LocalizedError {
    case demoReadOnly
    case profileNotFound(String)
    case penNotConnected
    case serialUnavailable
    case destinationChanged
    case penConnectedCannotForget

    public var errorDescription: String? {
        switch self {
        case .demoReadOnly:
            return "Demo mode is read-only. Exit demo mode to make changes."
        case .profileNotFound:
            return "Pen profile not found."
        case .penNotConnected:
            return "Connect and scan the selected pen before writing."
        case .serialUnavailable:
            return "Serial unavailable; pen identity is unverified."
        case .destinationChanged:
            return "The connected or selected pen changed. Scan and review again."
        case .penConnectedCannotForget:
            return "Disconnect this pen before forgetting its profile."
        }
    }
}

public struct PenSessionState: Equatable, Sendable {
    public let treeId: String?
    public let pen: PenVolumeSnapshot?
    public let selectedProfileId: String?
    public let demoMode: Bool
    public let knownProfiles: [PenProfile]
    public let displayConnection: PenVolumeSnapshot?
    public let familySelection: [CatalogEntry]
    public let connectionId: String
    public let connectionEpoch: UInt64
    public let dismissedTapAudioIds: Set<Int>

    public init(
        treeId: String? = nil,
        pen: PenVolumeSnapshot? = nil,
        selectedProfileId: String? = nil,
        demoMode: Bool = false,
        knownProfiles: [PenProfile] = [],
        displayConnection: PenVolumeSnapshot? = nil,
        familySelection: [CatalogEntry] = [],
        connectionId: String = UUID().uuidString.lowercased(),
        connectionEpoch: UInt64 = 1,
        dismissedTapAudioIds: Set<Int> = []
    ) {
        self.treeId = treeId
        self.pen = pen
        self.selectedProfileId = selectedProfileId
        self.demoMode = demoMode
        self.knownProfiles = knownProfiles
        self.displayConnection = displayConnection
        self.familySelection = familySelection
        self.connectionId = connectionId
        self.connectionEpoch = connectionEpoch
        self.dismissedTapAudioIds = dismissedTapAudioIds
    }

    public var viewedProfile: PenProfile? {
        knownProfiles.first(where: { $0.id == selectedProfileId })
    }

    public var viewedPen: PenVolumeSnapshot? {
        guard let displayConnection, displayConnection.identity.key == viewedProfile?.identity.key else {
            return nil
        }
        return displayConnection
    }

    /// Non-nil only when a real (non-demo), serial-verified pen matching the selected profile
    /// and active connection session is connected.
    public var writablePen: PenVolumeSnapshot? {
        guard !demoMode,
              let live = viewedPen,
              live.identity.hasSerial,
              live.fingerprint == viewedProfile?.fingerprint,
              live.connectionId == connectionId
        else {
            return nil
        }
        return live
    }

    public var connectedName: String? {
        guard let live = displayConnection else { return nil }
        return knownProfiles.first(where: { $0.identity.key == live.identity.key })?.name
    }

    /// Raw audio IDs read from the connected pen's `system/download.log`; never written back.
    public var pendingTapAudioIds: [Int] {
        displayConnection?.pendingTapAudioIds ?? []
    }

    /// Pending tap audio IDs excluding any dismissed during this connection session.
    public var visibleTapAudioIds: [Int] {
        pendingTapAudioIds.filter { !dismissedTapAudioIds.contains($0) }
    }
}

/// Manages saved pen profiles (hashed serials only), active USB pen session, live fingerprint,
/// `system/download.log` tap requests + dismissals, once-per-connection auto-install guard,
/// and the read-only Demo mode overlay (blocking every mutation).
public final class PenSessionStore: PenCommitGate, @unchecked Sendable {
    public static let treeKey = "tree"
    public static let selectedProfileKey = "selectedProfile"
    public static let themePreferenceKey = "themePreference"
    public static let catalogLanguagesKey = "catalogLanguages"

    private struct InternalState {
        var treeId: String?
        var pen: PenVolumeSnapshot?
        var mountToken: String?
        var realSelection: String?
        var demoSelection: String?
        var connectionId: String
        var connectionEpoch: UInt64 = 1
        var dismissedTapAudioIds: Set<Int> = []
    }

    public let profiles: PenProfilesStore
    public let state: ObservableValue<PenSessionState>
    public let themePreference: ObservableValue<ThemePreference>
    public let catalogLanguages: ObservableValue<Set<CatalogLanguage>>

    private let preferences: any KeyValuePreferences
    private let demoCopy: DemoCopy
    private let clock: @Sendable () -> Int64
    private let autoInstallGuard = AutoInstallSessionGuard()
    private let lock = NSRecursiveLock()
    private var internalState: InternalState

    public init(
        profiles: PenProfilesStore,
        preferences: any KeyValuePreferences = InMemoryPreferences(),
        demoCopy: DemoCopy = .english,
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        defaultLocaleIdentifier: () -> String? = { Locale.preferredLanguages.first }
    ) {
        self.profiles = profiles
        self.preferences = preferences
        self.demoCopy = demoCopy
        self.clock = clock

        let savedTree = preferences.string(forKey: Self.treeKey)
        let savedSelection = preferences.string(forKey: Self.selectedProfileKey)
        let initialConnectionId = UUID().uuidString.lowercased()
        self.internalState = InternalState(
            treeId: savedTree,
            pen: nil,
            realSelection: savedSelection,
            demoSelection: nil,
            connectionId: initialConnectionId
        )
        self.state = ObservableValue(PenSessionState(
            treeId: savedTree,
            selectedProfileId: savedSelection,
            connectionId: initialConnectionId
        ))
        self.themePreference = ObservableValue(ThemePreference.parse(preferences.string(forKey: Self.themePreferenceKey)))
        let savedLanguages = preferences.string(forKey: Self.catalogLanguagesKey)
        self.catalogLanguages = ObservableValue(
            savedLanguages.map { CatalogLanguage.onlySelectable(CatalogLanguage.parseSet($0)) }
                ?? CatalogLanguage.defaultForLocale(defaultLocaleIdentifier())
        )
    }

    public var knownProfiles: [PenProfile] {
        state.value.demoMode ? DemoLibrary.pens(copy: demoCopy) : profiles.all
    }

    public func targets(for profile: PenProfile) -> [CatalogEntry] {
        state.value.demoMode ? DemoLibrary.entries : profiles.targets(for: profile)
    }

    public func load() throws {
        try withLock {
            try profiles.load()
            if !profiles.all.contains(where: { $0.id == internalState.realSelection }) {
                internalState.realSelection = profiles.all.first?.id
            }
            publishLocked()
        }
    }

    public func setDemo(_ enabled: Bool) {
        withLock {
            let wasDemo = internalState.demoSelection != nil
            internalState.demoSelection = enabled ? DemoLibrary.pens(copy: demoCopy).first?.id : nil
            if wasDemo != enabled {
                internalState.connectionEpoch &+= 1
            }
            publishLocked()
        }
    }

    /// Executes `body` under the session lock only while Demo mode is inactive, preventing a
    /// concurrent `setDemo(true)` from racing with final cache or pen publication.
    public func withNonDemoGuard<R>(_ body: () throws -> R) throws -> R {
        try withLock {
            guard internalState.demoSelection == nil else {
                throw PenSessionError.demoReadOnly
            }
            return try body()
        }
    }

    public func withCommitGate<R>(_ body: () throws -> R) throws -> R {
        try withNonDemoGuard(body)
    }

    public func selectProfile(id: String) throws {
        try withLock {
            let available = internalState.demoSelection != nil ? DemoLibrary.pens(copy: demoCopy) : profiles.all
            guard available.contains(where: { $0.id == id }) else {
                throw PenSessionError.profileNotFound(id)
            }
            if internalState.demoSelection != nil {
                internalState.demoSelection = id
            } else {
                saveSelectionLocked(id)
            }
            publishLocked()
        }
    }

    public func clearConnection(expectedConnectionId: String? = nil) {
        withLock {
            if let expectedConnectionId, internalState.connectionId != expectedConnectionId {
                return
            }
            internalState.connectionId = UUID().uuidString.lowercased()
            internalState.connectionEpoch &+= 1
            internalState.pen = nil
            internalState.mountToken = nil
            internalState.dismissedTapAudioIds.removeAll()
            publishLocked()
        }
    }

    @discardableResult
    public func record(
        snapshot: PenVolumeSnapshot,
        select: Bool? = nil,
        expectedConnectionId: String? = nil,
        mountToken: String? = nil
    ) throws -> PenProfile? {
        try withLock {
            if let expectedConnectionId, internalState.connectionId != expectedConnectionId {
                return nil
            }
            let choose = select ?? (internalState.pen?.identity.key != snapshot.identity.key)
            let wasDisconnected = internalState.pen == nil
            let changedIdentity: Bool
            if let current = internalState.pen {
                changedIdentity = current.identity.key != snapshot.identity.key ||
                    current.fingerprint != snapshot.fingerprint ||
                    current.treeId != snapshot.treeId
            } else {
                changedIdentity = false
            }
            let changedMount: Bool
            if let mountToken {
                if let currentMountToken = internalState.mountToken {
                    changedMount = currentMountToken != mountToken
                } else {
                    changedMount = internalState.pen != nil
                }
            } else {
                changedMount = false
            }

            let profile = try profiles.observe(
                identity: snapshot.identity,
                fingerprint: snapshot.fingerprint,
                tree: snapshot.treeId,
                files: snapshot.files.map { $0.toSavedPenFile() },
                free: snapshot.free,
                now: clock(),
                totalBytes: snapshot.total
            )
            if changedIdentity || changedMount {
                internalState.connectionId = UUID().uuidString.lowercased()
                internalState.connectionEpoch &+= 1
                internalState.dismissedTapAudioIds.removeAll()
            } else if wasDisconnected {
                internalState.connectionEpoch &+= 1
            }
            if let mountToken {
                internalState.mountToken = mountToken
            } else if changedIdentity {
                internalState.mountToken = nil
            }
            internalState.pen = snapshot.withConnectionId(internalState.connectionId)
            internalState.treeId = snapshot.treeId
            preferences.set(snapshot.treeId, forKey: Self.treeKey)
            if choose || !profiles.all.contains(where: { $0.id == internalState.realSelection }) {
                saveSelectionLocked(profile.id)
            }
            publishLocked()
            return profile
        }
    }

    /// Executes a profile mutation; strictly refused while Demo mode is active.
    public func editProfiles(_ edit: (PenProfilesStore) throws -> Void) throws {
        try withLock {
            guard internalState.demoSelection == nil else {
                throw PenSessionError.demoReadOnly
            }
            try edit(profiles)
            if !profiles.all.contains(where: { $0.id == internalState.realSelection }) {
                let fallback = profiles.all.first(where: { $0.identity.key == internalState.pen?.identity.key })?.id
                    ?? profiles.all.first?.id
                saveSelectionLocked(fallback)
            }
            publishLocked()
        }
    }

    public func forgetProfile(id: String) throws {
        try withLock {
            guard internalState.demoSelection == nil else {
                throw PenSessionError.demoReadOnly
            }
            guard let profile = profiles.all.first(where: { $0.id == id }) else {
                throw PenSessionError.profileNotFound(id)
            }
            guard internalState.pen?.identity.key != profile.identity.key else {
                throw PenSessionError.penConnectedCannotForget
            }
            try profiles.forget(id: id)
            if !profiles.all.contains(where: { $0.id == internalState.realSelection }) {
                saveSelectionLocked(profiles.all.first?.id)
            }
            publishLocked()
        }
    }

    public func dismissTapRequest(audioId: Int) {
        withLock {
            internalState.dismissedTapAudioIds.insert(audioId)
            publishLocked()
        }
    }

    public func resolvedTapRequests(
        catalog: [CatalogEntry],
        entryLanguages: [CatalogEntry: CatalogLanguage] = [:],
        cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]] = [:],
        includeDismissed: Bool = false
    ) -> [ResolvedTapRequest] {
        let current = state.value
        guard let connection = current.displayConnection else { return [] }
        let ids = includeDismissed ? connection.pendingTapAudioIds : current.visibleTapAudioIds
        return resolveTapRequests(
            audioIds: ids,
            catalog: catalog,
            installedFiles: connection.files.map { $0.toSavedPenFile() },
            penLanguage: connection.identity.language,
            entryLanguages: entryLanguages,
            cachedEntriesByLanguage: current.demoMode ? [:] : cachedEntriesByLanguage
        )
    }

    /// Evaluates opt-in automatic installs at most once per verified connection session.
    /// Returns an empty array in demo mode, when serial is unavailable, when already evaluated
    /// for this `connectionId`, or when both opt-in toggles are off.
    public func claimAutoInstallsIfReady(
        catalog: [CatalogEntry],
        entryLanguages: [CatalogEntry: CatalogLanguage] = [:],
        cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]] = [:]
    ) -> [AutoInstallPick] {
        let current = state.value
        guard !current.demoMode,
              let profile = current.viewedProfile,
              let live = current.writablePen,
              let connId = live.connectionId
        else {
            return []
        }
        guard autoInstallGuard.claim(connectionId: connId) else {
            return []
        }
        guard profile.autoInstallQueued || profile.autoInstallTapped else {
            return []
        }
        let targetList = targets(for: profile)
        let liveFiles = live.files.map { $0.toSavedPenFile() }
        let taps = resolveTapRequests(
            audioIds: current.visibleTapAudioIds,
            catalog: catalog,
            installedFiles: liveFiles,
            penLanguage: live.identity.language,
            entryLanguages: entryLanguages,
            cachedEntriesByLanguage: cachedEntriesByLanguage
        )
        return planAutoInstalls(
            profile: profile,
            liveFiles: liveFiles,
            freeBytes: live.free,
            plan: PenPlan.create(profile: profile, targets: targetList, cachedEntriesByLanguage: cachedEntriesByLanguage),
            targets: targetList,
            tapRequests: taps,
            catalog: catalog,
            penLanguage: live.identity.language,
            entryLanguages: entryLanguages,
            cachedEntriesByLanguage: cachedEntriesByLanguage
        )
    }

    /// Validates that a write is permitted for the expected profile and approved connection snapshot.
    /// Blocks demo mode, unverified serials, profile switches, and pen swaps/reconnects.
    public func requireWritableDestination(
        expectedProfileId: String?,
        approved: PenVolumeSnapshot?,
        expectedConnectionEpoch: UInt64? = nil
    ) throws -> PenVolumeSnapshot {
        let current = state.value
        guard !current.demoMode else {
            throw PenSessionError.demoReadOnly
        }
        if let expectedConnectionEpoch, current.connectionEpoch != expectedConnectionEpoch {
            throw PenSessionError.destinationChanged
        }
        guard let expectedProfileId, current.selectedProfileId == expectedProfileId else {
            throw PenSessionError.destinationChanged
        }
        guard let approved, let live = current.viewedPen else {
            throw PenSessionError.penNotConnected
        }
        guard live.identity.hasSerial else {
            throw PenSessionError.serialUnavailable
        }
        guard current.viewedProfile?.fingerprint == live.fingerprint,
              live.connectionId == approved.connectionId,
              live.connectionId == current.connectionId,
              live.identity.key == approved.identity.key,
              live.fingerprint == approved.fingerprint,
              live.treeId == approved.treeId
        else {
            throw PenSessionError.destinationChanged
        }
        return live
    }

    public func setThemePreference(_ value: ThemePreference) {
        withLock {
            preferences.set(value.rawValue, forKey: Self.themePreferenceKey)
            themePreference.publish(value)
        }
    }

    public func setCatalogLanguages(_ value: Set<CatalogLanguage>) {
        withLock {
            let selectable = CatalogLanguage.onlySelectable(value)
            preferences.set(CatalogLanguage.serializeSet(selectable), forKey: Self.catalogLanguagesKey)
            catalogLanguages.publish(selectable)
        }
    }

    @discardableResult
    public func adoptPenLanguageIfDefault(_ penLanguage: String?) -> Bool {
        withLock {
            guard preferences.string(forKey: Self.catalogLanguagesKey) == nil,
                  let language = CatalogLanguage.fromPenLanguage(penLanguage), language.liveSupported,
                  catalogLanguages.value != [language]
            else { return false }
            catalogLanguages.publish([language])
            return true
        }
    }

    // MARK: - Internal helpers

    private func withLock<R>(_ body: () throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func saveSelectionLocked(_ id: String?) {
        internalState.realSelection = id
        preferences.set(id, forKey: Self.selectedProfileKey)
    }

    private func demoSnapshot() -> PenVolumeSnapshot {
        let demo = DemoLibrary.connected(copy: demoCopy)
        return PenVolumeSnapshot(
            treeId: demo.tree,
            fingerprint: demo.fingerprint,
            files: demo.files.map {
                PenVolumeFile(
                    docId: $0.uri,
                    name: $0.name,
                    size: $0.size,
                    id: $0.id,
                    problem: $0.problem,
                    modifiedAt: $0.modifiedAt
                )
            },
            free: demo.free,
            identity: demo.identity,
            total: demo.totalBytes,
            pendingTapAudioIds: [],
            connectionId: nil
        )
    }

    private func publishLocked() {
        let isDemo = internalState.demoSelection != nil
        let next = PenSessionState(
            treeId: internalState.treeId,
            pen: internalState.pen,
            selectedProfileId: internalState.demoSelection ?? internalState.realSelection,
            demoMode: isDemo,
            knownProfiles: isDemo ? DemoLibrary.pens(copy: demoCopy) : profiles.all,
            displayConnection: isDemo ? demoSnapshot() : internalState.pen,
            familySelection: isDemo ? DemoLibrary.entries : profiles.family,
            connectionId: internalState.connectionId,
            connectionEpoch: internalState.connectionEpoch,
            dismissedTapAudioIds: isDemo ? [] : internalState.dismissedTapAudioIds
        )
        state.publish(next)
    }
}
