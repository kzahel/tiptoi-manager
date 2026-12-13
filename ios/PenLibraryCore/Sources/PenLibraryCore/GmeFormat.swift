import CryptoKit
import Darwin
import Foundation

public enum GmeError: Error, Equatable, Sendable {
    case headerIncomplete
    case unrecognizedMagic
    case unsupportedProductId
    case fileIncomplete
    case fileLargerThanExpected
    case sizeMismatch(expected: Int64, actual: Int64)
    case productIdMismatch(expected: Int, actual: Int)
    case checksumMismatch
    case sourceChangedDuringAdaptation
    case languageAdaptationFailed
    case cancelled
}

public struct GmeResult: Equatable, Hashable, Sendable {
    public let id: Int
    public let size: Int64
    public let sha256: String
    public let language: String?

    public init(id: Int, size: Int64, sha256: String, language: String? = nil) {
        self.id = id
        self.size = size
        self.sha256 = sha256
        self.language = language
    }
}

public enum GmeFormat {
    public static let headerByteCount = 24
    public static let headerLanguageReadCount = 0x60
    public static let minimumLanguageFileByteCount: Int64 = 0x64
    private static let chunkSize = 64 * 1024
    public static let minimumFileByteCount: Int64 = 28
    public static let magicValue: UInt32 = 0x238b
    public static let magicOffset = 8
    public static let productIdOffset = 20

