import Foundation

/// Transfer categories tracked locally on-device.
public enum UsageTransferKind: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case install = "INSTALL"
    case autoInstall = "AUTO_INSTALL"
    case localGmeInstall = "LOCAL_GME_INSTALL"
    case sync = "SYNC"
    case download = "DOWNLOAD"
    case remove = "REMOVE"
    case restore = "RESTORE"
}

public enum UsageOutcome: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case success = "SUCCESS"
    case failure = "FAILURE"
    case canceled = "CANCELED"
}

/// Maps a terminal transfer action label to its local usage category.
public func transferKindFor(action: String, automatic: Bool = false) -> UsageTransferKind? {
    switch action {
    case "Install": return automatic ? .autoInstall : .install
    case "Switch audio language": return .install
    case "Install local": return .localGmeInstall
    case "Sync": return .sync
    case "Download": return .download
    case "Remove": return .remove
    case "Restore": return .restore
    default: return nil
    }
}

/// Aggregate, privacy-preserving usage counters stored strictly on this device in app-private
/// storage. Never contains pen serials, filenames, book titles, or user identifiers, and is never
/// uploaded over the network.
public struct UsageStatsSnapshot: Equatable, Hashable, Codable, Sendable {
    public static let schemaVersion = 1

    public var schema: Int = schemaVersion
    public var firstSeenAt: Int64? = nil
    public var firstVersionCode: Int? = nil
    public var lastVersionCode: Int? = nil
    public var launchCount: Int = 0
    public var lastLaunchAt: Int64? = nil
    public var distinctActiveDays: Int = 0
    public var lastActiveDay: String? = nil
    public var demoSessionCount: Int = 0
    public var penConnectionCount: Int = 0
    public var firstPenConnectedAt: Int64? = nil
    public var lastPenConnectedAt: Int64? = nil
    public var maxKnownPensSeen: Int = 0
    public var connectPickerCancelCount: Int = 0
    public var connectPickerFailureCount: Int = 0
    public var penScanFailureCount: Int = 0
    public var installSuccessCount: Int = 0
    public var installFailureCount: Int = 0
    public var installCancelCount: Int = 0
    public var autoInstallSuccessCount: Int = 0
    public var autoInstallFailureCount: Int = 0
    public var localGmeInstallSuccessCount: Int = 0
    public var localGmeInstallFailureCount: Int = 0
    public var firstInstallSuccessAt: Int64? = nil
    public var lastInstallSuccessAt: Int64? = nil
    public var distinctInstallDays: Int = 0
    public var lastInstallDay: String? = nil
    public var syncSuccessCount: Int = 0
    public var syncFailureCount: Int = 0
    public var syncCancelCount: Int = 0
    public var downloadSuccessCount: Int = 0
    public var downloadFailureCount: Int = 0
    public var downloadCancelCount: Int = 0
    public var removeSuccessCount: Int = 0
    public var removeFailureCount: Int = 0
    public var removeCancelCount: Int = 0
    public var restoreSuccessCount: Int = 0
    public var restoreFailureCount: Int = 0
    public var restoreCancelCount: Int = 0
    public var catalogRefreshSuccessCount: Int = 0
    public var catalogRefreshFailureCount: Int = 0
    public var coverOverrideCount: Int = 0
    public var totalFailureCount: Int = 0
    public var lastFailureAt: Int64? = nil
    public var lastPenSuccessAt: Int64? = nil
    public var consecutivePenSuccesses: Int = 0
    public var consecutivePenFailures: Int = 0

    public init() {}
}

/// Counts real foreground app sessions without double-counting configuration changes, language
/// recreations, or brief trips to the system USB/file picker.
public final class ForegroundSessionTracker: @unchecked Sendable {
    public static let defaultGapMs: Int64 = 5 * 60_000

    private struct State {
        var activeCount = 0
        var hasStarted = false
        var backgroundedAt: Int64? = nil
    }

    private let gapMs: Int64
    private let clock: @Sendable () -> Int64
    private let state = LockedBox(State())

    public init(
        gapMs: Int64 = defaultGapMs,
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.gapMs = gapMs
        self.clock = clock
    }

