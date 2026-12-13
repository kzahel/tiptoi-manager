import Foundation

/// A regular file entry observed at the top level of a pen volume.
public struct VolumeEntry: Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let size: Int64
    public let supportsRename: Bool
    public let modifiedAt: Int64?

    public init(
        id: String,
        name: String,
        size: Int64,
        supportsRename: Bool,
        modifiedAt: Int64?
    ) {
        self.id = id
        self.name = name
        self.size = size
        self.supportsRename = supportsRename
        self.modifiedAt = modifiedAt
    }
}

/// Streaming read handle over a pen volume file.
public protocol PenVolumeReader: AnyObject {
    /// Whether `F_NOCACHE` (or equivalent cache-bypass) succeeded when opening this handle.
    var usedNoCache: Bool { get }

    /// Reads up to `maxBytes` into a new `Data` chunk, or returns `nil` at EOF.
    func read(maxBytes: Int) throws -> Data?

    /// Closes the underlying file descriptor / stream. Safe to call multiple times.
    func close()
}

/// The rename succeeded, but inspecting the resulting entry failed. Cleanup must leave the
/// finalized file intact rather than deleting the old document ID.
public struct RenamedEntryUnavailable: Error, Sendable {
    public let underlying: any Error

    public init(underlying: any Error) {
        self.underlying = underlying
    }
}

/// Opaque pen filesystem contract mirroring Android's `PenVolume`.
public protocol PenVolume: Sendable {
    func list(treeId: String) throws -> [VolumeEntry]

    /// Checks root destination names, including non-regular entries when the volume exposes them.
    func containsDestination(treeId: String, entry: CatalogEntry) throws -> Bool

    /// Opens a streaming reader for `docId`. Pass `bypassCache: true` for read-back verification
    /// so `PosixPenVolume` issues `fcntl(fd, F_NOCACHE, 1)` to bypass OS buffer caches.
    func openRead(docId: String, bypassCache: Bool) throws -> (any PenVolumeReader)?

    /// Creates an exclusive empty staging file (e.g. `.tiptoi-manager-<uuid>.part`).
    /// Never overwrites an existing file.
    func createTemp(treeId: String, name: String) throws -> VolumeEntry

    /// Writes chunks to the staging file, flushes/syncs (`fsync`), and closes the descriptor.
    func writeSynced(docId: String, writer: (_ writeChunk: (Data) throws -> Void) throws -> Void) throws

    /// Atomically renames `docId` to `newName` without ever overwriting an existing destination.
    /// Returns `nil` if the rename was refused (for example destination already exists or rename unsupported).
    /// Throws `RenamedEntryUnavailable` if the rename succeeded but post-rename inspection failed.
    func rename(docId: String, newName: String) throws -> VolumeEntry?

    /// Deletes a single regular file. Never deletes directories or symlinks.
    func delete(docId: String) throws -> Bool

    func freeBytes(treeId: String, entries: [VolumeEntry]) throws -> Int64?

    func totalBytes(treeId: String, entries: [VolumeEntry]) throws -> Int64?

    /// Strictly read-only read of a small file under `system/` (max `PendingTapRequests.maxLogBytes`).
    /// Never creates, modifies, or deletes anything inside `system/`.
    func readSystemFile(treeId: String, relativePath: String) throws -> Data?
}

public extension PenVolume {
    func openRead(docId: String) throws -> (any PenVolumeReader)? {
        try openRead(docId: docId, bypassCache: false)
    }

    func readBytes(docId: String, maxBytes: Int, bypassCache: Bool = false) throws -> Data? {
        guard let reader = try openRead(docId: docId, bypassCache: bypassCache) else {
            return nil
        }
        defer { reader.close() }
        var buffer = Data()
        while let chunk = try reader.read(maxBytes: 4096), !chunk.isEmpty {
            guard buffer.count + chunk.count <= maxBytes else {
                throw PenStorageError.metadataTooLarge
            }
            buffer.append(chunk)
        }
        return buffer
    }

    func totalBytes(treeId _: String, entries _: [VolumeEntry]) throws -> Int64? {
        nil
    }

    func readSystemFile(treeId _: String, relativePath _: String) throws -> Data? {
        nil
    }
}

