import Foundation

public enum TiptoiLogError: Error, Equatable, Sendable {
    case unsupportedMetadataSize(Int)
}

/// Parsed read-only pen identity from the 64-byte `.tiptoi.log` metadata file.
///
/// Raw serial numbers are never persisted: recognized serials are normalized and hashed with
/// `tiptoi-serial-v1:` using SHA-256, keeping only the last 4 characters as `serialSuffix`.
public struct PenIdentity: Equatable, Hashable, Codable, Sendable {
    public let key: String
    public let serialSuffix: String?
    public let firmware: String?
    public let language: String?
    public let processor: String?

    public var hasSerial: Bool {
        key.hasPrefix("serial:")
    }

    public init(
        key: String,
        serialSuffix: String?,
        firmware: String?,
        language: String?,
        processor: String?
    ) {
        self.key = key
        self.serialSuffix = serialSuffix
        self.firmware = firmware
        self.language = language
        self.processor = processor
    }

    public static let expectedByteCount = 64
    public static let serialHashNamespace = "tiptoi-serial-v1:"

    /// Session fingerprint of the full raw `.tiptoi.log` bytes (sensitive to firmware/language/padding).
    public static func sessionFingerprint(_ bytes: Data) -> String {
        GmeFormat.sha256Hex(bytes)
    }

    public static func parse(_ bytes: Data) throws -> PenIdentity {
        guard bytes.count == expectedByteCount else {
            throw TiptoiLogError.unsupportedMetadataSize(bytes.count)
        }

        let rawBytes = Array(bytes)

        func field(offset: Int) -> String? {
            let block = rawBytes[offset..<(offset + 16)]
            let endOffset = block.firstIndex(where: { $0 == 0 || $0 == 255 }) ?? (offset + 16)
            for byte in rawBytes[offset..<endOffset] {
                if byte < 32 || byte > 126 {
                    return nil
                }
            }
            for byte in rawBytes[endOffset..<(offset + 16)] {
                if byte != 0 && byte != 255 && byte != 32 {
                    return nil
                }
            }
            guard let ascii = String(bytes: rawBytes[offset..<endOffset], encoding: .ascii) else {
                return nil
            }
            let trimmed = ascii.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        let serial: String? = field(offset: 0)
            .map { $0.uppercased() }
            .flatMap { candidate in
                guard isValidNormalizedSerial(candidate) else { return nil }
                return candidate
            }

        let key: String
        if let serial {
            key = "serial:" + GmeFormat.sha256Hex(serialHashNamespace + serial)
        } else {
            key = "metadata:" + GmeFormat.sha256Hex(bytes)
        }

        let suffix = serial.map { String($0.suffix(4)) }
        return PenIdentity(
            key: key,
            serialSuffix: suffix,
            firmware: field(offset: 16),
            language: field(offset: 32),
            processor: field(offset: 48)
        )
    }

    private static func isValidNormalizedSerial(_ value: String) -> Bool {
        let scalars = value.unicodeScalars
        guard scalars.count >= 6 && scalars.count <= 16 else { return false }
        var hasDigit = false
        var hasNonZeroOrHyphen = false
        for s in scalars {
            let v = s.value
            let isUpper = v >= 65 && v <= 90
            let isDigit = v >= 48 && v <= 57
            let isHyphen = v == 45
            guard isUpper || isDigit || isHyphen else { return false }
            if isDigit { hasDigit = true }
            if v != 48 && v != 45 { hasNonZeroOrHyphen = true }
        }
        return hasDigit && hasNonZeroOrHyphen
    }
}
