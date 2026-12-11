import Foundation

/// Opaque handle representing an active platform background execution assertion
/// (bridged to `UIBackgroundTaskIdentifier` in the iOS app layer).
public struct BackgroundTaskHandle: Equatable, Hashable, Sendable {
    public static let invalid = BackgroundTaskHandle(rawValue: 0)

    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public var isValid: Bool {
        rawValue != 0
    }
}

/// Platform execution hooks so the iOS UI layer can plug in `UIApplication.shared.isIdleTimerDisabled`
/// and `UIApplication.shared.beginBackgroundTask(withName:expirationHandler:)` while `PenLibraryCore`
/// stays pure Foundation and unit-testable on macOS.
public protocol TransferExecutionHooks: Sendable {
    func setKeepAwake(_ enabled: Bool)
    func beginBackgroundExecution(
        name: String,
        expirationHandler: @escaping @Sendable () -> Void
    ) -> BackgroundTaskHandle
    func endBackgroundExecution(_ handle: BackgroundTaskHandle)
}

/// Default no-op execution hooks for macOS and headless test environments.
public struct NoopTransferExecutionHooks: TransferExecutionHooks, Sendable {
    public init() {}

    public func setKeepAwake(_ enabled: Bool) {}

    public func beginBackgroundExecution(
        name: String,
        expirationHandler: @escaping @Sendable () -> Void
    ) -> BackgroundTaskHandle {
        .invalid
    }

    public func endBackgroundExecution(_ handle: BackgroundTaskHandle) {}
}

/// Coordinates keep-awake and background task begin/end/expiry transitions for an active transfer queue.
/// Guarantees every valid `BackgroundTaskHandle` is ended at most once without deadlocking if the OS
/// invokes `expirationHandler` synchronously or concurrently, and binds every transition and expiration
/// callback to a monotonic `lifecycleGeneration` so stale transitions or late expirations from an
/// earlier busy epoch can never clobber newer queued/active work.
public final class TransferLifecycleCoordinator: @unchecked Sendable {
    private struct State {
        var active = false
        var activeGeneration: UInt64? = nil
        var highestSeenGeneration: UInt64 = 0
        var fallbackGeneration: UInt64 = 0
        var handle: BackgroundTaskHandle = .invalid
        var expiredBeforeHandleStored = false
    }

    private enum PendingAction {
        case updateActive(running: Bool, generation: UInt64)
        case endExpiredHandle(BackgroundTaskHandle)
    }

    private let hooks: any TransferExecutionHooks
    private let taskName: String
    private let onGenerationExpiration: @Sendable (UInt64) -> Void
    private let state = LockedBox(State())
    private let transitionCondition = NSCondition()
    private var pendingActions: [PendingAction] = []
    private var drainingThread: ObjectIdentifier? = nil

    public convenience init(
        hooks: any TransferExecutionHooks,
        taskName: String = "io.github.kzahel.tiptoimanager.transfer",
        onExpiration: @escaping @Sendable () -> Void = {}
    ) {
        self.init(
            hooks: hooks,
            taskName: taskName,
            onGenerationExpiration: { _ in onExpiration() }
        )
    }

    public init(
        hooks: any TransferExecutionHooks,
        taskName: String = "io.github.kzahel.tiptoimanager.transfer",
        onGenerationExpiration: @escaping @Sendable (UInt64) -> Void
    ) {
        self.hooks = hooks
        self.taskName = taskName
        self.onGenerationExpiration = onGenerationExpiration
    }

    /// Updates keep-awake and background execution state when the transfer queue transitions
    /// between idle and busy (using an internal monotonic generation).
    public func updateActive(_ running: Bool) {
        let generation: UInt64 = state.withLock { s in
            if running {
                if s.active, let current = s.activeGeneration {
                    return current
                }
                s.fallbackGeneration = max(s.fallbackGeneration, s.highestSeenGeneration) &+ 1
                return s.fallbackGeneration
            } else {
                return s.activeGeneration ?? s.fallbackGeneration
            }
        }
        updateActive(running, generation: generation)
    }