/// Validates `system/<name>` paths with 2..4 plain segments; rejects traversal, hidden, and control chars.
public func systemPathSegments(_ relativePath: String) -> [String]? {
    let segments = relativePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard (2...4).contains(segments.count),
          let first = segments.first,
          first.caseInsensitiveEqual("system")
    else {
        return nil
    }
    let valid = segments.allSatisfy { segment in
        !segment.isEmpty &&
            segment.unicodeScalars.first != "." &&
            segment.unicodeScalars.allSatisfy { $0 != "\\" && $0.value >= 32 }
    }
    return valid ? segments : nil
}

/// App-private phone storage operations needed by `PenStorageCore` for verified backups.
public protocol LocalStorageOps: Sendable {
    func availableBytes(directory: URL) throws -> Int64
    func syncDirectory(_ directory: URL) throws
}

/// Fault-injectable in-memory `PenVolume` for deterministic unit and safety tests.
public final class InMemoryPenVolume: PenVolume, @unchecked Sendable {
    public enum FaultError: Error, Equatable, Sendable {
        case penDetached
        case documentUnavailable
        case penDisconnectedDuringWrite
        case penDisconnectedBeforeSync
        case fileAlreadyExists(String)
    }

    public final class Document: @unchecked Sendable {
        public let id: String
        public var name: String
        public var bytes: Data
        public let supportsRename: Bool
        public var modifiedAt: Int64?

        init(id: String, name: String, bytes: Data, supportsRename: Bool, modifiedAt: Int64?) {
            self.id = id
            self.name = name
            self.bytes = bytes
            self.supportsRename = supportsRename
            self.modifiedAt = modifiedAt
        }

        func entry() -> VolumeEntry {
            VolumeEntry(
                id: id,
                name: name,
                size: Int64(bytes.count),
                supportsRename: supportsRename,
                modifiedAt: modifiedAt
            )
        }
    }

    public final class Pen: @unchecked Sendable {
        private struct PenState {
            var documents: [String: Document] = [:]
            var documentOrder: [String] = []
            var nextId: Int = 0
            var freeBytes: Int64? = 32 * 1024 * 1024
            var totalBytes: Int64? = nil
            var systemFiles: [String: Data] = [:]
        }

        private let penId: Int
        private let state = LockedBox(PenState())

        init(penId: Int, serial: String, firmware: String) {
            self.penId = penId
            _ = put(name: ".tiptoi.log", bytes: InMemoryPenVolume.metadata(serial: serial, firmware: firmware))
        }

        public var freeBytes: Int64? {
            get { state.withLock { $0.freeBytes } }
            set { state.withLock { $0.freeBytes = newValue } }
        }

        public var totalBytes: Int64? {
            get { state.withLock { $0.totalBytes } }
            set { state.withLock { $0.totalBytes = newValue } }
        }

        public func setSystemFile(_ relativePath: String, data: Data?) {
            state.withLock { s in
                if let data {
                    s.systemFiles[relativePath] = data
                } else {
                    s.systemFiles.removeValue(forKey: relativePath)
                }
            }
        }

        public func systemFile(_ relativePath: String) -> Data? {
            state.withLock { s in
                s.systemFiles.first(where: { $0.key.caseInsensitiveEqual(relativePath) })?.value
            }
        }

        public func systemFileKeys() -> Set<String> {
            state.withLock { Set($0.systemFiles.keys) }
        }

        @discardableResult
        public func put(
            name: String,
            bytes: Data,
            modifiedAt: Int64? = nil,
            supportsRename: Bool = true
        ) -> VolumeEntry {
            state.withLock { s in
                if let existingId = s.documentOrder.first(where: { s.documents[$0]?.name.rawScalarEqual(name) == true }),
                   let doc = s.documents[existingId] {
                    doc.bytes = bytes
                    doc.modifiedAt = modifiedAt
                    return doc.entry()
                }
                let id = "\(penId):\(s.nextId)"
                s.nextId += 1
                let doc = Document(id: id, name: name, bytes: bytes, supportsRename: supportsRename, modifiedAt: modifiedAt)
                s.documents[id] = doc
                s.documentOrder.append(id)
                return doc.entry()
            }
        }

        public func bytes(named name: String) -> Data? {
            state.withLock { s in
                s.documentOrder.compactMap { s.documents[$0] }.first(where: { $0.name.rawScalarEqual(name) })?.bytes
            }
        }

