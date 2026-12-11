import Foundation

public enum BookMetadataError: Error, Equatable, Sendable {
    case invalidJSON
    case unexpectedCatalogSize(Int)
    case emptyParsedCatalog
    case pageDidNotMatchEdition
    case responseTooLarge
    case unexpectedNotModified
    case unexpectedAddress
}

/// A publisher `gameFiles` entry. `catalogFileId` is an opaque backend record ID on
/// `api.tiptoi.ravensburger.com`, not the pen's GME audio product ID; `tiptoi2.csv` and
/// GME headers remain authoritative for audio IDs. Metadata joins on `filename` only.
public struct AudioReference: Equatable, Hashable, Codable, Sendable {
    public let filename: String
    public let catalogFileId: String?

    public init(filename: String, catalogFileId: String? = nil) {
        self.filename = filename
        self.catalogFileId = catalogFileId
    }
}

public struct BookInfo: Equatable, Hashable, Codable, Sendable {
    public let article: String
    public let title: String
    public let series: String?
    public let description: String
    public let shortDescription: String
    public let ageFrom: Int?
    public let ageTo: Int?
    public let thumbUrl: String?
    public let coverUrl: String?
    public let audioFiles: [AudioReference]
    public let categories: [String]

    public var publisherUrl: String {
        "https://www.ravensburger.de/de-DE/pdp/\(article)"
    }

    public init(
        article: String,
        title: String,
        series: String?,
        description: String,
        shortDescription: String,
        ageFrom: Int?,
        ageTo: Int?,
        thumbUrl: String?,
        coverUrl: String?,
        audioFiles: [AudioReference],
        categories: [String] = []
    ) {
        self.article = article
        self.title = title
        self.series = series
        self.description = description
        self.shortDescription = shortDescription
        self.ageFrom = ageFrom
        self.ageTo = ageTo
        self.thumbUrl = thumbUrl
        self.coverUrl = coverUrl
        self.audioFiles = audioFiles
        self.categories = categories
    }
}

public struct PublisherDetails: Equatable, Hashable, Codable, Sendable {
    public let isbn: String?
    public let pages: Int?
    public let coverUrl: String?
    public let fetchedAt: Int64

    public init(isbn: String?, pages: Int?, coverUrl: String?, fetchedAt: Int64) {
        self.isbn = isbn
        self.pages = pages
        self.coverUrl = coverUrl
        self.fetchedAt = fetchedAt
    }
}

public enum PublisherUrls {
    private static let catalogHost = "api.tiptoi.ravensburger.com"
    private static let catalogPath = "/api/v2/catalog/"

    /// Anonymous German catalog used by the official tiptoi Manager 5.3; no OAuth is required.
    public static let catalog = "https://\(catalogHost)\(catalogPath)de_DE"

    /// Endpoint for one catalog language, or `nil` while that regional feed has no anonymous,
    /// publisher-supported source (`CatalogLanguage.liveSupported`).
    public static func catalogUrl(for language: CatalogLanguage) -> String? {
        language.liveSupported ? "https://\(catalogHost)\(catalogPath)\(language.code)" : nil
    }

    /// Strict allowlist: exactly a live language's catalog address, without query or credentials.
    public static func catalog(_ value: String) -> Bool {
        guard let components = strictHttpsComponents(value) else { return false }
        guard components.host == catalogHost, components.percentEncodedQuery == nil else { return false }
        let rawPath = components.percentEncodedPath
        return CatalogLanguage.allCases.contains { $0.liveSupported && rawPath == catalogPath + $0.code }
    }

    public static func image(_ value: String) -> Bool {
        guard let components = strictHttpsComponents(value) else { return false }
        guard let host = components.host, host == "cdn.ravensburger.de" || host == "ravensburger.cloud" else {
            return false
        }
        return components.path.hasPrefix("/images/")
    }

