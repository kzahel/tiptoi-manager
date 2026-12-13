import Foundation

public enum PhoneStorageError: Error, Equatable, Sendable, LocalizedError {
    case removalInProgress

    public var errorDescription: String? {
        switch self {
        case .removalInProgress:
            return "Phone storage cleanup cannot run while a pen removal is in progress."
        }
    }
}

/// Shared recursive serialization gate coordinating phone storage mutations (cleanup, backup
/// deletion, retention changes) with active transfer and verified-removal operations so
/// `clearAll()` / `deleteBackups()` can never race and erase a newly verified backup before
/// pen deletion and backup publication finish.
public final class StorageOperationGate: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var activeRemovals = 0

    public init() {}

    public var isRemovalInProgress: Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeRemovals > 0
    }

    public func withGate<R>(_ body: () throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    public func withRemovalGate<R>(_ body: () throws -> R) rethrows -> R {
        lock.lock()
        activeRemovals += 1
        defer {
            activeRemovals -= 1
            lock.unlock()
        }
        return try body()
    }
}

public struct PhoneStorageState: Equatable, Sendable {
    public internal(set) var adaptForeignLanguageAudio: Bool
    public let audioRetention: AudioRetention
    public let audioUsage: AudioUsage
    public let backups: [RemovalBackup]

    public init(
        audioRetention: AudioRetention,
        audioUsage: AudioUsage = AudioUsage(downloads: 0, backups: 0, temporary: 0),
        backups: [RemovalBackup] = [],
        adaptForeignLanguageAudio: Bool = true
    ) {
        self.audioRetention = audioRetention
        self.audioUsage = audioUsage
        self.backups = backups
        self.adaptForeignLanguageAudio = adaptForeignLanguageAudio
    }
}

/// Manages app-private phone audio downloads (`transferOnly` default for new installs, or `keep`),
/// temporary transfer staging files, verified pen-removal backups, and explicit cleanup actions.
public final class PhoneStorageStore: @unchecked Sendable {
    public static let adaptForeignLanguageAudioKey = "adaptForeignLanguageAudio"
    public static let audioRetentionKey = "audioRetention"

    public let downloads: URL
    public let temporary: URL
    public let backups: RemovalBackups
    public let phoneAudio: PhoneAudioStore
    public let operationGate: StorageOperationGate
    public let state: ObservableValue<PhoneStorageState>

    private let adaptationPreferenceLock = NSRecursiveLock()
    private let saveAdaptForeignLanguageAudio: @Sendable (Bool) -> Void
    private let saveRetention: @Sendable (AudioRetention) -> Void

