import Foundation

public enum CatalogError: Error, Equatable, Sendable {
    case incompleteQuotedField
    case atomicWriteFailed
}

public struct CatalogEntry: Equatable, Hashable, Codable, Sendable {
    public let id: Int
    public let version: String
    public let url: String
    public let filename: String
    public let size: Int64

    public init(id: Int, version: String, url: String, filename: String, size: Int64) {
        self.id = id
        self.version = version
        self.url = url
        self.filename = filename
        self.size = size
    }

    public var title: String {
        let stripped = filename.hasSuffix(".gme") ? String(filename.dropLast(4)) : filename
        let spaced = stripped.replacingOccurrences(of: "_", with: " ")
        return Self.splitCamelCase(spaced)
    }

    public var cacheKey: String {
        GmeFormat.sha256Hex("\(url)|\(version)|\(size)") + ".gme"
    }

    /// Only recognize a legacy Latin-1-as-UTF-8 spelling when the CDN URL corroborates the decoded filename.
    public var legacyFilename: String? {
        guard let legacy = Self.legacySpelling(filename), filename == urlFilename() else {
            return nil
        }
        return legacy
    }

    public func matchesLegacyFile(name: String, audioId: Int?) -> Bool {
        guard audioId == id, name.contains("\u{FFFD}"), let legacy = legacyFilename else {
            return false
        }
        return legacy.caseInsensitiveEqual(name)
    }

    public func matchesFile(name: String, audioId: Int?) -> Bool {
        filename.caseInsensitiveEqual(name) || matchesLegacyFile(name: name, audioId: audioId)
    }

    public func matchesTitleFile(name: String, audioId: Int?) -> Bool {
        audioId == id && matchesFile(name: name, audioId: audioId)
    }

    public func conflictsWithFile(name: String, audioId: Int?) -> Bool {
        matchesFile(name: name, audioId: audioId ?? id)
    }

    /// A matching destination name is occupied regardless of the file's header.
    public func occupiesDestination(name: String) -> Bool {
        if filename.caseInsensitiveEqual(name) { return true }
        if let legacy = legacyFilename, name.caseInsensitiveEqual(legacy) { return true }
        return false
    }

    public func repairSavedFilename() -> CatalogEntry {
        guard filename.contains("\u{FFFD}"), let decoded = urlFilename() else {
            return self
        }
        if Self.legacySpelling(decoded) == filename && Catalog.safeFilename(decoded) {
            return CatalogEntry(id: id, version: version, url: url, filename: decoded, size: size)
        }
        return self
    }

    private func urlFilename() -> String? {
        guard let components = URLComponents(string: url) else { return nil }
        let path = components.path
        if let slash = path.lastIndex(of: "/") {
            return String(path[path.index(after: slash)...])
        }
        return path
    }

    static func legacySpelling(_ name: String) -> String? {
        let scalars = name.unicodeScalars
        if scalars.allSatisfy({ $0.value < 128 }) { return nil }
        var latin1Bytes: [UInt8] = []
        latin1Bytes.reserveCapacity(scalars.count)
        for scalar in scalars {
            guard scalar.value <= 0xFF else { return nil }
            latin1Bytes.append(UInt8(scalar.value))
        }
        let decoded = String(decoding: latin1Bytes, as: UTF8.self)
        return decoded.contains("\u{FFFD}") ? decoded : nil
    }

    private static let camelCaseRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "(?<=[a-zäöü])(?=[A-ZÄÖÜ])")
    }()

    private static func splitCamelCase(_ input: String) -> String {
        let range = NSRange(input.startIndex..., in: input)
        return camelCaseRegex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: " ")
    }
}

/// Checks whether a pen has enough free space for `size` plus a safety reserve (default 1 MiB).
public func hasInstallSpace(free: Int64?, size: Int64, requiredReserve: Int64? = nil) -> Bool {
    guard let free else { return requiredReserve == nil }
    let reserve = requiredReserve ?? 1_048_576
    return free >= reserve && free - reserve >= size
}

public enum Catalog {
    public static let url = "https://cdn.ravensburger.de/db/tiptoi2.csv"

    public static func allowedUrl(_ value: String) -> Bool {
        guard let components = strictHttpsComponents(value) else { return false }
        return components.host == "cdn.ravensburger.de"
    }

