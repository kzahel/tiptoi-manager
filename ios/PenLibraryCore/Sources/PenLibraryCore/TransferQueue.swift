import Foundation

// MARK: - Cooperative Cancellation

public struct TransferCancelledError: Error, Equatable, Sendable, LocalizedError {
    public init() {}

    public var errorDescription: String? {
        "Transfer canceled."
    }
}

/// Idempotent unregister handle returned by `CancellationCheck.onCancel(_:)`.
public final class CancelRegistration: @unchecked Sendable {
    private let cleanup: LockedBox<(@Sendable () -> Void)?>

    public init(_ cleanup: @escaping @Sendable () -> Void = {}) {
        self.cleanup = LockedBox(cleanup)
    }

    public func close() {
        let action = cleanup.withLock { current -> (@Sendable () -> Void)? in
            let next = current
            current = nil
            return next
        }
        action?()
    }

    deinit {
        close()
    }
}

/// Cooperative cancellation token checked across downloads, pen copies, read-back verification,
/// backup copies, and pre-rename / pre-delete guards.
public protocol CancellationCheck: Sendable {
    var isCancelled: Bool { get }
    func checkCancelled() throws
    func onCancel(_ action: @escaping @Sendable () -> Void) -> CancelRegistration
}

public extension CancellationCheck {
    func onCancel(_ action: @escaping @Sendable () -> Void) -> CancelRegistration {
        CancelRegistration()
    }
}

public struct NoopCancellationCheck: CancellationCheck, Sendable {
    public static let none = NoopCancellationCheck()

    public init() {}
    public var isCancelled: Bool { false }
    public func checkCancelled() throws {}
}

public final class TransferCancelToken: CancellationCheck, @unchecked Sendable {
    private struct State {
        var cancelled = false
        var listeners: [UUID: @Sendable () -> Void] = [:]
    }

    private let state = LockedBox(State())

    public init() {}

    public var isCancelled: Bool {
        state.withLock { $0.cancelled }
    }

    public func checkCancelled() throws {
        if isCancelled {
            throw TransferCancelledError()
        }
    }

    public func onCancel(_ action: @escaping @Sendable () -> Void) -> CancelRegistration {
        let id = UUID()
        let alreadyCancelled = state.withLock { s -> Bool in
            if s.cancelled { return true }
            s.listeners[id] = action
            return false
        }
        if alreadyCancelled {
            action()
            return CancelRegistration()
        }
        return CancelRegistration { [weak self] in
            self?.state.withLock { _ = $0.listeners.removeValue(forKey: id) }
        }
    }

    public func cancel() {
        let pending = state.withLock { s -> [@Sendable () -> Void] in
            guard !s.cancelled else { return [] }
            s.cancelled = true
            let callbacks = Array(s.listeners.values)
            s.listeners.removeAll()
            return callbacks
        }
        for callback in pending {
            callback()
        }
    }
}

private final class DestinationCheckingCancellation: CancellationCheck, @unchecked Sendable {
    private let base: any CancellationCheck
    private let checkDestination: @Sendable () throws -> Void

    init(base: any CancellationCheck, checkDestination: @escaping @Sendable () throws -> Void) {
        self.base = base
        self.checkDestination = checkDestination
    }

    var isCancelled: Bool {
        base.isCancelled
    }

    func checkCancelled() throws {
        try base.checkCancelled()
        try checkDestination()
    }

    func onCancel(_ action: @escaping @Sendable () -> Void) -> CancelRegistration {
        base.onCancel(action)
    }
}

// MARK: - Transfer Queue

public enum TransferActionKind: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case download = "DOWNLOAD"
    case install = "INSTALL"
    case switchLanguage = "SWITCH_LANGUAGE"
    case sync = "SYNC"
    case remove = "REMOVE"
    case restore = "RESTORE"
    case installLocal = "INSTALL_LOCAL"
}

public enum TransferStageCode: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case preparing
    case downloading
    case downloadingTemporary
    case checkingDownload
    case checkingCachedFile
    case adaptingLanguage
    case checkingBackup
    case checkingLocalFile
    case copyingToPen
    case readingBackFromPen
    case savingPhoneBackup
    case checkingPhoneBackup
    case recheckingPenFile
    case removingFromPen
    case savedOffline
    case switchedLanguage
    case languageSwitchInterruptedAfterRemoval
    case installedVerified
    case installedTemporaryDeleted
    case installedDownloadDeleted
    case installedCleanupFailed
    case syncCompleted
    case syncCompletedCleanupNeeded
    case removedWithBackup
    case restoredVerified
    case canceled
}

public struct TransferStageInfo: Equatable, Hashable, Codable, Sendable {
    public let code: TransferStageCode
    public let stepIndex: Int?
    public let stepTotal: Int?
    public let detail: String?
    public let count: Int?

    public init(
        code: TransferStageCode,
        stepIndex: Int? = nil,
        stepTotal: Int? = nil,
        detail: String? = nil,
        count: Int? = nil
    ) {
        self.code = code
        self.stepIndex = stepIndex
        self.stepTotal = stepTotal
        self.detail = detail
        self.count = count
    }

    public static func from(stage: String) -> TransferStageInfo? {
        if let range = stage.range(of: " · ") {
            let prefix = String(stage[..<range.lowerBound])
            let suffix = String(stage[range.upperBound...])
            let parts = prefix.split(separator: "/")
            if parts.count == 2,
               let idx = Int(parts[0]),
               let total = Int(parts[1]),
               let inner = codeForRawStage(suffix) {
                return TransferStageInfo(code: inner, stepIndex: idx, stepTotal: total)
            }
        }
        if let code = codeForRawStage(stage) {
            return TransferStageInfo(code: code)
        }
        return nil
    }

    private static func codeForRawStage(_ raw: String) -> TransferStageCode? {
        switch raw {
        case "Preparing": return .preparing
        case "Downloading": return .downloading
        case "Downloading temporary copy": return .downloadingTemporary
        case "Checking download": return .checkingDownload
        case PenStorageStage.checkingCachedFile: return .checkingCachedFile
        case PenStorageStage.adaptingLanguage: return .adaptingLanguage
        case PenStorageStage.checkingBackup: return .checkingBackup
        case "Checking local file": return .checkingLocalFile
        case PenStorageStage.copyingToPen: return .copyingToPen
        case PenStorageStage.readingBackFromPen: return .readingBackFromPen
        case PenStorageStage.savingPhoneBackup: return .savingPhoneBackup
        case PenStorageStage.checkingPhoneBackup: return .checkingPhoneBackup
        case PenStorageStage.recheckingPenFile: return .recheckingPenFile
        case PenStorageStage.removingFromPen: return .removingFromPen
        default: return nil
        }
    }
}

public enum TransferErrorCode: Equatable, Hashable, Sendable {
    case demoReadOnly
    case penNotConnected
    case serialUnavailable
    case destinationChanged
    case transferOnlyRequiresConnectedPen
    case planChangedReviewAgain
    case unresolvedConflicts
    case insufficientPenSpace
    case insufficientPhoneBackupSpace
    case insufficientPhoneAdaptationSpace
    case penDisconnected
    case filenameAlreadyOnPen
    case audioLanguageCollision
    case destinationAppearedDuringTransfer
    case invalidLocalGmeFile
    case localGmeTooLarge
    case localGmeHashChanged
    case unsupportedCustomProductId
    case customProductIdInUse(id: Int, existingName: String)
    case protectedSupportFile
    case fileChangedSinceScan
    case readBackUnavailable
    case readBackHashMismatch
    case renameRefused
    case backupVerificationFailed
    case penOrFileChangedAfterBackup
    case penFileChangedDuringBackup
    case removalNotConfirmed
    case unexpectedInventoryChangeAfterRemoval
    case phoneBackupChanged
    case gmeChecksumMismatch
    case gmeInvalidHeader
    case gmeUnexpectedSize
    case gmeUnexpectedProductId
    case gmeAdaptationSourceChanged
    case gmeAdaptationFailed
    case httpStatus(Int)
    case httpDisallowedUrl
    case httpResponseTooLarge
    case httpIncompleteDownload