        public func names() -> Set<String> {
            state.withLock { s in
                Set(s.documents.values.map(\.name))
            }
        }

        func entries() -> [VolumeEntry] {
            state.withLock { s in
                s.documentOrder.compactMap { s.documents[$0]?.entry() }
            }
        }

        func document(id: String) -> Document? {
            state.withLock { $0.documents[id] }
        }

        func hasDocument(id: String) -> Bool {
            state.withLock { $0.documents[id] != nil }
        }

        func hasCaseInsensitiveName(_ name: String, excludingId: String? = nil) -> Bool {
            state.withLock { s in
                s.documents.values.contains { doc in
                    doc.id != excludingId && doc.name.caseInsensitiveEqual(name)
                }
            }
        }

        func removeDocument(id: String) -> Bool {
            state.withLock { s in
                guard s.documents.removeValue(forKey: id) != nil else { return false }
                s.documentOrder.removeAll { $0 == id }
                return true
            }
        }
    }

    private struct HooksState {
        var nextPenId = 0
        var mounts: [String: Pen] = [:]
        var created: [VolumeEntry] = []
        var renameRequests: [String] = []
        var deleteRequests: [String] = []
        var writes: [String] = []
        var systemReads: [String] = []
        var readBackNoCacheCalls = 0

        var supportsRename = true
        var tempName: @Sendable (String) -> String = { $0 }
        var finalName: @Sendable (String) -> String = { $0 }
        var refuseRename = false
        var renamedEntryError: (any Error)? = nil
        var refuseDelete = false
        var beforeDelete: (@Sendable (String) throws -> Void)? = nil
        var afterDelete: (@Sendable (String) -> Void)? = nil
        var systemReadFailure: (any Error)? = nil
        var afterWriteChunk: (@Sendable (Int) throws -> Void)? = nil
        var afterWrite: (@Sendable (Data) -> Data)? = nil
        var simulateNoCacheUnsupported = false
    }

    private let state = LockedBox(HooksState())

    public init() {}

    public var created: [VolumeEntry] { state.withLock { $0.created } }
    public var renameRequests: [String] { state.withLock { $0.renameRequests } }
    public var deleteRequests: [String] { state.withLock { $0.deleteRequests } }
    public var writes: [String] { state.withLock { $0.writes } }
    public var systemReads: [String] { state.withLock { $0.systemReads } }
    public var readBackNoCacheCalls: Int { state.withLock { $0.readBackNoCacheCalls } }

    public func clearSystemReads() { state.withLock { $0.systemReads.removeAll() } }

    public var supportsRename: Bool {
        get { state.withLock { $0.supportsRename } }
        set { state.withLock { $0.supportsRename = newValue } }
    }

    public var tempName: @Sendable (String) -> String {
        get { state.withLock { $0.tempName } }
        set { state.withLock { $0.tempName = newValue } }
    }

    public var finalName: @Sendable (String) -> String {
        get { state.withLock { $0.finalName } }
        set { state.withLock { $0.finalName = newValue } }
    }

    public var refuseRename: Bool {
        get { state.withLock { $0.refuseRename } }
        set { state.withLock { $0.refuseRename = newValue } }
    }

    public var renamedEntryError: (any Error)? {
        get { state.withLock { $0.renamedEntryError } }
        set { state.withLock { $0.renamedEntryError = newValue } }
    }

    public var refuseDelete: Bool {
        get { state.withLock { $0.refuseDelete } }
        set { state.withLock { $0.refuseDelete = newValue } }
    }

    public var beforeDelete: (@Sendable (String) throws -> Void)? {
        get { state.withLock { $0.beforeDelete } }
        set { state.withLock { $0.beforeDelete = newValue } }
    }

    public var afterDelete: (@Sendable (String) -> Void)? {
        get { state.withLock { $0.afterDelete } }
        set { state.withLock { $0.afterDelete = newValue } }
    }

    public var systemReadFailure: (any Error)? {
        get { state.withLock { $0.systemReadFailure } }
        set { state.withLock { $0.systemReadFailure = newValue } }
    }

    public var afterWriteChunk: (@Sendable (Int) throws -> Void)? {
        get { state.withLock { $0.afterWriteChunk } }
        set { state.withLock { $0.afterWriteChunk = newValue } }
    }

    public var afterWrite: (@Sendable (Data) -> Data)? {
        get { state.withLock { $0.afterWrite } }
        set { state.withLock { $0.afterWrite = newValue } }
    }