    public static func page(_ value: String) -> Bool {
        guard let components = strictHttpsComponents(value) else { return false }
        guard components.host == "www.ravensburger.de" else { return false }
        let path = components.path
        if path.hasPrefix("/de-DE/pdp/") { return true }
        return Self.productHtmlRegex.firstMatch(in: path, options: [], range: NSRange(path.startIndex..., in: path)) != nil
    }

    public static func validHttpDate(_ value: String) -> Bool {
        guard (1...64).contains(value.count) else { return false }
        return value.unicodeScalars.allSatisfy { $0.value >= 32 && $0.value <= 126 }
    }

    private static let productHtmlRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "^/[0-9]+/product\\.html$")
    }()
}

public enum BookMetadataParser {
    public static func parseCatalog(_ json: String) throws -> [BookInfo] {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let products = root["products"] as? [Any]
        else {
            throw BookMetadataError.invalidJSON
        }
        guard (1...10_000).contains(products.count) else {
            throw BookMetadataError.unexpectedCatalogSize(products.count)
        }

        var result: [BookInfo] = []
        for item in products {
            guard let product = item as? [String: Any] else { continue }
            guard let article = jsonText(product, "id"), isValidArticle(article) else { continue }
            let title = plainText(fromHTML: jsonText(product, "name"))
            guard !title.isEmpty else { continue }

            let rawFiles = (product["gameFiles"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
            var files: [AudioReference] = []
            var seenFileKeys = Set<String>()
            for file in rawFiles {
                let candidate = jsonText(file, "fileName") ?? jsonText(file, "url").flatMap(basename)
                guard let filename = candidate, Catalog.safeFilename(filename) else { continue }
                let lower = filename.rootLowercased()
                if seenFileKeys.insert(lower).inserted {
                    let catalogFileId = jsonText(file, "id").map { String($0.prefix(64)) }
                    files.append(AudioReference(filename: filename, catalogFileId: catalogFileId))
                }
            }
            guard !files.isEmpty else { continue }

            let rawImages = (product["images"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
            let images: [(dimension: Int, url: String)] = rawImages.compactMap { imageObj in
                guard let url = jsonText(imageObj, "url"), PublisherUrls.image(url) else { return nil }
                let dim = jsonInt(imageObj, "dimension") ?? 0
                return (dim, url)
            }.sorted { $0.dimension < $1.dimension }

            let thumb = images.first(where: { $0.dimension >= 210 })?.url ?? images.last?.url
            let cover = images.last?.url

            let rawCategories = (product["categories"] as? [Any]) ?? []
            var categories: [String] = []
            var seenCategories = Set<String>()
            for rawCategory in rawCategories {
                guard let str = rawCategory as? String else { continue }
                let cleaned = String(plainText(fromHTML: str).prefix(64))
                guard !cleaned.isEmpty else { continue }
                if seenCategories.insert(cleaned).inserted {
                    categories.append(cleaned)
                    if categories.count == 16 { break }
                }
            }

            let seriesRaw = plainText(fromHTML: jsonText(product, "series"))
            let series = seriesRaw.isEmpty ? nil : seriesRaw
            let description = plainText(fromHTML: jsonText(product, "description"))
            let shortDescription = plainText(fromHTML: jsonText(product, "shortDescription"))
            let ageFrom = jsonInt(product, "ageFrom").flatMap { $0 > 0 ? $0 : nil }
            let ageTo = jsonInt(product, "ageTo").flatMap { $0 > 0 ? $0 : nil }

            result.append(BookInfo(
                article: article,
                title: title,
                series: series,
                description: description,
                shortDescription: shortDescription,
                ageFrom: ageFrom,
                ageTo: ageTo,
                thumbUrl: thumb,
                coverUrl: cover,
                audioFiles: files,
                categories: categories
            ))
        }
        return result
    }

    /// Joins on case-insensitive filename; publisher `gameFiles[].id` is never an audio product ID.
    public static func matching(books: [BookInfo], filename: String) -> [BookInfo] {
        books.filter { book in
            book.audioFiles.contains { $0.filename.caseInsensitiveEqual(filename) }
        }
    }

    public static func parsePage(
        html: String,
        article: String,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> PublisherDetails {
        let scripts = extractJsonLdScripts(from: html)
        var matchedProduct: [String: Any]?
        for scriptBody in scripts {
            guard let data = scriptBody.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            if (obj["@type"] as? String) == "Product",
               jsonText(obj, "mpn") == article {
                matchedProduct = obj
                break
            }
        }
        guard let product = matchedProduct else {
            throw BookMetadataError.pageDidNotMatchEdition
        }

        let isbnCandidate = jsonText(product, "isbn") ?? extractDivField(from: html, label: "ISBN")
        let isbn = isbnCandidate.flatMap { validIsbn($0) ? $0 : nil }
        let pages = extractDivField(from: html, label: "Anzahl der Seiten")
            .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .flatMap { (1...10_000).contains($0) ? $0 : nil }
        let cover = jsonText(product, "image").flatMap { PublisherUrls.image($0) ? $0 : nil }
        return PublisherDetails(isbn: isbn, pages: pages, coverUrl: cover, fetchedAt: now)
    }

    public static func validIsbn(_ value: String) -> Bool {
        let digits = value.unicodeScalars.compactMap { scalar -> Character? in
            if scalar == "-" || CharacterSet.whitespacesAndNewlines.contains(scalar) {
                return nil
            }
            return Character(scalar)
        }.map { String($0).uppercased() }.joined()

        let chars = Array(digits)
        if chars.count == 13,
           (digits.hasPrefix("978") || digits.hasPrefix("979")),
           chars.allSatisfy({ $0 >= "0" && $0 <= "9" }) {
            var sum = 0
            for (i, c) in chars.enumerated() {
                let d = Int(c.asciiValue! - 48)
                sum += d * (i % 2 == 0 ? 1 : 3)
            }
            return sum % 10 == 0
        }
        if chars.count == 10,
           chars.prefix(9).allSatisfy({ $0 >= "0" && $0 <= "9" }),
           let last = chars.last,
           ((last >= "0" && last <= "9") || last == "X") {
            var sum = 0
            for (i, c) in chars.enumerated() {
                let d = (c == "X") ? 10 : Int(c.asciiValue! - 48)
                sum += d * (10 - i)
            }
            return sum % 11 == 0
        }
        return false
    }

    /// Converts HTML fragments from publisher JSON into trimmed plain text without executing scripts.
    public static func plainText(fromHTML value: String?) -> String {
        guard let value, !value.isEmpty else { return "" }
        var text = value
        text = stripRegex(Self.scriptStyleRegex, in: text, replacement: " ")
        text = stripRegex(Self.commentRegex, in: text, replacement: "")
        text = stripRegex(Self.blockTagRegex, in: text, replacement: " ")
        text = stripRegex(Self.anyTagRegex, in: text, replacement: "")
        text = decodeHtmlEntities(text)
        let collapsed = stripRegex(Self.whitespaceRegex, in: text, replacement: " ")
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Last path segment of `url`, taken from the raw percent-encoded path so `%2F` / `%5C`
    /// cannot smuggle a separator through decoding. Callers still apply `Catalog.safeFilename`.
    static func basename(_ url: String) -> String? {
        guard let components = URLComponents(string: url) else { return nil }
        let rawPath = components.percentEncodedPath
        let raw: String
        if let slash = rawPath.lastIndex(of: "/") {
            raw = String(rawPath[rawPath.index(after: slash)...])
        } else {
            raw = rawPath
        }
        guard !raw.isEmpty else { return nil }
        let lowerRaw = raw.lowercased()
        if lowerRaw.contains("%2f") || lowerRaw.contains("%5c") {
            return nil
        }
        return raw.removingPercentEncoding
    }

    private static func isValidArticle(_ value: String) -> Bool {
        let scalars = value.unicodeScalars
        guard (1...8).contains(scalars.count) else { return false }
        return scalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    private static func jsonText(_ object: [String: Any], _ key: String) -> String? {
        guard let raw = object[key], !(raw is NSNull) else { return nil }
        let text: String
        if let s = raw as? String {
            text = s
        } else if let n = raw as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                text = n.boolValue ? "true" : "false"
            } else {
                text = n.stringValue
            }
        } else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty || text == "null") ? nil : text
    }

    private static func jsonInt(_ object: [String: Any], _ key: String) -> Int? {
        guard let raw = object[key], !(raw is NSNull) else { return nil }
        if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            return n.intValue
        }
        if let s = raw as? String {
            return Int(s.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static let scriptStyleRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "<(script|style)\\b[^>]*>[\\s\\S]*?</\\1>", options: [.caseInsensitive])
    }()
    private static let commentRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "<!--[\\s\\S]*?-->")
    }()
    private static let blockTagRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "</?(?:p|div|br|li|ul|ol|h[1-6]|tr|td|th|blockquote)\\b[^>]*>", options: [.caseInsensitive])
    }()
    private static let anyTagRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "<[^>]+>")
    }()
    private static let whitespaceRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "[\\s\u{00A0}]+")
    }()
    private static let jsonLdScriptRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: "<script\\b[^>]*type\\s*=\\s*(?:\"application/ld\\+json\"|'application/ld\\+json'|application/ld\\+json)[^>]*>([\\s\\S]*?)</script>",
            options: [.caseInsensitive]
        )
    }()
    private static let divFieldRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: "<div\\b[^>]*>([^<]*)</div>\\s*<([a-zA-Z0-9]+)\\b[^>]*>([\\s\\S]*?)</\\2>",
            options: [.caseInsensitive]
        )
    }()

    private static func stripRegex(_ regex: NSRegularExpression, in text: String, replacement: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: replacement)
    }

    private static func extractJsonLdScripts(from html: String) -> [String] {
        let range = NSRange(html.startIndex..., in: html)
        return jsonLdScriptRegex.matches(in: html, options: [], range: range).compactMap { match in
            guard let bodyRange = Range(match.range(at: 1), in: html) else { return nil }
            return String(html[bodyRange])
        }
    }

    private static func extractDivField(from html: String, label: String) -> String? {
        let range = NSRange(html.startIndex..., in: html)
        let matches = divFieldRegex.matches(in: html, options: [], range: range)
        for match in matches {
            guard let labelRange = Range(match.range(at: 1), in: html),
                  let valueRange = Range(match.range(at: 3), in: html)
            else { continue }
            var labelText = decodeHtmlEntities(String(html[labelRange])).trimmingCharacters(in: .whitespacesAndNewlines)
            if labelText.hasSuffix(":") {
                labelText.removeLast()
            }
            if labelText.caseInsensitiveEqual(label) {
                return plainText(fromHTML: String(html[valueRange]))
            }
        }
        return nil
    }

    private static let namedEntities: [String: String] = [
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "nbsp": " ",
        "auml": "ä",
        "ouml": "ö",
        "uuml": "ü",
        "Auml": "Ä",
        "Ouml": "Ö",
        "Uuml": "Ü",
        "szlig": "ß",
        "ndash": "–",
        "mdash": "—",
        "bdquo": "„",
        "ldquo": "“",
        "rdquo": "”",
        "lsquo": "‘",
        "rsquo": "’",
        "euro": "€",
        "reg": "®",
        "copy": "©",
    ]

    private static let entityRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "&(?:#x([0-9a-fA-F]+)|#([0-9]+)|([a-zA-Z]+));")
    }()

    private static func decodeHtmlEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        let ns = input as NSString
        let matches = entityRegex.matches(in: input, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        var output = ""
        var cursor = 0
        for match in matches {
            let matchRange = match.range
            if matchRange.location > cursor {
                output += ns.substring(with: NSRange(location: cursor, length: matchRange.location - cursor))
            }
            var decoded: String?
            if match.range(at: 1).location != NSNotFound {
                let hex = ns.substring(with: match.range(at: 1))
                if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                    decoded = String(scalar)
                }
            } else if match.range(at: 2).location != NSNotFound {
                let dec = ns.substring(with: match.range(at: 2))
                if let code = UInt32(dec), let scalar = UnicodeScalar(code) {
                    decoded = String(scalar)
                }
            } else if match.range(at: 3).location != NSNotFound {
                let name = ns.substring(with: match.range(at: 3))
                decoded = namedEntities[name]
            }
            output += decoded ?? ns.substring(with: matchRange)
            cursor = matchRange.location + matchRange.length
        }
        if cursor < ns.length {
            output += ns.substring(from: cursor)
        }
        return output
    }
}

