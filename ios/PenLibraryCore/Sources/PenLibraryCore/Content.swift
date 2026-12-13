import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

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

    public static func == (lhs: CatalogEntry, rhs: CatalogEntry) -> Bool {
        lhs.id == rhs.id &&
            lhs.size == rhs.size &&
            lhs.version.rawScalarEqual(rhs.version) &&
            lhs.url.rawScalarEqual(rhs.url) &&
            lhs.filename.rawScalarEqual(rhs.filename)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(size)
        hashRawScalars(version, into: &hasher)
        hashRawScalars(url, into: &hasher)
        hashRawScalars(filename, into: &hasher)
    }

    public var title: String {
        let stripped = filename.hasRawSuffix(".gme")
            ? String(filename.unicodeScalars.dropLast(4))
            : filename
        let spaced = stripped.replacingOccurrences(of: "_", with: " ")
        return Self.splitCamelCase(spaced)
    }

    public var cacheKey: String {
        GmeFormat.sha256Hex("\(url)|\(version)|\(size)") + ".gme"
    }

    /// Only recognize a legacy Latin-1-as-UTF-8 spelling when the CDN URL corroborates the decoded filename.
    public var legacyFilename: String? {
        guard let legacy = Self.legacySpelling(filename),
              let urlName = urlFilename(),
              filename.rawScalarEqual(urlName)
        else {
            return nil
        }
        return legacy
    }

    public func matchesLegacyFile(name: String, audioId: Int?) -> Bool {
        guard audioId == id, name.unicodeScalars.contains("\u{FFFD}"), let legacy = legacyFilename else {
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
        guard filename.unicodeScalars.contains("\u{FFFD}"), let decoded = urlFilename() else {
            return self
        }
        if let legacy = Self.legacySpelling(decoded),
           legacy.rawScalarEqual(filename),
           Catalog.safeFilename(decoded) {
            return CatalogEntry(id: id, version: version, url: url, filename: decoded, size: size)
        }
        return self
    }

    private func urlFilename() -> String? {
        guard hasValidUriSyntax(url), let components = URLComponents(string: url) else { return nil }
        let scalars = components.path.unicodeScalars
        if let slash = scalars.lastIndex(of: "/") {
            return String(scalars[scalars.index(after: slash)...])
        }
        return components.path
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
        return decoded.unicodeScalars.contains("\u{FFFD}") ? decoded : nil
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

public enum Content {
    /// Publisher download hosts, direct and hosted catalog endpoints, and publisher images and pages.
    public static func isAllowedUrl(_ value: String) -> Bool {
        Catalog.allowedUrl(value) ||
            PublisherUrls.catalog(value) ||
            PublisherUrls.catalogIndex(value) ||
            PublisherUrls.image(value) ||
            PublisherUrls.page(value)
    }
}

struct CatalogFileKey: Hashable {
    let id: Int
    let filename: RawStringKey
    let version: RawStringKey
    let url: RawStringKey
}

extension CatalogEntry {
    var fileKey: CatalogFileKey {
        CatalogFileKey(id: id, filename: RawStringKey(filename), version: RawStringKey(version), url: RawStringKey(url))
    }
}

public enum Catalog {
    public static let url = "https://cdn.ravensburger.de/db/tiptoi2.csv"

    private static let gmePaths = [
        "cdn.ravensburger.de": "/db/applications/",
        "files.tiptoi.ravensburger.cloud": "/applications/",
    ]

    public static func allowedUrl(_ value: String) -> Bool {
        guard let host = strictHttpsComponents(value)?.host else { return false }
        return gmePaths[host] != nil
    }

    public static func allowedCsvUrl(_ value: String) -> Bool {
        guard let components = strictHttpsComponents(value) else { return false }
        return components.host == "cdn.ravensburger.de" && components.percentEncodedQuery == nil &&
            components.percentEncodedPath == "/db/tiptoi2.csv"
    }

    public static func allowedGmeUrl(_ value: String) -> Bool {
        guard let components = strictHttpsComponents(value),
              let host = components.host, let prefix = gmePaths[host],
              components.percentEncodedQuery == nil, components.hasSafePublisherPath
        else { return false }
        let path = components.percentEncodedPath
        return path.hasRawPrefix(prefix) && path.hasAsciiCaseInsensitiveSuffix(".gme")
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

    public static func parse(_ data: Data, deduplicate: Bool = true) throws -> [CatalogEntry] {
        // The public CSV currently uses Latin-1 filenames. Preserve valid UTF-8 if the feed switches.
        let text: String
        if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else {
            text = String(data: data, encoding: .isoLatin1) ?? ""
        }
        return try parse(text, deduplicate: deduplicate)
    }

    public static func parse(_ text: String, deduplicate: Bool = true) throws -> [CatalogEntry] {
        let parsedRows = try rows(text)
        var entries: [CatalogEntry] = []
        var seen = Set<CatalogFileKey>()

        for row in parsedRows {
            guard row.count == 5 else { continue }
            guard let id = Int(row[0]), let size = Int64(row[4]) else { continue }
            guard ((1...999).contains(id) || id == 14999), (28...2_000_000_000).contains(size) else { continue }
            guard allowedGmeUrl(row[2]) else { continue }
            let rawFilename = row[3]
            let filename = rawFilename.hasAsciiCaseInsensitiveSuffix(".gme") ? rawFilename : "\(rawFilename).gme"
            guard safeFilename(filename) else { continue }
            let entry = CatalogEntry(id: id, version: row[1], url: row[2], filename: filename, size: size)
            if !deduplicate || seen.insert(entry.fileKey).inserted {
                entries.append(entry)
            }
        }

        return entries.sorted { $0.title.rootLowercased().utf16LessThan($1.title.rootLowercased()) }
    }

    public static func safeFilename(_ name: String) -> Bool {
        guard !name.isEmpty, !name.unicodeScalars.allSatisfy(isKotlinWhitespace) else { return false }
        guard name.unicodeScalars.first != "." else { return false }
        guard name.utf16.count <= 200 else { return false }
        for scalar in name.unicodeScalars {
            if scalar == "/" || scalar == "\\" || scalar.value < 32 {
                return false
            }
        }
        return name.hasAsciiCaseInsensitiveSuffix(".gme")
    }

    private static func trimTrailingCR(_ value: String) -> String {
        var s = value
        while s.unicodeScalars.last == "\r" {
            s.unicodeScalars.removeLast()
        }
        return s
    }
}

/// Validates RFC 3986 / Java `URI` syntax rules: no whitespace or control characters,
/// no illegal URI delimiters, and every `%` must be followed by two ASCII hex digits.
func hasValidUriSyntax(_ value: String) -> Bool {
    guard !value.isEmpty else { return false }
    let scalars = Array(value.unicodeScalars)
    var i = 0
    while i < scalars.count {
        let s = scalars[i]
        let v = s.value
        if v <= 0x20 || (v >= 0x7F && v <= 0x9F) {
            return false
        }
        if s.properties.isWhitespace {
            return false
        }
        switch s.properties.generalCategory {
        case .spaceSeparator, .lineSeparator, .paragraphSeparator:
            return false
        default:
            break
        }
        switch v {
        case 0x22, // "
             0x3C, // <
             0x3E, // >
             0x5C, // \
             0x5E, // ^
             0x60, // `
             0x7B, // {
             0x7C, // |
             0x7D: // }
            return false
        case 0x25: // %
            guard i + 2 < scalars.count,
                  isAsciiHexDigit(scalars[i + 1]),
                  isAsciiHexDigit(scalars[i + 2])
            else {
                return false
            }
            i += 3
            continue
        default:
            break
        }
        i += 1
    }
    return true
}

private func isAsciiHexDigit(_ scalar: UnicodeScalar) -> Bool {
    let v = scalar.value
    return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x46) || (v >= 0x61 && v <= 0x66)
}

/// Parses an HTTPS URL with strict checks matching Java's `URI` allowlist contract:
/// scheme == "https", raw ASCII authority (`host[:port]`) with no userInfo, no fragment,
/// explicit port absent or exactly 443 (rejecting out-of-range/non-digit/empty ports),
/// no percent-encoded host, no malformed percent-escapes, and no unencoded whitespace/control chars.
func strictHttpsComponents(_ value: String) -> URLComponents? {
    guard hasValidUriSyntax(value) else { return nil }
    guard value.hasRawPrefix("https://") else { return nil }

    let scalars = value.unicodeScalars
    let authorityStart = scalars.index(scalars.startIndex, offsetBy: 8)
    let authorityEnd = scalars[authorityStart...].firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? scalars.endIndex
    let authority = scalars[authorityStart..<authorityEnd]
    guard !authority.isEmpty else { return nil }
    let rawPath = scalars[authorityEnd...].prefix { $0 != "?" && $0 != "#" }
    guard !rawPath.contains("["), !rawPath.contains("]") else { return nil }
    // Reject userInfo, percent-encoding, and any non-ASCII (e.g. fullwidth hostnames before IDNA normalization).
    for scalar in authority {
        if scalar.value >= 0x80 || scalar == "@" || scalar == "%" {
            return nil
        }
    }

    let rawAuthorityHost: String
    if let colon = authority.firstIndex(of: ":") {
        let hostSlice = authority[..<colon]
        let portSlice = authority[authority.index(after: colon)...]
        guard !hostSlice.isEmpty, portSlice.elementsEqual("443".unicodeScalars) else { return nil }
        rawAuthorityHost = String(hostSlice)
    } else {
        rawAuthorityHost = String(authority)
    }

    guard let components = URLComponents(string: value) else { return nil }
    guard components.scheme?.rawScalarEqual("https") == true else { return nil }
    guard components.user == nil && components.password == nil else { return nil }
    guard components.fragment == nil else { return nil }
    if let port = components.port, port != 443 {
        return nil
    }
    guard let rawHost = components.percentEncodedHost,
          !rawHost.isEmpty,
          !rawHost.unicodeScalars.contains("%"),
          let host = components.host,
          rawHost.rawScalarEqual(host),
          rawAuthorityHost.rawScalarEqual(host)
    else { return nil }
    return components
}

extension URLComponents {
    var hasSafePublisherPath: Bool {
        let rawPath = percentEncodedPath
        let lowerPath = rawPath.lowercased()
        guard !lowerPath.contains("%2f"), !lowerPath.contains("%5c") else { return false }
        let decoded = rawPath.removingPercentEncoding ?? decodePublisherPath(rawPath)
        let segments = decoded.unicodeScalars.split(separator: "/")
        return !segments.contains { $0.elementsEqual(".".unicodeScalars) || $0.elementsEqual("..".unicodeScalars) } &&
            !decoded.unicodeScalars.contains { $0 == "\\" || $0.value < 32 || (127...159).contains($0.value) }
    }
}

/// Java URI decodes invalid UTF-8 with replacement characters. Still check the full decoded path,
/// since an invalid byte must not mask an encoded control character or dot segment elsewhere.
private func decodePublisherPath(_ rawPath: String) -> String {
    let source = rawPath.utf8
    var bytes: [UInt8] = []
    var index = source.startIndex
    while index < source.endIndex {
        if source[index] == 37 {
            let start = source.index(after: index)
            let end = source.index(start, offsetBy: 2, limitedBy: source.endIndex) ?? source.endIndex
            if let byte = UInt8(String(decoding: source[start..<end], as: UTF8.self), radix: 16) {
                bytes.append(byte)
                index = end
                continue
            }
        }
        bytes.append(source[index])
        source.formIndex(after: &index)
    }
    return String(decoding: bytes, as: UTF8.self)
}

/// Matches Kotlin `Char.isWhitespace()` (`Character.isWhitespace(c) || Character.isSpaceChar(c)`):
/// includes ASCII/Unicode spaces (including NBSP) and excludes U+0085 NEL.
func isKotlinWhitespace(_ scalar: UnicodeScalar) -> Bool {
    let v = scalar.value
    if v == 0x20 || (v >= 0x09 && v <= 0x0D) || (v >= 0x1C && v <= 0x1F) {
        return true
    }
    if v < 0x80 || v == 0x85 {
        return false
    }
    switch scalar.properties.generalCategory {
    case .spaceSeparator, .lineSeparator, .paragraphSeparator:
        return true
    default:
        return false
    }
}

func hashRawScalars(_ string: String, into hasher: inout Hasher) {
    for scalar in string.unicodeScalars {
        hasher.combine(scalar.value)
    }
    hasher.combine(0xFFFF_FFFF as UInt32)
}

struct RawStringKey: Hashable, Sendable {
    let raw: String

    init(_ raw: String) {
        self.raw = raw
    }

    static func == (lhs: RawStringKey, rhs: RawStringKey) -> Bool {
        lhs.raw.rawScalarEqual(rhs.raw)
    }

    func hash(into hasher: inout Hasher) {
        hashRawScalars(raw, into: &hasher)
    }
}

private func simpleUpperScalar(_ s: UnicodeScalar) -> UnicodeScalar {
    let v = s.value
    if v >= 0x61 && v <= 0x7A { return UnicodeScalar(v - 32)! }
    if v < 0x80 { return s }
    let up = s.properties.uppercaseMapping.unicodeScalars
    if up.count == 1, let first = up.first {
        return first
    }
    return s
}

private func simpleLowerScalar(_ s: UnicodeScalar) -> UnicodeScalar {
    let v = s.value
    if v >= 0x41 && v <= 0x5A { return UnicodeScalar(v + 32)! }
    if v < 0x80 { return s }
    if v == 0x0130 { return UnicodeScalar(0x0069)! } // Simple lowercase of İ matches Java Character.toLowerCase('\u0130') == 'i'.
    let low = s.properties.lowercaseMapping.unicodeScalars
    if low.count == 1, let first = low.first {
        return first
    }
    return s
}

extension String {
    func rootLowercased() -> String {
        lowercased()
    }

    /// Exact code-point comparison without Swift's canonical NFC/NFD normalization.
    func rawScalarEqual(_ other: String) -> Bool {
        unicodeScalars.elementsEqual(other.unicodeScalars)
    }

    func hasRawPrefix(_ prefix: String) -> Bool {
        let p = prefix.unicodeScalars
        let s = unicodeScalars
        guard s.count >= p.count else { return false }
        return zip(s, p).allSatisfy { $0 == $1 }
    }

    func hasRawSuffix(_ suffix: String) -> Bool {
        let suf = Array(suffix.unicodeScalars)
        let s = Array(unicodeScalars)
        guard s.count >= suf.count else { return false }
        return s.suffix(suf.count).elementsEqual(suf)
    }

    func hasAsciiCaseInsensitiveSuffix(_ suffix: String) -> Bool {
        let suf = Array(suffix.unicodeScalars)
        let s = Array(unicodeScalars)
        guard s.count >= suf.count else { return false }
        let tail = s.suffix(suf.count)
        for (a, b) in zip(tail, suf) {
            let av = (a.value >= 0x41 && a.value <= 0x5A) ? a.value + 32 : a.value
            let bv = (b.value >= 0x41 && b.value <= 0x5A) ? b.value + 32 : b.value
            if av != bv { return false }
        }
        return true
    }

    /// UTF-16 code-unit lexicographical order matching Kotlin/JVM `String.compareTo`.
    func utf16LessThan(_ other: String) -> Bool {
        utf16.lexicographicallyPrecedes(other.utf16)
    }

    /// Scalar-by-scalar case-insensitive equality matching JVM `String.equals(other, ignoreCase = true)`:
    /// never collapses NFC vs NFD or expands `ß` to `ss`, while handling `ı`/`İ` vs `i` and
    /// supplementary-plane case pairs (e.g. Deseret `𐐀` / `𐐨`) consistently.
    func caseInsensitiveEqual(_ other: String) -> Bool {
        let a = unicodeScalars
        let b = other.unicodeScalars
        guard a.count == b.count else { return false }
        for (s1, s2) in zip(a, b) {
            if s1 == s2 { continue }
            let up1 = simpleUpperScalar(s1)
            let up2 = simpleUpperScalar(s2)
            if up1 == up2 { continue }
            if simpleLowerScalar(up1) == simpleLowerScalar(up2) { continue }
            return false
        }
        return true
    }
}

/// Strictly parses an exact 64-bit signed integer from a `JSONSerialization` value,
/// rejecting booleans, fractional/floating-point numbers, and out-of-range unsigned values.
func strictJsonInt64(_ raw: Any?) -> Int64? {
    guard let n = raw as? NSNumber else { return nil }
    #if canImport(CoreFoundation)
    guard CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
    guard !CFNumberIsFloatType(n) else { return nil }
    #endif
    let type = String(cString: n.objCType)
    if type == "d" || type == "f" || type == "B" {
        return nil
    }
    if type == "Q" {
        let u = n.uint64Value
        guard u <= UInt64(Int64.max) else { return nil }
        return Int64(u)
    }
    return n.int64Value
}

func strictJsonInt(_ raw: Any?) -> Int? {
    guard let v = strictJsonInt64(raw) else { return nil }
    return Int(exactly: v)
}

func strictJsonBool(_ raw: Any?) -> Bool? {
    guard let n = raw as? NSNumber else { return nil }
    #if canImport(CoreFoundation)
    guard CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
    #endif
    return n.boolValue
}

func isRegularOrAbsent(_ path: String) -> Bool {
    var st = stat()
    if lstat(path, &st) == 0 {
        return (st.st_mode & S_IFMT) == S_IFREG
    }
    return errno == ENOENT
}

/// Removes a regular file if present; throws `CatalogError.atomicWriteFailed` without deleting
/// when the path is a directory, symlink, or other non-regular file.
func removeRegularFileIfPresent(at url: URL) throws {
    let path = url.path
    var st = stat()
    if lstat(path, &st) != 0 {
        if errno == ENOENT {
            return
        }
        throw CatalogError.atomicWriteFailed
    }
    guard (st.st_mode & S_IFMT) == S_IFREG else {
        throw CatalogError.atomicWriteFailed
    }
    guard unlink(path) == 0 || errno == ENOENT else {
        throw CatalogError.atomicWriteFailed
    }
}

private func fsyncDescriptor(_ fd: Int32) -> Bool {
    while true {
        if fsync(fd) == 0 { return true }
        if errno != EINTR { return false }
    }
}

/// Durable atomic write to a local app-private regular file:
/// unique exclusive `.part` (`O_CREAT | O_EXCL | O_WRONLY`) -> write -> `fsync(file)` ->
/// reject non-regular destination -> atomic `rename(2)` -> `fsync(parentDir)`.
func atomicWriteFile(data: Data, to destination: URL) throws {
    let parent = destination.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

    guard isRegularOrAbsent(destination.path) else {
        throw CatalogError.atomicWriteFailed
    }

    let tempURL = parent.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).part")
    let tempPath = tempURL.path
    let fd = open(tempPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard fd >= 0 else {
        throw CatalogError.atomicWriteFailed
    }

    var renamed = false
    var fdClosed = false
    defer {
        if !fdClosed {
            _ = close(fd)
        }
        if !renamed {
            _ = unlink(tempPath)
        }
    }

    let wroteAll: Bool = data.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress else { return true }
        var remaining = rawBuffer.count
        var offset = 0
        while remaining > 0 {
            let written = write(fd, base.advanced(by: offset), remaining)
            if written < 0 {
                if errno == EINTR { continue }
                return false
            }
            if written == 0 { return false }
            offset += written
            remaining -= written
        }
        return true
    }
    guard wroteAll else {
        throw CatalogError.atomicWriteFailed
    }

    guard fsyncDescriptor(fd) else {
        throw CatalogError.atomicWriteFailed
    }

    fdClosed = true
    guard close(fd) == 0 else {
        throw CatalogError.atomicWriteFailed
    }

    guard isRegularOrAbsent(destination.path) else {
        throw CatalogError.atomicWriteFailed
    }

    guard rename(tempPath, destination.path) == 0 else {
        throw CatalogError.atomicWriteFailed
    }
    renamed = true

    let dirFd = open(parent.path, O_RDONLY | O_DIRECTORY)
    guard dirFd >= 0 else {
        throw CatalogError.atomicWriteFailed
    }
    defer { _ = close(dirFd) }
    guard fsyncDescriptor(dirFd) else {
        throw CatalogError.atomicWriteFailed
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
