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
/// invokes `expirationHandler` synchronously or concurrently.
public final class TransferLifecycleCoordinator: @unchecked Sendable {
    private struct State {
        var active = false
        var sessionToken: UUID? = nil
        var handle: BackgroundTaskHandle = .invalid
        var expiredBeforeHandleStored = false
    }

    private let hooks: any TransferExecutionHooks
    private let taskName: String
    private let onExpiration: @Sendable () -> Void
    private let state = LockedBox(State())

    public init(
        hooks: any TransferExecutionHooks,
        taskName: String = "io.github.kzahel.tiptoimanager.transfer",
        onExpiration: @escaping @Sendable () -> Void = {}
    ) {
        self.hooks = hooks
        self.taskName = taskName
        self.onExpiration = onExpiration
    }

    /// Updates keep-awake and background execution state when the transfer queue transitions
    /// between idle and busy.
    public func updateActive(_ running: Bool) {
        if running {
            let token: UUID? = state.withLock { s in
                guard !s.active else { return nil }
                s.active = true
                let newToken = UUID()
                s.sessionToken = newToken
                s.handle = .invalid
                s.expiredBeforeHandleStored = false
                return newToken
            }
            guard let token else { return }

            hooks.setKeepAwake(true)
            let handle = hooks.beginBackgroundExecution(name: taskName) { [weak self] in
                self?.handleExpiration(for: token)
            }

            let shouldEndImmediately = state.withLock { s -> Bool in
                guard s.sessionToken == token else {
                    // Queue already went idle before beginBackgroundExecution returned.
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
                guard s.active else { return (false, .invalid) }
                s.active = false
                s.sessionToken = nil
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

    private func handleExpiration(for token: UUID) {
        let result: (matched: Bool, handle: BackgroundTaskHandle) = state.withLock { s in
            guard s.sessionToken == token else { return (false, .invalid) }
            let existing = s.handle
            s.handle = .invalid
            if !existing.isValid {
                s.expiredBeforeHandleStored = true
            }
            return (true, existing)
        }
        guard result.matched else { return }
        onExpiration()
        if result.handle.isValid {
            hooks.endBackgroundExecution(result.handle)
        }
    }
}