    public func onForeground() -> Bool {
        state.withLock { s in
            let wasBackground = s.activeCount == 0
            s.activeCount = saturatingIncrement(s.activeCount)
            guard wasBackground else { return false }
            let now = clock()
            let newSession: Bool
            if !s.hasStarted {
                newSession = true
            } else if let bg = s.backgroundedAt {
                let (elapsed, overflow) = now.subtractingReportingOverflow(bg)
                newSession = overflow ? (now >= bg) : (elapsed >= gapMs)
            } else {
                newSession = false
            }
            s.hasStarted = true
            s.backgroundedAt = nil
            return newSession
        }
    }

    public func onBackground() {
        state.withLock { s in
            guard s.activeCount > 0 else { return }
            s.activeCount -= 1
            if s.activeCount == 0 {
                s.backgroundedAt = clock()
            }
        }
    }
}

/// Durable on-device usage counters backed by an atomic JSON file. All I/O failures are swallowed so
/// bookkeeping can never interfere with pen discovery, transfers, or app startup.
public final class LocalUsageStats: @unchecked Sendable {
    private struct State {
        var snapshot = UsageStatsSnapshot()
        var loaded = false
    }

    private let fileURL: URL
    private let clock: @Sendable () -> Int64
    private let timeZone: TimeZone
    private let state = LockedBox(State())

    public init(
        fileURL: URL,
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        timeZone: TimeZone = .current
    ) {
        self.fileURL = fileURL
        self.clock = clock
        self.timeZone = timeZone
    }

    public var snapshot: UsageStatsSnapshot {
        state.withLock { $0.snapshot }
    }

    public func load() {
        state.withLock { s in
            loadLocked(&s)
        }
    }

    public func recordLaunch(versionCode: Int? = nil) {
        update { current, now, day in
            var next = current.touchActive(now: now, day: day)
            if next.firstVersionCode == nil, let v = versionCode, v > 0 {
                next.firstVersionCode = v
            }
            if let v = versionCode, v > 0 {
                next.lastVersionCode = v
            }
            next.launchCount = saturatingIncrement(next.launchCount)
            next.lastLaunchAt = now
            return next
        }
    }

    public func recordDemoEntered() {
        update { current, now, day in
            var next = current.touchActive(now: now, day: day)
            next.demoSessionCount = saturatingIncrement(next.demoSessionCount)
            return next
        }
    }

    public func recordKnownPenCount(_ knownPenCount: Int) {
        guard knownPenCount > 0 else { return }
        state.withLock { s in
            if !s.loaded { loadLocked(&s) }
            guard knownPenCount > s.snapshot.maxKnownPensSeen else { return }
            var next = s.snapshot
            next.maxKnownPensSeen = max(next.maxKnownPensSeen, knownPenCount)
            s.snapshot = next
            persistSwallowingErrors(next)
        }
    }

    public func recordPenConnected(knownPenCount: Int) {
        update { current, now, day in
            var next = current.touchActive(now: now, day: day)
            next.penConnectionCount = saturatingIncrement(next.penConnectionCount)
            if next.firstPenConnectedAt == nil { next.firstPenConnectedAt = now }
            next.lastPenConnectedAt = now
            next.maxKnownPensSeen = max(next.maxKnownPensSeen, max(0, knownPenCount))
            return next
        }
    }

    public func recordPickerCanceled() {
        update { current, now, day in
            var next = current.touchActive(now: now, day: day)
            next.connectPickerCancelCount = saturatingIncrement(next.connectPickerCancelCount)
            return next
        }
    }

    public func recordPickerFailed() {
        update { current, now, day in
            var next = current.touchActive(now: now, day: day).recordFailure(now: now)
            next.connectPickerFailureCount = saturatingIncrement(next.connectPickerFailureCount)
            return next
        }
    }

    public func recordPenScanFailed() {
        update { current, now, day in
            var next = current.touchActive(now: now, day: day).recordFailure(now: now)
            next.penScanFailureCount = saturatingIncrement(next.penScanFailureCount)
            return next
        }
    }

