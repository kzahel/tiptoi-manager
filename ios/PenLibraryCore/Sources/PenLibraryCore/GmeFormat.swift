import CryptoKit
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
    case cancelled
}

public struct GmeResult: Equatable, Hashable, Sendable {
    public let id: Int
    public let size: Int64
    public let sha256: String

    public init(id: Int, size: Int64, sha256: String) {
        self.id = id
        self.size = size
        self.sha256 = sha256
    }
}

public enum GmeFormat {
    public static let headerByteCount = 24
    public static let minimumFileByteCount: Int64 = 28
    public static let magicValue: UInt32 = 0x238b
    public static let magicOffset = 8
    public static let productIdOffset = 20

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    public static func sha256Hex(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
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

    public static func inspect(
        data: Data,
        expectedSize: Int64? = nil,
        expectedId: Int? = nil
    ) throws -> GmeResult {
        var cursor = data.startIndex
        let endIndex = data.endIndex
        let chunkSize = 64 * 1024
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
                try handle.read(upToCount: 64 * 1024)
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
        var header = Data(count: headerByteCount)
        var tail: [UInt8] = [0, 0, 0, 0]
        var size: Int64 = 0
        var sum: UInt32 = 0

        while true {
            if isCancelled() { throw GmeError.cancelled }
            guard let chunk = try readChunk(), !chunk.isEmpty else {
                break
            }
            if isCancelled() { throw GmeError.cancelled }

            chunk.withUnsafeBytes { rawBuffer in
                let bytes = rawBuffer.bindMemory(to: UInt8.self)
                for i in 0..<bytes.count {
                    let byte = bytes[i]
                    let index = size + Int64(i)
                    if index < Int64(headerByteCount) {
                        header[Int(index)] = byte
                    }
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

        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return GmeResult(id: id, size: size, sha256: hex)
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
