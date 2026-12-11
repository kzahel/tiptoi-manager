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
    public let bookKey: String?
    public let filename: String
    public let title: String
    public let target: String?
    public let state: TransferState
    public let stage: String
    public let percent: Int?
    public let error: String?
    public let audioId: Int?
    public let automatic: Bool

    public init(
        id: Int64,
        action: String,
        bookKey: String? = nil,
        filename: String,
        title: String,
        target: String? = nil,
        state: TransferState,
        stage: String,
        percent: Int? = nil,
        error: String? = nil,
        audioId: Int? = nil,
        automatic: Bool = false
    ) {
        self.id = id
        self.action = action
        self.bookKey = bookKey
        self.filename = filename
        self.title = title
        self.target = target
        self.state = state
        self.stage = stage
        self.percent = percent
        self.error = error
        self.audioId = audioId
        self.automatic = automatic
    }

    public func updating(
        filename: String? = nil,
        title: String? = nil,
        state: TransferState? = nil,
        stage: String? = nil,
        percent: Int?? = nil,
        error: String?? = nil,
        audioId: Int?? = nil
    ) -> TransferItem {
        TransferItem(
            id: id,
            action: action,
            bookKey: bookKey,
            filename: filename ?? self.filename,
            title: title ?? self.title,
            target: target,
            state: state ?? self.state,
            stage: stage ?? self.stage,
            percent: percent ?? self.percent,
            error: error ?? self.error,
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

    public func progress(stage: String, percent: Int? = nil) {
        let clamped = percent.map { min(100, max(0, $0)) }
        update { $0.updating(stage: stage, percent: .some(clamped)) }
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
        case failed(String)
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
        filename: String,
        title: String,
        stage: String = "",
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
                bookKey: bookKey,
                filename: filename,
                title: title,
                target: target,
                state: .queued,
                stage: stage,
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
                let terminal = queued.item.updating(state: .canceled, percent: .some(nil))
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
                let terminal = work.item.updating(state: .canceled, percent: .some(nil))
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
                let terminal = work.item.updating(state: .canceled, percent: .some(nil))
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
                    finalized = current.item.updating(state: .completed, stage: finalStage, percent: .some(nil))
                case .canceled:
                    finalized = current.item.updating(state: .canceled, percent: .some(nil))
                case .failed(let message):
                    finalized = current.item.updating(state: .failed, percent: .some(nil), error: .some(message))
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
            return .failed(error.localizedDescription)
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
    public let storage: PenStorageCore
    public let session: PenSessionStore
    public let library: LibraryStore
    public let phone: PhoneStorageStore
    public let transport: any HttpTransport
    public let queue: TransferQueue
    private let onSyncBookInstalled: @Sendable () -> Void

    public init(
        storage: PenStorageCore,
        session: PenSessionStore,
        library: LibraryStore,
        phone: PhoneStorageStore,
        transport: any HttpTransport,
        queue: TransferQueue,
        onSyncBookInstalled: @escaping @Sendable () -> Void = {}
    ) {
        self.storage = storage
        self.session = session
        self.library = library
        self.phone = phone
        self.transport = transport
        self.queue = queue
        self.onSyncBookInstalled = onSyncBookInstalled
    }

    @discardableResult
    public func enqueueDownload(entry: CatalogEntry) throws -> Int64 {
        try requireNotDemo()
        return queue.enqueue(
            action: "Download",
            filename: entry.filename,
            title: library.title(for: entry),
            stage: "Preparing",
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
        requiredReserve: Int64? = nil,
        automatic: Bool = false
    ) throws -> Int64 {
        try requireNotDemo()
        let profileId = expectedProfileId ?? session.state.value.selectedProfileId
        let approvedPen = approved ?? session.state.value.viewedPen
        let targetName = session.knownProfiles.first(where: { $0.id == profileId })?.name
        return queue.enqueue(
            action: "Install",
            filename: entry.filename,
            title: library.title(for: entry),
            stage: "Preparing",
            bookKey: entry.cacheKey,
            target: targetName,
            audioId: entry.id,
            automatic: automatic
        ) { [self] rawTask in
            try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let selected = try self.session.requireWritableDestination(expectedProfileId: profileId, approved: approvedPen)
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(expectedProfileId: profileId, approved: approvedPen)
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

    /// Additive selection sync: rechecks destination identity, plan consistency, conflict absence,
    /// and free space, then installs missing books one by one. Completed books remain installed
    /// and recorded in the saved inventory if a later item is canceled or fails.
    @discardableResult
    public func enqueueApplySelection(
        plan: PenPlan,
        approved: PenVolumeSnapshot? = nil
    ) throws -> Int64 {
        try requireNotDemo()
        let approvedPen = approved ?? session.state.value.viewedPen
        let targetName = session.knownProfiles.first(where: { $0.id == plan.profileId })?.name
        return queue.enqueue(
            action: "Sync",
            filename: "@selection",
            title: "Selected books",
            stage: "Preparing",
            target: targetName
        ) { [self] rawTask in
            try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let selected = try self.session.requireWritableDestination(expectedProfileId: plan.profileId, approved: approvedPen)
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(expectedProfileId: plan.profileId, approved: approvedPen)
                }
                defer { self.rescanAfterWrite(selected: selected) }

                let fresh = try self.storage.scanPen(treeId: selected.treeId)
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
                let current = PenPlan.create(profile: profile, targets: self.session.targets(for: profile))
                guard current.items == plan.items else {
                    throw BookTransferError.planChangedReviewAgain
                }
                guard current.conflicts == 0 else {
                    throw BookTransferError.unresolvedConflicts
                }
                guard hasInstallSpace(free: fresh.free, size: current.bytes) else {
                    throw BookTransferError.insufficientPenSpace
                }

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
                                cancel: task.cancellation,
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
                    return "Books added and verified; phone cleanup needed."
                }
                return "\(additions.count) files added and read-back verified."
            }
        }
    }

    @discardableResult
    public func enqueueRemove(
        file: PenVolumeFile,
        expectedProfileId: String? = nil,
        approved: PenVolumeSnapshot? = nil
    ) throws -> Int64 {
        try requireNotDemo()
        let profileId = expectedProfileId ?? session.state.value.selectedProfileId
        let approvedPen = approved ?? session.state.value.viewedPen
        let targetName = session.knownProfiles.first(where: { $0.id == profileId })?.name
        let title = library.book(filename: file.name, id: file.id)?.title ?? file.name
        return queue.enqueue(
            action: "Remove",
            filename: file.name,
            title: title,
            stage: "Preparing",
            target: targetName,
            audioId: file.id
        ) { [self] rawTask in
            try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let selected = try self.session.requireWritableDestination(expectedProfileId: profileId, approved: approvedPen)
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(expectedProfileId: profileId, approved: approvedPen)
                }
                defer {
                    self.phone.backups.load()
                    self.rescanAfterWrite(selected: selected)
                }
                _ = try self.storage.removeFileWithVerifiedBackup(
                    snapshot: selected,
                    selected: file,
                    backupRoot: self.phone.backups.directory,
                    cancel: task.cancellation
                ) { stage, bytes in
                    task.progressBytes(stage: stage, bytes: bytes, total: file.size)
                }
                return "Removed from pen; verified backup saved on this phone."
            }
        }
    }

    @discardableResult
    public func enqueueRestore(
        backup: RemovalBackup,
        expectedProfileId: String? = nil,
        approved: PenVolumeSnapshot? = nil
    ) throws -> Int64 {
        try requireNotDemo()
        let profileId = expectedProfileId ?? session.state.value.selectedProfileId
        let approvedPen = approved ?? session.state.value.viewedPen
        let targetName = session.knownProfiles.first(where: { $0.id == profileId })?.name
        let title = library.book(filename: backup.filename, id: backup.audioId)?.title ?? backup.filename
        return queue.enqueue(
            action: "Restore",
            filename: backup.filename,
            title: title,
            stage: "Preparing",
            target: targetName,
            audioId: backup.audioId
        ) { [self] rawTask in
            try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let selected = try self.session.requireWritableDestination(expectedProfileId: profileId, approved: approvedPen)
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(expectedProfileId: profileId, approved: approvedPen)
                }
                defer { self.rescanAfterWrite(selected: selected) }

                let matchingEntries = self.library.catalog.filter {
                    $0.legacyFilename != nil &&
                        $0.occupiesDestination(name: backup.filename) &&
                        (backup.audioId == nil || $0.id == backup.audioId)
                }
                let distinctKeyCount = Set(matchingEntries.map { "\($0.filename.rootLowercased())|\($0.legacyFilename?.rootLowercased() ?? "")|\($0.id)" }).count
                let resolvedEntry = distinctKeyCount == 1 ? matchingEntries.first : nil

                _ = try self.storage.restoreFromBackup(
                    snapshot: selected,
                    backup: backup,
                    entry: resolvedEntry,
                    cancel: task.cancellation
                ) { stage, bytes in
                    task.progressBytes(stage: stage, bytes: bytes, total: backup.size)
                }
                return "Restored and read-back verified; phone backup retained."
            }
        }
    }

    /// Installs a user-imported local `.gme` file after re-verifying filename safety, header,
    /// trailing checksum, SHA-256 against the inspected hash, product ID bounds (`0...999`),
    /// and non-overwrite on the connected pen.
    @discardableResult
    public func enqueueInstallLocal(
        sourceURL: URL,
        filename: String,
        expectedSha256: String,
        expectedProfileId: String? = nil,
        approved: PenVolumeSnapshot? = nil
    ) throws -> Int64 {
        try requireNotDemo()
        let profileId = expectedProfileId ?? session.state.value.selectedProfileId
        let approvedPen = approved ?? session.state.value.viewedPen
        let targetName = session.knownProfiles.first(where: { $0.id == profileId })?.name
        return queue.enqueue(
            action: "Install local",
            filename: "@local",
            title: filename,
            stage: "Preparing",
            target: targetName
        ) { [self] rawTask in
            try self.phone.operationGate.withGate {
                defer { self.phone.updateUsage() }
                try self.requireNotDemo()
                let selected = try self.session.requireWritableDestination(expectedProfileId: profileId, approved: approvedPen)
                let task = rawTask.checkingDestination {
                    _ = try self.session.requireWritableDestination(expectedProfileId: profileId, approved: approvedPen)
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
                    task.progress(stage: "Checking local file", percent: nil)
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
                                guard copiedBytes <= 2_000_000_000 else {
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
                    guard source.size <= 2_000_000_000 else {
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
                        cancel: task.cancellation
                    ) { stage, bytes in
                        task.progressBytes(stage: stage, bytes: bytes, total: source.size)
                    }
                }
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
                    cancel: task.cancellation,
                    requiredReserve: requiredReserve
                ) { stage, bytes in
                    task.progressBytes(stage: stage, bytes: bytes, total: entry.size)
                }
            }
        }
        if !cleaned {
            return "Installed and verified; phone cleanup failed."
        }
        if retention == .transferOnly {
            return "Installed and verified; phone download deleted."
        }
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
        let fresh = try storage.scanPen(treeId: selected.treeId, details: false)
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
                allowUrl: Catalog.allowedUrl,
                cancel: task.cancellation,
                progress: { bytes in report("Downloading temporary copy", bytes) }
            )
            _ = try storage.installFile(
                snapshot: snapshot,
                entry: entry,
                cachedFile: source,
                cancel: task.cancellation,
                requiredReserve: requiredReserve,
                progress: report
            )
        }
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
