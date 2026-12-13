import Foundation
import Testing
@testable import PenLibraryCore

// MARK: - Mock URLProtocol for testing real URLSession + URLSessionTaskDelegate redirect enforcement

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    private static let handlerBox = LockedBox<Handler?>(nil)
    private static let observedRequestsBox = LockedBox<[URLRequest]>([])
    private static let activeLock = NSLock()

    static func withMockHandler<R>(
        _ handler: @escaping Handler,
        body: (URLSessionConfiguration) throws -> R
    ) rethrows -> R {
        activeLock.lock()
        defer {
            handlerBox.withLock { $0 = nil }
            observedRequestsBox.withLock { $0.removeAll() }
            activeLock.unlock()
        }
        handlerBox.withLock { $0 = handler }
        observedRequestsBox.withLock { $0.removeAll() }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return try body(config)
    }

    static var observedRequests: [URLRequest] {
        observedRequestsBox.withLock { $0 }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.observedRequestsBox.withLock { $0.append(request) }
        guard let handler = Self.handlerBox.withLock({ $0 }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            if (300...399).contains(response.statusCode),
               let location = response.value(forHTTPHeaderField: "Location"),
               let baseURL = request.url,
               let redirectURL = URL(string: location, relativeTo: baseURL)?.absoluteURL {
                var nextRequest = URLRequest(url: redirectURL)
                nextRequest.httpMethod = request.httpMethod
                nextRequest.allHTTPHeaderFields = request.allHTTPHeaderFields
                client?.urlProtocol(self, wasRedirectedTo: nextRequest, redirectResponse: response)
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                // Deliver in multiple chunks so streaming / cancellation hooks get exercised.
                let chunkSize = max(1, data.count / 3)
                var offset = 0
                while offset < data.count {
                    let end = min(offset + chunkSize, data.count)
                    client?.urlProtocol(self, didLoad: data[offset..<end])
                    offset = end
                }
            }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

// MARK: - Test Execution Hooks & Stub Transport

private final class RecordingExecutionHooks: TransferExecutionHooks, @unchecked Sendable {
    struct State {
        var keepAwakeEvents: [Bool] = []
        var begunTasks: [(id: UInt64, name: String)] = []
        var endedTasks: [UInt64] = []
        var nextHandle: UInt64 = 1
        var latestExpiration: (@Sendable () -> Void)? = nil
        var expirationsByHandle: [UInt64: @Sendable () -> Void] = [:]
        var onKeepAwake: (@Sendable (Bool) -> Void)? = nil
    }

    let state = LockedBox(State())

    func setKeepAwake(_ enabled: Bool) {
        let hook = state.withLock { s -> (@Sendable (Bool) -> Void)? in
            s.keepAwakeEvents.append(enabled)
            return s.onKeepAwake
        }
        hook?(enabled)
    }

    func beginBackgroundExecution(
        name: String,
        expirationHandler: @escaping @Sendable () -> Void
    ) -> BackgroundTaskHandle {
        let id = state.withLock { s -> UInt64 in
            let current = s.nextHandle
            s.nextHandle += 1
            s.begunTasks.append((current, name))
            s.latestExpiration = expirationHandler
            s.expirationsByHandle[current] = expirationHandler
            return current
        }
        return BackgroundTaskHandle(rawValue: id)
    }

    func endBackgroundExecution(_ handle: BackgroundTaskHandle) {
        state.withLock { $0.endedTasks.append(handle.rawValue) }
    }

    func triggerExpiration() {
        let handler = state.withLock { $0.latestExpiration }
        handler?()
    }

    func triggerExpiration(forHandle id: UInt64) {
        let handler = state.withLock { $0.expirationsByHandle[id] }
        handler?()
    }
}

private final class StubHttpTransport: HttpTransport, @unchecked Sendable {
    struct State {
        var payloads: [String: Data] = [:]
        var downloadRequests: [String] = []
        var conditionalRequests: [(url: String, since: String?)] = []
        var chunkHook: (@Sendable (Int64) throws -> Void)? = nil
    }

    let state = LockedBox(State())

    func setPayload(_ data: Data, for url: String) {
        state.withLock { $0.payloads[url] = data }
    }

    func conditionalGet(
        url: String,
        maxBytes: Int,
        allowUrl: @escaping @Sendable (String) -> Bool,
        ifModifiedSince: String?,
        authorization _: String?,
        cancel: any CancellationCheck
    ) throws -> PublisherResponse {
        try cancel.checkCancelled()
        guard Content.isAllowedUrl(url), allowUrl(url) else {
            throw HttpTransportError.disallowedUrl(url)
        }
        let data = state.withLock { s -> Data? in
            s.conditionalRequests.append((url, ifModifiedSince))
            return s.payloads[url]
        }
        guard let data else { throw HttpTransportError.unexpectedStatusCode(404) }
        guard data.count <= maxBytes else { throw HttpTransportError.responseTooLarge(limit: Int64(maxBytes)) }
        return PublisherResponse(notModified: false, body: data, lastModified: nil)
    }

    func downloadToFile(
        url: String,
        destination: URL,
        expectedSize: Int64?,
        maxBytes: Int64,
        allowUrl: @escaping @Sendable (String) -> Bool,
        cancel: any CancellationCheck,
        progress: @escaping @Sendable (Int64) -> Void
    ) throws {
        try cancel.checkCancelled()
        guard Content.isAllowedUrl(url), allowUrl(url) else {
            throw HttpTransportError.disallowedUrl(url)
        }
        let (data, hook) = state.withLock { s -> (Data?, (@Sendable (Int64) throws -> Void)?) in
            s.downloadRequests.append(url)
            return (s.payloads[url], s.chunkHook)
        }
        guard let data else { throw HttpTransportError.unexpectedStatusCode(404) }
        guard Int64(data.count) <= maxBytes else { throw HttpTransportError.responseTooLarge(limit: maxBytes) }

        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        let chunkSize = max(1, data.count / 4)
        var offset = 0
        while offset < data.count {
            try cancel.checkCancelled()
            let end = min(offset + chunkSize, data.count)
            try handle.write(contentsOf: data[offset..<end])
            offset = end
            progress(Int64(offset))
            if let hook {
                try hook(Int64(offset))
            }
            try cancel.checkCancelled()
        }
        if let expectedSize, Int64(data.count) != expectedSize {
            throw HttpTransportError.incompleteDownload(expected: expectedSize, actual: Int64(data.count))
        }
    }
}

private final class StubLocalStorageOps: LocalStorageOps, @unchecked Sendable {
    func availableBytes(directory _: URL) throws -> Int64 { 1_000_000_000 }
    func syncDirectory(_ directory: URL) throws {}
}

// MARK: - Test Suite

@Suite("TransferQueue, Stores, Lifecycle Hooks, and SecureHttpTransport Tests")
struct TransferQueueTests {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func wait(_ sem: DispatchSemaphore, timeout: TimeInterval = 5.0) {
        let result = sem.wait(timeout: .now() + timeout)
        #expect(result == .success)
    }

    // MARK: - TransferQueue core FIFO & Cancellation & Execution Hooks

    @Test func fifoOrderQueueingWhileRunningAndHooksLifecycle() {
        let worker = DispatchQueue(label: "test.fifo")
        let gate = DispatchSemaphore(value: 0)
        let idle = DispatchSemaphore(value: 0)
        let hooks = RecordingExecutionHooks()
        let order = LockedBox<[Int]>([])

        worker.async { gate.wait() }

        let queue = TransferQueue(
            worker: worker,
            executionHooks: hooks,
            onActiveChanged: { running, _ in
                if !running { idle.signal() }
            }
        )

        let ids = (1...3).map { num in
            queue.enqueue(action: "Test", filename: "Book\(num).gme", title: "Book \(num)") { task in
                task.progress(stage: "Writing", percent: num * 30)
                order.withLock { $0.append(num) }
                return "Done \(num)"
            }
        }
        #expect(queue.state.value.queued.map(\.id) == ids)
        #expect(queue.state.value.isBusy)

        gate.signal()
        wait(idle)

        #expect(order.withLock { $0 } == [1, 2, 3])
        #expect(queue.state.value.recent.map(\.id) == ids.reversed())
        #expect(queue.state.value.recent.allSatisfy { $0.state == .completed })
        #expect(!queue.state.value.isBusy)

        let hookState = hooks.state.withLock { $0 }
        #expect(hookState.keepAwakeEvents == [true, false])
        #expect(hookState.begunTasks.count == 1)
        #expect(hookState.endedTasks == [hookState.begunTasks[0].id])
    }

    @Test func cancelingQueuedAndActiveItemsAndBackgroundExpiry() throws {
        let root = try makeTempDir("queue-cancel")
        defer { try? FileManager.default.removeItem(at: root) }

        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let idle = DispatchSemaphore(value: 0)
        let hooks = RecordingExecutionHooks()

        let queue = TransferQueue(
            executionHooks: hooks,
            cancelOnBackgroundExpiry: true,
            onActiveChanged: { running, _ in
                if !running { idle.signal() }
            }
        )

        let activeId = queue.enqueue(action: "Test", filename: "Active.gme", title: "Active") { task in
            started.signal()
            release.wait()
            try task.cancellation.checkCancelled()
            return "Done"
        }
        wait(started)

        let queuedCancel = queue.enqueue(action: "Test", filename: "Skip.gme", title: "Skip") { _ in
            Issue.record("Canceled queued item must never run")
            return "Bad"
        }
        let queuedSecond = queue.enqueue(action: "Test", filename: "Second.gme", title: "Second") { _ in
            Issue.record("Expired queued item must not run")
            return "Bad"
        }

        // Cancel specific queued item immediately
        queue.cancel(id: queuedCancel)
        #expect(queue.state.value.queued.map(\.id) == [queuedSecond])
        #expect(queue.state.value.recent.first(where: { $0.id == queuedCancel })?.state == .canceled)

        // Simulate OS background task expiration -> triggers cancelAll + ends background task ONCE!
        hooks.triggerExpiration()
        #expect(queue.state.value.queued.isEmpty)
        #expect(queue.state.value.recent.first(where: { $0.id == queuedSecond })?.state == .canceled)

        release.signal()
        wait(idle)

        #expect(queue.state.value.recent.first(where: { $0.id == activeId })?.state == .canceled)
        #expect(!queue.state.value.isBusy)

        let hookState = hooks.state.withLock { $0 }
        #expect(hookState.keepAwakeEvents == [true, false])
        #expect(hookState.begunTasks.count == 1)
        // Ended exactly once on expiration, NOT double-ended when queue drained to idle!
        #expect(hookState.endedTasks == [hookState.begunTasks[0].id])
    }

    @Test func cancelingActiveInstallCleansPenStagingBeforeNextItemRuns() throws {
        let root = try makeTempDir("queue-pen-cancel")
        defer { try? FileManager.default.removeItem(at: root) }

        let copying = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let idle = DispatchSemaphore(value: 0)
        let queue = TransferQueue(onActiveChanged: { running, _ in if !running { idle.signal() } })

        let volume = InMemoryPenVolume()
        let pen = volume.makePen(serial: "QUEUE-A01")
        volume.attach(treeId: "tree", pen: pen)
        let core = PenStorageCore(volume: volume, localOps: StubLocalStorageOps())
        let bytes = InMemoryPenVolume.gme(productId: 101, size: 128 * 1024)
        let source = root.appendingPathComponent("Book.gme")
        try bytes.write(to: source)
        let entry = CatalogEntry(id: 101, version: "1", url: "https://cdn.ravensburger.de/db/applications/Book.gme", filename: "Book.gme", size: Int64(bytes.count))

        volume.afterWriteChunk = { _ in
            copying.signal()
            release.wait()
        }

        let installId = queue.enqueue(action: "Install", filename: entry.filename, title: entry.title) { task in
            _ = try core.installFile(snapshot: try core.scanPen(treeId: "tree"), entry: entry, cachedFile: source, cancel: task.cancellation)
            return "Done"
        }
        wait(copying)

        let nextId = queue.enqueue(action: "Check", filename: "Check.gme", title: "Check") { _ in
            #expect(pen.names() == [".tiptoi.log"])
            #expect(volume.renameRequests.isEmpty)
            #expect(volume.deleteRequests == [volume.created[0].id])
            return "Clean"
        }
        queue.cancel(id: installId)
        release.signal()
        wait(idle)

        #expect(queue.state.value.recent.first(where: { $0.id == installId })?.state == .canceled)
        #expect(queue.state.value.recent.first(where: { $0.id == nextId })?.state == .completed)
        #expect(pen.bytes(named: entry.filename) == nil)
    }

    // MARK: - BookTransferCoordinator: TransferOnly vs Keep, ApplySelection partial retention, Demo mode block, Local GME

    private struct AppStack {
        let root: URL
        let volume = InMemoryPenVolume()
        let pen: InMemoryPenVolume.Pen
        let storage: PenStorageCore
        let session: PenSessionStore
        let library: LibraryStore
        let phone: PhoneStorageStore
        let transport = StubHttpTransport()
        let queue: TransferQueue
        let coordinator: BookTransferCoordinator
        let idleSignal = LockedBox<DispatchSemaphore?>(nil)

        init(retention: AudioRetention = .transferOnly) throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("app-stack-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            pen = volume.makePen(serial: "APP-001")
            volume.attach(treeId: "tree", pen: pen)
            let operationGate = StorageOperationGate()
            storage = PenStorageCore(volume: volume, localOps: StubLocalStorageOps(), operationGate: operationGate)
            let profiles = PenProfilesStore(fileURL: root.appendingPathComponent("pens.json"))
            session = PenSessionStore(profiles: profiles, preferences: InMemoryPreferences())
            try session.load()
            let metadata = BookMetadataStore(directory: root.appendingPathComponent("book-metadata"), transport: transport)
            library = LibraryStore(directory: root, metadata: metadata, transport: transport)
            phone = PhoneStorageStore(directory: root, retention: retention, operationGate: operationGate)
            phone.load()
            let idleBox = idleSignal
            queue = TransferQueue(onActiveChanged: { running, _ in
                if !running {
                    idleBox.withLock { $0 }?.signal()
                }
            })
            coordinator = BookTransferCoordinator(
                storage: storage,
                session: session,
                library: library,
                phone: phone,
                transport: transport,
                queue: queue
            )
            let snap = try storage.scanPen(treeId: "tree")
            _ = try session.record(snapshot: snap, select: true)
        }

        func waitUntilIdle(timeout: TimeInterval = 5.0, after action: () throws -> Void) rethrows {
            let sem = DispatchSemaphore(value: 0)
            idleSignal.withLock { $0 = sem }
            try action()
            #expect(sem.wait(timeout: .now() + timeout) == .success)
            idleSignal.withLock { $0 = nil }
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private struct LanguageSwitchFixture {
        let stack: AppStack
        let oldBytes: Data
        let newBytes: Data
        let oldFile: PenVolumeFile
        let newEntry: CatalogEntry
        let approved: PenVolumeSnapshot
        let profileId: String
        let connectionEpoch: UInt64

        func switchLanguage() throws {
            try stack.waitUntilIdle {
                _ = try stack.coordinator.switchBookLanguage(
                    oldFile: oldFile, newEntry: newEntry, expectedProfileId: profileId,
                    approved: approved, expectedConnectionEpoch: connectionEpoch
                )
            }
        }
    }

    private func makeLanguageSwitch(retention: AudioRetention = .transferOnly) throws -> LanguageSwitchFixture {
        let stack = try AppStack(retention: retention)
        let oldBytes = InMemoryPenVolume.gme(productId: 248, size: 100_000, payload: 21, language: "GERMAN")
        let newBytes = InMemoryPenVolume.gme(productId: 248, size: 70_000, payload: 42, language: "FRENCH")
        stack.transport.setPayload(
            hostedCatalog(.de, filename: "Jahreszeiten.gme", size: oldBytes.count), for: PublisherUrls.catalogIndexUrl(for: .de)
        )
        stack.transport.setPayload(
            hostedCatalog(.fr, filename: "Saisons.gme", size: newBytes.count), for: PublisherUrls.catalogIndexUrl(for: .fr)
        )
        _ = try stack.library.refresh()
        let newEntry = try #require(stack.library.cachedCatalog.first { $0.filename == "Saisons.gme" })
        stack.pen.put(name: "Jahreszeiten.gme", bytes: oldBytes)
        try stack.session.record(snapshot: stack.storage.scanPen(treeId: "tree"), select: true)
        let state = stack.session.state.value
        let approved = try #require(state.writablePen)
        return try LanguageSwitchFixture(
            stack: stack, oldBytes: oldBytes, newBytes: newBytes, oldFile: #require(approved.files.first),
            newEntry: newEntry, approved: approved, profileId: #require(state.selectedProfileId),
            connectionEpoch: state.connectionEpoch
        )
    }

    @Test(arguments: [false, true])
    func switchLanguageDoesNotTouchPenWhenDownloadOrVerificationFails(corrupt: Bool) throws {
        let fixture = try makeLanguageSwitch()
        let stack = fixture.stack
        defer { stack.cleanup() }

        if corrupt {
            var invalid = fixture.newBytes
            invalid[invalid.count - 1] ^= 0xff
            stack.transport.setPayload(invalid, for: fixture.newEntry.url)
        }
        try fixture.switchLanguage()
        #expect(stack.queue.state.value.recent.first?.state == .failed)
        #expect(stack.queue.state.value.recent.first?.stageInfo?.code != .languageSwitchInterruptedAfterRemoval)
        #expect(stack.transport.state.withLock { $0.downloadRequests } == [fixture.newEntry.url])
        #expect(stack.pen.bytes(named: fixture.oldFile.name) == fixture.oldBytes)
        #expect(stack.volume.deleteRequests.isEmpty)
        #expect(stack.volume.created.isEmpty)
        #expect(stack.phone.backups.all.isEmpty)
        #expect(try stack.phone.phoneAudio.usage().temporary == 0)
    }

    @Test(arguments: [false, true])
    func switchLanguageChecksSpaceAndAnUnrelatedDestinationAgainAfterDownload(collision: Bool) throws {
        let fixture = try makeLanguageSwitch()
        let stack = fixture.stack
        defer { stack.cleanup() }
        stack.transport.setPayload(fixture.newBytes, for: fixture.newEntry.url)
        let unrelated = InMemoryPenVolume.gme(productId: 701, size: 128)
        let destination = fixture.newEntry.filename.uppercased()
        let insufficientFree = BookActions.defaultSpaceMargin + fixture.newEntry.size - fixture.oldFile.size - 1
        let pen = stack.pen
        stack.transport.state.withLock { state in
            state.chunkHook = { _ in
                if collision {
                    pen.put(name: destination, bytes: unrelated)
                } else {
                    pen.freeBytes = insufficientFree
                }
            }
        }
        try fixture.switchLanguage()
        #expect(stack.queue.state.value.recent.first?.state == .failed)
        #expect(stack.pen.bytes(named: fixture.oldFile.name) == fixture.oldBytes)
        #expect(stack.pen.bytes(named: destination) == (collision ? unrelated : nil))
        #expect(stack.volume.deleteRequests.isEmpty)
        #expect(stack.volume.created.isEmpty)
        #expect(stack.phone.backups.all.isEmpty)
        #expect(try stack.phone.phoneAudio.usage().temporary == 0)
    }

    @Test(arguments: [AudioRetention.transferOnly, .keep])
    func switchLanguageBacksUpBeforeDeletionAndReadBackVerifiesAdaptedInstall(retention: AudioRetention) throws {
        let fixture = try makeLanguageSwitch(retention: retention)
        let stack = fixture.stack
        defer { stack.cleanup() }
        if retention == .keep {
            try fixture.newBytes.write(to: stack.phone.cacheURL(for: fixture.newEntry))
        } else {
            stack.transport.setPayload(fixture.newBytes, for: fixture.newEntry.url)
        }
        let backupRoot = stack.phone.backups.directory
        let oldHash = GmeFormat.sha256Hex(fixture.oldBytes)
        let oldDocId = fixture.oldFile.docId
        let volume = stack.volume
        let pen = stack.pen
        let reserve = BookActions.defaultSpaceMargin
        let newSize = fixture.newEntry.size
        let freeBeforeRemoval = reserve - 1
        // The new file only fits once the old file has been removed.
        pen.freeBytes = freeBeforeRemoval
        volume.beforeDelete = { [weak volume] id in
            #expect(id == oldDocId)
            #expect(volume?.created.isEmpty == true)
            #expect(volume?.readBackNoCacheCalls == 1)
            let backups = RemovalBackups(directory: backupRoot)
            backups.load()
            let backup = try #require(backups.all.first)
            #expect(backup.sha256 == oldHash)
            #expect(try GmeFormat.sha256Hex(Data(contentsOf: backup.file)) == oldHash)
        }
        let oldSize = fixture.oldFile.size
        volume.afterDelete = { _ in pen.freeBytes = freeBeforeRemoval + oldSize }

        try fixture.switchLanguage()
        #expect(stack.queue.state.value.recent.first?.state == .completed)
        #expect(stack.queue.state.value.recent.first?.stageInfo?.code == .switchedLanguage)
        #expect(volume.created.count == 1)
        #expect(volume.created.first?.name.hasPrefix(".tiptoi-manager-") == true)
        #expect(volume.readBackNoCacheCalls == 2)
        #expect(volume.renameRequests == [fixture.newEntry.filename])
        #expect(pen.bytes(named: fixture.oldFile.name) == nil)
        let installed = try #require(pen.bytes(named: fixture.newEntry.filename))
        #expect(installed == InMemoryPenVolume.gme(productId: 248, size: Int(newSize), payload: 42))
        let scanned = try #require(stack.session.state.value.viewedPen?.files.first)
        #expect(scanned.name == fixture.newEntry.filename)
        #expect(scanned.language == nil)
        #expect(stack.phone.backups.all.first?.sha256 == oldHash)
        #expect(try stack.phone.phoneAudio.usage().temporary == 0)
        if retention == .keep {
            #expect(stack.transport.state.withLock { $0.downloadRequests.isEmpty })
            #expect(try Data(contentsOf: stack.phone.cacheURL(for: fixture.newEntry)) == fixture.newBytes)
        } else {
            #expect(!stack.phone.isCached(fixture.newEntry))
        }
    }

    @Test(arguments: [false, true])
    func switchLanguageReportsTheBackupAfterFailureOrCancellation(cancel: Bool) throws {
        let fixture = try makeLanguageSwitch()
        let stack = fixture.stack
        defer { stack.cleanup() }
        stack.transport.setPayload(fixture.newBytes, for: fixture.newEntry.url)
        if cancel {
            let queue = stack.queue
            stack.volume.afterWriteChunk = { _ in queue.cancelAll() }
        } else {
            stack.volume.afterWrite = { bytes in
                var corrupt = bytes
                corrupt[corrupt.count - 1] ^= 0xff
                return corrupt
            }
        }

        try fixture.switchLanguage()
        let outcome = try #require(stack.queue.state.value.recent.first)
        #expect(outcome.state == (cancel ? .canceled : .failed))
        #expect(outcome.stageInfo?.code == .languageSwitchInterruptedAfterRemoval)
        #expect(outcome.errorCode == (cancel ? nil : .readBackHashMismatch))
        #expect(stack.volume.readBackNoCacheCalls == (cancel ? 1 : 2))
        #expect(stack.volume.renameRequests.isEmpty)
        #expect(stack.pen.bytes(named: fixture.newEntry.filename) == nil)
        #expect(stack.session.state.value.viewedPen?.files.isEmpty == true)
        let backup = try #require(stack.phone.backups.all.first)
        #expect(try Data(contentsOf: backup.file) == fixture.oldBytes)
        #expect(try stack.phone.phoneAudio.usage().temporary == 0)
    }

    @Test func plainRestoreRefusesThePreviousLanguageAfterSwitching() throws {
        let fixture = try makeLanguageSwitch()
        let stack = fixture.stack
        defer { stack.cleanup() }
        stack.transport.setPayload(fixture.newBytes, for: fixture.newEntry.url)
        try fixture.switchLanguage()

        let backup = try #require(stack.phone.backups.all.first)
        let snapshot = try #require(stack.session.state.value.writablePen)
        let feeds = stack.library.state.value.cachedEntriesByLanguage
        let writes = stack.volume.created.count
        #expect(throws: PenStorageError.audioLanguageCollision) {
            try stack.storage.restoreFromBackup(snapshot: snapshot, backup: backup, cachedEntriesByLanguage: feeds)
        }
        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueueRestore(backup: backup)
        }
        #expect(stack.queue.state.value.recent.first?.state == .failed)
        #expect(stack.queue.state.value.recent.first?.errorCode == .audioLanguageCollision)
        #expect(stack.volume.created.count == writes)
        #expect(stack.pen.bytes(named: fixture.oldFile.name) == nil)
        #expect(stack.pen.bytes(named: fixture.newEntry.filename) != nil)
        #expect(try Data(contentsOf: backup.file) == fixture.oldBytes)
    }

    @Test func autoInstallAndSyncRefuseAnotherLanguageOnThePen() throws {
        let fixture = try makeLanguageSwitch()
        let stack = fixture.stack
        defer { stack.cleanup() }
        let entry = fixture.newEntry
        let feeds = stack.library.state.value.cachedEntriesByLanguage
        try stack.session.editProfiles { store in
            try store.setAllPensSelection(entry: entry, selected: true)
            try store.setAutoInstallQueued(id: fixture.profileId, enabled: true)
            try store.setAutoInstallTapped(id: fixture.profileId, enabled: true)
        }
        let profile = try #require(stack.session.state.value.viewedProfile)
        let targets = stack.session.targets(for: profile)
        let unguardedPlan = PenPlan.create(profile: profile, targets: targets)
        #expect(unguardedPlan.additions == [entry])
        let guardedPlan = PenPlan.create(profile: profile, targets: targets, cachedEntriesByLanguage: feeds)
        #expect(guardedPlan.items == [PlanItem(entry: entry, state: .conflict, languageConflict: true)])
        #expect(planAutoInstalls(
            profile: profile, liveFiles: profile.files, freeBytes: fixture.approved.free,
            plan: unguardedPlan, targets: targets, tapRequests: [.ready(audioId: entry.id, entry: entry)],
            catalog: [entry], cachedEntriesByLanguage: feeds
        ).isEmpty)
        #expect(!canAutoInstallEntry(
            entry: entry, matchingCandidates: [entry], installedFiles: profile.files, freeBytes: fixture.approved.free,
            autoEnabled: true, cachedEntriesByLanguage: feeds
        ))

        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueueApplySelection(plan: unguardedPlan)
        }
        #expect(stack.queue.state.value.recent.first?.errorCode == .planChangedReviewAgain)
        try fixture.newBytes.write(to: stack.phone.cacheURL(for: entry))
        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueuePutOnPen(entry: entry, requiredReserve: autoInstallReserve, automatic: true)
        }
        #expect(stack.queue.state.value.recent.first?.errorCode == .audioLanguageCollision)
        #expect(stack.transport.state.withLock { $0.downloadRequests.isEmpty })
        #expect(stack.volume.created.isEmpty)
        #expect(stack.pen.bytes(named: fixture.oldFile.name) == fixture.oldBytes)
        #expect(stack.pen.bytes(named: entry.filename) == nil)
    }

    @Test func queuedInstallRechecksForAnotherLanguageBeforeRename() throws {
        let fixture = try makeLanguageSwitch()
        let stack = fixture.stack
        defer { stack.cleanup() }
        let entry = fixture.newEntry
        let pen = stack.pen
        let oldFile = fixture.oldFile
        let oldBytes = fixture.oldBytes
        _ = try stack.storage.removeFileWithVerifiedBackup(
            snapshot: fixture.approved, selected: oldFile, backupRoot: stack.phone.backups.directory
        )
        try fixture.newBytes.write(to: stack.phone.cacheURL(for: entry))
        stack.volume.afterWriteChunk = { _ in pen.put(name: oldFile.name, bytes: oldBytes) }

        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueuePutOnPen(entry: entry)
        }
        #expect(stack.queue.state.value.recent.first?.errorCode == .audioLanguageCollision)
        #expect(stack.volume.renameRequests.isEmpty)
        #expect(pen.bytes(named: oldFile.name) == oldBytes)
        #expect(pen.bytes(named: entry.filename) == nil)
        #expect(try stack.volume.list(treeId: "tree").allSatisfy { !$0.name.hasSuffix(".part") })
    }

    @Test(arguments: [true, false])
    func installsCachedForeignAudioAccordingToAdaptationPreference(enabled: Bool) throws {
        let stack = try AppStack(retention: .keep)
        defer { stack.cleanup() }
        #expect(stack.phone.state.value.adaptForeignLanguageAudio)
        stack.phone.setAdaptForeignLanguageAudio(enabled)
        let input = InMemoryPenVolume.gme(productId: 274, size: 70_000, language: "FRENCH")
        let entry = CatalogEntry(
            id: 274, version: "1", url: "https://cdn.ravensburger.de/db/applications/Musique.gme",
            filename: "Musique.gme", size: Int64(input.count)
        )
        let cache = stack.phone.cacheURL(for: entry)
        try input.write(to: cache)
        let expected = enabled ? InMemoryPenVolume.gme(productId: 274, size: input.count) : input
        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueuePutOnPen(entry: entry)
        }
        #expect(stack.queue.state.value.recent.first?.state == .completed)
        #expect(stack.pen.bytes(named: entry.filename) == expected)
        #expect(stack.session.state.value.viewedPen?.files.first?.language == (enabled ? nil : "FRENCH"))
        #expect(stack.volume.readBackNoCacheCalls == 1)
        #expect(try Data(contentsOf: cache) == input)
        #expect(try stack.phone.phoneAudio.usage().temporary == 0)
    }

    @Test func adaptationPreferenceCanChangeDuringTransferAndSurvivesUsageRefresh() throws {
        let stack = try AppStack(retention: .keep)
        defer { stack.cleanup() }
        let entry = CatalogEntry(
            id: 274, version: "1", url: "https://cdn.ravensburger.de/db/applications/Musique.gme",
            filename: "Musique.gme", size: 128
        )
        let foreign = InMemoryPenVolume.gme(productId: entry.id, size: Int(entry.size), language: "FRENCH")
        try foreign.write(to: stack.phone.cacheURL(for: entry))
        let copying = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let changed = DispatchSemaphore(value: 0)
        stack.volume.afterWriteChunk = { _ in
            copying.signal()
            _ = resume.wait(timeout: .now() + 5)
        }

        let phone = stack.phone
        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueuePutOnPen(entry: entry)
            defer { resume.signal() }
            #expect(copying.wait(timeout: .now() + 3) == .success)
            DispatchQueue.global().async {
                phone.setAdaptForeignLanguageAudio(false)
                changed.signal()
            }
            #expect(changed.wait(timeout: .now() + 1) == .success)
        }
        #expect(stack.queue.state.value.recent.first?.state == .completed)
        #expect(!phone.state.value.adaptForeignLanguageAudio)
        #expect(stack.pen.bytes(named: entry.filename) == InMemoryPenVolume.gme(productId: entry.id, size: Int(entry.size)))
    }

    @Test func putOnPenHonorsTransferOnlyVsKeepAndCleansTempCopies() throws {
        let bytes1 = InMemoryPenVolume.gme(productId: 101, size: 64 * 1024)
        let entry1 = CatalogEntry(id: 101, version: "1", url: "https://cdn.ravensburger.de/db/applications/One.gme", filename: "One.gme", size: Int64(bytes1.count))
        let bytes2 = InMemoryPenVolume.gme(productId: 102, size: 64 * 1024)
        let entry2 = CatalogEntry(id: 102, version: "1", url: "https://cdn.ravensburger.de/db/applications/Two.gme", filename: "Two.gme", size: Int64(bytes2.count))

        let stack = try AppStack(retention: .transferOnly)
        defer { stack.cleanup() }
        stack.transport.setPayload(bytes1, for: entry1.url)
        stack.transport.setPayload(bytes2, for: entry2.url)

        // 1. Transfer only: downloads temp copy, installs, deletes temp copy, nothing left in downloads/temporary
        var id1: Int64 = 0
        try stack.waitUntilIdle {
            id1 = try stack.coordinator.enqueuePutOnPen(entry: entry1)
        }
        #expect(stack.queue.state.value.recent.first(where: { $0.id == id1 })?.state == .completed)
        #expect(stack.pen.bytes(named: entry1.filename) == bytes1)
        #expect(!stack.phone.isCached(entry1))
        #expect(try stack.phone.phoneAudio.usage().downloads == 0)
        #expect(try stack.phone.phoneAudio.usage().temporary == 0)

        // 2. Keep downloads: saves verified copy in downloads AND installs on pen
        stack.phone.setRetention(.keep)
        var id2: Int64 = 0
        try stack.waitUntilIdle {
            id2 = try stack.coordinator.enqueuePutOnPen(entry: entry2)
        }
        #expect(stack.queue.state.value.recent.first(where: { $0.id == id2 })?.state == .completed)
        #expect(stack.pen.bytes(named: entry2.filename) == bytes2)
        #expect(stack.phone.isCached(entry2))
        #expect(try stack.phone.phoneAudio.usage().downloads == entry2.size)

        // 3. Re-installing on a second pen reuses cached copy with ZERO new HTTP download requests!
        let pen2 = stack.volume.makePen(serial: "APP-002")
        stack.volume.attach(treeId: "tree", pen: pen2)
        _ = try stack.session.record(snapshot: try stack.storage.scanPen(treeId: "tree"), select: true)
        let downloadsBefore = stack.transport.state.withLock { $0.downloadRequests.count }
        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueuePutOnPen(entry: entry2)
        }
        #expect(pen2.bytes(named: entry2.filename) == bytes2)
        #expect(stack.transport.state.withLock { $0.downloadRequests.count } == downloadsBefore)
    }

    @Test func applySelectionKeepsCompletedBooksWhenLaterItemIsCanceled() throws {
        let bytes1 = InMemoryPenVolume.gme(productId: 201, size: 64 * 1024)
        let bytes2 = InMemoryPenVolume.gme(productId: 202, size: 128 * 1024)
        let entry1 = CatalogEntry(id: 201, version: "1", url: "https://cdn.ravensburger.de/db/applications/First.gme", filename: "First.gme", size: Int64(bytes1.count))
        let entry2 = CatalogEntry(id: 202, version: "1", url: "https://cdn.ravensburger.de/db/applications/Second.gme", filename: "Second.gme", size: Int64(bytes2.count))

        let stack = try AppStack(retention: .transferOnly)
        defer { stack.cleanup() }
        stack.transport.setPayload(bytes1, for: entry1.url)
        stack.transport.setPayload(bytes2, for: entry2.url)

        try stack.session.editProfiles { store in
            try store.setAllPensSelection(entry: entry1, selected: true)
            try store.setAllPensSelection(entry: entry2, selected: true)
        }
        let profile = try #require(stack.session.state.value.viewedProfile)
        let plan = PenPlan.create(profile: profile, targets: stack.session.targets(for: profile))
        #expect(plan.additions == [entry1, entry2])

        // Cancel during the download of book 2 (after book 1 is finalized on pen).
        let cancelSecond = LockedBox<Int64?>(nil)
        stack.transport.state.withLock { s in
            s.chunkHook = { _ in
                if stack.pen.bytes(named: entry1.filename) != nil,
                   let transferId = cancelSecond.withLock({ $0 }) {
                    stack.queue.cancel(id: transferId)
                }
            }
        }

        var syncId: Int64 = 0
        try stack.waitUntilIdle {
            syncId = try stack.coordinator.enqueueApplySelection(plan: plan)
            cancelSecond.withLock { $0 = syncId }
        }

        #expect(stack.queue.state.value.recent.first(where: { $0.id == syncId })?.state == .canceled)
        // Book 1 stays installed AND recorded in the saved profile inventory; Book 2 was not finalized!
        #expect(stack.pen.bytes(named: entry1.filename) == bytes1)
        #expect(stack.pen.bytes(named: entry2.filename) == nil)
        #expect(stack.pen.names().allSatisfy { !$0.hasSuffix(".part") })
        #expect(stack.session.state.value.viewedProfile?.files.map(\.name) == [entry1.filename])
        #expect(try stack.phone.phoneAudio.usage().temporary == 0)
    }

    @Test func demoModeBlocksEveryMutationBeforeReachingTransferQueue() throws {
        let stack = try AppStack(retention: .keep)
        defer { stack.cleanup() }

        let sampleEntry = DemoLibrary.entries[0]
        stack.session.setDemo(true)
        stack.library.setDemo(true)

        #expect(stack.session.state.value.demoMode == true)
        #expect(stack.session.state.value.writablePen == nil)

        #expect(throws: PenSessionError.demoReadOnly) {
            try stack.session.editProfiles { try $0.setAllPensSelection(entry: sampleEntry, selected: true) }
        }
        #expect(throws: PenSessionError.demoReadOnly) {
            try stack.coordinator.enqueueDownload(entry: sampleEntry)
        }
        #expect(throws: PenSessionError.demoReadOnly) {
            try stack.coordinator.enqueuePutOnPen(entry: sampleEntry)
        }
        let demoProfile = try #require(stack.session.state.value.viewedProfile)
        let demoPlan = PenPlan.create(profile: demoProfile, targets: stack.session.targets(for: demoProfile))
        #expect(throws: PenSessionError.demoReadOnly) {
            try stack.coordinator.enqueueApplySelection(plan: demoPlan)
        }
        let demoFile = try #require(stack.session.state.value.displayConnection?.files.first)
        #expect(throws: PenSessionError.demoReadOnly) {
            try stack.coordinator.enqueueRemove(file: demoFile)
        }
        let dummyBackup = RemovalBackup(
            directory: stack.root,
            filename: "Book.gme",
            size: 64,
            audioId: 1,
            sourceDate: nil,
            fingerprint: String(repeating: "a", count: 64),
            sha256: String(repeating: "b", count: 64),
            savedAt: 1
        )
        #expect(throws: PenSessionError.demoReadOnly) {
            try stack.coordinator.enqueueRestore(backup: dummyBackup)
        }
        #expect(throws: PenSessionError.demoReadOnly) {
            try stack.coordinator.enqueueInstallLocal(
                sourceURL: stack.root.appendingPathComponent("x.gme"),
                filename: "x.gme",
                expectedSha256: String(repeating: "0", count: 64)
            )
        }
        #expect(!stack.queue.state.value.isBusy)
        #expect(stack.queue.state.value.recent.isEmpty)
    }

    @Test func localGmeImportVerifiesSha256AdaptsForeignAudioAndCleansTempCopies() throws {
        let stack = try AppStack(retention: .transferOnly)
        defer { stack.cleanup() }

        let customBytes = InMemoryPenVolume.gme(productId: 555, size: 4096, language: "FRENCH")
        let localFile = stack.root.appendingPathComponent("CustomStory.gme")
        try customBytes.write(to: localFile)
        let inspected = try LocalGmeInspector.inspect(fileURL: localFile)

        // Matching SHA-256 succeeds
        var okId: Int64 = 0
        try stack.waitUntilIdle {
            okId = try stack.coordinator.enqueueInstallLocal(
                sourceURL: localFile,
                filename: inspected.filename,
                expectedSha256: inspected.gme.sha256
            )
        }
        #expect(stack.queue.state.value.recent.first(where: { $0.id == okId })?.state == .completed)
        #expect(stack.pen.bytes(named: "CustomStory.gme") == InMemoryPenVolume.gme(productId: 555, size: 4096))
        #expect(try Data(contentsOf: localFile) == customBytes)
        #expect(try stack.phone.phoneAudio.usage().temporary == 0)

        // Wrong SHA-256 fails before pen staging
        let otherFile = stack.root.appendingPathComponent("Another.gme")
        try InMemoryPenVolume.gme(productId: 556, size: 4096).write(to: otherFile)
        var badId: Int64 = 0
        try stack.waitUntilIdle {
            badId = try stack.coordinator.enqueueInstallLocal(
                sourceURL: otherFile,
                filename: "Another.gme",
                expectedSha256: String(repeating: "f", count: 64)
            )
        }
        #expect(stack.queue.state.value.recent.first(where: { $0.id == badId })?.state == .failed)
        #expect(stack.pen.bytes(named: "Another.gme") == nil)
        #expect(try stack.phone.phoneAudio.usage().temporary == 0)
    }

    @Test func penSessionAutoInstallGuardRunsOncePerConnectionAndTapDismissalWorks() throws {
        let stack = try AppStack(retention: .transferOnly)
        defer { stack.cleanup() }

        let entry = CatalogEntry(id: 209, version: "1", url: "https://cdn.ravensburger.de/db/applications/TapBook.gme", filename: "TapBook.gme", size: 64)
        stack.pen.setSystemFile("system/download.log", data: Data([0xd1, 0x00]))
        _ = try stack.session.record(snapshot: try stack.storage.scanPen(treeId: "tree"), select: true)

        #expect(stack.session.resolvedTapRequests(catalog: [entry]).count == 1)

        // First claim for this connectionId returns the tapped book; second claim returns empty.
        let firstPicks = stack.session.claimAutoInstallsIfReady(catalog: [entry])
        #expect(firstPicks.map(\.entry) == [entry])
        #expect(stack.session.claimAutoInstallsIfReady(catalog: [entry]).isEmpty)

        // Dismiss tap hides it in visibleTapAudioIds until replug.
        stack.session.dismissTapRequest(audioId: 209)
        #expect(stack.session.resolvedTapRequests(catalog: [entry]).isEmpty)

        // Detach + replug starts a new connectionId -> dismissals reset and guard allows claiming again.
        stack.session.clearConnection()
        _ = try stack.session.record(snapshot: try stack.storage.scanPen(treeId: "tree"), select: true)
        #expect(stack.session.resolvedTapRequests(catalog: [entry]).count == 1)
        let afterReplug = stack.session.claimAutoInstallsIfReady(catalog: [entry])
        #expect(afterReplug.map(\.entry) == [entry])
    }

    // MARK: - SecureHttpTransport: Real URLSession Redirect Allowlist, Auth Stripping, 304, Streaming & Cancel

    @Test func secureHttpTransportEnforcesRedirectAllowlistAuthAndConditionalGet() throws {
        // 1. Disallowed initial URL rejected before hitting URLSession
        let defaultTransport = SecureHttpTransport()
        #expect(throws: HttpTransportError.disallowedUrl("https://evil.example/db/tiptoi2.csv")) {
            _ = try defaultTransport.get(url: "https://evil.example/db/tiptoi2.csv", maxBytes: 1024, allowUrl: Catalog.allowedUrl)
        }
        #expect(throws: HttpTransportError.disallowedUrl("http://cdn.ravensburger.de/db/tiptoi2.csv")) {
            _ = try defaultTransport.get(url: "http://cdn.ravensburger.de/db/tiptoi2.csv", maxBytes: 1024, allowUrl: Catalog.allowedUrl)
        }

        // 2. Redirect to non-allowlisted host is BLOCKED by URLSessionTaskDelegate!
        MockURLProtocol.withMockHandler({ request in
            let url = request.url!
            let resp = HTTPURLResponse(
                url: url,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": "https://evil.example/steal.gme"]
            )!
            return (resp, Data())
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            #expect(throws: HttpTransportError.disallowedRedirect("https://evil.example/steal.gme")) {
                _ = try transport.get(
                    url: "https://cdn.ravensburger.de/db/applications/Book.gme",
                    maxBytes: 1024,
                    allowUrl: Catalog.allowedUrl
                )
            }
            // Only the initial allowlisted request was sent; evil.example was NEVER contacted!
            #expect(MockURLProtocol.observedRequests.map { $0.url?.host } == ["cdn.ravensburger.de"])
            #expect(MockURLProtocol.observedRequests[0].value(forHTTPHeaderField: "User-Agent") == SecureHttpTransport.userAgent)
        }

        // 3. Redirect to HTTP downgrade on same host is BLOCKED!
        MockURLProtocol.withMockHandler({ request in
            let resp = HTTPURLResponse(
                url: request.url!,
                statusCode: 301,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": "http://cdn.ravensburger.de/db/applications/Book.gme"]
            )!
            return (resp, Data())
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            #expect(throws: HttpTransportError.disallowedRedirect("http://cdn.ravensburger.de/db/applications/Book.gme")) {
                _ = try transport.get(
                    url: "https://cdn.ravensburger.de/db/applications/Book.gme",
                    maxBytes: 1024,
                    allowUrl: Catalog.allowedUrl
                )
            }
        }

        // 4. Authorized request refuses ANY redirect (never forwards Authorization header!)
        MockURLProtocol.withMockHandler({ request in
            let resp = HTTPURLResponse(
                url: request.url!,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": "https://cdn.ravensburger.de/db/applications/Other.gme"]
            )!
            return (resp, Data())
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            #expect(throws: HttpTransportError.authRedirectRefused) {
                _ = try transport.conditionalGet(
                    url: "https://cdn.ravensburger.de/db/applications/Book.gme",
                    maxBytes: 1024,
                    allowUrl: Catalog.allowedUrl,
                    ifModifiedSince: nil,
                    authorization: "Bearer secret",
                    cancel: NoopCancellationCheck.none
                )
            }
            #expect(MockURLProtocol.observedRequests.count == 1)
        }

        // 5. Allowlisted redirect hop succeeds with static User-Agent AND If-Modified-Since 304 works
        try MockURLProtocol.withMockHandler({ request in
            let url = request.url!
            if url.path.hasSuffix("/Old.gme") {
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 302,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Location": "https://cdn.ravensburger.de/db/applications/New.gme"]
                )!
                return (resp, Data())
            }
            if request.value(forHTTPHeaderField: "If-Modified-Since") == "Wed, 04 Dec 2026 00:00:00 GMT" {
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 304,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Last-Modified": "Wed, 04 Dec 2026 00:00:00 GMT"]
                )!
                return (resp, Data())
            }
            let resp = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Last-Modified": "Wed, 04 Dec 2026 00:00:00 GMT"]
            )!
            return (resp, Data("hello".utf8))
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            let redirected = try transport.conditionalGet(
                url: "https://cdn.ravensburger.de/db/applications/Old.gme",
                maxBytes: 1024,
                allowUrl: Catalog.allowedUrl
            )
            #expect(redirected.body == Data("hello".utf8))
            #expect(redirected.lastModified == "Wed, 04 Dec 2026 00:00:00 GMT")
            #expect(MockURLProtocol.observedRequests.count == 2)
            #expect(MockURLProtocol.observedRequests.allSatisfy { $0.value(forHTTPHeaderField: "User-Agent") == SecureHttpTransport.userAgent })

            let notModified = try transport.conditionalGet(
                url: "https://api.tiptoi.ravensburger.com/api/v2/catalog/de_DE",
                maxBytes: 1024,
                allowUrl: PublisherUrls.catalog,
                ifModifiedSince: "Wed, 04 Dec 2026 00:00:00 GMT"
            )
            #expect(notModified.notModified == true)
            #expect(notModified.body.isEmpty)
        }

        // 6. downloadAndVerifyGme verifies header + checksum and rejects corrupt payload
        let root = try makeTempDir("http-gme")
        defer { try? FileManager.default.removeItem(at: root) }
        let goodBytes = InMemoryPenVolume.gme(productId: 44, size: 1024)
        var badBytes = goodBytes
        badBytes[30] = badBytes[30] &+ 1
        let entry = CatalogEntry(id: 44, version: "1", url: "https://files.tiptoi.ravensburger.cloud/applications/Good.gme", filename: "Good.gme", size: Int64(goodBytes.count))

        try MockURLProtocol.withMockHandler({ request in
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (resp, goodBytes)
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            let dest = root.appendingPathComponent("Good.gme")
            let result = try transport.downloadAndVerifyGme(entry: entry, destination: dest)
            #expect(result.id == 44)
            #expect(try Data(contentsOf: dest) == goodBytes)
        }

        let corruptBytes = badBytes
        MockURLProtocol.withMockHandler({ request in
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (resp, corruptBytes)
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            let dest = root.appendingPathComponent("Corrupt.gme")
            #expect(throws: GmeError.checksumMismatch) {
                _ = try transport.downloadAndVerifyGme(entry: entry, destination: dest)
            }
            #expect(!FileManager.default.fileExists(atPath: dest.path))
        }

        // 7. Cooperative cancellation mid-download stream aborts URLSession and deletes partial file
        let largePayload = InMemoryPenVolume.gme(productId: 44, size: 96 * 1024)
        MockURLProtocol.withMockHandler({ request in
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (resp, largePayload)
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            let dest = root.appendingPathComponent("Canceled.gme")
            let token = TransferCancelToken()
            #expect(throws: TransferCancelledError()) {
                try transport.downloadToFile(
                    url: entry.url,
                    destination: dest,
                    expectedSize: Int64(largePayload.count),
                    maxBytes: Int64(largePayload.count),
                    allowUrl: Catalog.allowedUrl,
                    cancel: token,
                    progress: { bytes in
                        if bytes > 0 {
                            token.cancel()
                        }
                    }
                )
            }
            #expect(!FileManager.default.fileExists(atPath: dest.path))
        }
    }

    @Test func phoneStorageStoreDefaultsToTransferOnlyCleansPartFilesAndPreservesBackupsOnClearDownloads() throws {
        let root = try makeTempDir("phone-storage-store")
        defer { try? FileManager.default.removeItem(at: root) }

        let prefs = InMemoryPreferences()
        let freshStore = PhoneStorageStore(directory: root, preferences: prefs, hasExistingUserState: false)
        #expect(freshStore.state.value.audioRetention == .transferOnly)
        #expect(prefs.string(forKey: PhoneStorageStore.audioRetentionKey) == AudioRetention.transferOnly.rawValue)

        let bytes = InMemoryPenVolume.gme(productId: 53)
        let entry = CatalogEntry(id: 53, version: "1", url: "https://cdn.ravensburger.de/db/applications/Book.gme", filename: "Book.gme", size: Int64(bytes.count))
        try bytes.write(to: freshStore.cacheURL(for: entry))
        let stalePart = freshStore.downloads.appendingPathComponent("interrupted.part")
        try Data("partial".utf8).write(to: stalePart)
        let staleTemp = freshStore.temporary.appendingPathComponent("temp.part")
        try Data("temp".utf8).write(to: staleTemp)

        let backupDir = freshStore.backups.directory.appendingPathComponent("b1", isDirectory: true)
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        let backup = RemovalBackup(
            directory: backupDir,
            filename: entry.filename,
            size: entry.size,
            audioId: entry.id,
            sourceDate: nil,
            fingerprint: String(repeating: "a", count: 64),
            sha256: GmeFormat.sha256Hex(bytes),
            savedAt: 123
        )
        try bytes.write(to: backup.file)
        try backup.saveManifest()

        freshStore.load()
        #expect(!FileManager.default.fileExists(atPath: stalePart.path))
        #expect(!FileManager.default.fileExists(atPath: staleTemp.path))
        #expect(freshStore.isCached(entry))
        #expect(!freshStore.isCached(entry, demoMode: true))
        #expect(freshStore.state.value.backups.count == 1)
        #expect(freshStore.state.value.audioUsage.downloads == entry.size)

        // clearDownloads deletes downloads while preserving verified removal backups
        try freshStore.clearDownloads()
        #expect(!freshStore.isCached(entry))
        #expect(freshStore.state.value.audioUsage.downloads == 0)
        #expect(freshStore.state.value.backups.count == 1)
        #expect(FileManager.default.fileExists(atPath: backup.file.path))
    }

    // MARK: - CoverCache, CoverOverrides, LibraryStore, PhoneStorageStore

    @Test func coverCacheAndCoverOverridesRespectBoundsAndIsolation() throws {
        let root = try makeTempDir("covers")
        defer { try? FileManager.default.removeItem(at: root) }

        let transport = StubHttpTransport()
        let img1 = Data(repeating: 0x11, count: 600)
        let img2 = Data(repeating: 0x22, count: 600)
        let url1 = "https://ravensburger.cloud/images/produktseiten/210/1.jpg"
        let url2 = "https://ravensburger.cloud/images/produktseiten/210/2.jpg"
        transport.setPayload(img1, for: url1)
        transport.setPayload(img2, for: url2)

        // Tight memory (900 B) and disk (900 B) budgets verify eviction.
        let cache = CoverCache(
            directory: root.appendingPathComponent("covers", isDirectory: true),
            transport: transport,
            memoryBudgetBytes: 900,
            diskBudgetBytes: 900,
            validator: { !$0.isEmpty }
        )

        #expect(throws: CoverCacheError.disallowedUrl("https://evil.example/images/1.jpg")) {
            _ = try cache.imageData(for: "https://evil.example/images/1.jpg")
        }
        #expect(try cache.imageData(for: url1) == img1)
        #expect(cache.currentMemoryBytes == 600)
        #expect(try cache.imageData(for: url2) == img2)
        #expect(cache.currentMemoryBytes == 600) // img1 evicted from RAM
        #expect(cache.cachedInMemory(url: url1) == nil)
        #expect(cache.cachedInMemory(url: url2) == img2)

        // CoverOverrides hashes normalized filename, enforces maxBytes <= 512 KiB, cleans .part files, bumps generation.
        struct PassThroughCodec: CoverPhotoCodec {
            func encode(sourceURL: URL, maxDimension _: Int, quality _: Int) throws -> Data {
                try Data(contentsOf: sourceURL)
            }
        }
        let overridesDir = root.appendingPathComponent("cover-overrides", isDirectory: true)
        try FileManager.default.createDirectory(at: overridesDir, withIntermediateDirectories: true)
        let stalePart = overridesDir.appendingPathComponent("cover-input-stale.part")
        try Data("stale".utf8).write(to: stalePart)

        let overrides = CoverOverrides(directory: overridesDir, codec: PassThroughCodec(), maxBytes: 1024, maxInputBytes: 2048)
        overrides.load()
        #expect(!FileManager.default.fileExists(atPath: stalePart.path))

        let savedURL = try overrides.setOverride(filename: "  My_Custom.GME  ", data: Data(repeating: 0xAA, count: 512))
        let expectedKey = try overrides.key(for: "my_custom.gme")
        #expect(savedURL.lastPathComponent == "\(expectedKey).jpg")
        let photo1 = try #require(overrides.overridePhoto(for: "my_custom.gme"))
        #expect(photo1.url == savedURL)

        // Replacing bumps generation even with same timestamp
        _ = try overrides.setOverride(filename: "my_custom.gme", data: Data(repeating: 0xBB, count: 256))
        let photo2 = try #require(overrides.overridePhoto(for: "MY_CUSTOM.GME"))
        #expect(photo2.generation > photo1.generation)

        // Oversized output rejected without overwriting existing override
        #expect(throws: CoverOverridesError.photoCouldNotFitBounds) {
            _ = try overrides.setOverride(filename: "my_custom.gme", data: Data(repeating: 0xCC, count: 1500))
        }
        #expect(try Data(contentsOf: savedURL) == Data(repeating: 0xBB, count: 256))

        #expect(try overrides.removeOverride(filename: "my_custom.gme") == true)
        #expect(!overrides.hasOverride(for: "my_custom.gme"))
    }

    private func hostedCatalog(_ language: CatalogLanguage, filename: String, size: Int = 64) -> Data {
        Data("""
        {
          "schemaVersion": 1, "locale": "\(language.code)",
          "files": [
            {"audioId": 248, "filename": "\(filename)", "version": "1",
              "url": "https://files.tiptoi.ravensburger.cloud/applications/\(filename)", "sizeBytes": \(size)}
          ],
          "products": [
            {"article": "49230", "title": "\(language.code)", "files": [{"filename": "\(filename)"}]}
          ]
        }
        """.utf8)
    }

    @Test(arguments: ["Fig_FR.gme", "Shared.gme"])
    func languageVariantsCountEveryCachedFeedBeforeMerging(secondFrenchFile: String) throws {
        let stack = try AppStack()
        defer { stack.cleanup() }
        let de = hostedCatalog(.de, filename: "Shared.gme")
        var fr = try #require(JSONSerialization.jsonObject(with: hostedCatalog(.fr, filename: "Shared.gme")) as? [String: Any])
        let companion = try #require(JSONSerialization.jsonObject(with: hostedCatalog(.fr, filename: secondFrenchFile)) as? [String: Any])
        fr["files"] = try #require(fr["files"] as? [Any]) + #require(companion["files"] as? [Any])
        stack.transport.setPayload(de, for: PublisherUrls.catalogIndexUrl(for: .de))
        stack.transport.setPayload(try JSONSerialization.data(withJSONObject: fr), for: PublisherUrls.catalogIndexUrl(for: .fr))
        _ = try stack.library.refresh()

        func checkCachedFeeds() {
            let feeds = stack.library.state.value.cachedEntriesByLanguage
            #expect(feeds[.de]?.map(\.filename) == ["Shared.gme"])
            #expect(feeds[.fr]?.map(\.filename).sorted() == ["Shared.gme", secondFrenchFile].sorted())
            #expect(stack.library.cachedCatalog.map(\.filename) == (secondFrenchFile == "Shared.gme" ? ["Shared.gme"] : ["Shared.gme", secondFrenchFile]))
            #expect(CatalogLanguageVariants.variants(audioId: 248, cachedEntriesByLanguage: feeds).isEmpty)
        }
        checkCachedFeeds()
        stack.library.load(languages: [.de])
        checkCachedFeeds()
    }

    @Test func hostedCatalogCachesOfflineAndRevalidatesAtTwentyFourHours() throws {
        let root = try makeTempDir("hosted-catalog-ttl")
        defer { try? FileManager.default.removeItem(at: root) }
        let now = LockedBox<Int64>(1_700_000_000_000)
        let initialTime = now.withLock { $0 }
        let ttl: Int64 = 24 * 60 * 60 * 1000
        let bytes = hostedCatalog(.fr, filename: "Saisons.gme")
        let url = PublisherUrls.catalogIndexUrl(for: .fr)
        let etag = "W/\"catalog-1\""
        let lastModified = "Fri, 04 Dec 2026 13:56:22 GMT"
        let file = root.appendingPathComponent("catalog-v1-fr_FR.json")
        let validatorFile = root.appendingPathComponent("catalog-v1-meta-fr_FR.json")

        try MockURLProtocol.withMockHandler({ request in
            guard request.url?.absoluteString == url else {
                return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
            }
            let unchanged = request.value(forHTTPHeaderField: "If-None-Match") == etag
            let headers = unchanged ? [:] : ["ETag": etag, "Last-Modified": lastModified]
            let response = HTTPURLResponse(
                url: request.url!, statusCode: unchanged ? 304 : 200, httpVersion: "HTTP/1.1", headerFields: headers
            )!
            return (response, unchanged ? Data() : bytes)
        }) { config in
            func frenchRequests() -> [URLRequest] {
                MockURLProtocol.observedRequests.filter { $0.url?.absoluteString == url }
            }
            let transport: any HttpTransport = SecureHttpTransport(configuration: config)
            func makeLibrary() -> LibraryStore {
                LibraryStore(
                    directory: root,
                    metadata: BookMetadataStore(directory: root.appendingPathComponent("book-metadata"), transport: transport),
                    transport: transport,
                    nowMs: { now.withLock { $0 } }
                )
            }
            func validator() throws -> [String: Any] {
                try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: validatorFile)) as? [String: Any])
            }

            let first = makeLibrary()
            first.load(languages: [.fr])
            #expect(MockURLProtocol.observedRequests.isEmpty)
            #expect(try first.refreshIfStale().unavailable.isEmpty)
            let initial = try #require(first.catalog.first)
            #expect(initial.filename == "Saisons.gme")
            #expect(first.entryLanguage(initial) == .fr)
            #expect(first.book(filename: initial.filename, id: initial.id)?.title == "fr_FR")
            #expect(try Data(contentsOf: file) == bytes)
            let saved = try validator()
            #expect(saved["url"] as? String == url)
            #expect(saved["etag"] as? String == etag)
            #expect(saved["lastModified"] as? String == lastModified)
            #expect(saved["sha256"] as? String == GmeFormat.sha256Hex(bytes))
            #expect(saved["checkedAtMs"] as? Int64 == initialTime)
            #expect(frenchRequests().count == 1)
            #expect(frenchRequests()[0].value(forHTTPHeaderField: "If-None-Match") == nil)

            let restarted = makeLibrary()
            restarted.load(languages: [.fr])
            #expect(restarted.catalog == [initial])
            #expect(restarted.book(filename: initial.filename, id: initial.id)?.title == "fr_FR")
            #expect(frenchRequests().count == 1)

            now.withLock { $0 = initialTime + ttl - 1 }
            #expect(try restarted.refreshIfStale().unavailable.isEmpty)
            #expect(frenchRequests().count == 1)
            now.withLock { $0 = initialTime + ttl + 1 }
            #expect(try restarted.refreshIfStale().unavailable.isEmpty)
            #expect(frenchRequests().count == 2)
            #expect(try validator()["checkedAtMs"] as? Int64 == initialTime + ttl + 1)
            #expect(try Data(contentsOf: file) == bytes)

            now.withLock { $0 = initialTime + ttl + 2 }
            #expect(try restarted.refresh(languages: [.fr], force: true).unavailable.isEmpty)
            #expect(frenchRequests().count == 3)
            #expect(try validator()["checkedAtMs"] as? Int64 == initialTime + ttl + 2)
            #expect(try Data(contentsOf: file) == bytes)
            for request in frenchRequests().dropFirst() {
                #expect(request.url?.absoluteString == url)
                #expect(request.value(forHTTPHeaderField: "If-None-Match") == etag)
                #expect(request.value(forHTTPHeaderField: "If-Modified-Since") == lastModified)
            }

            // A changed payload on disk invalidates both validators for a forced request.
            try Data("changed bytes".utf8).write(to: file)
            #expect(try restarted.refresh(force: true).unavailable.isEmpty)
            #expect(frenchRequests().count == 4)
            #expect(frenchRequests().last?.value(forHTTPHeaderField: "If-None-Match") == nil)
            #expect(frenchRequests().last?.value(forHTTPHeaderField: "If-Modified-Since") == nil)
            #expect(try Data(contentsOf: file) == bytes)
        }
    }

    @Test func etagAloneAllows304AndInvalidTagsAreIgnored() throws {
        let url = PublisherUrls.catalogIndexUrl(for: .nl)
        let etag = "\"catalog-nl\""
        try MockURLProtocol.withMockHandler({ request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 304, httpVersion: "HTTP/1.1", headerFields: ["ETag": etag])!
            return (response, Data())
        }) { config in
            let transport: any HttpTransport = SecureHttpTransport(configuration: config)
            let response = try transport.conditionalGet(url: url, maxBytes: 1024, ifNoneMatch: etag)
            #expect(response.notModified)
            #expect(response.body.isEmpty)
            #expect(response.etag == etag)
            #expect(MockURLProtocol.observedRequests.last?.value(forHTTPHeaderField: "If-None-Match") == etag)

            #expect(throws: HttpTransportError.unexpectedStatusCode(304)) {
                _ = try transport.conditionalGet(url: url, maxBytes: 1024, ifNoneMatch: "tag\r\nInjected: yes")
            }
            #expect(MockURLProtocol.observedRequests.last?.value(forHTTPHeaderField: "If-None-Match") == nil)
        }
        #expect(PublisherUrls.validEtag(String(repeating: "a", count: 128)))
        #expect(!PublisherUrls.validEtag(String(repeating: "a", count: 129)))
        #expect(!PublisherUrls.validEtag("é"))
        #expect(!PublisherUrls.validEtag(""))
    }

    @Test func germanFallbackPreservesHostedCacheOnFailureAndReplacesItOnSuccess() throws {
        let root = try makeTempDir("hosted-catalog-german-fallback")
        defer { try? FileManager.default.removeItem(at: root) }
        let hostedUrl = PublisherUrls.catalogIndexUrl(for: .de)
        let hosted = hostedCatalog(.de, filename: "Hosted.gme")
        let hostedFile = root.appendingPathComponent("catalog-v1-de_DE.json")
        let csv = Data("248,1,https://cdn.ravensburger.de/db/applications/Seasons.gme,Seasons,64\n".utf8)
        let direct = Data("""
        {"products":[{"id":"49230","name":"Jahreszeiten","gameFiles":[{"fileName":"Seasons.gme"}]}]}
        """.utf8)

        let transport = StubHttpTransport()
        transport.setPayload(hosted, for: hostedUrl)
        let metadataDirectory = root.appendingPathComponent("book-metadata")
        let library = LibraryStore(
            directory: root, metadata: BookMetadataStore(directory: metadataDirectory, transport: transport),
            transport: transport
        )
        #expect(try library.refresh().unavailable.isEmpty)
        #expect(library.catalog.map(\.filename) == ["Hosted.gme"])

        _ = transport.state.withLock { $0.payloads.removeValue(forKey: hostedUrl) }
        transport.setPayload(csv, for: Catalog.url)
        #expect(try library.refresh().unavailable == [.de])
        #expect(library.state.value.unavailableCatalogs == [.de])
        #expect(library.catalog.map(\.filename) == ["Hosted.gme"])
        #expect(library.book(filename: "Hosted.gme", id: 248)?.title == "de_DE")
        #expect(try Data(contentsOf: hostedFile) == hosted)

        transport.setPayload(direct, for: PublisherUrls.catalog)
        #expect(try library.refresh().unavailable.isEmpty)
        #expect(library.state.value.unavailableCatalogs.isEmpty)
        #expect(library.catalog.map(\.filename) == ["Seasons.gme"])
        #expect(library.book(filename: "Seasons.gme", id: 248)?.title == "Jahreszeiten")
        #expect(!FileManager.default.fileExists(atPath: hostedFile.path))
        #expect(try Data(contentsOf: root.appendingPathComponent("catalog.csv")) == csv)
        #expect(try Data(contentsOf: metadataDirectory.appendingPathComponent("catalog.json")) == direct)
        #expect(transport.state.withLock { $0.downloadRequests } == [Catalog.url, Catalog.url])
        #expect(transport.state.withLock { $0.conditionalRequests.map(\.url) }
            .filter { $0 == hostedUrl || $0 == PublisherUrls.catalog } ==
            [hostedUrl, hostedUrl, PublisherUrls.catalog, hostedUrl, PublisherUrls.catalog])

        let offline = StubHttpTransport()
        let restarted = LibraryStore(
            directory: root, metadata: BookMetadataStore(directory: metadataDirectory, transport: offline),
            transport: offline
        )
        restarted.load()
        #expect(restarted.catalog == library.catalog)
        #expect(restarted.book(filename: "Seasons.gme", id: 248)?.title == "Jahreszeiten")
        #expect(try restarted.refreshIfStale().unavailable.isEmpty)
        #expect(offline.state.withLock { $0.conditionalRequests.allSatisfy { $0.url != hostedUrl } && $0.downloadRequests.isEmpty })
    }

    @Test func backgroundChecksStaySilentAndSkipUnrequestedActiveLanguages() throws {
        let root = try makeTempDir("hosted-catalog-silent")
        defer { try? FileManager.default.removeItem(at: root) }
        let french = PublisherUrls.catalogIndexUrl(for: .fr)
        let italian = PublisherUrls.catalogIndexUrl(for: .it)
        try hostedCatalog(.fr, filename: "Saisons.gme").write(to: root.appendingPathComponent("catalog-v1-fr_FR.json"))
        let transport = StubHttpTransport()
        let library = LibraryStore(
            directory: root, metadata: BookMetadataStore(directory: root.appendingPathComponent("book-metadata"), transport: transport),
            transport: transport
        )
        library.load(languages: [.fr, .it])

        #expect(library.hasCachedCatalog)
        #expect(library.hasStaleCatalog())
        #expect(try library.refreshIfStale(languages: [.fr]).unavailable == [.fr])
        #expect(library.state.value.unavailableCatalogs.isEmpty)
        #expect(library.catalog.map(\.filename) == ["Saisons.gme"])
        #expect(library.state.value.activeLanguages == [.fr, .it])

        library.setActiveLanguages([.it])
        #expect(try library.refreshIfStale(languages: [.fr]) == CatalogRefresh(refreshed: [], unavailable: []))
        library.setDemo(true)
        #expect(try library.refreshIfStale() == CatalogRefresh(refreshed: [], unavailable: []))
        let requests = transport.state.withLock { $0.conditionalRequests.map(\.url) }
        #expect(requests == [french, PublisherUrls.catalogIndexUrl(for: .de),
                             PublisherUrls.catalogIndexUrl(for: .nl), PublisherUrls.catalogIndexUrl(for: .ru)] +
                CatalogLanguage.allCases.filter { $0 != .it }.map(PublisherUrls.catalogIndexUrl(for:)))

        library.setDemo(false)
        #expect(try library.refresh(force: true).unavailable == [.it])
        #expect(library.state.value.unavailableCatalogs == [.it])
        #expect(transport.state.withLock { $0.conditionalRequests.map(\.url) }.dropFirst(requests.count).first == italian)
    }

    @Test func hostedCatalogRejectsRedirectToAnotherLocale() throws {
        let root = try makeTempDir("hosted-catalog-redirect")
        defer { try? FileManager.default.removeItem(at: root) }
        let french = PublisherUrls.catalogIndexUrl(for: .fr)
        let dutch = PublisherUrls.catalogIndexUrl(for: .nl)
        try MockURLProtocol.withMockHandler({ request in
            let isFrench = request.url?.absoluteString == french
            let response = HTTPURLResponse(
                url: request.url!, statusCode: isFrench ? 302 : 404, httpVersion: "HTTP/1.1",
                headerFields: isFrench ? ["Location": dutch] : nil
            )!
            return (response, Data())
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            let library = LibraryStore(
                directory: root,
                metadata: BookMetadataStore(directory: root.appendingPathComponent("book-metadata"), transport: transport),
                transport: transport
            )
            let unavailable = try library.refresh(languages: [.fr]).unavailable
            #expect(unavailable == [.fr])
            #expect(library.catalog.isEmpty)
            let requests = MockURLProtocol.observedRequests.compactMap { $0.url?.absoluteString }
            #expect(requests == [french] + CatalogLanguage.allCases.filter { $0 != .fr }.map(PublisherUrls.catalogIndexUrl(for:)))
        }
    }

    @Test func inactiveCatalogWarmsAndRevalidatesWithoutChangingBrowsingOrTapResolution() throws {
        let root = try makeTempDir("hosted-catalog-cross-locale")
        defer { try? FileManager.default.removeItem(at: root) }
        let french = PublisherUrls.catalogIndexUrl(for: .fr)
        let dutch = PublisherUrls.catalogIndexUrl(for: .nl)
        let frenchBytes = hostedCatalog(.fr, filename: "Saisons.gme")
        let dutchBytes = hostedCatalog(.nl, filename: "Seizoenen.gme")
        let etag = #"W/"french""#
        let now = LockedBox<Int64>(1_700_000_000_000)
        try MockURLProtocol.withMockHandler({ request in
            let url = request.url!
            let status: Int
            let data: Data
            let headers: [String: String]
            switch url.absoluteString {
            case french:
                let revalidating = request.value(forHTTPHeaderField: "If-None-Match") == etag
                status = revalidating ? 304 : 200
                data = revalidating ? Data() : frenchBytes
                headers = ["ETag": etag]
            case dutch:
                status = 200
                data = dutchBytes
                headers = [:]
            default:
                status = 503
                data = Data()
                headers = [:]
            }
            return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!, data)
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            let library = LibraryStore(
                directory: root,
                metadata: BookMetadataStore(directory: root.appendingPathComponent("book-metadata"), transport: transport),
                transport: transport, nowMs: { now.withLock { $0 } }
            )
            library.load(languages: [.nl])
            #expect(try library.refresh() == CatalogRefresh(refreshed: [.nl], unavailable: []))
            #expect(library.state.value.activeLanguages == [.nl])
            #expect(library.state.value.unavailableCatalogs.isEmpty)
            let active = try #require(library.catalog.first)
            let inactive = try #require(library.catalogEntry(filename: "SAISONS.GME", id: 248))
            #expect(library.catalog == [active])
            #expect(library.state.value.entryLanguages == [active: .nl])
            #expect(library.state.value.cachedEntryLanguages == [active: .nl, inactive: .fr])
            #expect(library.cachedCatalog == [inactive, active])
            #expect(library.book(filename: inactive.filename, id: 248)?.title == "fr_FR")
            #expect(resolveTapRequests(audioIds: [248], catalog: library.catalog, installedFiles: []) ==
                [.ready(audioId: 248, entry: active)])
            let requestOrder = MockURLProtocol.observedRequests.compactMap { $0.url?.absoluteString }
            #expect(requestOrder == [dutch] + CatalogLanguage.allCases.filter { $0 != .nl }.map(PublisherUrls.catalogIndexUrl(for:)))

            library.load(languages: [.nl])
            #expect(library.state.value.cachedEntryLanguages == [active: .nl, inactive: .fr])
            #expect(try library.refreshIfStale().unavailable.isEmpty)
            #expect(MockURLProtocol.observedRequests.filter { $0.url?.absoluteString == french }.count == 1)
            now.withLock { $0 += LibraryStore.catalogTTL }
            #expect(try library.refreshIfStale() == CatalogRefresh(refreshed: [.nl], unavailable: []))
            let frenchRequests = MockURLProtocol.observedRequests.filter { $0.url?.absoluteString == french }
            #expect(frenchRequests.count == 2)
            #expect(frenchRequests.last?.value(forHTTPHeaderField: "If-None-Match") == etag)
            #expect(library.state.value.unavailableCatalogs.isEmpty)
            #expect(library.state.value.cachedEntryLanguages == [active: .nl, inactive: .fr])
        }
    }

    @Test func libraryStoreRefreshesCsvAndCatalogAndEnforcesPageFreshness() throws {
        let root = try makeTempDir("library-store")
        defer { try? FileManager.default.removeItem(at: root) }

        let transport = StubHttpTransport()
        let csv = "248,20250813,https://cdn.ravensburger.de/db/applications/Seasons.gme,Seasons,64\n"
        let catalogJson = """
        {"products":[{"id":"49230","name":"Die Jahreszeiten","images":[{"dimension":"210","url":"https://ravensburger.cloud/images/produktseiten/210/49230.jpg"}],"gameFiles":[{"id":"459","fileName":"Seasons.gme"}]}]}
        """
        let pdpHtml = """
        <html><head><script type="application/ld+json">{"@type":"Product","mpn":"49230","isbn":"978-3-473-49230-5"}</script></head><body><div>Anzahl der Seiten</div><div>16</div></body></html>
        """
        transport.setPayload(Data(csv.utf8), for: Catalog.url)
        transport.setPayload(Data(catalogJson.utf8), for: PublisherUrls.catalog)
        transport.setPayload(Data(pdpHtml.utf8), for: "https://www.ravensburger.de/de-DE/pdp/49230")

        let metadata = BookMetadataStore(directory: root.appendingPathComponent("book-metadata"), transport: transport)
        let library = LibraryStore(directory: root, metadata: metadata, transport: transport)

        let unavailable = try library.refresh(languages: [.de, .fr]).unavailable
        #expect(unavailable == [.fr])
        #expect(library.catalog.count == 1)
        let book = try #require(library.book(filename: "Seasons.gme", id: 248))
        #expect(book.title == "Die Jahreszeiten")
        // Observed audio ID mismatch gets no publisher metadata
        #expect(library.book(filename: "Seasons.gme", id: 999) == nil)
        #expect(library.book(filename: "Seasons.gme", id: 14999) == nil)

        // Fetch publisher page on demand -> 7-day freshness cached on disk
        let t0: Int64 = 1_700_000_000_000
        let details = try #require(library.fetchPublisherDetailsIfNeeded(for: book, now: t0))
        #expect(details.isbn == "978-3-473-49230-5")
        #expect(details.pages == 16)
        #expect(metadata.pageFresh(article: "49230", now: t0 + 6 * 86_400_000))
        #expect(!metadata.pageFresh(article: "49230", now: t0 + 7 * 86_400_000))

        // Reload offline from disk into a fresh store with zero network calls
        let offlineMetadata = BookMetadataStore(directory: root.appendingPathComponent("book-metadata"), transport: StubHttpTransport())
        let offlineLibrary = LibraryStore(directory: root, metadata: offlineMetadata, transport: StubHttpTransport())
        offlineLibrary.load()
        #expect(offlineLibrary.catalog.count == 1)
        #expect(offlineLibrary.book(filename: "Seasons.gme", id: 248)?.article == "49230")
        #expect(offlineMetadata.page(article: "49230")?.isbn == "978-3-473-49230-5")
    }

    // MARK: - Review Fix Regression Tests

    @Test func clearAllWaitsDuringInFlightRemovalSoPenDeletionAlwaysHasSurvivingBackup() throws {
        let stack = try AppStack(retention: .transferOnly)
        defer { stack.cleanup() }

        let bookBytes = InMemoryPenVolume.gme(productId: 333, size: 16 * 1024)
        stack.pen.put(name: "SafeRemove.gme", bytes: bookBytes, modifiedAt: 900)
        let snap = try stack.storage.scanPen(treeId: "tree")
        _ = try stack.session.record(snapshot: snap, select: true)
        let targetFile = try #require(snap.files.first(where: { $0.name == "SafeRemove.gme" }))

        let atDelete = DispatchSemaphore(value: 0)
        let allowDelete = DispatchSemaphore(value: 0)
        let clearStarted = DispatchSemaphore(value: 0)
        let clearFinished = DispatchSemaphore(value: 0)
        let clearCompletedBeforeDelete = LockedBox(false)
        let backupVerifiedAtDeleteInstant = LockedBox(false)

        stack.volume.beforeDelete = { _ in
            atDelete.signal()
            _ = allowDelete.wait(timeout: .now() + 5.0)
            // Verify backup is STILL intact on disk at the exact instant of pen deletion!
            let checker = RemovalBackups(directory: stack.phone.backups.directory)
            checker.load()
            if let backup = checker.all.first(where: { $0.filename == "SafeRemove.gme" }),
               let data = try? Data(contentsOf: backup.file),
               GmeFormat.sha256Hex(data) == GmeFormat.sha256Hex(bookBytes),
               FileManager.default.fileExists(atPath: backup.manifestFile.path) {
                backupVerifiedAtDeleteInstant.withLock { $0 = true }
            }
        }

        let idle = DispatchSemaphore(value: 0)
        stack.idleSignal.withLock { $0 = idle }
        let removeId = try stack.coordinator.enqueueRemove(file: targetFile)

        // Wait until removal has created + verified the phone backup and is about to delete from pen.
        wait(atDelete)

        // Concurrently invoke clearAll() from another thread while removal is in flight.
        DispatchQueue.global(qos: .userInitiated).async {
            clearStarted.signal()
            try? stack.phone.clearAll()
            clearCompletedBeforeDelete.withLock { $0 = true }
            clearFinished.signal()
        }
        wait(clearStarted)
        // Give clearAll() a moment to contend on the shared StorageOperationGate; it MUST block!
        let completedEarly = clearFinished.wait(timeout: .now() + 0.1)
        #expect(completedEarly == .timedOut)
        #expect(clearCompletedBeforeDelete.withLock { $0 } == false)

        // Release pen deletion and verify removal finishes with a surviving verified backup at delete time.
        allowDelete.signal()
        wait(idle)
        wait(clearFinished)

        #expect(backupVerifiedAtDeleteInstant.withLock { $0 } == true)
        #expect(stack.queue.state.value.recent.first(where: { $0.id == removeId })?.state == .completed)
        #expect(stack.pen.bytes(named: "SafeRemove.gme") == nil)
    }

    @Test func rapidCancelThenEnqueueAndStaleGenerationExpirationNeverClobberNewerWork() {
        // 1. Stale generation expiration callback cannot cancel newer queued/active work or end its background task.
        do {
            let hooks = RecordingExecutionHooks()
            let idle = DispatchSemaphore(value: 0)
            let gen2Started = DispatchSemaphore(value: 0)
            let gen2Release = DispatchSemaphore(value: 0)

            let queue = TransferQueue(
                executionHooks: hooks,
                cancelOnBackgroundExpiry: true,
                onActiveChanged: { running, _ in
                    if !running { idle.signal() }
                }
            )

            // Generation 1: run and finish cleanly.
            let id1 = queue.enqueue(action: "Test", filename: "Gen1.gme", title: "Gen 1") { _ in
                return "Gen 1 done"
            }
            wait(idle)
            #expect(queue.state.value.recent.first(where: { $0.id == id1 })?.state == .completed)
            let gen1Handle = hooks.state.withLock { $0.begunTasks[0].id }

            // Generation 2: start new active work and pause inside it.
            let id2 = queue.enqueue(action: "Test", filename: "Gen2.gme", title: "Gen 2") { task in
                gen2Started.signal()
                _ = gen2Release.wait(timeout: .now() + 5.0)
                try task.cancellation.checkCancelled()
                return "Gen 2 done"
            }
            let id3 = queue.enqueue(action: "Test", filename: "Gen2Queued.gme", title: "Gen 2 Queued") { _ in
                return "Gen 2 queued done"
            }
            wait(gen2Started)

            let gen2Handle = hooks.state.withLock { $0.begunTasks[1].id }

            // Fire STALE generation 1 expiration callback while generation 2 is active!
            hooks.triggerExpiration(forHandle: gen1Handle)

            // Generation 2 active + queued work must remain untouched and gen 2 background task must NOT be ended!
            #expect(queue.state.value.queued.map(\.id) == [id3])
            #expect(hooks.state.withLock { !$0.endedTasks.contains(gen2Handle) })
            #expect(hooks.state.withLock { $0.keepAwakeEvents.last == true })

            gen2Release.signal()
            wait(idle)

            #expect(queue.state.value.recent.first(where: { $0.id == id2 })?.state == .completed)
            #expect(queue.state.value.recent.first(where: { $0.id == id3 })?.state == .completed)
            let finalHooks = hooks.state.withLock { $0 }
            #expect(finalHooks.keepAwakeEvents == [true, false, true, false])
            #expect(finalHooks.endedTasks == [gen1Handle, gen2Handle])
        }

        // 2. Rapid concurrent cancel-then-enqueue delivers keepAwake and background task transitions strictly in order.
        do {
            let hooks = RecordingExecutionHooks()
            hooks.state.withLock { s in
                // Deliberately yield on idle transitions to widen any race window with concurrent enqueue.
                s.onKeepAwake = { enabled in
                    if !enabled {
                        Thread.sleep(forTimeInterval: 0.005)
                    }
                }
            }
            let worker = DispatchQueue(label: "test.rapid-cancel-enqueue")
            let gate = DispatchSemaphore(value: 0)
            let allDone = DispatchSemaphore(value: 0)
            let completedFlag = LockedBox(false)

            worker.async { _ = gate.wait(timeout: .now() + 5.0) }

            let queue = TransferQueue(
                worker: worker,
                executionHooks: hooks,
                onActiveChanged: { running, _ in
                    if !running, completedFlag.withLock({ $0 }) {
                        allDone.signal()
                    }
                }
            )

            for i in 1...10 {
                let id = queue.enqueue(action: "Test", filename: "C\(i).gme", title: "C\(i)") { _ in "Should cancel" }
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    queue.cancel(id: id)
                    group.leave()
                }
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    let nextId = queue.enqueue(action: "Test", filename: "K\(i).gme", title: "K\(i)") { _ in "Kept" }
                    queue.cancel(id: nextId)
                    group.leave()
                }
                group.wait()
            }

            let finalId = queue.enqueue(action: "Test", filename: "Final.gme", title: "Final") { _ in
                completedFlag.withLock { $0 = true }
                return "Finished"
            }
            #expect(hooks.state.withLock { $0.keepAwakeEvents.last == true })

            gate.signal()
            wait(allDone)

            #expect(queue.state.value.recent.first(where: { $0.id == finalId })?.state == .completed)
            let hookState = hooks.state.withLock { $0 }
            // keepAwakeEvents must strictly alternate true/false starting with true and ending with false!
            #expect(!hookState.keepAwakeEvents.isEmpty)
            #expect(hookState.keepAwakeEvents.first == true)
            #expect(hookState.keepAwakeEvents.last == false)
            for idx in 1..<hookState.keepAwakeEvents.count {
                #expect(hookState.keepAwakeEvents[idx] != hookState.keepAwakeEvents[idx - 1])
            }
            #expect(Set(hookState.begunTasks.map(\.id)) == Set(hookState.endedTasks))
            #expect(hookState.begunTasks.count == hookState.endedTasks.count)
        }
    }

    @Test func lateConcurrentProgressCallbackCannotMutateCompletedTransferItem() {
        let idle = DispatchSemaphore(value: 0)
        let queue = TransferQueue(onActiveChanged: { running, _ in
            if !running { idle.signal() }
        })
        let capturedTask = LockedBox<TransferTask?>(nil)

        let id = queue.enqueue(action: "Test", filename: "Race.gme", title: "Race") { task in
            capturedTask.withLock { $0 = task }
            task.progress(stage: "Working", percent: 50)
            return "Finalized"
        }
        wait(idle)

        // Fire late progress callbacks from another thread AFTER completion.
        let group = DispatchGroup()
        for i in 0..<20 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                capturedTask.withLock { $0 }?.progress(stage: "Late-\(i)", percent: 42)
                capturedTask.withLock { $0 }?.nameFile(filename: "Stale.gme", audioId: 999)
                group.leave()
            }
        }
        group.wait()

        let terminal = queue.state.value.recent.first(where: { $0.id == id })
        #expect(terminal?.state == .completed)
        #expect(terminal?.stage == "Finalized")
        #expect(terminal?.percent == nil)
        #expect(terminal?.filename == "Race.gme")
        #expect(queue.state.value.active == nil)
    }

    @Test func demoModeSwitchBlocksQueuedAndInFlightDownloadsBeforeCachePublication() throws {
        let bytes = InMemoryPenVolume.gme(productId: 404, size: 64 * 1024)
        let entry = CatalogEntry(
            id: 404,
            version: "1",
            url: "https://cdn.ravensburger.de/db/applications/DemoRace.gme",
            filename: "DemoRace.gme",
            size: Int64(bytes.count)
        )

        // 1. Queued download blocked when Demo mode is enabled before it starts.
        do {
            let stack = try AppStack(retention: .keep)
            defer { stack.cleanup() }
            stack.transport.setPayload(bytes, for: entry.url)

            let gateStarted = DispatchSemaphore(value: 0)
            let gateRelease = DispatchSemaphore(value: 0)
            _ = stack.queue.enqueue(action: "Hold", filename: "Hold.gme", title: "Hold") { _ in
                gateStarted.signal()
                _ = gateRelease.wait(timeout: .now() + 5.0)
                return "Released"
            }
            wait(gateStarted)

            let dlId = try stack.coordinator.enqueueDownload(entry: entry)
            stack.session.setDemo(true)

            stack.waitUntilIdle {
                gateRelease.signal()
            }

            let item = try #require(stack.queue.state.value.recent.first(where: { $0.id == dlId }))
            #expect(item.state == .failed)
            #expect(item.error == PenSessionError.demoReadOnly.localizedDescription)
            #expect(stack.transport.state.withLock { $0.downloadRequests.isEmpty })
            #expect(!stack.phone.isCached(entry, demoMode: false))
        }

        // 2. In-flight download aborted before cache publication when Demo mode turns on mid-download.
        do {
            let stack = try AppStack(retention: .keep)
            defer { stack.cleanup() }
            stack.transport.setPayload(bytes, for: entry.url)
            stack.transport.state.withLock { s in
                s.chunkHook = { _ in
                    stack.session.setDemo(true)
                }
            }

            var dlId: Int64 = 0
            try stack.waitUntilIdle {
                dlId = try stack.coordinator.enqueueDownload(entry: entry)
            }
            let item = try #require(stack.queue.state.value.recent.first(where: { $0.id == dlId }))
            #expect(item.state == .failed)
            #expect(item.error == PenSessionError.demoReadOnly.localizedDescription)
            #expect(!FileManager.default.fileExists(atPath: stack.phone.cacheURL(for: entry).path))
        }
    }

    @Test func downloadAndVerifyGmeAtomicallyReplacesExistingOfflineCopyWithoutLosingPriorOnFailure() throws {
        let root = try makeTempDir("http-atomic-replace")
        defer { try? FileManager.default.removeItem(at: root) }

        let oldBytes = InMemoryPenVolume.gme(productId: 71, size: 1024, payload: 1)
        let newBytes = InMemoryPenVolume.gme(productId: 71, size: 1024, payload: 2)
        var corruptBytes = newBytes
        corruptBytes[40] = corruptBytes[40] &+ 1

        let entry = CatalogEntry(
            id: 71,
            version: "2",
            url: "https://cdn.ravensburger.de/db/applications/Replace.gme",
            filename: "Replace.gme",
            size: Int64(newBytes.count)
        )
        let dest = root.appendingPathComponent("Replace.gme")
        try oldBytes.write(to: dest)

        // Failed/corrupt download must NEVER remove or clobber the prior offline copy.
        let badPayload = corruptBytes
        MockURLProtocol.withMockHandler({ request in
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (resp, badPayload)
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            #expect(throws: GmeError.checksumMismatch) {
                _ = try transport.downloadAndVerifyGme(entry: entry, destination: dest)
            }
        }
        #expect(try Data(contentsOf: dest) == oldBytes)

        // Verified download atomically replaces the existing file via rename + parent dir fsync.
        try MockURLProtocol.withMockHandler({ request in
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            return (resp, newBytes)
        }) { config in
            let transport = SecureHttpTransport(configuration: config)
            let result = try transport.downloadAndVerifyGme(entry: entry, destination: dest)
            #expect(result.id == 71)
        }
        #expect(try Data(contentsOf: dest) == newBytes)
        let leftover = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(leftover == ["Replace.gme"])
    }

    @Test func coverOverridesReentrantObserverCallsLoadAndRemoveWithoutDeadlockInOrder() throws {
        let root = try makeTempDir("cover-overrides-reentrant")
        defer { try? FileManager.default.removeItem(at: root) }

        struct PassThroughCodec: CoverPhotoCodec {
            func encode(sourceURL: URL, maxDimension _: Int, quality _: Int) throws -> Data {
                try Data(contentsOf: sourceURL)
            }
        }

        let overrides = CoverOverrides(directory: root, codec: PassThroughCodec(), maxBytes: 1024, maxInputBytes: 2048)
        let observed = LockedBox<[Int64]>([])
        let listenerId = overrides.revision.addListener { rev in
            observed.withLock { $0.append(rev) }
            if rev == 1 {
                // Reentrant load() from inside revision observer must not deadlock!
                overrides.load()
            } else if rev == 2 {
                // Reentrant removeOverride() from inside revision observer must not deadlock!
                _ = try? overrides.removeOverride(filename: "Reentrant.gme")
            }
        }
        defer { overrides.revision.removeListener(listenerId) }

        _ = try overrides.setOverride(filename: "Reentrant.gme", data: Data(repeating: 0x55, count: 128))

        #expect(observed.withLock { $0 } == [1, 2, 3])
        #expect(!overrides.hasOverride(for: "Reentrant.gme"))
    }

    @Test func coverCacheSkipsWritingOversizedImageAndEvictsOversizedFilesOnDisk() throws {
        let root = try makeTempDir("cover-cache-oversized")
        defer { try? FileManager.default.removeItem(at: root) }

        let coversDir = root.appendingPathComponent("covers", isDirectory: true)
        try FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)

        let transport = StubHttpTransport()
        let oversizedURL = "https://ravensburger.cloud/images/produktseiten/1024/huge.jpg"
        let normalURL = "https://ravensburger.cloud/images/produktseiten/210/small.jpg"
        let hugeBytes = Data(repeating: 0xAB, count: 1200)
        let smallBytes = Data(repeating: 0xCD, count: 400)
        transport.setPayload(hugeBytes, for: oversizedURL)
        transport.setPayload(smallBytes, for: normalURL)

        let cache = CoverCache(
            directory: coversDir,
            transport: transport,
            memoryBudgetBytes: 2048,
            diskBudgetBytes: 900,
            validator: { !$0.isEmpty }
        )

        // Pre-seed an oversized file already on disk (1500 B > 900 B budget).
        let staleOversized = coversDir.appendingPathComponent("stale-oversized.img")
        try Data(repeating: 0xEF, count: 1500).write(to: staleOversized)

        // Fetching an image larger than diskBudgetBytes returns the bytes, skips writing to disk,
        // AND evicts the pre-existing oversized file!
        let fetchedHuge = try cache.imageData(for: oversizedURL)
        #expect(fetchedHuge == hugeBytes)
        #expect(!FileManager.default.fileExists(atPath: cache.fileURL(for: oversizedURL).path))
        #expect(!FileManager.default.fileExists(atPath: staleOversized.path))

        // Fetching a normal image stores it on disk within budget.
        let fetchedSmall = try cache.imageData(for: normalURL)
        #expect(fetchedSmall == smallBytes)
        #expect(FileManager.default.fileExists(atPath: cache.fileURL(for: normalURL).path))
        let diskFiles = try FileManager.default.contentsOfDirectory(at: coversDir, includingPropertiesForKeys: [.fileSizeKey])
        let totalBytes = diskFiles.reduce(Int64(0)) { acc, url in
            acc + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        #expect(totalBytes == 400)
        #expect(totalBytes <= cache.diskBudgetBytes)
    }

    @Test func libraryStoreRefreshChecksCancelBeforePublishAndPropagatesToMetadata() throws {
        let csv = "248,20250813,https://cdn.ravensburger.de/db/applications/Seasons.gme,Seasons,64\n"
        let catalogJson = """
        {"products":[{"id":"49230","name":"Die Jahreszeiten","images":[{"dimension":"210","url":"https://ravensburger.cloud/images/produktseiten/210/49230.jpg"}],"gameFiles":[{"id":"459","fileName":"Seasons.gme"}]}]}
        """

        // 1. Cancel after CSV download completes but before CSV publish -> does not publish catalog or hit metadata.
        do {
            final class CancelAfterDownloadTransport: HttpTransport, @unchecked Sendable {
                let inner: StubHttpTransport
                let token: TransferCancelToken

                init(inner: StubHttpTransport, token: TransferCancelToken) {
                    self.inner = inner
                    self.token = token
                }

                func conditionalGet(
                    url: String,
                    maxBytes: Int,
                    allowUrl: @escaping @Sendable (String) -> Bool,
                    ifModifiedSince: String?,
                    authorization: String?,
                    cancel: any CancellationCheck
                ) throws -> PublisherResponse {
                    try inner.conditionalGet(
                        url: url,
                        maxBytes: maxBytes,
                        allowUrl: allowUrl,
                        ifModifiedSince: ifModifiedSince,
                        authorization: authorization,
                        cancel: cancel
                    )
                }

                func downloadToFile(
                    url: String,
                    destination: URL,
                    expectedSize: Int64?,
                    maxBytes: Int64,
                    allowUrl: @escaping @Sendable (String) -> Bool,
                    cancel: any CancellationCheck,
                    progress: @escaping @Sendable (Int64) -> Void
                ) throws {
                    try inner.downloadToFile(
                        url: url,
                        destination: destination,
                        expectedSize: expectedSize,
                        maxBytes: maxBytes,
                        allowUrl: allowUrl,
                        cancel: cancel,
                        progress: progress
                    )
                    // Simulate cancel arriving right after downloadToFile returns, before LibraryStore publishes CSV.
                    token.cancel()
                }
            }

            let root = try makeTempDir("library-cancel-csv")
            defer { try? FileManager.default.removeItem(at: root) }

            let token = TransferCancelToken()
            let inner = StubHttpTransport()
            inner.setPayload(Data(csv.utf8), for: Catalog.url)
            inner.setPayload(Data(catalogJson.utf8), for: PublisherUrls.catalog)
            let transport = CancelAfterDownloadTransport(inner: inner, token: token)

            let metadata = BookMetadataStore(directory: root.appendingPathComponent("book-metadata"), transport: transport)
            let library = LibraryStore(directory: root, metadata: metadata, transport: transport)
            #expect(throws: TransferCancelledError()) {
                _ = try library.refresh(languages: [.de], cancel: token)
            }
            #expect(library.catalog.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("catalog.csv").path))
            #expect(inner.state.withLock { $0.conditionalRequests.map(\.url) } == [PublisherUrls.catalogIndexUrl(for: .de)])
        }

        // 2. Cancellation during fallback metadata fetch propagates without marking the catalog unavailable.
        do {
            let root = try makeTempDir("library-cancel-meta")
            defer { try? FileManager.default.removeItem(at: root) }

            let token = TransferCancelToken()
            let transport = StubHttpTransport()
            transport.setPayload(Data(csv.utf8), for: Catalog.url)
            transport.setPayload(Data(catalogJson.utf8), for: PublisherUrls.catalog)

            let metadata = BookMetadataStore(
                directory: root.appendingPathComponent("book-metadata"),
                cancellableFetcher: { url, since, cancel in
                    token.cancel()
                    try cancel.checkCancelled()
                    return try transport.conditionalGet(
                        url: url,
                        maxBytes: BookMetadataStore.catalogLimit,
                        allowUrl: PublisherUrls.catalog,
                        ifModifiedSince: since,
                        cancel: cancel
                    )
                }
            )
            let library = LibraryStore(directory: root, metadata: metadata, transport: transport)
            #expect(throws: TransferCancelledError()) {
                _ = try library.refresh(languages: [.de], cancel: token)
            }
            #expect(metadata.books.isEmpty)
            #expect(library.state.value.unavailableCatalogs.isEmpty)
            #expect(library.catalog.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("catalog.csv").path))
        }
    }

    @Test func reentrantPhoneCleanupDuringActiveRemovalIsRejectedWhileCrossThreadStillBlocks() throws {
        let root = try makeTempDir("reentrant-cleanup-gate")
        defer { try? FileManager.default.removeItem(at: root) }

        let volume = InMemoryPenVolume()
        let pen = volume.makePen(serial: "REENT-A01")
        pen.put(name: "Seasons.gme", bytes: InMemoryPenVolume.gme(productId: 459, size: 16 * 1024))
        volume.attach(treeId: "pen", pen: pen)
        let gate = StorageOperationGate()
        let phone = PhoneStorageStore(directory: root, retention: .keep, operationGate: gate)
        let core = PenStorageCore(volume: volume, localOps: StubLocalStorageOps(), operationGate: gate)
        let snapshot = try core.scanPen(treeId: "pen")
        let target = try #require(snapshot.files.first(where: { $0.name == "Seasons.gme" }))

        let dummyDownload = phone.downloads.appendingPathComponent("Dummy.gme")
        try Data([1, 2, 3, 4]).write(to: dummyDownload)
        let dummyBackup = RemovalBackup(
            directory: phone.backups.directory.appendingPathComponent("dummy"),
            filename: "Seasons.gme",
            size: target.size,
            audioId: target.id,
            sourceDate: target.modifiedAt,
            fingerprint: snapshot.fingerprint,
            sha256: "abc",
            savedAt: 1,
            identityKey: snapshot.identity.key
        )

        let crossThreadStarted = DispatchSemaphore(value: 0)
        let crossThreadCompleted = DispatchSemaphore(value: 0)
        let crossThreadRanEarly = LockedBox(false)
        let reentrantChecked = LockedBox(false)
        let removalFinished = LockedBox(false)

        let backup = try core.removeFileWithVerifiedBackup(
            snapshot: snapshot,
            selected: target,
            backupRoot: phone.backups.directory
        ) { stage, _ in
            guard stage == PenStorageStage.recheckingPenFile,
                  reentrantChecked.withLock({ checked in
                      if checked { return false }
                      checked = true
                      return true
                  })
            else { return }

            // Same-thread reentrant cleanup/delete/clearAll MUST refuse with removalInProgress.
            #expect(throws: PhoneStorageError.removalInProgress) {
                try phone.clearAll()
            }
            #expect(throws: PhoneStorageError.removalInProgress) {
                try phone.clearDownloads()
            }
            #expect(throws: PhoneStorageError.removalInProgress) {
                try phone.deleteBackups(filename: "Seasons.gme")
            }
            #expect(throws: PhoneStorageError.removalInProgress) {
                try phone.deleteTitleBackups(confirmed: dummyBackup, entry: nil)
            }
            #expect(throws: PhoneStorageError.removalInProgress) {
                try phone.deleteDownload(dummyDownload)
            }
            #expect(FileManager.default.fileExists(atPath: dummyDownload.path))

            // Cross-thread caller MUST block until removal completes.
            DispatchQueue.global().async {
                crossThreadStarted.signal()
                try? phone.clearAll()
                if !removalFinished.withLock({ $0 }) {
                    crossThreadRanEarly.withLock { $0 = true }
                }
                crossThreadCompleted.signal()
            }
            crossThreadStarted.wait()
            Thread.sleep(forTimeInterval: 0.05)
        }
        removalFinished.withLock { $0 = true }

        #expect(reentrantChecked.withLock { $0 })
        #expect(backup.filename == "Seasons.gme")
        wait(crossThreadCompleted)
        #expect(!crossThreadRanEarly.withLock { $0 })
    }

    @Test func synchronousSnapshotObserverCancelRecordsIdleAfterBusy() {
        let worker = DispatchQueue(label: "test.sync-observer-cancel")
        let gate = DispatchSemaphore(value: 0)
        worker.async { gate.wait() }
        defer { gate.signal() }

        let hooks = RecordingExecutionHooks()
        let activeEvents = LockedBox<[Bool]>([])
        let queue = TransferQueue(
            worker: worker,
            executionHooks: hooks,
            onActiveChanged: { busy, _ in
                activeEvents.withLock { $0.append(busy) }
            }
        )

        let canceledOnce = LockedBox(false)
        let listenerId = queue.state.addListener { snapshot in
            guard let queued = snapshot.queued.first else { return }
            let shouldCancel = canceledOnce.withLock { done -> Bool in
                if done { return false }
                done = true
                return true
            }
            if shouldCancel {
                queue.cancel(id: queued.id)
            }
        }
        defer { queue.state.removeListener(listenerId) }

        _ = queue.enqueue(action: "Download", filename: "First.gme", title: "First") { _ in
            "Done"
        }

        #expect(canceledOnce.withLock { $0 })
        #expect(hooks.state.withLock { $0.keepAwakeEvents } == [true, false])
        #expect(hooks.state.withLock { $0.begunTasks.count } == 1)
        #expect(hooks.state.withLock { $0.endedTasks } == [1])
        #expect(activeEvents.withLock { $0 } == [true, false])
    }

    @Test func expirationEndBackgroundExecutionIsSerializedWithNormalTransitions() {
        final class ConcurrencyCheckingHooks: TransferExecutionHooks, @unchecked Sendable {
            struct State {
                var inFlight = 0
                var maxConcurrent = 0
                var nextHandle: UInt64 = 1
                var ended: [UInt64] = []
                var expiration: (@Sendable () -> Void)? = nil
            }

            let state = LockedBox(State())
            let inKeepAwakeFalse = DispatchSemaphore(value: 0)
            let releaseKeepAwakeFalse = DispatchSemaphore(value: 0)
            let waitOnKeepAwakeFalse = LockedBox(false)

            private func enter() {
                state.withLock { s in
                    s.inFlight += 1
                    s.maxConcurrent = max(s.maxConcurrent, s.inFlight)
                }
            }

            private func exit() {
                state.withLock { s in
                    s.inFlight -= 1
                }
            }

            func setKeepAwake(_ enabled: Bool) {
                enter()
                defer { exit() }
                if !enabled && waitOnKeepAwakeFalse.withLock({ $0 }) {
                    inKeepAwakeFalse.signal()
                    releaseKeepAwakeFalse.wait()
                }
            }

            func beginBackgroundExecution(
                name _: String,
                expirationHandler: @escaping @Sendable () -> Void
            ) -> BackgroundTaskHandle {
                enter()
                defer { exit() }
                let id = state.withLock { s -> UInt64 in
                    let h = s.nextHandle
                    s.nextHandle += 1
                    s.expiration = expirationHandler
                    return h
                }
                return BackgroundTaskHandle(rawValue: id)
            }

            func endBackgroundExecution(_ handle: BackgroundTaskHandle) {
                enter()
                defer { exit() }
                state.withLock { $0.ended.append(handle.rawValue) }
            }
        }

        let hooks = ConcurrencyCheckingHooks()
        let coordinator = TransferLifecycleCoordinator(hooks: hooks)
        coordinator.updateActive(true, generation: 1)

        // Hold normal idle transition inside setKeepAwake(false) while expiration runs concurrently.
        hooks.waitOnKeepAwakeFalse.withLock { $0 = true }
        let expDone = DispatchSemaphore(value: 0)
        let idleDone = DispatchSemaphore(value: 0)

        let expiration = hooks.state.withLock { $0.expiration }
        DispatchQueue.global().async {
            // Trigger expiration first so it owns handle 1 and routes endBackgroundExecution through the drain.
            expiration?()
            expDone.signal()
        }
        DispatchQueue.global().async {
            coordinator.updateActive(false, generation: 1)
            idleDone.signal()
        }

        // Release if idle transition hit the gate.
        _ = hooks.inKeepAwakeFalse.wait(timeout: .now() + 0.1)
        hooks.releaseKeepAwakeFalse.signal()

        wait(expDone)
        wait(idleDone)

        #expect(hooks.state.withLock { $0.maxConcurrent } == 1)
        #expect(hooks.state.withLock { $0.ended } == [1])
    }

    @Test func coverOverridesUpdatesStampBeforeQueuingRevisionNotification() throws {
        let root = try makeTempDir("cover-override-stamp-order")
        defer { try? FileManager.default.removeItem(at: root) }

        struct PassThroughCodec: CoverPhotoCodec {
            func encode(sourceURL: URL, maxDimension _: Int, quality _: Int) throws -> Data {
                try Data(contentsOf: sourceURL)
            }
        }

        let overrides = CoverOverrides(directory: root.appendingPathComponent("overrides"), codec: PassThroughCodec())

        let staleObserved = LockedBox(false)
        let listenerId = overrides.revision.addListener { rev in
            guard rev > 0 else { return }
            if let photo = overrides.overridePhoto(for: "Book.gme"), photo.generation < rev {
                staleObserved.withLock { $0 = true }
            }
        }
        defer { overrides.revision.removeListener(listenerId) }

        let group = DispatchGroup()
        for i in 0..<20 {
            group.enter()
            DispatchQueue.global().async {
                defer { group.leave() }
                _ = try? overrides.setOverride(filename: "Book.gme", data: Data(repeating: UInt8(i % 250 + 1), count: 32))
            }
        }
        group.wait()

        #expect(!staleObserved.withLock { $0 })
        let finalPhoto = try #require(overrides.overridePhoto(for: "Book.gme"))
        #expect(finalPhoto.generation == overrides.revision.value)
    }

    @Test func coverCacheDiskHitEvictsOversizedAndExcessLegacyFiles() throws {
        let root = try makeTempDir("cover-cache-disk-hit-evict")
        defer { try? FileManager.default.removeItem(at: root) }

        let transport = StubHttpTransport()
        let cache = CoverCache(
            directory: root,
            transport: transport,
            memoryBudgetBytes: 512,
            diskBudgetBytes: 500,
            validator: { $0.count >= 4 }
        )

        let hitUrl = "https://ravensburger.cloud/images/produktseiten/210/hit.jpg"
        let olderUrl = "https://ravensburger.cloud/images/produktseiten/210/older.jpg"
        let oversizedUrl = "https://ravensburger.cloud/images/produktseiten/210/oversized.jpg"

        let hitData = Data(repeating: 0xAA, count: 300)
        let olderData = Data(repeating: 0xBB, count: 300)
        let oversizedData = Data(repeating: 0xCC, count: 900)

        let hitFile = cache.fileURL(for: hitUrl)
        let olderFile = cache.fileURL(for: olderUrl)
        let oversizedFile = cache.fileURL(for: oversizedUrl)
        try hitData.write(to: hitFile)
        try olderData.write(to: olderFile)
        try oversizedData.write(to: oversizedFile)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3600)],
            ofItemAtPath: olderFile.path
        )

        // Serving a disk hit must return cached bytes without network AND evict oversized + excess legacy files.
        let served = try cache.imageData(for: hitUrl)
        #expect(served == hitData)
        #expect(transport.state.withLock { $0.conditionalRequests.isEmpty })
        #expect(FileManager.default.fileExists(atPath: hitFile.path))
        #expect(!FileManager.default.fileExists(atPath: oversizedFile.path))
        #expect(!FileManager.default.fileExists(atPath: olderFile.path))
    }

    @Test func libraryStorePublishesCommittedCatalogToMemoryBeforePostWriteCancellation() throws {
        let root = try makeTempDir("library-atomic-consistency")
        defer { try? FileManager.default.removeItem(at: root) }

        let csv = "248,20250813,https://cdn.ravensburger.de/db/applications/Seasons.gme,Seasons,64\n"
        let catalogJson = """
        {"products":[{"id":"459","name":"Die Jahreszeiten","images":[],"gameFiles":[{"id":"459","fileName":"Seasons.gme"}]}]}
        """

        let transport = StubHttpTransport()
        transport.setPayload(Data(csv.utf8), for: Catalog.url)
        transport.setPayload(Data(catalogJson.utf8), for: PublisherUrls.catalog)

        let metadata = BookMetadataStore(directory: root.appendingPathComponent("book-metadata"), transport: transport)
        let library = LibraryStore(directory: root, metadata: metadata, transport: transport)

        // Cancel immediately after catalog.csv is atomically committed to disk.
        final class CancelAfterCatalogCommit: CancellationCheck, @unchecked Sendable {
            private let catalogURL: URL
            init(catalogURL: URL) { self.catalogURL = catalogURL }
            var isCancelled: Bool { FileManager.default.fileExists(atPath: catalogURL.path) }
            func checkCancelled() throws {
                if isCancelled {
                    throw TransferCancelledError()
                }
            }
        }

        let cancel = CancelAfterCatalogCommit(catalogURL: root.appendingPathComponent("catalog.csv"))
        #expect(throws: TransferCancelledError()) {
            _ = try library.refresh(languages: [.de], cancel: cancel)
        }

        // Both fallback sources were committed before the cancellation check.
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("catalog.csv").path))
        #expect(library.catalog.map(\.filename) == ["Seasons.gme"])
        #expect(library.book(filename: "Seasons.gme", id: 248)?.title == "Die Jahreszeiten")
        #expect(transport.state.withLock { $0.conditionalRequests.map(\.url) } ==
            [PublisherUrls.catalogIndexUrl(for: .de), PublisherUrls.catalog])
    }

    @Test func staleConnectionEpochRefusedOnWriteConfirmations() throws {
        let stack = try AppStack(retention: .keep)
        defer { stack.cleanup() }

        let initialEpoch = stack.session.state.value.connectionEpoch
        let profileA = try #require(stack.session.state.value.viewedProfile)
        let approvedA = try #require(stack.session.state.value.writablePen)

        let bytes = InMemoryPenVolume.gme(productId: 101, size: 1024)
        let entry = CatalogEntry(id: 101, version: "1", url: "https://cdn.ravensburger.de/db/applications/One.gme", filename: "One.gme", size: Int64(bytes.count))
        let backup = RemovalBackup(
            directory: stack.root,
            filename: "One.gme",
            size: Int64(bytes.count),
            audioId: 101,
            sourceDate: nil,
            fingerprint: approvedA.fingerprint,
            sha256: GmeFormat.sha256Hex(bytes),
            savedAt: 100
        )
        let fileOnPen = PenVolumeFile(docId: "doc-1", name: "Existing.gme", size: 64, id: 50, problem: nil, modifiedAt: nil)
        let plan = PenPlan.create(profile: profileA, targets: [entry])

        // Disconnect and reconnect even the SAME pen -> connectionEpoch advances!
        stack.session.clearConnection()
        _ = try stack.session.record(snapshot: try stack.storage.scanPen(treeId: "tree"), select: true)
        #expect(stack.session.state.value.connectionEpoch > initialEpoch)

        // Every write entrypoint rejects the stale epoch BEFORE enqueueing!
        #expect(throws: PenSessionError.destinationChanged) {
            try stack.coordinator.enqueuePutOnPen(entry: entry, expectedProfileId: profileA.id, approved: approvedA, expectedConnectionEpoch: initialEpoch)
        }
        #expect(throws: PenSessionError.destinationChanged) {
            try stack.coordinator.enqueueRemove(file: fileOnPen, expectedProfileId: profileA.id, approved: approvedA, expectedConnectionEpoch: initialEpoch)
        }
        #expect(throws: PenSessionError.destinationChanged) {
            try stack.coordinator.enqueueRestore(backup: backup, expectedProfileId: profileA.id, approved: approvedA, expectedConnectionEpoch: initialEpoch)
        }
        #expect(throws: PenSessionError.destinationChanged) {
            try stack.coordinator.enqueueApplySelection(plan: plan, approved: approvedA, expectedConnectionEpoch: initialEpoch)
        }
        #expect(throws: PenSessionError.destinationChanged) {
            try stack.coordinator.enqueueInstallLocal(
                sourceURL: stack.root.appendingPathComponent("x.gme"),
                filename: "x.gme",
                expectedSha256: GmeFormat.sha256Hex(bytes),
                expectedProfileId: profileA.id,
                approved: approvedA,
                expectedConnectionEpoch: initialEpoch
            )
        }
        #expect(!stack.queue.state.value.isBusy)
        #expect(stack.queue.state.value.recent.isEmpty)
    }

    @Test func offlineCustomImportRefusesDuplicateAudioIdOnRestoreWhileOfficialCompanionsWork() throws {
        let stack = try AppStack(retention: .keep)
        defer { stack.cleanup() }

        // Place an existing custom file (ID 555) and an official companion (ID 209) on the pen.
        let existingCustom = InMemoryPenVolume.gme(productId: 555, size: 1024, payload: 1)
        let existingCompanion = InMemoryPenVolume.gme(productId: 209, size: 1024, payload: 2)
        stack.pen.put(name: "ExistingCustom.gme", bytes: existingCustom)
        stack.pen.put(name: "CompanionA.gme", bytes: existingCompanion)
        _ = try stack.session.record(snapshot: try stack.storage.scanPen(treeId: "tree"), select: true)

        // 1. Offline custom import backup with the SAME custom product ID (555) under a different filename.
        let customBytes = InMemoryPenVolume.gme(productId: 555, size: 1024, payload: 3)
        let customDir = stack.phone.backups.directory.appendingPathComponent("custom-555", isDirectory: true)
        try FileManager.default.createDirectory(at: customDir, withIntermediateDirectories: true)
        try customBytes.write(to: customDir.appendingPathComponent("content.gme"))
        let customBackup = RemovalBackup(
            directory: customDir,
            filename: "NewCustom.gme",
            size: Int64(customBytes.count),
            audioId: 555,
            sourceDate: nil,
            fingerprint: RemovalBackup.localImportLegacyFingerprint,
            sha256: GmeFormat.sha256Hex(customBytes),
            savedAt: 1000,
            identityKey: nil,
            sourceKind: .customImport
        )
        try customBackup.saveManifest()

        // 2. Official pen-removal backup for CompanionB.gme sharing official audio ID 209 with CompanionA.gme.
        let companionBBytes = InMemoryPenVolume.gme(productId: 209, size: 1024, payload: 4)
        let companionDir = stack.phone.backups.directory.appendingPathComponent("official-209", isDirectory: true)
        try FileManager.default.createDirectory(at: companionDir, withIntermediateDirectories: true)
        try companionBBytes.write(to: companionDir.appendingPathComponent("content.gme"))
        let officialBackup = RemovalBackup(
            directory: companionDir,
            filename: "CompanionB.gme",
            size: Int64(companionBBytes.count),
            audioId: 209,
            sourceDate: nil,
            fingerprint: stack.session.state.value.writablePen!.fingerprint,
            sha256: GmeFormat.sha256Hex(companionBBytes),
            savedAt: 2000,
            identityKey: stack.session.state.value.writablePen!.identity.key,
            sourceKind: .penRemoval
        )
        try officialBackup.saveManifest()

        // Reload from disk to verify sourceKind persists across manifest load.
        stack.phone.backups.load()
        let loadedCustom = try #require(stack.phone.backups.all.first { $0.filename == "NewCustom.gme" })
        let loadedOfficial = try #require(stack.phone.backups.all.first { $0.filename == "CompanionB.gme" })
        #expect(loadedCustom.isCustomImport == true)
        #expect(loadedOfficial.isCustomImport == false)

        // Restoring the offline custom import MUST fail with customProductIdInUse!
        var customRestoreId: Int64 = 0
        try stack.waitUntilIdle {
            customRestoreId = try stack.coordinator.enqueueRestore(backup: loadedCustom)
        }
        let customOutcome = try #require(stack.queue.state.value.recent.first { $0.id == customRestoreId })
        #expect(customOutcome.state == .failed)
        #expect(customOutcome.errorCode == .customProductIdInUse(id: 555, existingName: "ExistingCustom.gme"))
        #expect(stack.pen.bytes(named: "NewCustom.gme") == nil)

        // Restoring the official companion sharing audio ID 209 MUST succeed!
        var officialRestoreId: Int64 = 0
        try stack.waitUntilIdle {
            officialRestoreId = try stack.coordinator.enqueueRestore(backup: loadedOfficial)
        }
        let officialOutcome = try #require(stack.queue.state.value.recent.first { $0.id == officialRestoreId })
        #expect(officialOutcome.state == .completed)
        #expect(stack.pen.bytes(named: "CompanionB.gme") == companionBBytes)
    }

    @Test func enqueueInstallLocalDeleteSourceOnFinishCleansUpOnSuccessFailureAndQueuedCancel() throws {
        let stack = try AppStack(retention: .transferOnly)
        defer { stack.cleanup() }

        // 1. Success deletes owned source file.
        let okBytes = InMemoryPenVolume.gme(productId: 501, size: 1024)
        let okSource = stack.phone.temporary.appendingPathComponent("owned-ok.gme")
        try okBytes.write(to: okSource)
        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueueInstallLocal(
                sourceURL: okSource,
                filename: "OwnedOk.gme",
                expectedSha256: GmeFormat.sha256Hex(okBytes),
                deleteSourceOnFinish: true
            )
        }
        #expect(stack.pen.bytes(named: "OwnedOk.gme") == okBytes)
        #expect(!FileManager.default.fileExists(atPath: okSource.path))

        // 2. Failure (wrong SHA-256) deletes owned source file.
        let badSource = stack.phone.temporary.appendingPathComponent("owned-bad.gme")
        try InMemoryPenVolume.gme(productId: 502, size: 1024).write(to: badSource)
        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueueInstallLocal(
                sourceURL: badSource,
                filename: "OwnedBad.gme",
                expectedSha256: String(repeating: "0", count: 64),
                deleteSourceOnFinish: true
            )
        }
        #expect(!FileManager.default.fileExists(atPath: badSource.path))

        // 3. Cancellation while queued deletes owned source file immediately.
        let blockerStarted = DispatchSemaphore(value: 0)
        let blockerRelease = DispatchSemaphore(value: 0)
        let canceledSource = stack.phone.temporary.appendingPathComponent("owned-cancel.gme")
        let cancelBytes = InMemoryPenVolume.gme(productId: 503, size: 1024)
        try cancelBytes.write(to: canceledSource)

        _ = stack.queue.enqueue(action: "Hold", filename: "Hold.gme", title: "Hold") { _ in
            blockerStarted.signal()
            blockerRelease.wait()
            return "Done"
        }
        wait(blockerStarted)
        let queuedId = try stack.coordinator.enqueueInstallLocal(
            sourceURL: canceledSource,
            filename: "OwnedCancel.gme",
            expectedSha256: GmeFormat.sha256Hex(cancelBytes),
            deleteSourceOnFinish: true
        )
        stack.queue.cancel(id: queuedId)
        #expect(!FileManager.default.fileExists(atPath: canceledSource.path))

        stack.waitUntilIdle {
            blockerRelease.signal()
        }
    }

    @Test func commitGateBlocksPenWriteWhenDemoModeIsActive() throws {
        let stack = try AppStack(retention: .keep)
        defer { stack.cleanup() }

        let bytes = InMemoryPenVolume.gme(productId: 301, size: 1024)
        let entry = CatalogEntry(id: 301, version: "1", url: "https://cdn.ravensburger.de/db/applications/Gated.gme", filename: "Gated.gme", size: Int64(bytes.count))
        let cached = stack.root.appendingPathComponent("Gated.gme")
        try bytes.write(to: cached)
        let snap = try stack.storage.scanPen(treeId: "tree")

        // Flip Demo mode ON right before commit -> commitGate must throw demoReadOnly without renaming!
        stack.session.setDemo(true)
        #expect(throws: PenSessionError.demoReadOnly) {
            _ = try stack.storage.installFile(
                snapshot: snap,
                entry: entry,
                cachedFile: cached,
                commitGate: stack.session
            )
        }
        #expect(stack.pen.bytes(named: "Gated.gme") == nil)
        #expect(stack.pen.names().allSatisfy { !$0.hasSuffix(".part") })
    }

    @Test func samePenFreshRemountWithNewMountTokenBumpsEpochAndInvalidatesApprovals() throws {
        let stack = try AppStack(retention: .keep)
        defer { stack.cleanup() }

        let initialSnap = try stack.storage.scanPen(treeId: "tree")
        _ = try stack.session.record(snapshot: initialSnap, select: true, mountToken: "mount-token-1")
        let epoch1 = stack.session.state.value.connectionEpoch
        let connId1 = stack.session.state.value.connectionId
        let profile1 = try #require(stack.session.state.value.viewedProfile)
        let approved1 = try #require(stack.session.state.value.writablePen)

        // Same-mount rescan (same mountToken or nil) keeps epoch and approval valid.
        _ = try stack.session.record(snapshot: initialSnap, select: false, expectedConnectionId: connId1, mountToken: "mount-token-1")
        #expect(stack.session.state.value.connectionEpoch == epoch1)
        _ = try stack.session.requireWritableDestination(expectedProfileId: profile1.id, approved: approved1, expectedConnectionEpoch: epoch1)

        _ = try stack.session.record(snapshot: initialSnap, select: false, expectedConnectionId: connId1)
        #expect(stack.session.state.value.connectionEpoch == epoch1)
        _ = try stack.session.requireWritableDestination(expectedProfileId: profile1.id, approved: approved1, expectedConnectionEpoch: epoch1)

        // Fresh remount of the EXACT SAME pen (same treeId, identity, fingerprint) with a new mountToken
        // MUST bump connectionEpoch, rotate connectionId, and invalidate approvals captured before remount!
        _ = try stack.session.record(snapshot: initialSnap, select: nil, mountToken: "mount-token-2")
        #expect(stack.session.state.value.connectionEpoch > epoch1)
        #expect(stack.session.state.value.connectionId != connId1)
        #expect(throws: PenSessionError.destinationChanged) {
            _ = try stack.session.requireWritableDestination(
                expectedProfileId: profile1.id,
                approved: approved1,
                expectedConnectionEpoch: epoch1
            )
        }
    }

    @Test func customProvenancePreservedAcrossRestoreAndPenRemovalWhileOfficialCompanionsStillRestore() throws {
        let stack = try AppStack(retention: .keep)
        defer { stack.cleanup() }

        // Load official catalog with two companions sharing audio ID 209.
        let companionABytes = InMemoryPenVolume.gme(productId: 209, size: 1024, payload: 1)
        let companionBBytes = InMemoryPenVolume.gme(productId: 209, size: 1024, payload: 2)
        let csv = """
        209,1,https://cdn.ravensburger.de/db/applications/CompanionA.gme,CompanionA,\(companionABytes.count)
        209,1,https://cdn.ravensburger.de/db/applications/CompanionB.gme,CompanionB,\(companionBBytes.count)
        """
        try Data(csv.utf8).write(to: stack.library.directory.appendingPathComponent("catalog.csv"))
        stack.library.load()

        // 1. Offline custom import (audio ID 555).
        let customABytes = InMemoryPenVolume.gme(productId: 555, size: 1024, payload: 10)
        let customImportDir = stack.phone.backups.directory.appendingPathComponent("offline-custom-a", isDirectory: true)
        try FileManager.default.createDirectory(at: customImportDir, withIntermediateDirectories: true)
        try customABytes.write(to: customImportDir.appendingPathComponent("content.gme"))
        let offlineCustomBackup = RemovalBackup(
            directory: customImportDir,
            filename: "CustomA.gme",
            size: Int64(customABytes.count),
            audioId: 555,
            sourceDate: nil,
            fingerprint: RemovalBackup.localImportLegacyFingerprint,
            sha256: GmeFormat.sha256Hex(customABytes),
            savedAt: 1000,
            identityKey: nil,
            sourceKind: .customImport
        )
        try offlineCustomBackup.saveManifest()
        stack.phone.backups.load()

        // 2. Restore offline custom import to pen.
        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueueRestore(backup: offlineCustomBackup)
        }
        #expect(stack.pen.bytes(named: "CustomA.gme") == customABytes)

        // Delete the original offline import backup so we also prove provenance survives even if only
        // the new removal backup remains!
        try stack.phone.deleteBackup(offlineCustomBackup)
        #expect(stack.phone.backups.all.isEmpty)

        // 3. Remove CustomA.gme from pen -> removal backup MUST preserve customImport provenance!
        let snapWithCustom = try #require(stack.session.state.value.writablePen)
        let customFileOnPen = try #require(snapWithCustom.files.first { $0.name == "CustomA.gme" })
        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueueRemove(file: customFileOnPen)
        }
        #expect(stack.pen.bytes(named: "CustomA.gme") == nil)
        let removalBackup = try #require(stack.phone.backups.all.first { $0.filename == "CustomA.gme" })
        #expect(removalBackup.isCustomImport == true)

        // 4. Install another custom file CustomB.gme with the SAME audio ID 555.
        let customBBytes = InMemoryPenVolume.gme(productId: 555, size: 1024, payload: 20)
        let customBSource = stack.root.appendingPathComponent("CustomB.gme")
        try customBBytes.write(to: customBSource)
        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueueInstallLocal(
                sourceURL: customBSource,
                filename: "CustomB.gme",
                expectedSha256: GmeFormat.sha256Hex(customBBytes)
            )
        }
        #expect(stack.pen.bytes(named: "CustomB.gme") == customBBytes)

        // 5. Attempting to restore the removal backup of CustomA.gme MUST be refused due to duplicate custom audio ID!
        var restoreCustomId: Int64 = 0
        try stack.waitUntilIdle {
            restoreCustomId = try stack.coordinator.enqueueRestore(backup: removalBackup)
        }
        let customRestoreOutcome = try #require(stack.queue.state.value.recent.first { $0.id == restoreCustomId })
        #expect(customRestoreOutcome.state == .failed)
        #expect(customRestoreOutcome.errorCode == .customProductIdInUse(id: 555, existingName: "CustomB.gme"))
        #expect(stack.pen.bytes(named: "CustomA.gme") == nil)

        // 6. Official companions sharing audio ID 209: remove CompanionB while CompanionA is on pen,
        //    verify removal backup is NOT marked customImport, and restore CompanionB cleanly!
        stack.pen.put(name: "CompanionA.gme", bytes: companionABytes)
        stack.pen.put(name: "CompanionB.gme", bytes: companionBBytes)
        _ = try stack.session.record(snapshot: try stack.storage.scanPen(treeId: "tree"), select: false, expectedConnectionId: stack.session.state.value.connectionId)
        let snapWithCompanions = try #require(stack.session.state.value.writablePen)
        let compBFile = try #require(snapWithCompanions.files.first { $0.name == "CompanionB.gme" })

        try stack.waitUntilIdle {
            _ = try stack.coordinator.enqueueRemove(file: compBFile)
        }
        #expect(stack.pen.bytes(named: "CompanionB.gme") == nil)
        let compBBackup = try #require(stack.phone.backups.all.first { $0.filename == "CompanionB.gme" })
        #expect(compBBackup.isCustomImport == false)

        var restoreCompId: Int64 = 0
        try stack.waitUntilIdle {
            restoreCompId = try stack.coordinator.enqueueRestore(backup: compBBackup)
        }
        let compRestoreOutcome = try #require(stack.queue.state.value.recent.first { $0.id == restoreCompId })
        #expect(compRestoreOutcome.state == .completed)
        #expect(stack.pen.bytes(named: "CompanionB.gme") == companionBBytes)
    }
}