    public static func sha256Hex(_ data: Data) -> String {
        digestHex(SHA256.hash(data: data))
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    public static func sha256Hex(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return digestHex(hasher.finalize())
    }

    public static func productId(header: Data) throws -> Int {
        guard header.count >= headerByteCount else {
            throw GmeError.headerIncomplete
        }
        let magic = readUInt32LE(header, offset: magicOffset)
        guard magic == magicValue else {
            throw GmeError.unrecognizedMagic
        }
        let rawId = readUInt32LE(header, offset: productIdOffset)
        guard rawId <= UInt32(Int32.max) else {
            throw GmeError.unsupportedProductId
        }
        return Int(rawId)
    }

    /// Returns the byte offset of the language field, even when the field is empty.
    public static func languageOffset(header: Data) -> Int? {
        guard header.count >= headerLanguageReadCount else { return nil }
        let start = header.startIndex
        let afterVersion = 0x21 + Int(header[start + 0x20])
        guard afterVersion <= headerLanguageReadCount else { return nil }
        let digits: ClosedRange<UInt8> = 0x30...0x39
        guard afterVersion < headerLanguageReadCount, digits.contains(header[start + afterVersion]) else {
            return afterVersion
        }
        let afterDate = afterVersion + 8
        guard afterDate <= headerLanguageReadCount else { return nil }
        return header[(start + afterVersion)..<(start + afterDate)].allSatisfy(digits.contains)
            ? afterDate : afterVersion
    }

    public static func headerLanguage(header: Data) -> String? {
        guard let offset = languageOffset(header: header) else { return nil }
        let start = header.startIndex
        let field = header[(start + offset)..<(start + headerLanguageReadCount)]
        guard let last = field.lastIndex(where: { $0 != 0 }) else { return nil }
        let bytes = field[...last]
        guard bytes.allSatisfy({ (0x20...0x7e).contains($0) }) else { return nil }
        let language = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return language.isEmpty ? nil : language
    }

    public static func inspect(
        data: Data,
        expectedSize: Int64? = nil,
        expectedId: Int? = nil
    ) throws -> GmeResult {
        var cursor = data.startIndex
        let endIndex = data.endIndex
        return try inspectStream(
            readChunk: {
                guard cursor < endIndex else { return nil }
                let next = min(cursor + chunkSize, endIndex)
                let slice = Data(data[cursor..<next])
                cursor = next
                return slice
            },
            expectedSize: expectedSize,
            expectedId: expectedId
        )
    }

    public static func inspect(
        fileURL: URL,
        expectedSize: Int64? = nil,
        expectedId: Int? = nil,
        copyTo destinationHandle: FileHandle? = nil,
        isCancelled: () -> Bool = { false },
        progress: (Int64) -> Void = { _ in }
    ) throws -> GmeResult {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        return try inspectStream(
            readChunk: {
                try handle.read(upToCount: chunkSize)
            },
            expectedSize: expectedSize,
            expectedId: expectedId,
            copyTo: destinationHandle.map { dest in
                { chunk in try dest.write(contentsOf: chunk) }
            },
            isCancelled: isCancelled,
            progress: progress
        )
    }

    public static func inspectStream(
        readChunk: () throws -> Data?,
        expectedSize: Int64? = nil,
        expectedId: Int? = nil,
        copyTo: ((Data) throws -> Void)? = nil,
        isCancelled: () -> Bool = { false },
        progress: (Int64) -> Void = { _ in }
    ) throws -> GmeResult {
        var hasher = SHA256()
        var header = Data()
        var tail: [UInt8] = [0, 0, 0, 0]
        var size: Int64 = 0
        var sum: UInt32 = 0

        while true {
            if isCancelled() { throw GmeError.cancelled }
            guard let chunk = try readChunk(), !chunk.isEmpty else {
                break
            }
            if isCancelled() { throw GmeError.cancelled }

            if header.count < headerLanguageReadCount {
                header.append(contentsOf: chunk.prefix(headerLanguageReadCount - header.count))
            }
            chunk.withUnsafeBytes { rawBuffer in
                let bytes = rawBuffer.bindMemory(to: UInt8.self)
                for i in 0..<bytes.count {
                    let byte = bytes[i]
                    let index = size + Int64(i)
                    tail[Int(index % 4)] = byte
                    sum = sum &+ UInt32(byte)
                }
            }
            size += Int64(chunk.count)
            hasher.update(data: chunk)
            if let expectedSize, size > expectedSize {
                throw GmeError.fileLargerThanExpected
            }
            progress(size)
            if isCancelled() { throw GmeError.cancelled }
            if let copyTo {
                try copyTo(chunk)
            }
        }

        guard size >= minimumFileByteCount else {
            throw GmeError.fileIncomplete
        }
        let id = try productId(header: header)
        if let expectedSize, expectedSize != size {
            throw GmeError.sizeMismatch(expected: expectedSize, actual: size)
        }
        if let expectedId, expectedId != id {
            throw GmeError.productIdMismatch(expected: expectedId, actual: id)
        }

        var orderedTail = Data(count: 4)
        var tailSum: UInt32 = 0
        for i in 0..<4 {
            let b = tail[Int((size - 4 + Int64(i)) % 4)]
            orderedTail[i] = b
            tailSum = tailSum &+ UInt32(b)
        }
        let actualChecksum = sum &- tailSum
        let storedChecksum = readUInt32LE(orderedTail, offset: 0)
        guard storedChecksum == actualChecksum else {
            throw GmeError.checksumMismatch
        }

        let hex = digestHex(hasher.finalize())
        let language = size >= minimumLanguageFileByteCount ? headerLanguage(header: header) : nil
        return GmeResult(id: id, size: size, sha256: hex, language: language)
    }

    /// Verifies the upstream GME, then streams a language-neutral copy to a new file.
    /// The second pass hashes the source again to detect changes between passes.
    public static func adaptLanguageToUniversal(
        source: URL,
        destination: URL,
        expectedSize: Int64? = nil,
        expectedId: Int? = nil,
        expectedSha256: String? = nil,
        cancel: () -> Bool = { false },
        progress: (Int64) -> Void = { _ in }
    ) throws -> GmeResult {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var header = Data()
        let original = try inspectStream(
            readChunk: { try input.read(upToCount: chunkSize) },
            expectedSize: expectedSize,
            expectedId: expectedId,
            copyTo: { chunk in
                if header.count < headerLanguageReadCount {
                    header.append(contentsOf: chunk.prefix(headerLanguageReadCount - header.count))
                }
            },
            isCancelled: cancel
        )
        guard original.size >= minimumLanguageFileByteCount, let offset = languageOffset(header: header) else {
            throw GmeError.headerIncomplete
        }
        guard expectedSha256 == nil || expectedSha256 == original.sha256 else {
            throw GmeError.sourceChangedDuringAdaptation
        }

        try input.seek(toOffset: 0)
        let fd = open(destination.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var verified = false
        defer {
            try? output.close()
            if !verified { try? FileManager.default.removeItem(at: destination) }
        }

        let checksumAt = original.size - 4
        var position: Int64 = 0
        var sum: UInt32 = 0
        var reread = SHA256()
        var written = SHA256()
        while true {
            if cancel() { throw GmeError.cancelled }
            guard var chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            if cancel() { throw GmeError.cancelled }
            guard Int64(chunk.count) <= original.size - position else {
                throw GmeError.sourceChangedDuringAdaptation
            }
            reread.update(data: chunk)
            chunk.withUnsafeMutableBytes { rawBuffer in
                let bytes = rawBuffer.bindMemory(to: UInt8.self)
                for i in bytes.indices {
                    let index = position + Int64(i)
                    if index >= checksumAt {
                        bytes[i] = UInt8(truncatingIfNeeded: sum >> (8 * Int(index - checksumAt)))
                    } else {
                        if index >= Int64(offset), index < Int64(headerLanguageReadCount) { bytes[i] = 0 }
                        sum = sum &+ UInt32(bytes[i])
                    }
                }
            }
            try output.write(contentsOf: chunk)
            written.update(data: chunk)
            position += Int64(chunk.count)
            progress(position)
        }
        guard position == original.size, digestHex(reread.finalize()) == original.sha256 else {
            throw GmeError.sourceChangedDuringAdaptation
        }
        try output.synchronize()

        let adapted = try inspect(fileURL: destination, expectedSize: original.size, expectedId: original.id, isCancelled: cancel)
        let writtenSHA256 = digestHex(written.finalize())
        guard adapted.language == nil, adapted.sha256 == writtenSHA256 else {
            throw GmeError.languageAdaptationFailed
        }
        verified = true
        return adapted
    }

    private static func digestHex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        let b0 = UInt32(data[base])
        let b1 = UInt32(data[base + 1]) << 8
        let b2 = UInt32(data[base + 2]) << 16
        let b3 = UInt32(data[base + 3]) << 24
        return b0 | b1 | b2 | b3
    }
}

public enum GmeLanguage {
    private static let codes = [
        "GERMAN": "de", "DE": "de",
        "FRENCH": "fr", "FR": "fr",
        "DUTCH": "nl", "NL": "nl",
        "ITALIAN": "it", "ITALIA": "it", "IT": "it",
        "RUSSIAN": "ru", "RUSSIA": "ru", "RU": "ru",
        "ENGLISH": "en", "EN": "en",
    ]
    private static let padding = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))

    private static func normalize(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: padding), !value.isEmpty else { return nil }
        return value.uppercased()
    }

    public static func canonicalCode(_ raw: String?) -> String? {
        guard let value = normalize(raw) else { return nil }
        let base = value.prefix { $0 != "_" && $0 != "-" }
        return codes[value] ?? codes[String(base)]
    }

    public static func isCompatible(gmeLanguage: String?, penLanguage: String?) -> Bool {
        guard let file = normalize(gmeLanguage), let pen = normalize(penLanguage) else { return true }
        if let fileCode = canonicalCode(file), let penCode = canonicalCode(pen) {
            return fileCode == penCode
        }
        return file == pen
    }

    public static func catalogLanguageMatchesPen(_ language: CatalogLanguage, penLanguage: String?) -> Bool {
        isCompatible(gmeLanguage: language.code, penLanguage: penLanguage)
    }

    public static func differsFromPen(_ language: CatalogLanguage?, penLanguage: String?) -> Bool {
        guard let language, canonicalCode(penLanguage) != nil else { return false }
        return !catalogLanguageMatchesPen(language, penLanguage: penLanguage)
    }
}