    /// RFC 4180-style CSV parser preserving quoted commas, escaped quotes, and embedded newlines.
    /// Operates on Unicode scalars so CRLF (`\r\n`) is never fused into a single Swift `Character`.
    public static func rows(_ text: String) throws -> [[String]] {
        var result: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            if s == "\"" {
                if quoted && i + 1 < scalars.count && scalars[i + 1] == "\"" {
                    field.append("\"")
                    i += 1
                } else {
                    quoted.toggle()
                }
            } else if s == "," && !quoted {
                row.append(field)
                field = ""
            } else if s == "\n" && !quoted {
                row.append(trimTrailingCR(field))
                field = ""
                result.append(row)
                row = []
            } else {
                field.unicodeScalars.append(s)
            }
            i += 1
        }
        guard !quoted else {
            throw CatalogError.incompleteQuotedField
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(trimTrailingCR(field))
            result.append(row)
        }
        return result
    }

    public static func parse(_ data: Data) throws -> [CatalogEntry] {
        // The public CSV currently uses Latin-1 filenames. Preserve valid UTF-8 if the feed switches.
        let text: String
        if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else {
            text = String(data: data, encoding: .isoLatin1) ?? ""
        }
        return try parse(text)
    }

    public static func parse(_ text: String) throws -> [CatalogEntry] {
        let parsedRows = try rows(text)
        var entries: [CatalogEntry] = []
        var seen = Set<String>()

        for row in parsedRows {
            guard row.count == 5 else { continue }
            guard let id = Int(row[0]), let size = Int64(row[4]) else { continue }
            guard ((1...999).contains(id) || id == 14999), (28...2_000_000_000).contains(size) else { continue }
            guard allowedUrl(row[2]),
                  let components = strictHttpsComponents(row[2])
            else { continue }
            let path = components.path
            guard path.hasPrefix("/db/applications/"), path.lowercased().hasSuffix(".gme") else { continue }
            let rawFilename = row[3]
            let filename = rawFilename.lowercased().hasSuffix(".gme") ? rawFilename : "\(rawFilename).gme"
            guard safeFilename(filename) else { continue }
            let entry = CatalogEntry(id: id, version: row[1], url: row[2], filename: filename, size: size)
            let dedupKey = "\(entry.filename)\u{0}\(entry.version)\u{0}\(entry.url)"
            if seen.insert(dedupKey).inserted {
                entries.append(entry)
            }
        }

        return entries.sorted { $0.title.rootLowercased() < $1.title.rootLowercased() }
    }

    public static func safeFilename(_ name: String) -> Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard !name.hasPrefix(".") else { return false }
        guard name.utf16.count <= 200 else { return false }
        for scalar in name.unicodeScalars {
            if scalar == "/" || scalar == "\\" || scalar.value < 32 {
                return false
            }
        }
        return name.lowercased().hasSuffix(".gme")
    }

    private static func trimTrailingCR(_ value: String) -> String {
        var s = value
        while s.unicodeScalars.last == "\r" {
            s.unicodeScalars.removeLast()
        }
        return s
    }
}

/// Parses an HTTPS URL with strict checks matching Java's `URI` allowlist contract:
/// scheme == "https", no userInfo, no fragment, port absent or 443, and no unencoded whitespace/control chars.
func strictHttpsComponents(_ value: String) -> URLComponents? {
    guard !value.isEmpty else { return nil }
    for scalar in value.unicodeScalars {
        if scalar.value <= 32 || scalar.value == 127 {
            return nil
        }
    }
    guard let components = URLComponents(string: value) else { return nil }
    guard components.scheme == "https" else { return nil }
    guard components.user == nil && components.password == nil else { return nil }
    guard components.fragment == nil else { return nil }
    if let port = components.port, port != 443 {
        return nil
    }
    guard let host = components.host, !host.isEmpty else { return nil }
    return components
}

extension String {
    func rootLowercased() -> String {
        lowercased()
    }

    func caseInsensitiveEqual(_ other: String) -> Bool {
        lowercased() == other.lowercased()
    }
}

/// Durable atomic write to a local app-private file (`<name>.part` -> fsync -> rename).
func atomicWriteFile(data: Data, to destination: URL) throws {
    let parent = destination.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    let temporary = parent.appendingPathComponent(destination.lastPathComponent + ".part")
    defer { try? FileManager.default.removeItem(at: temporary) }

    FileManager.default.createFile(atPath: temporary.path, contents: nil)
    let handle = try FileHandle(forWritingTo: temporary)
    do {
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
    } catch {
        try? handle.close()
        throw error
    }

    if FileManager.default.fileExists(atPath: destination.path) {
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
    } else {
        try FileManager.default.moveItem(at: temporary, to: destination)
    }
}

/// Lightweight lock box compatible with iOS 17 / macOS 14 under Swift 6 strict concurrency.
final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<R>(_ body: (inout Value) throws -> R) rethrows -> R {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}