    /// Generation-bound update of keep-awake and background execution state.
    /// Stale transitions for an older generation are ignored so an earlier idle transition can
    /// never disable keep-awake or end the background task of newer queued/active work.
    public func updateActive(_ running: Bool, generation: UInt64) {
        enqueueAndDrain(.updateActive(running: running, generation: generation))
    }

    private func applyUpdateActive(_ running: Bool, generation: UInt64) {
        if running {
            let beginInfo: (shouldBegin: Bool, staleHandleToEnd: BackgroundTaskHandle) = state.withLock { s in
                guard generation >= s.highestSeenGeneration else {
                    return (false, .invalid)
                }
                if s.active && s.activeGeneration == generation {
                    return (false, .invalid)
                }
                let previousHandle = s.handle
                s.highestSeenGeneration = generation
                s.active = true
                s.activeGeneration = generation
                s.handle = .invalid
                s.expiredBeforeHandleStored = false
                return (true, previousHandle)
            }
            guard beginInfo.shouldBegin else { return }

            if beginInfo.staleHandleToEnd.isValid {
                hooks.endBackgroundExecution(beginInfo.staleHandleToEnd)
            }

            hooks.setKeepAwake(true)
            let handle = hooks.beginBackgroundExecution(name: taskName) { [weak self] in
                self?.handleExpiration(for: generation)
            }

            let shouldEndImmediately = state.withLock { s -> Bool in
                guard s.active, s.activeGeneration == generation else {
                    // Queue already went idle or moved to a newer generation before beginBackgroundExecution returned.
                    return handle.isValid
                }
                if s.expiredBeforeHandleStored {
                    s.handle = .invalid
                    return handle.isValid
                }
                s.handle = handle
                return false
            }
            if shouldEndImmediately {
                hooks.endBackgroundExecution(handle)
            }
        } else {
            let toEnd: (hadActive: Bool, handle: BackgroundTaskHandle) = state.withLock { s in
                guard s.active, s.activeGeneration == generation else {
                    return (false, .invalid)
                }
                s.active = false
                s.activeGeneration = nil
                let existing = s.handle
                s.handle = .invalid
                s.expiredBeforeHandleStored = false
                return (true, existing)
            }
            guard toEnd.hadActive else { return }
            hooks.setKeepAwake(false)
            if toEnd.handle.isValid {
                hooks.endBackgroundExecution(toEnd.handle)
            }
        }
    }

    private func handleExpiration(for generation: UInt64) {
        let result: (matched: Bool, handle: BackgroundTaskHandle) = state.withLock { s in
            guard s.active, s.activeGeneration == generation else {
                return (false, .invalid)
            }
            let existing = s.handle
            s.handle = .invalid
            if !existing.isValid {
                s.expiredBeforeHandleStored = true
            }
            return (true, existing)
        }
        guard result.matched else { return }
        onGenerationExpiration(generation)
        if result.handle.isValid {
            enqueueAndDrain(.endExpiredHandle(result.handle))
        }
    }

    /// Serializes all platform hook transitions and expiration `endBackgroundExecution` calls
    /// in FIFO order across threads without deadlocking on same-thread reentrancy.
    private func enqueueAndDrain(_ action: PendingAction) {
        let currentThread = ObjectIdentifier(Thread.current)
        transitionCondition.lock()
        pendingActions.append(action)
        if drainingThread == currentThread {
            transitionCondition.unlock()
            return
        }
        while drainingThread != nil {
            transitionCondition.wait()
        }
        drainingThread = currentThread
        transitionCondition.unlock()

        defer {
            transitionCondition.lock()
            drainingThread = nil
            transitionCondition.broadcast()
            transitionCondition.unlock()
        }

        while true {
            transitionCondition.lock()
            let next: PendingAction? = pendingActions.isEmpty ? nil : pendingActions.removeFirst()
            transitionCondition.unlock()
            guard let item = next else { return }
            switch item {
            case let .updateActive(running, generation):
                applyUpdateActive(running, generation: generation)
            case let .endExpiredHandle(handle):
                hooks.endBackgroundExecution(handle)
            }
        }
    }
}