    public static func from(_ error: Error) -> TransferErrorCode? {
        if let e = error as? PenSessionError {
            switch e {
            case .demoReadOnly: return .demoReadOnly
            case .penNotConnected: return .penNotConnected
            case .serialUnavailable: return .serialUnavailable
            case .destinationChanged: return .destinationChanged
            case .profileNotFound, .penConnectedCannotForget: return nil
            }
        }
        if let e = error as? BookTransferError {
            switch e {
            case .transferOnlyRequiresConnectedPen: return .transferOnlyRequiresConnectedPen
            case .planChangedReviewAgain: return .planChangedReviewAgain
            case .unresolvedConflicts: return .unresolvedConflicts
            case .insufficientPenSpace: return .insufficientPenSpace
            case .penDisconnected: return .penDisconnected
            case .filenameAlreadyOnPen: return .filenameAlreadyOnPen
            case .invalidLocalGmeFile: return .invalidLocalGmeFile
            case .localGmeTooLarge: return .localGmeTooLarge
            case .localGmeHashChanged: return .localGmeHashChanged
            }
        }
        if let e = error as? PenStorageError {
            switch e {
            case .penChangedSinceScan, .penChangedDuringTransfer: return .destinationChanged
            case .serialUnavailable: return .serialUnavailable
            case .filenameAlreadyExists: return .filenameAlreadyOnPen
            case .audioLanguageCollision: return .audioLanguageCollision
            case .destinationAppearedDuringTransfer: return .destinationAppearedDuringTransfer
            case .insufficientPenSpace: return .insufficientPenSpace
            case .insufficientPhoneBackupSpace: return .insufficientPhoneBackupSpace
            case .insufficientPhoneAdaptationSpace: return .insufficientPhoneAdaptationSpace
            case .readBackUnavailable: return .readBackUnavailable
            case .readBackHashMismatch: return .readBackHashMismatch
            case .renameRefused: return .renameRefused
            case .unsupportedCustomProductId: return .unsupportedCustomProductId
            case let .customProductIdInUse(id, existingName): return .customProductIdInUse(id: id, existingName: existingName)
            case .protectedSupportFile: return .protectedSupportFile
            case .fileChangedSinceScan: return .fileChangedSinceScan
            case .backupVerificationFailed: return .backupVerificationFailed
            case .penOrFileChangedAfterBackup: return .penOrFileChangedAfterBackup
            case .penFileChangedDuringBackup: return .penFileChangedDuringBackup
            case .removalNotConfirmed: return .removalNotConfirmed
            case .unexpectedInventoryChangeAfterRemoval: return .unexpectedInventoryChangeAfterRemoval
            case .phoneBackupChanged: return .phoneBackupChanged
            default: return nil
            }
        }
        if let e = error as? GmeError {
            switch e {
            case .checksumMismatch: return .gmeChecksumMismatch
            case .unrecognizedMagic, .headerIncomplete, .fileIncomplete: return .gmeInvalidHeader
            case .fileLargerThanExpected, .sizeMismatch: return .gmeUnexpectedSize
            case .unsupportedProductId, .productIdMismatch: return .gmeUnexpectedProductId
            case .sourceChangedDuringAdaptation: return .gmeAdaptationSourceChanged
            case .languageAdaptationFailed: return .gmeAdaptationFailed
            case .cancelled: return nil
            }
        }
        if let e = error as? HttpTransportError {
            switch e {
            case .disallowedUrl, .disallowedRedirect: return .httpDisallowedUrl
            case .responseTooLarge: return .httpResponseTooLarge
            case .incompleteDownload: return .httpIncompleteDownload
            case .unexpectedStatusCode(let code): return .httpStatus(code)
            default: return nil
            }
        }
        return nil
    }
}

/// Exclusive ARC-backed ownership token for a temporary staged file.
/// Guarantees the file is removed exactly once on `cleanup()` or `deinit`.
public final class StagedFileCleanup: @unchecked Sendable {
    private let urlBox: LockedBox<URL?>

    public init(url: URL) {
        self.urlBox = LockedBox(url)
    }

    public func cleanup() {
        let target = urlBox.withLock { current -> URL? in
            let out = current
            current = nil
            return out
        }
        if let target {
            try? FileManager.default.removeItem(at: target)
        }
    }

    deinit {
        cleanup()
    }
}

public enum TransferState: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case queued = "QUEUED"
    case running = "RUNNING"
    case completed = "COMPLETED"
    case failed = "FAILED"
    case canceled = "CANCELED"
}

public struct TransferItem: Equatable, Hashable, Sendable {
    public let id: Int64
    public let action: String
    public let actionKind: TransferActionKind?
    public let bookKey: String?
    public let filename: String
    public let title: String
    public let target: String?
    public let state: TransferState
    public let stage: String
    public let stageInfo: TransferStageInfo?
    public let percent: Int?
    public let error: String?
    public let errorCode: TransferErrorCode?
    public let audioId: Int?
    public let automatic: Bool

    public init(
        id: Int64,
        action: String,
        actionKind: TransferActionKind? = nil,
        bookKey: String? = nil,
        filename: String,
        title: String,
        target: String? = nil,
        state: TransferState,
        stage: String,
        stageInfo: TransferStageInfo? = nil,
        percent: Int? = nil,
        error: String? = nil,
        errorCode: TransferErrorCode? = nil,
        audioId: Int? = nil,
        automatic: Bool = false
    ) {
        self.id = id
        self.action = action
        self.actionKind = actionKind
        self.bookKey = bookKey
        self.filename = filename
        self.title = title
        self.target = target
        self.state = state
        self.stage = stage
        self.stageInfo = stageInfo ?? TransferStageInfo.from(stage: stage)
        self.percent = percent
        self.error = error
        self.errorCode = errorCode
        self.audioId = audioId
        self.automatic = automatic
    }

    public func updating(
        filename: String? = nil,
        title: String? = nil,
        state: TransferState? = nil,
        stage: String? = nil,
        stageInfo: TransferStageInfo?? = nil,
        percent: Int?? = nil,
        error: String?? = nil,
        errorCode: TransferErrorCode?? = nil,
        audioId: Int?? = nil
    ) -> TransferItem {
        let nextStage = stage ?? self.stage
        let nextStageInfo: TransferStageInfo?
        if let stageInfo {
            nextStageInfo = stageInfo
        } else if let stage {
            nextStageInfo = TransferStageInfo.from(stage: stage)
        } else {
            nextStageInfo = self.stageInfo
        }
        return TransferItem(
            id: id,
            action: action,
            actionKind: actionKind,
            bookKey: bookKey,
            filename: filename ?? self.filename,
            title: title ?? self.title,
            target: target,
            state: state ?? self.state,
            stage: nextStage,
            stageInfo: nextStageInfo,
            percent: percent ?? self.percent,
            error: error ?? self.error,
            errorCode: errorCode ?? self.errorCode,
            audioId: audioId ?? self.audioId,
            automatic: automatic
        )
    }
}

public struct TransferQueueSnapshot: Equatable, Sendable {
    public let active: TransferItem?
    public let queued: [TransferItem]
    public let recent: [TransferItem]

    public var isBusy: Bool {
        active != nullValue || !queued.isEmpty
    }

    private var nullValue: TransferItem? { nil }

    public init(
        active: TransferItem? = nil,
        queued: [TransferItem] = [],
        recent: [TransferItem] = []
    ) {
        self.active = active
        self.queued = queued
        self.recent = recent
    }
}

public final class TransferTask: @unchecked Sendable {
    public let cancellation: any CancellationCheck
    private let update: @Sendable ((TransferItem) -> TransferItem) -> Void
    private let throttleState = LockedBox<(lastStage: String?, lastNanos: UInt64)>((nil, 0))