    /// Records one book verified and finalized onto a real pen as part of a batch Sync.
    public func recordSyncBookInstalled() {
        update { current, now, day in
            current.touchActive(now: now, day: day).recordInstallSuccess(now: now, day: day)
        }
    }

    public func recordTransfer(kind: UsageTransferKind, outcome: UsageOutcome) {
        update { current, now, day in
            let active = current.touchActive(now: now, day: day)
            switch kind {
            case .install:
                switch outcome {
                case .success:
                    return active.recordInstallSuccess(now: now, day: day)
                case .failure:
                    var next = active.recordPenFailure(now: now)
                    next.installFailureCount = saturatingIncrement(next.installFailureCount)
                    return next
                case .canceled:
                    var next = active
                    next.installCancelCount = saturatingIncrement(next.installCancelCount)
                    return next
                }
            case .autoInstall:
                switch outcome {
                case .success:
                    var next = active.recordInstallSuccess(now: now, day: day)
                    next.autoInstallSuccessCount = saturatingIncrement(next.autoInstallSuccessCount)
                    return next
                case .failure:
                    var next = active.recordPenFailure(now: now)
                    next.installFailureCount = saturatingIncrement(next.installFailureCount)
                    next.autoInstallFailureCount = saturatingIncrement(next.autoInstallFailureCount)
                    return next
                case .canceled:
                    var next = active
                    next.installCancelCount = saturatingIncrement(next.installCancelCount)
                    return next
                }
            case .localGmeInstall:
                switch outcome {
                case .success:
                    var next = active.recordInstallSuccess(now: now, day: day)
                    next.localGmeInstallSuccessCount = saturatingIncrement(next.localGmeInstallSuccessCount)
                    return next
                case .failure:
                    var next = active.recordPenFailure(now: now)
                    next.installFailureCount = saturatingIncrement(next.installFailureCount)
                    next.localGmeInstallFailureCount = saturatingIncrement(next.localGmeInstallFailureCount)
                    return next
                case .canceled:
                    var next = active
                    next.installCancelCount = saturatingIncrement(next.installCancelCount)
                    return next
                }
            case .sync:
                switch outcome {
                case .success:
                    var next = active
                    next.syncSuccessCount = saturatingIncrement(next.syncSuccessCount)
                    next.lastPenSuccessAt = now
                    next.consecutivePenFailures = 0
                    return next
                case .failure:
                    var next = active.recordPenFailure(now: now)
                    next.syncFailureCount = saturatingIncrement(next.syncFailureCount)
                    return next
                case .canceled:
                    var next = active
                    next.syncCancelCount = saturatingIncrement(next.syncCancelCount)
                    return next
                }
            case .download:
                switch outcome {
                case .success:
                    var next = active
                    next.downloadSuccessCount = saturatingIncrement(next.downloadSuccessCount)
                    return next
                case .failure:
                    var next = active.recordFailure(now: now)
                    next.downloadFailureCount = saturatingIncrement(next.downloadFailureCount)
                    return next
                case .canceled:
                    var next = active
                    next.downloadCancelCount = saturatingIncrement(next.downloadCancelCount)
                    return next
                }
            case .remove:
                switch outcome {
                case .success:
                    var next = active.recordPenSuccess(now: now)
                    next.removeSuccessCount = saturatingIncrement(next.removeSuccessCount)
                    return next
                case .failure:
                    var next = active.recordPenFailure(now: now)
                    next.removeFailureCount = saturatingIncrement(next.removeFailureCount)
                    return next
                case .canceled:
                    var next = active
                    next.removeCancelCount = saturatingIncrement(next.removeCancelCount)
                    return next
                }
            case .restore:
                switch outcome {
                case .success:
                    var next = active.recordPenSuccess(now: now)
                    next.restoreSuccessCount = saturatingIncrement(next.restoreSuccessCount)
                    return next
                case .failure:
                    var next = active.recordPenFailure(now: now)
                    next.restoreFailureCount = saturatingIncrement(next.restoreFailureCount)
                    return next
                case .canceled:
                    var next = active
                    next.restoreCancelCount = saturatingIncrement(next.restoreCancelCount)
                    return next
                }
            }
        }
    }