    public var simulateNoCacheUnsupported: Bool {
        get { state.withLock { $0.simulateNoCacheUnsupported } }
        set { state.withLock { $0.simulateNoCacheUnsupported = newValue } }
    }

    public func makePen(serial: String, firmware: String = "7GE0026") -> Pen {
        let id = state.withLock { s -> Int in
            let current = s.nextPenId
            s.nextPenId += 1
            return current
        }
        return Pen(penId: id, serial: serial, firmware: firmware)
    }

    public func attach(treeId: String, pen: Pen) {
        state.withLock { $0.mounts[treeId] = pen }
    }

    public func detach(treeId: String) {
        _ = state.withLock { $0.mounts.removeValue(forKey: treeId) }
    }

    public func list(treeId: String) throws -> [VolumeEntry] {
        try mountedPen(treeId: treeId).entries()
    }

    public func openRead(docId: String, bypassCache: Bool) throws -> (any PenVolumeReader)? {
        guard let doc = mountedDocument(docId: docId) else { return nil }
        let noCacheOk = state.withLock { s -> Bool in
            if bypassCache { s.readBackNoCacheCalls += 1 }
            return bypassCache && !s.simulateNoCacheUnsupported
        }
        return MemoryReader(data: doc.bytes, usedNoCache: noCacheOk)
    }

    public func createTemp(treeId: String, name: String) throws -> VolumeEntry {
        let pen = try mountedPen(treeId: treeId)
        let (resolvedName, canRename) = state.withLock { ($0.tempName(name), $0.supportsRename) }
        guard !pen.hasCaseInsensitiveName(resolvedName) else {
            throw FaultError.fileAlreadyExists(resolvedName)
        }
        let entry = pen.put(name: resolvedName, bytes: Data(), supportsRename: canRename)
        state.withLock { $0.created.append(entry) }
        return entry
    }

    public func writeSynced(docId: String, writer: (_ writeChunk: (Data) throws -> Void) throws -> Void) throws {
        guard let doc = mountedDocument(docId: docId) else {
            throw FaultError.documentUnavailable
        }
        let (chunkHook, finishHook) = state.withLock { s -> ((@Sendable (Int) throws -> Void)?, (@Sendable (Data) -> Data)?) in
            s.writes.append(docId)
            return (s.afterWriteChunk, s.afterWrite)
        }
        var buffer = Data()
        try writer { chunk in
            guard self.mountedDocument(docId: docId) === doc else {
                throw FaultError.penDisconnectedDuringWrite
            }
            buffer.append(chunk)
            doc.bytes = buffer
            if let chunkHook {
                try chunkHook(buffer.count)
            }
        }
        guard mountedDocument(docId: docId) === doc else {
            throw FaultError.penDisconnectedBeforeSync
        }
        doc.bytes = finishHook?(buffer) ?? buffer
    }

    public func rename(docId: String, newName: String) throws -> VolumeEntry? {
        let (name, refuse, inspectError) = state.withLock { s -> (String, Bool, (any Error)?) in
            s.renameRequests.append(newName)
            return (s.finalName(newName), s.refuseRename, s.renamedEntryError)
        }
        guard let pen = owner(docId: docId), let doc = pen.document(id: docId) else {
            return nil
        }
        if refuse || !doc.supportsRename {
            return nil
        }
        if pen.hasCaseInsensitiveName(name, excludingId: docId) {
            return nil
        }
        doc.name = name
        if let inspectError {
            throw RenamedEntryUnavailable(underlying: inspectError)
        }
        return doc.entry()
    }

    public func delete(docId: String) throws -> Bool {
        let (refuse, before, after) = state.withLock { s -> (Bool, (@Sendable (String) throws -> Void)?, (@Sendable (String) -> Void)?) in
            s.deleteRequests.append(docId)
            return (s.refuseDelete, s.beforeDelete, s.afterDelete)
        }
        if let before {
            try before(docId)
        }
        guard !refuse, let pen = owner(docId: docId), pen.removeDocument(id: docId) else {
            return false
        }
        after?(docId)
        return true
    }

    public func freeBytes(treeId: String, entries _: [VolumeEntry]) throws -> Int64? {
        try mountedPen(treeId: treeId).freeBytes
    }

