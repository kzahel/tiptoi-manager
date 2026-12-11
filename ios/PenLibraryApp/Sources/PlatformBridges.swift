import Foundation
import PenLibraryCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Injectable `@MainActor` UIKit lifecycle driver so `UIKitExecutionHooks` uses real
/// `UIApplication.shared` in production while remaining deterministically testable in unit tests.
public struct UIKitLifecycleDriver: Sendable {
    public let setIdleTimerDisabled: @MainActor @Sendable (Bool) -> Void
    public let beginBackgroundTask: @MainActor @Sendable (String, @escaping @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    public let endBackgroundTask: @MainActor @Sendable (UIBackgroundTaskIdentifier) -> Void

    public init(
        setIdleTimerDisabled: @escaping @MainActor @Sendable (Bool) -> Void,
        beginBackgroundTask: @escaping @MainActor @Sendable (String, @escaping @Sendable () -> Void) -> UIBackgroundTaskIdentifier,
        endBackgroundTask: @escaping @MainActor @Sendable (UIBackgroundTaskIdentifier) -> Void
    ) {
        self.setIdleTimerDisabled = setIdleTimerDisabled
        self.beginBackgroundTask = beginBackgroundTask
        self.endBackgroundTask = endBackgroundTask
    }

    public static let live = UIKitLifecycleDriver(
        setIdleTimerDisabled: { enabled in
            UIApplication.shared.isIdleTimerDisabled = enabled
        },
        beginBackgroundTask: { name, expirationHandler in
            UIApplication.shared.beginBackgroundTask(withName: name) {
                expirationHandler()
            }
        },
        endBackgroundTask: { taskId in
            UIApplication.shared.endBackgroundTask(taskId)
        }
    )
}

/// Bridges `TransferExecutionHooks` to UIKit idle-timer and background-task APIs without EVER
/// calling `DispatchQueue.main.sync` from a worker thread (preventing main-thread / transfer-queue
/// deadlocks). Preserves strict monotonic generation ordering on `@MainActor` so stale `begin`,
/// `end`, or keep-awake transitions can never clobber newer generations or leak a task identifier.
public final class UIKitExecutionHooks: TransferExecutionHooks, @unchecked Sendable {
    private struct State {
        var nextKeepAwakeGeneration: UInt64 = 0
        var appliedKeepAwakeGeneration: UInt64 = 0
        var nextHandleToken: UInt64 = 0
        var liveTokens: Set<UInt64> = []
        var activePlatformTasks: [UInt64: UIBackgroundTaskIdentifier] = [:]
    }

    private let driver: UIKitLifecycleDriver
    private let lock = NSLock()
    private var state = State()

    public init(driver: UIKitLifecycleDriver = .live) {
        self.driver = driver
    }

    public func setKeepAwake(_ enabled: Bool) {
        let generation: UInt64 = withLock { s in
            s.nextKeepAwakeGeneration &+= 1
            return s.nextKeepAwakeGeneration
        }
        dispatchToMainAsync { [weak self] in
            self?.applyKeepAwakeOnMain(enabled, generation: generation)
        }
    }

    public func beginBackgroundExecution(
        name: String,
        expirationHandler: @escaping @Sendable () -> Void
    ) -> BackgroundTaskHandle {
        let token: UInt64 = withLock { s in
            s.nextHandleToken &+= 1
            let allocated = s.nextHandleToken
            s.liveTokens.insert(allocated)
            return allocated
        }
        dispatchToMainAsync { [weak self] in
            self?.beginTaskOnMain(token: token, name: name, expirationHandler: expirationHandler)
        }
        return BackgroundTaskHandle(rawValue: token)
    }

    public func endBackgroundExecution(_ handle: BackgroundTaskHandle) {
        guard handle.isValid else { return }
        let token = handle.rawValue
        let platformTaskToEnd: UIBackgroundTaskIdentifier? = withLock { s in
            s.liveTokens.remove(token)
            return s.activePlatformTasks.removeValue(forKey: token)
        }
        if let taskId = platformTaskToEnd, taskId != .invalid {
            dispatchToMainAsync { [weak self] in
                self?.endTaskOnMain(taskId)
            }
        }
    }

    // MARK: - MainActor execution

    @MainActor
    private func applyKeepAwakeOnMain(_ enabled: Bool, generation: UInt64) {
        let shouldApply: Bool = withLock { s in
            guard generation > s.appliedKeepAwakeGeneration else { return false }
            s.appliedKeepAwakeGeneration = generation
            return true
        }
        guard shouldApply else { return }
        driver.setIdleTimerDisabled(enabled)
    }

    @MainActor
    private func beginTaskOnMain(
        token: UInt64,
        name: String,
        expirationHandler: @escaping @Sendable () -> Void
    ) {
        // If `endBackgroundExecution` already ran before this async block reached main,
        // skip calling UIKit entirely so no task identifier is ever leaked.
        let stillLive: Bool = withLock { $0.liveTokens.contains(token) }
        guard stillLive else { return }

        let taskId = driver.beginBackgroundTask(name) { [weak self] in
            expirationHandler()
            // Ensure the underlying platform identifier is ended even if coordinator already dropped it.
            self?.endBackgroundExecution(BackgroundTaskHandle(rawValue: token))
        }
        guard taskId != .invalid else {
            withLock { _ = $0.liveTokens.remove(token) }
            return
        }

        // Re-check whether `endBackgroundExecution` ran while `beginBackgroundTask` was executing
        // (including synchronous OS expiration). If so, end the newly created task immediately.
        let endedConcurrently: Bool = withLock { s in
            guard s.liveTokens.contains(token) else { return true }
            s.activePlatformTasks[token] = taskId
            return false
        }
        if endedConcurrently {
            driver.endBackgroundTask(taskId)
        }
    }

    @MainActor
    private func endTaskOnMain(_ taskId: UIBackgroundTaskIdentifier) {
        guard taskId != .invalid else { return }
        driver.endBackgroundTask(taskId)
    }

    private func dispatchToMainAsync(_ body: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                body()
            }
        }
    }

    private func withLock<R>(_ body: (inout State) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&state)
    }
}

/// Real `UIDocumentPickerViewController` for selecting a mounted tiptoi pen USB root folder.
public struct FolderDocumentPicker: UIViewControllerRepresentable {
    public let onPick: (URL) -> Void
    public let onCancel: () -> Void

    public init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.onPick = onPick
        self.onCancel = onCancel
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    public func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    public final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL) -> Void
        private let onCancel: () -> Void

        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first {
                onPick(url)
            } else {
                onCancel()
            }
        }

        public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}