    public func recordCatalogRefresh(success: Bool) {
        update { current, now, day in
            let active = current.touchActive(now: now, day: day)
            if success {
                var next = active
                next.catalogRefreshSuccessCount = saturatingIncrement(next.catalogRefreshSuccessCount)
                return next
            } else {
                var next = active.recordFailure(now: now)
                next.catalogRefreshFailureCount = saturatingIncrement(next.catalogRefreshFailureCount)
                return next
            }
        }
    }

    public func recordCoverOverride() {
        update { current, now, day in
            var next = current.touchActive(now: now, day: day)
            next.coverOverrideCount = saturatingIncrement(next.coverOverrideCount)
            return next
        }
    }

    private func update(_ transform: (UsageStatsSnapshot, Int64, String) -> UsageStatsSnapshot) {
        state.withLock { s in
            if !s.loaded { loadLocked(&s) }
            let now = clock()
            let day = Self.isoDay(epochMs: now, timeZone: timeZone)
            let next = transform(s.snapshot, now, day)
            s.snapshot = next
            persistSwallowingErrors(next)
        }
    }

    private func loadLocked(_ s: inout State) {
        let parsed: UsageStatsSnapshot
        if FileManager.default.fileExists(atPath: fileURL.path),
           let data = try? Data(contentsOf: fileURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let decoded = Self.decode(obj) {
            parsed = decoded
        } else {
            parsed = UsageStatsSnapshot()
        }
        s.snapshot = parsed
        s.loaded = true
    }

    private func persistSwallowingErrors(_ snapshot: UsageStatsSnapshot) {
        if let data = try? JSONSerialization.data(withJSONObject: Self.encode(snapshot)) {
            try? atomicWriteFile(data: data, to: fileURL)
        }
    }

    private static let minIsoEpochMs: Int64 = -62_135_596_800_000 // 0001-01-01T00:00:00Z
    private static let maxIsoEpochMs: Int64 = 253_402_300_799_999 // 9999-12-31T23:59:59.999Z

    private static func isoDay(epochMs: Int64, timeZone: TimeZone) -> String {
        let clamped = min(max(epochMs, minIsoEpochMs), maxIsoEpochMs)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = Date(timeIntervalSince1970: TimeInterval(clamped) / 1000.0)
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let year = min(max(c.year ?? 1970, 0), 9999)
        let month = min(max(c.month ?? 1, 1), 12)
        let day = min(max(c.day ?? 1, 1), 31)
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static let dayPattern: NSRegularExpression = {
        try! NSRegularExpression(pattern: "^\\d{4}-\\d{2}-\\d{2}$")
    }()

    private static func encode(_ s: UsageStatsSnapshot) -> [String: Any] {
        [
            "schema": s.schema,
            "firstSeenAt": s.firstSeenAt ?? NSNull(),
            "firstVersionCode": s.firstVersionCode ?? NSNull(),
            "lastVersionCode": s.lastVersionCode ?? NSNull(),
            "launchCount": s.launchCount,
            "lastLaunchAt": s.lastLaunchAt ?? NSNull(),
            "distinctActiveDays": s.distinctActiveDays,
            "lastActiveDay": s.lastActiveDay ?? NSNull(),
            "demoSessionCount": s.demoSessionCount,
            "penConnectionCount": s.penConnectionCount,
            "firstPenConnectedAt": s.firstPenConnectedAt ?? NSNull(),
            "lastPenConnectedAt": s.lastPenConnectedAt ?? NSNull(),
            "maxKnownPensSeen": s.maxKnownPensSeen,
            "connectPickerCancelCount": s.connectPickerCancelCount,
            "connectPickerFailureCount": s.connectPickerFailureCount,
            "penScanFailureCount": s.penScanFailureCount,
            "installSuccessCount": s.installSuccessCount,
            "installFailureCount": s.installFailureCount,
            "installCancelCount": s.installCancelCount,
            "autoInstallSuccessCount": s.autoInstallSuccessCount,
            "autoInstallFailureCount": s.autoInstallFailureCount,
            "localGmeInstallSuccessCount": s.localGmeInstallSuccessCount,
            "localGmeInstallFailureCount": s.localGmeInstallFailureCount,
            "firstInstallSuccessAt": s.firstInstallSuccessAt ?? NSNull(),
            "lastInstallSuccessAt": s.lastInstallSuccessAt ?? NSNull(),
            "distinctInstallDays": s.distinctInstallDays,
            "lastInstallDay": s.lastInstallDay ?? NSNull(),
            "syncSuccessCount": s.syncSuccessCount,
            "syncFailureCount": s.syncFailureCount,
            "syncCancelCount": s.syncCancelCount,
            "downloadSuccessCount": s.downloadSuccessCount,
            "downloadFailureCount": s.downloadFailureCount,
            "downloadCancelCount": s.downloadCancelCount,
            "removeSuccessCount": s.removeSuccessCount,
            "removeFailureCount": s.removeFailureCount,
            "removeCancelCount": s.removeCancelCount,
            "restoreSuccessCount": s.restoreSuccessCount,
            "restoreFailureCount": s.restoreFailureCount,
            "restoreCancelCount": s.restoreCancelCount,
            "catalogRefreshSuccessCount": s.catalogRefreshSuccessCount,
            "catalogRefreshFailureCount": s.catalogRefreshFailureCount,
            "coverOverrideCount": s.coverOverrideCount,
            "totalFailureCount": s.totalFailureCount,
            "lastFailureAt": s.lastFailureAt ?? NSNull(),
            "lastPenSuccessAt": s.lastPenSuccessAt ?? NSNull(),
            "consecutivePenSuccesses": s.consecutivePenSuccesses,
            "consecutivePenFailures": s.consecutivePenFailures,
        ]
    }

    private static func decode(_ root: [String: Any]) -> UsageStatsSnapshot? {
        guard let schema = strictJsonInt(root["schema"]),
              schema == UsageStatsSnapshot.schemaVersion
        else { return nil }

        var valid = true

        func nonNeg(_ key: String) -> Int {
            guard let raw = root[key], !(raw is NSNull) else { return 0 }
            guard let value = strictJsonInt(raw), value >= 0 else {
                valid = false
                return 0
            }
            return value
        }
        func optLong(_ key: String) -> Int64? {
            guard let raw = root[key], !(raw is NSNull) else { return nil }
            guard let value = strictJsonInt64(raw), value >= 0 else {
                valid = false
                return nil
            }
            return value
        }
        func optInt(_ key: String) -> Int? {
            guard let raw = root[key], !(raw is NSNull) else { return nil }
            guard let value = strictJsonInt(raw), value >= 0 else {
                valid = false
                return nil
            }
            return value
        }
        func optDay(_ key: String) -> String? {
            guard let raw = root[key], !(raw is NSNull) else { return nil }
            guard let str = raw as? String else {
                valid = false
                return nil
            }
            let range = NSRange(str.startIndex..., in: str)
            guard dayPattern.firstMatch(in: str, options: [], range: range) != nil else {
                valid = false
                return nil
            }
            return str
        }

        var s = UsageStatsSnapshot()
        s.schema = schema
        s.firstSeenAt = optLong("firstSeenAt")
        s.firstVersionCode = optInt("firstVersionCode")
        s.lastVersionCode = optInt("lastVersionCode")
        s.launchCount = nonNeg("launchCount")
        s.lastLaunchAt = optLong("lastLaunchAt")
        s.distinctActiveDays = nonNeg("distinctActiveDays")
        s.lastActiveDay = optDay("lastActiveDay")
        s.demoSessionCount = nonNeg("demoSessionCount")
        s.penConnectionCount = nonNeg("penConnectionCount")
        s.firstPenConnectedAt = optLong("firstPenConnectedAt")
        s.lastPenConnectedAt = optLong("lastPenConnectedAt")
        s.maxKnownPensSeen = nonNeg("maxKnownPensSeen")
        s.connectPickerCancelCount = nonNeg("connectPickerCancelCount")
        s.connectPickerFailureCount = nonNeg("connectPickerFailureCount")
        s.penScanFailureCount = nonNeg("penScanFailureCount")
        s.installSuccessCount = nonNeg("installSuccessCount")
        s.installFailureCount = nonNeg("installFailureCount")
        s.installCancelCount = nonNeg("installCancelCount")
        s.autoInstallSuccessCount = nonNeg("autoInstallSuccessCount")
        s.autoInstallFailureCount = nonNeg("autoInstallFailureCount")
        s.localGmeInstallSuccessCount = nonNeg("localGmeInstallSuccessCount")
        s.localGmeInstallFailureCount = nonNeg("localGmeInstallFailureCount")
        s.firstInstallSuccessAt = optLong("firstInstallSuccessAt")
        s.lastInstallSuccessAt = optLong("lastInstallSuccessAt")
        s.distinctInstallDays = nonNeg("distinctInstallDays")
        s.lastInstallDay = optDay("lastInstallDay")
        s.syncSuccessCount = nonNeg("syncSuccessCount")
        s.syncFailureCount = nonNeg("syncFailureCount")
        s.syncCancelCount = nonNeg("syncCancelCount")
        s.downloadSuccessCount = nonNeg("downloadSuccessCount")
        s.downloadFailureCount = nonNeg("downloadFailureCount")
        s.downloadCancelCount = nonNeg("downloadCancelCount")
        s.removeSuccessCount = nonNeg("removeSuccessCount")
        s.removeFailureCount = nonNeg("removeFailureCount")
        s.removeCancelCount = nonNeg("removeCancelCount")
        s.restoreSuccessCount = nonNeg("restoreSuccessCount")
        s.restoreFailureCount = nonNeg("restoreFailureCount")
        s.restoreCancelCount = nonNeg("restoreCancelCount")
        s.catalogRefreshSuccessCount = nonNeg("catalogRefreshSuccessCount")
        s.catalogRefreshFailureCount = nonNeg("catalogRefreshFailureCount")
        s.coverOverrideCount = nonNeg("coverOverrideCount")
        s.totalFailureCount = nonNeg("totalFailureCount")
        s.lastFailureAt = optLong("lastFailureAt")
        s.lastPenSuccessAt = optLong("lastPenSuccessAt")
        s.consecutivePenSuccesses = nonNeg("consecutivePenSuccesses")
        s.consecutivePenFailures = nonNeg("consecutivePenFailures")
        return valid ? s : nil
    }
}

private func saturatingIncrement(_ value: Int) -> Int {
    let (next, overflow) = value.addingReportingOverflow(1)
    return overflow ? Int.max : next
}

private extension UsageStatsSnapshot {
    func touchActive(now: Int64, day: String) -> UsageStatsSnapshot {
        var next = self
        if next.firstSeenAt == nil { next.firstSeenAt = now }
        let isNewDay = next.lastActiveDay == nil || day > next.lastActiveDay!
        if isNewDay {
            next.distinctActiveDays = saturatingIncrement(next.distinctActiveDays)
            next.lastActiveDay = day
        }
        return next
    }

    func recordInstallSuccess(now: Int64, day: String) -> UsageStatsSnapshot {
        var next = recordPenSuccess(now: now)
        next.installSuccessCount = saturatingIncrement(next.installSuccessCount)
        if next.firstInstallSuccessAt == nil { next.firstInstallSuccessAt = now }
        next.lastInstallSuccessAt = now
        let isNewDay = next.lastInstallDay == nil || day > next.lastInstallDay!
        if isNewDay {
            next.distinctInstallDays = saturatingIncrement(next.distinctInstallDays)
            next.lastInstallDay = day
        }
        return next
    }

    func recordPenSuccess(now: Int64) -> UsageStatsSnapshot {
        var next = self
        next.lastPenSuccessAt = now
        next.consecutivePenSuccesses = saturatingIncrement(next.consecutivePenSuccesses)
        next.consecutivePenFailures = 0
        return next
    }

    func recordFailure(now: Int64) -> UsageStatsSnapshot {
        var next = self
        next.totalFailureCount = saturatingIncrement(next.totalFailureCount)
        next.lastFailureAt = now
        return next
    }

    func recordPenFailure(now: Int64) -> UsageStatsSnapshot {
        var next = recordFailure(now: now)
        next.consecutivePenSuccesses = 0
        next.consecutivePenFailures = saturatingIncrement(next.consecutivePenFailures)
        return next
    }
}