    init(
        cancellation: any CancellationCheck,
        update: @escaping @Sendable ((TransferItem) -> TransferItem) -> Void
    ) {
        self.cancellation = cancellation
        self.update = update
    }

    public func checkingDestination(_ checkDestination: @escaping @Sendable () throws -> Void) -> TransferTask {
        TransferTask(
            cancellation: DestinationCheckingCancellation(base: cancellation, checkDestination: checkDestination),
            update: update
        )
    }

    public func progressBytes(stage: String, bytes: Int64, total: Int64) {
        let now = DispatchTime.now().uptimeNanoseconds
        let shouldEmit = throttleState.withLock { s -> Bool in
            if s.lastStage == stage && bytes != 0 && bytes != total && now &- s.lastNanos < 250_000_000 {
                return false
            }
            s.lastStage = stage
            s.lastNanos = now
            return true
        }
        guard shouldEmit else { return }
        let pct: Int? = total > 0 ? Int(min(100, max(0, (bytes * 100) / total))) : nil
        progress(stage: stage, percent: pct)
    }

    public func progress(stage: String, percent: Int? = nil, stageInfo: TransferStageInfo? = nil) {
        let clamped = percent.map { min(100, max(0, $0)) }
        let resolvedInfo = stageInfo ?? TransferStageInfo.from(stage: stage)
        update { $0.updating(stage: stage, stageInfo: .some(resolvedInfo), percent: .some(clamped)) }
    }

    public func recordCompletionStage(_ info: TransferStageInfo) {
        update { $0.updating(stageInfo: .some(info)) }
    }

    public func nameFile(filename: String, audioId: Int? = nil) {
        update { $0.updating(filename: filename, title: filename, audioId: .some(audioId)) }
    }
}

/// Serial FIFO transfer queue running downloads, pen installs, additive syncs, verified removals,
/// offline restores, and local `.gme` imports with cooperative cancellation and platform lifecycle hooks.
public final class TransferQueue: @unchecked Sendable {
    private final class Work: @unchecked Sendable {
        var item: TransferItem
        var closed: Bool = false
        let run: @Sendable (TransferTask) throws -> String
        let token = TransferCancelToken()

        init(item: TransferItem, run: @escaping @Sendable (TransferTask) throws -> String) {
            self.item = item
            self.run = run
        }
    }

    private enum WorkOutcome {
        case completed(String)
        case canceled
        case failed(String, TransferErrorCode?)
    }

    private struct LifecycleTransition {
        let generation: UInt64
        let isBusy: Bool
        let active: TransferItem?
    }

    private struct QueueState {
        var waiting: [Work] = []
        var recent: [TransferItem] = []
        var nextId: Int64 = 0
        var active: Work? = nil
        var draining = false
        var lifecycleGeneration: UInt64 = 0
        var wasBusy = false
        var pendingTransitions: [LifecycleTransition] = []
    }

    public let state = ObservableValue(TransferQueueSnapshot())

    private let worker: DispatchQueue
    private let onFinished: @Sendable (TransferItem) -> Void
    private let onActiveChanged: @Sendable (Bool, TransferItem?) -> Void
    private let lifecycleBox = LockedBox<TransferLifecycleCoordinator?>(nil)
    private let stateLock = NSRecursiveLock()
    private var queueState = QueueState()
    private let transitionCondition = NSCondition()
    private var drainingTransitionsThread: ObjectIdentifier? = nil

    public init(
        worker: DispatchQueue = DispatchQueue(label: "io.github.kzahel.tiptoimanager.transfer-queue", qos: .userInitiated),
        executionHooks: any TransferExecutionHooks = NoopTransferExecutionHooks(),
        cancelOnBackgroundExpiry: Bool = true,
        onFinished: @escaping @Sendable (TransferItem) -> Void = { _ in },
        onActiveChanged: @escaping @Sendable (Bool, TransferItem?) -> Void = { _, _ in }
    ) {
        self.worker = worker
        self.onFinished = onFinished
        self.onActiveChanged = onActiveChanged
        let coordinator = TransferLifecycleCoordinator(
            hooks: executionHooks,
            onGenerationExpiration: { [weak self] generation in
                if cancelOnBackgroundExpiry {
                    self?.cancelForGeneration(generation)
                }
            }
        )
        self.lifecycleBox.withLock { $0 = coordinator }
    }

    @discardableResult
    public func enqueue(
        action: String,
        actionKind: TransferActionKind? = nil,
        filename: String,
        title: String,
        stage: String = "",
        stageInfo: TransferStageInfo? = nil,
        bookKey: String? = nil,
        target: String? = nil,
        audioId: Int? = nil,
        automatic: Bool = false,
        run: @escaping @Sendable (TransferTask) throws -> String
    ) -> Int64 {
        let (id, shouldStart) = withLock { () -> (Int64, Bool) in
            queueState.nextId += 1
            let id = queueState.nextId
            let item = TransferItem(
                id: id,
                action: action,
                actionKind: actionKind,
                bookKey: bookKey,
                filename: filename,
                title: title,
                target: target,
                state: .queued,
                stage: stage,
                stageInfo: stageInfo,
                audioId: audioId,
                automatic: automatic
            )
            queueState.waiting.append(Work(item: item, run: run))
            let start = !queueState.draining
            queueState.draining = true
            publishLocked()
            return (id, start)
        }
        flushTransitions()
        if shouldStart {
            worker.async { [weak self] in
                self?.drain()
            }
        }
        return id
    }

    public func cancel(id: Int64) {
        let (canceledQueued, activeToken) = withLock { () -> (TransferItem?, TransferCancelToken?) in
            var canceled: TransferItem? = nil
            if let index = queueState.waiting.firstIndex(where: { $0.item.id == id }) {
                let queued = queueState.waiting.remove(at: index)
                queued.closed = true
                let terminal = queued.item.updating(state: .canceled, stageInfo: .some(TransferStageInfo(code: .canceled)), percent: .some(nil))
                queued.item = terminal
                rememberLocked(terminal)
                canceled = terminal
                publishLocked()
            }
            let token = queueState.active?.item.id == id ? queueState.active?.token : nil
            return (canceled, token)
        }
        flushTransitions()
        if let canceledQueued {
            onFinished(canceledQueued)
        }
        activeToken?.cancel()
    }

    public func cancelAll() {
        let (canceledQueued, activeToken) = withLock { () -> ([TransferItem], TransferCancelToken?) in
            let canceled = queueState.waiting.map { work -> TransferItem in
                work.closed = true
                let terminal = work.item.updating(state: .canceled, stageInfo: .some(TransferStageInfo(code: .canceled)), percent: .some(nil))
                work.item = terminal
                rememberLocked(terminal)
                return terminal
            }
            queueState.waiting.removeAll()
            publishLocked()
            return (canceled, queueState.active?.token)
        }
        flushTransitions()
        for item in canceledQueued {
            onFinished(item)
        }
        activeToken?.cancel()
    }

    private func cancelForGeneration(_ expectedGeneration: UInt64) {
        let (canceledQueued, activeToken) = withLock { () -> ([TransferItem], TransferCancelToken?) in
            guard queueState.wasBusy, queueState.lifecycleGeneration == expectedGeneration else {
                return ([], nil)
            }
            let canceled = queueState.waiting.map { work -> TransferItem in
                work.closed = true
                let terminal = work.item.updating(state: .canceled, stageInfo: .some(TransferStageInfo(code: .canceled)), percent: .some(nil))
                work.item = terminal
                rememberLocked(terminal)
                return terminal
            }
            queueState.waiting.removeAll()
            publishLocked()
            return (canceled, queueState.active?.token)
        }
        flushTransitions()
        for item in canceledQueued {
            onFinished(item)
        }
        activeToken?.cancel()
    }

    // MARK: - Drain loop