public struct PublisherResponse: Equatable, Sendable {
    public let notModified: Bool
    public let body: Data
    public let lastModified: String?

    public init(notModified: Bool, body: Data, lastModified: String?) {
        self.notModified = notModified
        self.body = body
        self.lastModified = lastModified
    }
}

public struct CatalogRefresh: Equatable, Sendable {
    public let refreshed: Set<CatalogLanguage>
    public let unavailable: Set<CatalogLanguage>

    public init(refreshed: Set<CatalogLanguage>, unavailable: Set<CatalogLanguage>) {
        self.refreshed = refreshed
        self.unavailable = unavailable
    }
}

/// Disk-cached publisher metadata store per `CatalogLanguage`, honoring `If-Modified-Since`
/// validators bound to the exact cached file SHA-256.
public final class BookMetadataStore: @unchecked Sendable {
    public static let catalogLimit = 20_000_000

    public typealias CatalogFetcher = @Sendable (_ url: String, _ ifModifiedSince: String?) throws -> PublisherResponse

    private struct State {
        var byLanguage: [CatalogLanguage: [BookInfo]] = [:]
        var books: [BookInfo] = []
        var pages: [String: PublisherDetails] = [:]
        var attemptedPages: Set<String> = []
    }

    private let directory: URL
    private let fetcher: CatalogFetcher
    private let state = LockedBox(State())

