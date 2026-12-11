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
    }

    let state = LockedBox(State())

    func setKeepAwake(_ enabled: Bool) {
        state.withLock { $0.keepAwakeEvents.append(enabled) }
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
            storage = PenStorageCore(volume: volume, localOps: StubLocalStorageOps())
            let profiles = PenProfilesStore(fileURL: root.appendingPathComponent("pens.json"))
            session = PenSessionStore(profiles: profiles, preferences: InMemoryPreferences())
            try session.load()
            let metadata = BookMetadataStore(directory: root.appendingPathComponent("book-metadata"), transport: transport)
            library = LibraryStore(directory: root, metadata: metadata, transport: transport)
            phone = PhoneStorageStore(directory: root, retention: retention)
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

    @Test func localGmeImportVerifiesSha256AndCleansTempCopy() throws {
        let stack = try AppStack(retention: .transferOnly)
        defer { stack.cleanup() }

        let customBytes = InMemoryPenVolume.gme(productId: 555, size: 4096)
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
        #expect(stack.pen.bytes(named: "CustomStory.gme") == customBytes)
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
        let entry = CatalogEntry(id: 44, version: "1", url: "https://cdn.ravensburger.de/db/applications/Good.gme", filename: "Good.gme", size: Int64(goodBytes.count))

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

        let unavailable = try library.refresh(languages: [.de, .fr])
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
}