    private func drain() {
        var next = withLock { takeNextLocked() }
        flushTransitions()
        while let current = next {
            let outcome = execute(current)
            let (terminal, upcoming) = withLock { () -> (TransferItem, Work?) in
                current.closed = true
                let finalized: TransferItem
                switch outcome {
                case .completed(let finalStage):
                    let preservedInfo = current.item.stageInfo
                    finalized = current.item.updating(
                        state: .completed,
                        stage: finalStage,
                        stageInfo: .some(preservedInfo ?? TransferStageInfo.from(stage: finalStage)),
                        percent: .some(nil)
                    )
                case .canceled:
                    let interruption = current.item.stageInfo?.code == .languageSwitchInterruptedAfterRemoval
                    finalized = current.item.updating(
                        state: .canceled,
                        stageInfo: .some(interruption ? current.item.stageInfo : TransferStageInfo(code: .canceled)),
                        percent: .some(nil)
                    )
                case .failed(let message, let code):
                    finalized = current.item.updating(
                        state: .failed,
                        percent: .some(nil),
                        error: .some(message),
                        errorCode: .some(code)
                    )
                }
                current.item = finalized
                rememberLocked(finalized)
                let nextWork = takeNextLocked()
                return (finalized, nextWork)
            }
            flushTransitions()
            onFinished(terminal)
            next = upcoming
        }
    }

    private func takeNextLocked() -> Work? {
        if queueState.waiting.isEmpty {
            queueState.active = nil
            queueState.draining = false
        } else {
            let next = queueState.waiting.removeFirst()
            next.item = next.item.updating(state: .running)
            queueState.active = next
        }
        publishLocked()
        return queueState.active
    }

    private func execute(_ work: Work) -> WorkOutcome {
        let task = TransferTask(cancellation: work.token) { [weak self] transform in
            guard let self else { return }
            let updated = self.withLock { () -> Bool in
                guard self.queueState.active === work, !work.closed else { return false }
                work.item = transform(work.item)
                self.publishLocked()
                return true
            }
            if updated {
                self.flushTransitions()
            }
        }
        do {
            try work.token.checkCancelled()
            let finalStage = try work.run(task)
            // A task that returns has committed; a late cancellation cannot undo it.
            return .completed(finalStage)
        } catch is TransferCancelledError {
            return .canceled
        } catch GmeError.cancelled {
            return .canceled
        } catch FileManagementError.cancelled {
            return .canceled
        } catch HttpTransportError.cancelled {
            return .canceled
        } catch {
            return .failed(error.localizedDescription, TransferErrorCode.from(error))
        }
    }

    private func rememberLocked(_ item: TransferItem) {
        queueState.recent.insert(item, at: 0)
        if queueState.recent.count > 20 {
            queueState.recent.removeLast()
        }
    }

    private func publishLocked() {
        let previous = state.value
        let next = TransferQueueSnapshot(
            active: queueState.active?.item,
            queued: queueState.waiting.map(\.item),
            recent: queueState.recent
        )

        // Enqueue the lifecycle transition BEFORE notifying snapshot observers so a synchronous
        // observer canceling the first queued item always records idle AFTER busy.
        if !queueState.wasBusy && next.isBusy {
            queueState.lifecycleGeneration &+= 1
            queueState.wasBusy = true
            queueState.pendingTransitions.append(
                LifecycleTransition(generation: queueState.lifecycleGeneration, isBusy: true, active: next.active)
            )
        } else if queueState.wasBusy && !next.isBusy {
            queueState.wasBusy = false
            queueState.pendingTransitions.append(
                LifecycleTransition(generation: queueState.lifecycleGeneration, isBusy: false, active: nil)
            )
        } else if previous.active != next.active {
            queueState.pendingTransitions.append(
                LifecycleTransition(generation: queueState.lifecycleGeneration, isBusy: next.isBusy, active: next.active)
            )
        }

        state.publish(next)
    }

    /// Delivers queued lifecycle transitions strictly in FIFO generation order across all calling
    /// threads without holding `stateLock` across hooks/callbacks or deadlocking on same-thread reentrancy.
    private func flushTransitions() {
        let currentThread = ObjectIdentifier(Thread.current)
        transitionCondition.lock()
        if drainingTransitionsThread == currentThread {
            transitionCondition.unlock()
            return
        }
        while drainingTransitionsThread != nil {
            transitionCondition.wait()
        }
        drainingTransitionsThread = currentThread
        transitionCondition.unlock()

        defer {
            transitionCondition.lock()
            drainingTransitionsThread = nil
            transitionCondition.broadcast()
            transitionCondition.unlock()
        }

        while true {
            let next: LifecycleTransition? = withLock {
                guard !queueState.pendingTransitions.isEmpty else { return nil }
                return queueState.pendingTransitions.removeFirst()
            }
            guard let transition = next else { return }
            lifecycleBox.withLock { $0 }?.updateActive(transition.isBusy, generation: transition.generation)
            onActiveChanged(transition.isBusy, transition.active)
        }
    }

    private func withLock<R>(_ body: () throws -> R) rethrows -> R {
        stateLock.lock()
        defer { stateLock.unlock() }
        return try body()
    }
}

// MARK: - Book Transfer Coordinator

public enum BookTransferError: Error, Equatable, Sendable, LocalizedError {
    case transferOnlyRequiresConnectedPen
    case planChangedReviewAgain
    case unresolvedConflicts
    case insufficientPenSpace
    case penDisconnected
    case filenameAlreadyOnPen
    case invalidLocalGmeFile
    case localGmeTooLarge
    case localGmeHashChanged

    public var errorDescription: String? {
        switch self {
        case .transferOnlyRequiresConnectedPen:
            return "Transfer only mode is selected. Connect a pen and choose Put on pen."
        case .planChangedReviewAgain:
            return "The pen inventory or selection changed. Review the plan again."
        case .unresolvedConflicts:
            return "Resolve conflicting filenames before applying this selection."
        case .insufficientPenSpace:
            return "The pen does not have enough free space."
        case .penDisconnected:
            return "The pen disconnected."
        case .filenameAlreadyOnPen:
            return "This filename is already on the pen."
        case .invalidLocalGmeFile:
            return "Choose a valid .gme file."
        case .localGmeTooLarge:
            return "Local .gme file exceeds maximum supported size."
        case .localGmeHashChanged:
            return "The selected local .gme file changed before installation."
        }
    }
}

/// High-level transfer operations wired to `TransferQueue`, `PenStorageCore`, `PenSessionStore`,
/// `LibraryStore`, `PhoneStorageStore`, and `HttpTransport`.
/// Blocks every mutation in Demo mode and enforces destination identity guards on every step.
public final class BookTransferCoordinator: @unchecked Sendable {
    public static let maxLocalGmeBytes: Int64 = 2_000_000_000

    public let storage: PenStorageCore
    public let session: PenSessionStore
    public let library: LibraryStore
    public let phone: PhoneStorageStore
    public let transport: any HttpTransport
    public let queue: TransferQueue
    public let mountRegistry: ActivePenMountRegistry?
    private let onSyncBookInstalled: @Sendable () -> Void

    public init(
        storage: PenStorageCore,
        session: PenSessionStore,
        library: LibraryStore,
        phone: PhoneStorageStore,
        transport: any HttpTransport,
        queue: TransferQueue,
        mountRegistry: ActivePenMountRegistry? = nil,
        onSyncBookInstalled: @escaping @Sendable () -> Void = {}
    ) {
        self.storage = storage
        self.session = session
        self.library = library
        self.phone = phone
        self.transport = transport
        self.queue = queue
        self.mountRegistry = mountRegistry
        self.onSyncBookInstalled = onSyncBookInstalled
    }