    public init(directory: URL, fetcher: @escaping CatalogFetcher) {
        self.directory = directory
        self.fetcher = fetcher
    }

    public var books: [BookInfo] {
        state.withLock { $0.books }
    }

    public var attemptedPages: Set<String> {
        state.withLock { $0.attemptedPages }
    }

    public func markPageAttempted(_ article: String) {
        _ = state.withLock { $0.attemptedPages.insert(article) }
    }

    public func loadCached() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for language in CatalogLanguage.allCases {
            let file = catalogFile(for: language)
            if FileManager.default.fileExists(atPath: file.path),
               let text = try? String(contentsOf: file, encoding: .utf8),
               let parsed = try? BookMetadataParser.parseCatalog(text) {
                publish(language: language, parsed: parsed)
            }
        }
        if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in files {
                let name = file.lastPathComponent
                guard name.hasPrefix("page-"), name.hasSuffix(".json") else { continue }
                let article = String(name.dropFirst("page-".count).dropLast(".json".count))
                guard let data = try? Data(contentsOf: file),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { continue }
                let isbn = (obj["isbn"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let pagesCount = (obj["pages"] as? NSNumber).map { $0.intValue }.flatMap { $0 > 0 ? $0 : nil }
                let cover = (obj["cover"] as? String).flatMap { PublisherUrls.image($0) ? $0 : nil }
                let fetchedAt = (obj["fetchedAt"] as? NSNumber)?.int64Value ?? 0
                state.withLock {
                    $0.pages[article] = PublisherDetails(isbn: isbn, pages: pagesCount, coverUrl: cover, fetchedAt: fetchedAt)
                }
            }
        }
    }