    public init(
        directory: URL,
        retention: AudioRetention,
        operationGate: StorageOperationGate = StorageOperationGate(),
        adaptForeignLanguageAudio: Bool = true,
        saveAdaptForeignLanguageAudio: @escaping @Sendable (Bool) -> Void = { _ in },
        saveRetention: @escaping @Sendable (AudioRetention) -> Void = { _ in }
    ) {
        let downloadsDir = directory.appendingPathComponent("downloads", isDirectory: true)
        let temporaryDir = directory.appendingPathComponent("transfer-audio", isDirectory: true)
        let backupsStore = RemovalBackups(directory: directory.appendingPathComponent("pen-backups", isDirectory: true))
        try? FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: temporaryDir, withIntermediateDirectories: true)
        self.downloads = downloadsDir
        self.temporary = temporaryDir
        self.backups = backupsStore
        self.phoneAudio = PhoneAudioStore(downloads: downloadsDir, temporary: temporaryDir, backups: backupsStore)
        self.operationGate = operationGate
        self.saveRetention = saveRetention
        self.saveAdaptForeignLanguageAudio = saveAdaptForeignLanguageAudio
        self.state = ObservableValue(PhoneStorageState(
            audioRetention: retention,
            adaptForeignLanguageAudio: adaptForeignLanguageAudio
        ))
    }

    /// Resolves initial audio retention using saved preferences and existing user state:
    /// brand-new installs start in `.transferOnly`, upgrades with prior local state keep `.keep`.
    public convenience init(
        directory: URL,
        preferences: any KeyValuePreferences,
        hasExistingUserState: Bool = false,
        operationGate: StorageOperationGate = StorageOperationGate()
    ) {
        let saved = preferences.string(forKey: Self.audioRetentionKey)
        let resolved = resolveInitialAudioRetention(savedPreference: saved, hasExistingUserState: hasExistingUserState)
        if saved != resolved.rawValue {
            preferences.set(resolved.rawValue, forKey: Self.audioRetentionKey)
        }
        self.init(
            directory: directory,
            retention: resolved,
            operationGate: operationGate,
            adaptForeignLanguageAudio: preferences.string(forKey: Self.adaptForeignLanguageAudioKey) != "false",
            saveAdaptForeignLanguageAudio: { preferences.set(String($0), forKey: Self.adaptForeignLanguageAudioKey) },
            saveRetention: { preferences.set($0.rawValue, forKey: Self.audioRetentionKey) }
        )
    }

    /// Cleans interrupted `.part` downloads and temporary transfer files, loads verified backups,
    /// and publishes current storage usage.
    public func load() {
        withLock {
            if let files = try? FileManager.default.contentsOfDirectory(at: downloads, includingPropertiesForKeys: nil) {
                for file in files where file.lastPathComponent.hasRawSuffix(".part") {
                    try? removeRegularFileIfPresent(at: file)
                }
            }
            try? phoneAudio.clearTemporary()
            backups.load()
            updateUsageLocked()
        }
    }

    public func setRetention(_ retention: AudioRetention) {
        withLock {
            saveRetention(retention)
            state.update { current in
                current = PhoneStorageState(
                    audioRetention: retention,
                    audioUsage: current.audioUsage,
                    backups: current.backups,
                    adaptForeignLanguageAudio: current.adaptForeignLanguageAudio
                )
            }
        }
    }

    public func setAdaptForeignLanguageAudio(_ enabled: Bool) {
        // This preference can change while a transfer holds the storage operation gate.
        adaptationPreferenceLock.lock()
        defer { adaptationPreferenceLock.unlock() }
        saveAdaptForeignLanguageAudio(enabled)
        state.update { $0.adaptForeignLanguageAudio = enabled }
    }

    public func updateUsage() {
        withLock {
            updateUsageLocked()
        }
    }

    public func cacheURL(for entry: CatalogEntry) -> URL {
        phoneAudio.cacheURL(for: entry)
    }

    public func isCached(_ entry: CatalogEntry, demoMode: Bool = false) -> Bool {
        phoneAudio.isCached(entry, demoMode: demoMode)
    }

    public func cachedProductId(at fileURL: URL) -> Int? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: GmeFormat.headerByteCount),
              header.count == GmeFormat.headerByteCount
        else { return nil }
        return try? GmeFormat.productId(header: header)
    }

    public func backup(
        filename: String,
        audioId: Int? = nil,
        entry: CatalogEntry?,
        profile: PenProfile?,
        demoMode: Bool
    ) -> RemovalBackup? {
        guard !demoMode else { return nil }
        let effectiveAudioId = audioId ?? entry?.id
        return backups.latest(
            filename: filename,
            fingerprint: profile?.fingerprint,
            identityKey: profile?.identity.key,
            fingerprints: profile?.fingerprints ?? [],
            catalogEntry: entry,
            audioId: effectiveAudioId,
            requireExactAudioId: entry == nil
        )
    }

    /// Deletes one downloaded regular file inside the managed downloads root.
    public func deleteDownload(_ fileURL: URL) throws {
        try withCleanupLock {
            try phoneAudio.deleteDownload(fileURL)
            updateUsageLocked()
        }
    }

    /// Deletes ONLY the single specified backup record directory.
    public func deleteBackup(_ backup: RemovalBackup) throws {
        try withCleanupLock {
            try phoneAudio.deleteBackup(backup)
            updateUsageLocked()
        }
    }

    /// Deletes ONLY the single backup directory identified by `id` (directory basename).
    public func deleteBackupDirectory(id: String) throws {
        try withCleanupLock {
            try phoneAudio.deleteBackupDirectory(id: id)
            updateUsageLocked()
        }
    }

    public func deleteBackups(filename: String) throws {
        try withCleanupLock {
            try phoneAudio.deleteBackups(filename: filename)
            updateUsageLocked()
        }
    }

    public func deleteTitleBackups(confirmed: RemovalBackup, entry: CatalogEntry?) throws {
        try withCleanupLock {
            try phoneAudio.deleteTitleBackups(confirmed: confirmed, entry: entry)
            updateUsageLocked()
        }
    }

    /// Clears downloaded and temporary audio while preserving verified pen-removal backups.
    public func clearDownloads() throws {
        try withCleanupLock {
            try phoneAudio.clearDownloads()
            try phoneAudio.clearTemporary()
            updateUsageLocked()
        }
    }

    /// Clears downloads, temporary files, and all pen-removal backups.
    public func clearAll() throws {
        try withCleanupLock {
            try phoneAudio.clearAll()
            updateUsageLocked()
        }
    }

    // MARK: - Helpers

    private func updateUsageLocked() {
        let usage = (try? phoneAudio.usage()) ?? AudioUsage(downloads: 0, backups: 0, temporary: 0)
        let copies = backups.all
        state.update { current in
            current = PhoneStorageState(
                audioRetention: current.audioRetention,
                audioUsage: usage,
                backups: copies,
                adaptForeignLanguageAudio: current.adaptForeignLanguageAudio
            )
        }
    }

    private func withLock<R>(_ body: () throws -> R) rethrows -> R {
        try operationGate.withGate(body)
    }

    private func withCleanupLock<R>(_ body: () throws -> R) throws -> R {
        try operationGate.withGate {
            guard !operationGate.isRemovalInProgress else {
                throw PhoneStorageError.removalInProgress
            }
            return try body()
        }
    }
}