    @discardableResult
    public func enqueueDownload(entry: CatalogEntry) throws -> Int64 {
        try requireNotDemo()
        let title = library.title(for: entry)
        return queue.enqueue(
            action: "Download",
            actionKind: .download,
            filename: entry.filename,
            title: title,
            stage: "Preparing",
            stageInfo: TransferStageInfo(code: .preparing),
            bookKey: entry.cacheKey,
            audioId: entry.id
        ) { [self] rawTask in
            try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let task = rawTask.checkingDestination {
                    try self.requireNotDemo()
                }
                guard self.phone.state.value.audioRetention == .keep else {
                    throw BookTransferError.transferOnlyRequiresConnectedPen
                }
                try self.fetchToCache(entry: entry, task: task)
                task.recordCompletionStage(TransferStageInfo(code: .savedOffline, detail: title))
                return "Saved offline: \(entry.title)"
            }
        }
    }

    /// One-tap `putOnPen`: reuses a verified phone copy if cached; otherwise in `.transferOnly`
    /// downloads a temporary copy and deletes it in `defer`, and in `.keep` saves a verified phone
    /// copy first and then installs it.
    @discardableResult
    public func enqueuePutOnPen(
        entry: CatalogEntry,
        expectedProfileId: String? = nil,
        approved: PenVolumeSnapshot? = nil,
        expectedConnectionEpoch: UInt64? = nil,
        requiredReserve: Int64? = nil,
        automatic: Bool = false
    ) throws -> Int64 {
        try requireNotDemo()
        let profileId = expectedProfileId ?? session.state.value.selectedProfileId
        let approvedPen = approved ?? session.state.value.viewedPen
        if expectedConnectionEpoch != nil {
            _ = try session.requireWritableDestination(
                expectedProfileId: profileId,
                approved: approvedPen,
                expectedConnectionEpoch: expectedConnectionEpoch
            )
        }
        let targetName = session.knownProfiles.first(where: { $0.id == profileId })?.name
        let lease = approvedPen.flatMap { mountRegistry?.acquireLease(for: $0.treeId) }
        return queue.enqueue(
            action: "Install",
            actionKind: .install,
            filename: entry.filename,
            title: library.title(for: entry),
            stage: "Preparing",
            stageInfo: TransferStageInfo(code: .preparing),
            bookKey: entry.cacheKey,
            target: targetName,
            audioId: entry.id,
            automatic: automatic
        ) { [self] rawTask in
            defer { lease?.release() }
            return try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let selected = try self.session.requireWritableDestination(
                    expectedProfileId: profileId,
                    approved: approvedPen,
                    expectedConnectionEpoch: expectedConnectionEpoch
                )
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(
                        expectedProfileId: profileId,
                        approved: approvedPen,
                        expectedConnectionEpoch: expectedConnectionEpoch
                    )
                }
                let retention = self.phone.state.value.audioRetention
                if self.phone.isCached(entry, demoMode: self.session.state.value.demoMode) {
                    return try self.installCached(entry: entry, selected: selected, requiredReserve: requiredReserve, retention: retention, task: task)
                } else if retention == .transferOnly {
                    return try self.downloadAndInstallTemporary(entry: entry, selected: selected, requiredReserve: requiredReserve, task: task)
                } else {
                    return try self.downloadKeepAndInstall(entry: entry, selected: selected, requiredReserve: requiredReserve, task: task)
                }
            }
        }
    }

    /// Replaces a confirmed catalog variant on the same connection. A verified phone backup
    /// remains available if the transfer stops after removing the old file.
    @discardableResult
    public func switchBookLanguage(
        oldFile: PenVolumeFile,
        newEntry: CatalogEntry,
        expectedProfileId: String,
        approved: PenVolumeSnapshot,
        expectedConnectionEpoch: UInt64
    ) throws -> Int64 {
        _ = try session.requireWritableDestination(
            expectedProfileId: expectedProfileId, approved: approved, expectedConnectionEpoch: expectedConnectionEpoch
        )
        try checkCatalogLanguageSwitch(oldFile: oldFile, newEntry: newEntry, approved: approved)
        let lease = mountRegistry?.acquireLease(for: approved.treeId)
        if mountRegistry != nil, lease == nil { throw BookTransferError.penDisconnected }
        let targetName = session.knownProfiles.first(where: { $0.id == expectedProfileId })?.name
        return queue.enqueue(
            action: "Switch audio language",
            actionKind: .switchLanguage,
            filename: newEntry.filename,
            title: library.title(for: newEntry),
            stage: "Preparing",
            stageInfo: TransferStageInfo(code: .preparing),
            bookKey: newEntry.cacheKey,
            target: targetName,
            audioId: newEntry.id
        ) { [self] rawTask in
            defer { lease?.release() }
            return try phone.operationGate.withGate {
                let selected = try session.requireWritableDestination(
                    expectedProfileId: expectedProfileId, approved: approved,
                    expectedConnectionEpoch: expectedConnectionEpoch
                )
                defer {
                    phone.backups.load()
                    phone.updateUsage()
                    rescanAfterWrite(selected: selected)
                }
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(
                        expectedProfileId: expectedProfileId, approved: approved,
                        expectedConnectionEpoch: expectedConnectionEpoch
                    )
                }
                if let mountRegistry, !mountRegistry.isTrackedAndHealthy(treeId: selected.treeId) {
                    throw BookTransferError.penDisconnected
                }
                try checkCatalogLanguageSwitch(oldFile: oldFile, newEntry: newEntry, approved: approved)
                try storage.checkLanguageSwitch(
                    snapshot: selected, oldFile: oldFile, entry: newEntry, cancel: task.cancellation
                )

                let retention = phone.state.value.audioRetention
                let cached = phone.isCached(newEntry, demoMode: false)
                let temporary = !cached && retention == .transferOnly
                let source = temporary
                    ? phone.temporary.appendingPathComponent("switch-\(UUID().uuidString).part")
                    : phone.cacheURL(for: newEntry)
                defer {
                    if temporary { try? FileManager.default.removeItem(at: source) }
                }
                if temporary {
                    _ = try transport.downloadAndVerifyGme(
                        entry: newEntry, destination: source, cancel: task.cancellation,
                        downloadProgress: { task.progressBytes(stage: "Downloading temporary copy", bytes: $0, total: newEntry.size) },
                        verifyProgress: { task.progressBytes(stage: "Checking download", bytes: $0, total: newEntry.size) }
                    )
                } else if !cached {
                    try fetchToCache(entry: newEntry, task: task)
                }

                try checkCatalogLanguageSwitch(oldFile: oldFile, newEntry: newEntry, approved: approved)
                var oldLanguageRemoved = false
                let cleaned: Bool
                do {
                    cleaned = try AudioTransfers.install(source, retention: retention) { source in
                        _ = try storage.installFile(
                            snapshot: selected, entry: newEntry, cachedFile: source, cancel: task.cancellation,
                            requiredReserve: BookActions.defaultSpaceMargin, adaptLanguageIn: languageAdaptationDirectory,
                            commitGate: session, replacement: .init(
                                file: oldFile, entry: newEntry, backupRoot: phone.backups.directory,
                                onRemoved: { oldLanguageRemoved = true }
                            )
                        ) { stage, bytes in
                            let total = Self.backupStages.contains(stage) ? oldFile.size : newEntry.size
                            task.progressBytes(stage: stage, bytes: bytes, total: total)
                        }
                    }
                } catch {
                    if oldLanguageRemoved {
                        task.recordCompletionStage(TransferStageInfo(code: .languageSwitchInterruptedAfterRemoval))
                    }
                    throw error
                }
                task.recordCompletionStage(TransferStageInfo(code: cleaned ? .switchedLanguage : .installedCleanupFailed))
                return cleaned ? "Audio language switched and verified; phone backup saved."
                    : "Installed and verified; phone cleanup failed."
            }
        }
    }

    private static let backupStages = [
        PenStorageStage.savingPhoneBackup, PenStorageStage.checkingPhoneBackup,
        PenStorageStage.recheckingPenFile, PenStorageStage.removingFromPen,
    ]

    private func checkCatalogLanguageSwitch(
        oldFile: PenVolumeFile, newEntry: CatalogEntry, approved: PenVolumeSnapshot
    ) throws {
        let other = CatalogLanguageVariants.otherLanguageOnPen(
            viewing: newEntry, cachedEntriesByLanguage: library.state.value.cachedEntriesByLanguage,
            penFiles: approved.files.map { $0.toSavedPenFile() }
        )
        guard oldFile.id == newEntry.id,
              BookActions.removable(filename: oldFile.name, id: oldFile.id),
              approved.files.contains(oldFile), other?.file == oldFile.toSavedPenFile()
        else { throw BookTransferError.planChangedReviewAgain }
    }

    /// Additive selection sync: rechecks destination identity, plan consistency, conflict absence,
    /// and free space, then installs missing books one by one. Completed books remain installed
    /// and recorded in the saved inventory if a later item is canceled or fails.
    @discardableResult
    public func enqueueApplySelection(
        plan: PenPlan,
        approved: PenVolumeSnapshot? = nil,
        expectedConnectionEpoch: UInt64? = nil
    ) throws -> Int64 {
        try requireNotDemo()
        let approvedPen = approved ?? session.state.value.viewedPen
        if expectedConnectionEpoch != nil {
            _ = try session.requireWritableDestination(
                expectedProfileId: plan.profileId,
                approved: approvedPen,
                expectedConnectionEpoch: expectedConnectionEpoch
            )
        }
        let targetName = session.knownProfiles.first(where: { $0.id == plan.profileId })?.name
        let lease = approvedPen.flatMap { mountRegistry?.acquireLease(for: $0.treeId) }
        return queue.enqueue(
            action: "Sync",
            actionKind: .sync,
            filename: "@selection",
            title: "Selected books",
            stage: "Preparing",
            stageInfo: TransferStageInfo(code: .preparing),
            target: targetName
        ) { [self] rawTask in
            defer { lease?.release() }
            return try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let selected = try self.session.requireWritableDestination(
                    expectedProfileId: plan.profileId,
                    approved: approvedPen,
                    expectedConnectionEpoch: expectedConnectionEpoch
                )
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(
                        expectedProfileId: plan.profileId,
                        approved: approvedPen,
                        expectedConnectionEpoch: expectedConnectionEpoch
                    )
                }
                let fresh = try self.storage.scanPen(treeId: selected.treeId, cancel: task.cancellation)
                guard let activeProfileId = self.session.state.value.selectedProfileId else {
                    throw PenSessionError.destinationChanged
                }
                try plan.requireDestination(
                    profileId: activeProfileId,
                    identityKey: fresh.identity.key,
                    fingerprint: fresh.fingerprint
                )
                try task.cancellation.checkCancelled()
                _ = try self.session.record(snapshot: fresh, select: false, expectedConnectionId: selected.connectionId)
                guard fresh.identity.hasSerial else {
                    throw PenSessionError.serialUnavailable
                }
                guard let profile = self.session.state.value.viewedProfile else {
                    throw PenSessionError.destinationChanged
                }
                let current = PenPlan.create(
                    profile: profile, targets: self.session.targets(for: profile),
                    cachedEntriesByLanguage: self.library.state.value.cachedEntriesByLanguage
                )
                guard current.items == plan.items else {
                    throw BookTransferError.planChangedReviewAgain
                }
                guard current.conflicts == 0 else {
                    throw BookTransferError.unresolvedConflicts
                }
                guard hasInstallSpace(free: fresh.free, size: current.bytes) else {
                    throw BookTransferError.insufficientPenSpace
                }

                defer { self.rescanAfterWrite(selected: selected) }
                var cleanupWarning = false
                let retention = self.phone.state.value.audioRetention
                let additions = current.additions
                for (index, entry) in additions.enumerated() {
                    try task.cancellation.checkCancelled()
                    let prefix = "\(index + 1)/\(additions.count) · "
                    let report: @Sendable (String, Int64) -> Void = { stage, bytes in
                        task.progressBytes(stage: "\(prefix)\(stage)", bytes: bytes, total: entry.size)
                    }
                    guard let snapshot = self.session.state.value.pen else {
                        throw BookTransferError.penDisconnected
                    }
                    guard snapshot.identity.key == fresh.identity.key,
                          snapshot.fingerprint == fresh.fingerprint
                    else {
                        throw PenSessionError.destinationChanged
                    }

                    let cached = self.phone.isCached(entry, demoMode: false)
                    if cached || retention == .keep {
                        if !cached {
                            try self.fetchToCache(entry: entry, task: task, report: report)
                        }
                        let cleaned = try AudioTransfers.install(self.phone.cacheURL(for: entry), retention: retention) { source in
                            _ = try self.storage.installFile(
                                snapshot: snapshot,
                                entry: entry,
                                cachedFile: source,
                                cachedEntriesByLanguage: self.library.state.value.cachedEntriesByLanguage,
                                cancel: task.cancellation,
                                adaptLanguageIn: self.languageAdaptationDirectory,
                                commitGate: self.session,
                                progress: report
                            )
                        }
                        if !cleaned { cleanupWarning = true }
                    } else {
                        try self.installTemporaryCopy(snapshot: snapshot, entry: entry, requiredReserve: nil, task: task, report: report)
                    }
                    self.onSyncBookInstalled()
                    self.rescanAfterWrite(selected: selected)
                }
                if cleanupWarning {
                    task.recordCompletionStage(TransferStageInfo(code: .syncCompletedCleanupNeeded, count: additions.count))
                    return "Books added and verified; phone cleanup needed."
                }
                task.recordCompletionStage(TransferStageInfo(code: .syncCompleted, count: additions.count))
                return "\(additions.count) files added and read-back verified."
            }
        }
    }

    @discardableResult
    public func enqueueRemove(
        file: PenVolumeFile,
        expectedProfileId: String? = nil,
        approved: PenVolumeSnapshot? = nil,
        expectedConnectionEpoch: UInt64? = nil
    ) throws -> Int64 {
        try requireNotDemo()
        let profileId = expectedProfileId ?? session.state.value.selectedProfileId
        let approvedPen = approved ?? session.state.value.viewedPen
        if expectedConnectionEpoch != nil {
            _ = try session.requireWritableDestination(
                expectedProfileId: profileId,
                approved: approvedPen,
                expectedConnectionEpoch: expectedConnectionEpoch
            )
        }
        let targetName = session.knownProfiles.first(where: { $0.id == profileId })?.name
        let title = library.book(filename: file.name, id: file.id)?.title ?? file.name
        let lease = approvedPen.flatMap { mountRegistry?.acquireLease(for: $0.treeId) }
        return queue.enqueue(
            action: "Remove",
            actionKind: .remove,
            filename: file.name,
            title: title,
            stage: "Preparing",
            stageInfo: TransferStageInfo(code: .preparing),
            target: targetName,
            audioId: file.id
        ) { [self] rawTask in
            defer { lease?.release() }
            return try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let selected = try self.session.requireWritableDestination(
                    expectedProfileId: profileId,
                    approved: approvedPen,
                    expectedConnectionEpoch: expectedConnectionEpoch
                )
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(
                        expectedProfileId: profileId,
                        approved: approvedPen,
                        expectedConnectionEpoch: expectedConnectionEpoch
                    )
                }
                defer {
                    self.phone.backups.load()
                    self.rescanAfterWrite(selected: selected)
                }
                let isOfficialCatalogFile = self.library.catalogEntry(filename: file.name, id: file.id) != nil
                let hasPriorCustomBackup = self.phone.backups.all.contains { existing in
                    existing.isCustomImport &&
                        existing.audioId == file.id &&
                        existing.filename.caseInsensitiveEqual(file.name)
                }
                let removalSourceKind: BackupSourceKind?
                if hasPriorCustomBackup {
                    removalSourceKind = .customImport
                } else if isOfficialCatalogFile {
                    removalSourceKind = .penRemoval
                } else if !self.library.catalog.isEmpty,
                          let audioId = file.id,
                          (0...999).contains(audioId),
                          file.problem == nil {
                    removalSourceKind = .customImport
                } else {
                    // Defer to PenStorageCore's backupRoot check for prior customImport sha256/identity match.
                    removalSourceKind = nil
                }
                _ = try self.storage.removeFileWithVerifiedBackup(
                    snapshot: selected,
                    selected: file,
                    backupRoot: self.phone.backups.directory,
                    sourceKind: removalSourceKind,
                    cancel: task.cancellation,
                    commitGate: self.session
                ) { stage, bytes in
                    task.progressBytes(stage: stage, bytes: bytes, total: file.size)
                }
                task.recordCompletionStage(TransferStageInfo(code: .removedWithBackup))
                return "Removed from pen; verified backup saved on this phone."
            }
        }
    }

    @discardableResult
    public func enqueueRestore(
        backup: RemovalBackup,
        expectedProfileId: String? = nil,
        approved: PenVolumeSnapshot? = nil,
        expectedConnectionEpoch: UInt64? = nil
    ) throws -> Int64 {
        try requireNotDemo()
        let profileId = expectedProfileId ?? session.state.value.selectedProfileId
        let approvedPen = approved ?? session.state.value.viewedPen
        if expectedConnectionEpoch != nil {
            _ = try session.requireWritableDestination(
                expectedProfileId: profileId,
                approved: approvedPen,
                expectedConnectionEpoch: expectedConnectionEpoch
            )
        }
        let targetName = session.knownProfiles.first(where: { $0.id == profileId })?.name
        let title = library.book(filename: backup.filename, id: backup.audioId)?.title ?? backup.filename
        let lease = approvedPen.flatMap { mountRegistry?.acquireLease(for: $0.treeId) }
        return queue.enqueue(
            action: "Restore",
            actionKind: .restore,
            filename: backup.filename,
            title: title,
            stage: "Preparing",
            stageInfo: TransferStageInfo(code: .preparing),
            target: targetName,
            audioId: backup.audioId
        ) { [self] rawTask in
            defer { lease?.release() }
            return try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let selected = try self.session.requireWritableDestination(
                    expectedProfileId: profileId,
                    approved: approvedPen,
                    expectedConnectionEpoch: expectedConnectionEpoch
                )
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(
                        expectedProfileId: profileId,
                        approved: approvedPen,
                        expectedConnectionEpoch: expectedConnectionEpoch
                    )
                }
                defer { self.rescanAfterWrite(selected: selected) }

                let catalogs = self.library.state.value
                let resolvedEntry: CatalogEntry?
                if backup.isCustomImport {
                    resolvedEntry = nil
                } else {
                    let matchingEntries = catalogs.cachedCatalog.filter {
                        $0.legacyFilename != nil &&
                            $0.occupiesDestination(name: backup.filename) &&
                            (backup.audioId == nil || $0.id == backup.audioId)
                    }
                    let distinctKeyCount = Set(matchingEntries.map { "\($0.filename.rootLowercased())|\($0.legacyFilename?.rootLowercased() ?? "")|\($0.id)" }).count
                    resolvedEntry = distinctKeyCount == 1 ? matchingEntries.first : nil
                }

                _ = try self.storage.restoreFromBackup(
                    snapshot: selected,
                    backup: backup,
                    entry: resolvedEntry,
                    cachedEntriesByLanguage: catalogs.cachedEntriesByLanguage,
                    cancel: task.cancellation,
                    adaptLanguageIn: self.languageAdaptationDirectory,
                    commitGate: self.session
                ) { stage, bytes in
                    task.progressBytes(stage: stage, bytes: bytes, total: backup.size)
                }
                task.recordCompletionStage(TransferStageInfo(code: .restoredVerified))
                return "Restored and read-back verified; phone backup retained."
            }
        }
    }

    /// Installs a user-imported local `.gme` file after re-verifying filename safety, header,
    /// trailing checksum, SHA-256 against the inspected hash, product ID bounds (`0...999`),
    /// and non-overwrite on the connected pen.
    /// When `deleteSourceOnFinish` is `true`, the admitted queue item takes exclusive ownership
    /// of `sourceURL` and deletes it on completion, failure, or cancellation.
    @discardableResult
    public func enqueueInstallLocal(
        sourceURL: URL,
        filename: String,
        expectedSha256: String,
        expectedProfileId: String? = nil,
        approved: PenVolumeSnapshot? = nil,
        expectedConnectionEpoch: UInt64? = nil,
        deleteSourceOnFinish: Bool = false
    ) throws -> Int64 {
        try requireNotDemo()
        let profileId = expectedProfileId ?? session.state.value.selectedProfileId
        let approvedPen = approved ?? session.state.value.viewedPen
        if expectedConnectionEpoch != nil {
            _ = try session.requireWritableDestination(
                expectedProfileId: profileId,
                approved: approvedPen,
                expectedConnectionEpoch: expectedConnectionEpoch
            )
        }
        let targetName = session.knownProfiles.first(where: { $0.id == profileId })?.name
        let lease = approvedPen.flatMap { mountRegistry?.acquireLease(for: $0.treeId) }
        let ownedSourceCleanup: StagedFileCleanup? = deleteSourceOnFinish ? StagedFileCleanup(url: sourceURL) : nil
        return queue.enqueue(
            action: "Install local",
            actionKind: .installLocal,
            filename: "@local",
            title: filename,
            stage: "Preparing",
            stageInfo: TransferStageInfo(code: .preparing),
            target: targetName
        ) { [self] rawTask in
            defer {
                ownedSourceCleanup?.cleanup()
                lease?.release()
            }
            return try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let selected = try self.session.requireWritableDestination(
                    expectedProfileId: profileId,
                    approved: approvedPen,
                    expectedConnectionEpoch: expectedConnectionEpoch
                )
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(
                        expectedProfileId: profileId,
                        approved: approvedPen,
                        expectedConnectionEpoch: expectedConnectionEpoch
                    )
                }

                let forbiddenChars = CharacterSet(charactersIn: ":*?\"<>|")
                guard Catalog.safeFilename(filename),
                      filename.unicodeScalars.allSatisfy({ !forbiddenChars.contains($0) && $0.value != 127 })
                else {
                    throw BookTransferError.invalidLocalGmeFile
                }
                try task.cancellation.checkCancelled()
                task.nameFile(filename: filename)

                try FileManager.default.createDirectory(at: self.phone.temporary, withIntermediateDirectories: true)
                let stagedURL = self.phone.temporary.appendingPathComponent("local-\(UUID().uuidString).part", isDirectory: false)
                try AudioTransfers.temporary(stagedURL) { staged in
                    task.progress(stage: "Checking local file", percent: nil, stageInfo: TransferStageInfo(code: .checkingLocalFile))
                    let created = FileManager.default.createFile(atPath: staged.path, contents: nil)
                    guard created else { throw BookTransferError.invalidLocalGmeFile }
                    let readHandle = try FileHandle(forReadingFrom: sourceURL)
                    let writeHandle = try FileHandle(forWritingTo: staged)
                    let source: GmeResult
                    do {
                        defer {
                            try? readHandle.close()
                            try? writeHandle.close()
                        }
                        var copiedBytes: Int64 = 0
                        source = try GmeFormat.inspectStream(
                            readChunk: {
                                try task.cancellation.checkCancelled()
                                let chunk = try readHandle.read(upToCount: 64 * 1024)
                                try task.cancellation.checkCancelled()
                                return chunk
                            },
                            copyTo: { chunk in
                                copiedBytes += Int64(chunk.count)
                                guard copiedBytes <= Self.maxLocalGmeBytes else {
                                    throw BookTransferError.localGmeTooLarge
                                }
                                try writeHandle.write(contentsOf: chunk)
                            },
                            isCancelled: { task.cancellation.isCancelled }
                        )
                    } catch GmeError.cancelled {
                        try task.cancellation.checkCancelled()
                        throw TransferCancelledError()
                    }
                    guard source.size <= Self.maxLocalGmeBytes else {
                        throw BookTransferError.localGmeTooLarge
                    }
                    guard source.sha256 == expectedSha256 else {
                        throw BookTransferError.localGmeHashChanged
                    }
                    task.nameFile(filename: filename, audioId: source.id)
                    defer { self.rescanAfterWrite(selected: selected) }
                    _ = try self.storage.installLocal(
                        snapshot: selected,
                        filename: filename,
                        stagedFile: staged,
                        source: source,
                        cancel: task.cancellation,
                        adaptLanguageIn: self.languageAdaptationDirectory,
                        commitGate: self.session
                    ) { stage, bytes in
                        task.progressBytes(stage: stage, bytes: bytes, total: source.size)
                    }
                }
                task.recordCompletionStage(TransferStageInfo(code: .installedVerified, detail: filename))
                return "Installed and read-back verified: \(filename)"
            }
        }
    }

    // MARK: - Internal transfer helpers

    private func requireNotDemo() throws {
        if session.state.value.demoMode {
            throw PenSessionError.demoReadOnly
        }
    }

    private func fetchToCache(
        entry: CatalogEntry,
        task: TransferTask,
        report: (@Sendable (String, Int64) -> Void)? = nil
    ) throws {
        try requireNotDemo()
        let reporter = report ?? { stage, bytes in
            task.progressBytes(stage: stage, bytes: bytes, total: entry.size)
        }
        _ = try transport.downloadAndVerifyGme(
            entry: entry,
            destination: phone.cacheURL(for: entry),
            cancel: task.cancellation,
            downloadProgress: { bytes in reporter("Downloading", bytes) },
            verifyProgress: { bytes in reporter("Checking download", bytes) },
            publishGate: { publish in
                try self.session.withNonDemoGuard(publish)
            }
        )
    }

    private func installCached(
        entry: CatalogEntry,
        selected: PenVolumeSnapshot,
        requiredReserve: Int64?,
        retention: AudioRetention,
        task: TransferTask
    ) throws -> String {
        let cleaned: Bool
        do {
            defer { rescanAfterWrite(selected: selected) }
            cleaned = try AudioTransfers.install(phone.cacheURL(for: entry), retention: retention) { source in
                _ = try storage.installFile(
                    snapshot: selected,
                    entry: entry,
                    cachedFile: source,
                    cachedEntriesByLanguage: library.state.value.cachedEntriesByLanguage,
                    cancel: task.cancellation,
                    requiredReserve: requiredReserve,
                    adaptLanguageIn: languageAdaptationDirectory,
                    commitGate: session
                ) { stage, bytes in
                    task.progressBytes(stage: stage, bytes: bytes, total: entry.size)
                }
            }
        }
        if !cleaned {
            task.recordCompletionStage(TransferStageInfo(code: .installedCleanupFailed))
            return "Installed and verified; phone cleanup failed."
        }
        if retention == .transferOnly {
            task.recordCompletionStage(TransferStageInfo(code: .installedDownloadDeleted))
            return "Installed and verified; phone download deleted."
        }
        let title = library.title(for: entry)
        task.recordCompletionStage(TransferStageInfo(code: .installedVerified, detail: title))
        return "Installed and read-back verified: \(entry.title)"
    }

    private func downloadAndInstallTemporary(
        entry: CatalogEntry,
        selected: PenVolumeSnapshot,
        requiredReserve: Int64?,
        task: TransferTask
    ) throws -> String {
        try checkDownloadDestination(entry: entry, selected: selected, requiredReserve: requiredReserve, cancel: task.cancellation)
        defer { rescanAfterWrite(selected: selected) }
        try installTemporaryCopy(
            snapshot: selected,
            entry: entry,
            requiredReserve: requiredReserve,
            task: task
        ) { stage, bytes in
            task.progressBytes(stage: stage, bytes: bytes, total: entry.size)
        }
        let title = library.title(for: entry)
        task.recordCompletionStage(TransferStageInfo(code: .installedTemporaryDeleted, detail: title))
        return "Installed and verified; temporary phone copy deleted."
    }

    private func downloadKeepAndInstall(
        entry: CatalogEntry,
        selected: PenVolumeSnapshot,
        requiredReserve: Int64?,
        task: TransferTask
    ) throws -> String {
        try checkDownloadDestination(entry: entry, selected: selected, requiredReserve: requiredReserve, cancel: task.cancellation)
        if !phone.isCached(entry, demoMode: false) {
            try fetchToCache(entry: entry, task: task)
        }
        return try installCached(
            entry: entry,
            selected: selected,
            requiredReserve: requiredReserve,
            retention: .keep,
            task: task
        )
    }

    private func checkDownloadDestination(
        entry: CatalogEntry,
        selected: PenVolumeSnapshot,
        requiredReserve: Int64?,
        cancel: any CancellationCheck
    ) throws {
        try cancel.checkCancelled()
        let fresh = try storage.scanPen(treeId: selected.treeId, details: false, cancel: cancel)
        guard fresh.identity.key == selected.identity.key,
              fresh.fingerprint == selected.fingerprint
        else {
            throw PenSessionError.destinationChanged
        }
        let collides = fresh.files.contains { file in
            if requiredReserve == nil {
                return entry.conflictsWithFile(name: file.name, audioId: file.id)
            } else {
                return entry.occupiesDestination(name: file.name)
            }
        }
        guard !collides else {
            throw BookTransferError.filenameAlreadyOnPen
        }
        if CatalogLanguageVariants.hasCollision(
            filename: entry.filename, audioId: entry.id,
            cachedEntriesByLanguage: library.state.value.cachedEntriesByLanguage, penFiles: fresh.files.map { $0.toSavedPenFile() }
        ) {
            throw PenStorageError.audioLanguageCollision
        }
        guard hasInstallSpace(free: fresh.free, size: entry.size, requiredReserve: requiredReserve) else {
            throw BookTransferError.insufficientPenSpace
        }
    }

    private func installTemporaryCopy(
        snapshot: PenVolumeSnapshot,
        entry: CatalogEntry,
        requiredReserve: Int64?,
        task: TransferTask,
        report: @escaping @Sendable (String, Int64) -> Void
    ) throws {
        try task.cancellation.checkCancelled()
        try FileManager.default.createDirectory(at: phone.temporary, withIntermediateDirectories: true)
        let temporaryFile = phone.temporary.appendingPathComponent(entry.cacheKey + ".part", isDirectory: false)
        try AudioTransfers.temporary(temporaryFile) { source in
            try transport.downloadToFile(
                url: entry.url,
                destination: source,
                expectedSize: entry.size,
                maxBytes: entry.size,
                allowUrl: Catalog.allowedGmeUrl,
                cancel: task.cancellation,
                progress: { bytes in report("Downloading temporary copy", bytes) }
            )
            _ = try storage.installFile(
                snapshot: snapshot,
                entry: entry,
                cachedFile: source,
                cachedEntriesByLanguage: library.state.value.cachedEntriesByLanguage,
                cancel: task.cancellation,
                requiredReserve: requiredReserve,
                adaptLanguageIn: languageAdaptationDirectory,
                commitGate: session,
                progress: report
            )
        }
    }

    private var languageAdaptationDirectory: URL? {
        phone.state.value.adaptForeignLanguageAudio ? phone.temporary : nil
    }

    private func rescanAfterWrite(selected: PenVolumeSnapshot) {
        guard !session.state.value.demoMode else { return }
        guard session.state.value.connectionId == selected.connectionId else { return }
        guard let snapshot = try? storage.scanPen(treeId: selected.treeId) else { return }
        if snapshot.identity.key == selected.identity.key && snapshot.fingerprint == selected.fingerprint {
            _ = try? session.record(snapshot: snapshot, expectedConnectionId: selected.connectionId)
        }
    }
}