    @discardableResult
    public func refresh(languages: Set<CatalogLanguage> = CatalogLanguage.defaultSet) throws -> CatalogRefresh {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let selected = CatalogLanguage.allCases.filter { languages.contains($0) }
        var refreshed: Set<CatalogLanguage> = []
        var firstError: Error?

        for language in selected {
            guard let url = PublisherUrls.catalogUrl(for: language) else { continue }
            do {
                try refresh(language: language, url: url)
                refreshed.insert(language)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError {
            throw firstError
        }
        let unavailable = Set(selected.filter { PublisherUrls.catalogUrl(for: $0) == nil })
        return CatalogRefresh(refreshed: refreshed, unavailable: unavailable)
    }

    public func forFile(filename: String, audioId _: Int? = nil) -> [BookInfo] {
        BookMetadataParser.matching(books: books, filename: filename)
    }

    public func forEntry(_ entry: CatalogEntry) -> [BookInfo] {
        forFile(filename: entry.filename, audioId: entry.id)
    }

    public func page(article: String) -> PublisherDetails? {
        state.withLock { $0.pages[article] }
    }

    public func pageFresh(article: String, now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
        guard let details = page(article: article) else { return false }
        return now - details.fetchedAt < 7 * 86_400_000
    }

    private func catalogFile(for language: CatalogLanguage) -> URL {
        let name = language == .de ? "catalog.json" : "catalog-\(language.code).json"
        return directory.appendingPathComponent(name)
    }

    private func catalogMetaFile(for language: CatalogLanguage) -> URL {
        let name = language == .de ? "catalog-meta.json" : "catalog-meta-\(language.code).json"
        return directory.appendingPathComponent(name)
    }

    private func publish(language: CatalogLanguage, parsed: [BookInfo]) {
        state.withLock { s in
            s.byLanguage[language] = parsed
            s.books = CatalogLanguage.allCases.flatMap { s.byLanguage[$0] ?? [] }
        }
    }

    private func refresh(language: CatalogLanguage, url: String) throws {
        guard PublisherUrls.catalog(url) else {
            throw BookMetadataError.unexpectedAddress
        }
        let file = catalogFile(for: language)
        let metaFile = catalogMetaFile(for: language)

        let hasLoaded = state.withLock { !($0.byLanguage[language] ?? []).isEmpty }
        var since: String? = nil
        if hasLoaded,
           FileManager.default.fileExists(atPath: file.path),
           let diskBytes = try? Data(contentsOf: file) {
            since = cachedLastModified(metaFile: metaFile, url: url, catalogSha256: GmeFormat.sha256Hex(diskBytes))
        }

        let response = try fetcher(url, since)
        if response.notModified {
            guard since != nil else {
                throw BookMetadataError.unexpectedNotModified
            }
            state.withLock { $0.attemptedPages.removeAll() }
            return
        }
        guard response.body.count <= Self.catalogLimit else {
            throw BookMetadataError.responseTooLarge
        }
        guard let bodyText = String(data: response.body, encoding: .utf8) else {
            throw BookMetadataError.invalidJSON
        }
        let parsed = try BookMetadataParser.parseCatalog(bodyText)
        guard !parsed.isEmpty else {
            throw BookMetadataError.emptyParsedCatalog
        }
        try? FileManager.default.removeItem(at: metaFile)
        try atomicWriteFile(data: response.body, to: file)
        if let lastModified = response.lastModified, PublisherUrls.validHttpDate(lastModified) {
            let meta: [String: Any] = [
                "url": url,
                "lastModified": lastModified,
                "sha256": GmeFormat.sha256Hex(response.body),
            ]
            if let metaData = try? JSONSerialization.data(withJSONObject: meta) {
                try atomicWriteFile(data: metaData, to: metaFile)
            }
        }
        publish(language: language, parsed: parsed)
        state.withLock { $0.attemptedPages.removeAll() }
    }

    private func cachedLastModified(metaFile: URL, url: String, catalogSha256: String) -> String? {
        guard let data = try? Data(contentsOf: metaFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let lastModified = obj["lastModified"] as? String,
              (obj["url"] as? String) == url,
              (obj["sha256"] as? String) == catalogSha256,
              PublisherUrls.validHttpDate(lastModified)
        else { return nil }
        return lastModified
    }
}
