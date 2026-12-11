import Foundation
import PenLibraryCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Bridges `TransferExecutionHooks` to real UIKit idle-timer and background-task APIs verified in M4 Slice 1.
public final class UIKitExecutionHooks: TransferExecutionHooks, @unchecked Sendable {
    public init() {}

    public func setKeepAwake(_ enabled: Bool) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                UIApplication.shared.isIdleTimerDisabled = enabled
            }
        } else {
            DispatchQueue.main.async {
                UIApplication.shared.isIdleTimerDisabled = enabled
            }
        }
    }

    public func beginBackgroundExecution(
        name: String,
        expirationHandler: @escaping @Sendable () -> Void
    ) -> BackgroundTaskHandle {
        let beginOnMain: @MainActor () -> UIBackgroundTaskIdentifier = {
            UIApplication.shared.beginBackgroundTask(withName: name) {
                expirationHandler()
            }
        }
        let taskId: UIBackgroundTaskIdentifier
        if Thread.isMainThread {
            taskId = MainActor.assumeIsolated { beginOnMain() }
        } else {
            taskId = DispatchQueue.main.sync {
                MainActor.assumeIsolated { beginOnMain() }
            }
        }
        if taskId == .invalid {
            return .invalid
        }
        return BackgroundTaskHandle(rawValue: UInt64(taskId.rawValue))
    }

    public func endBackgroundExecution(_ handle: BackgroundTaskHandle) {
        guard handle.isValid else { return }
        let raw = Int(clamping: handle.rawValue)
        let taskId = UIBackgroundTaskIdentifier(rawValue: raw)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                UIApplication.shared.endBackgroundTask(taskId)
            }
        } else {
            DispatchQueue.main.async {
                UIApplication.shared.endBackgroundTask(taskId)
            }
        }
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