    public func totalBytes(treeId: String, entries _: [VolumeEntry]) throws -> Int64? {
        try mountedPen(treeId: treeId).totalBytes
    }

    public func readSystemFile(treeId: String, relativePath: String) throws -> Data? {
        let failure = state.withLock { s -> (any Error)? in
            s.systemReads.append(relativePath)
            return s.systemReadFailure
        }
        guard systemPathSegments(relativePath) != nil else { return nil }
        if let failure { throw failure }
        let pen = try mountedPen(treeId: treeId)
        guard let data = pen.systemFile(relativePath),
              data.count <= PendingTapRequests.maxLogBytes
        else { return nil }
        return data
    }

    private func mountedPen(treeId: String) throws -> Pen {
        guard let pen = state.withLock({ $0.mounts[treeId] }) else {
            throw FaultError.penDetached
        }
        return pen
    }

    private func owner(docId: String) -> Pen? {
        let pens = state.withLock { Array($0.mounts.values) }
        return pens.first(where: { $0.hasDocument(id: docId) })
    }

    private func mountedDocument(docId: String) -> Document? {
        owner(docId: docId)?.document(id: docId)
    }

    private final class MemoryReader: PenVolumeReader {
        let usedNoCache: Bool
        private let data: Data
        private var cursor: Int = 0
        private var closed = false

        init(data: Data, usedNoCache: Bool) {
            self.data = data
            self.usedNoCache = usedNoCache
        }

        func read(maxBytes: Int) throws -> Data? {
            guard !closed, cursor < data.count else { return nil }
            let count = max(1, min(maxBytes, data.count - cursor))
            let start = data.index(data.startIndex, offsetBy: cursor)
            let end = data.index(start, offsetBy: count)
            cursor += count
            return Data(data[start..<end])
        }

        func close() {
            closed = true
        }
    }

    /// Creates a valid 64-byte `.tiptoi.log` metadata payload.
    public static func metadata(
        serial: String,
        firmware: String = "7GE0026",
        language: String = "DE",
        processor: String = "TEST"
    ) -> Data {
        var bytes = [UInt8](repeating: 0, count: 64)
        for (index, value) in [serial, firmware, language, processor].enumerated() {
            let field = Array(value.utf8)
            precondition(field.count <= 16)
            for (i, b) in field.enumerated() {
                bytes[index * 16 + i] = b
            }
        }
        return Data(bytes)
    }

    /// Creates a valid synthetic `.gme` payload with magic `0x238b`, `productId`, and trailing checksum.
    public static func gme(productId: Int, size: Int = 64, payload: Int = 0, language: String? = nil) -> Data {
        precondition(size >= 28)
        var bytes = [UInt8](repeating: 0, count: size)
        writeUInt32LE(&bytes, offset: 0x08, value: 0x238b)
        writeUInt32LE(&bytes, offset: 0x14, value: UInt32(bitPattern: Int32(productId)))
        let checksumOffset = size - 4
        for idx in 24..<checksumOffset {
            bytes[idx] = UInt8(truncatingIfNeeded: idx + payload)
        }
        if size >= GmeFormat.minimumLanguageFileByteCount {
            // Use a 49-byte version, an 8-digit date and a 6-byte language field.
            let tag = Array((language ?? "").utf8)
            precondition(tag.count <= 6)
            bytes[0x20] = 49
            bytes.replaceSubrange(0x21..<0x52, with: repeatElement(UInt8(ascii: "V"), count: 49))
            bytes.replaceSubrange(0x52..<0x5a, with: "20261213".utf8)
            bytes.replaceSubrange(0x5a..<0x60, with: tag + repeatElement(0, count: 6 - tag.count))
        } else {
            precondition(language == nil)
        }
        var checksum: UInt32 = 0
        for idx in 0..<checksumOffset {
            checksum = checksum &+ UInt32(bytes[idx])
        }
        writeUInt32LE(&bytes, offset: checksumOffset, value: checksum)
        return Data(bytes)
    }

    private static func writeUInt32LE(_ bytes: inout [UInt8], offset: Int, value: UInt32) {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((value >> 24) & 0xFF)
    }
}

extension PenVolume {
    public func containsDestination(treeId: String, entry: CatalogEntry) throws -> Bool {
        try list(treeId: treeId).contains { entry.occupiesDestination(name: $0.name) }
    }
}
