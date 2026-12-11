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

    public static func == (lhs: AudioReference, rhs: AudioReference) -> Bool {
        lhs.filename.rawScalarEqual(rhs.filename) &&
            ((lhs.catalogFileId == nil && rhs.catalogFileId == nil) ||
                (lhs.catalogFileId != nil && rhs.catalogFileId != nil && lhs.catalogFileId!.rawScalarEqual(rhs.catalogFileId!)))
    }

    public func hash(into hasher: inout Hasher) {
        hashRawScalars(filename, into: &hasher)
        if let catalogFileId {
            hasher.combine(true)
            hashRawScalars(catalogFileId, into: &hasher)
        } else {
            hasher.combine(false)
        }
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
        guard components.host?.rawScalarEqual(catalogHost) == true,
              components.percentEncodedQuery == nil
        else { return false }
        let rawPath = components.percentEncodedPath
        return CatalogLanguage.allCases.contains { $0.liveSupported && rawPath.rawScalarEqual(catalogPath + $0.code) }
    }

    public static func image(_ value: String) -> Bool {
        guard let components = strictHttpsComponents(value) else { return false }
        guard let host = components.host,
              host.rawScalarEqual("cdn.ravensburger.de") || host.rawScalarEqual("ravensburger.cloud")
        else {
            return false
        }
        return components.path.hasRawPrefix("/images/")
    }

    public static func page(_ value: String) -> Bool {
        guard let components = strictHttpsComponents(value) else { return false }
        guard components.host?.rawScalarEqual("www.ravensburger.de") == true else { return false }
        let path = components.path
        if path.hasRawPrefix("/de-DE/pdp/") { return true }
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
            var seenFileKeys = Set<RawStringKey>()
            for file in rawFiles {
                let candidate = jsonText(file, "fileName") ?? jsonText(file, "url").flatMap(basename)
                guard let filename = candidate, Catalog.safeFilename(filename) else { continue }
                let lower = RawStringKey(filename.rootLowercased())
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
            var seenCategories = Set<RawStringKey>()
            for rawCategory in rawCategories {
                guard let str = rawCategory as? String else { continue }
                let cleaned = String(plainText(fromHTML: str).prefix(64))
                guard !cleaned.isEmpty else { continue }
                if seenCategories.insert(RawStringKey(cleaned)).inserted {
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
        var digits: [UInt32] = []
        digits.reserveCapacity(13)
        for scalar in value.unicodeScalars {
            if scalar == "-" || isKotlinWhitespace(scalar) {
                continue
            }
            let v = scalar.value
            if v == 0x78 { // 'x' -> 'X'
                digits.append(0x58)
            } else {
                digits.append(v)
            }
        }

        if digits.count == 13,
           digits[0] == 0x39 && digits[1] == 0x37 && (digits[2] == 0x38 || digits[2] == 0x39),
           digits.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) {
            var sum = 0
            for (i, v) in digits.enumerated() {
                let d = Int(v - 0x30)
                sum += d * (i % 2 == 0 ? 1 : 3)
            }
            return sum % 10 == 0
        }
        if digits.count == 10,
           digits.prefix(9).allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
           let last = digits.last,
           ((last >= 0x30 && last <= 0x39) || last == 0x58) {
            var sum = 0
            for (i, v) in digits.enumerated() {
                let d = (v == 0x58) ? 10 : Int(v - 0x30)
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
        guard hasValidUriSyntax(url), let components = URLComponents(string: url) else { return nil }
        if let rawHost = components.percentEncodedHost, rawHost.unicodeScalars.contains("%") {
            return nil
        }
        let rawPath = components.percentEncodedPath
        let raw: String
        let scalars = rawPath.unicodeScalars
        if let slash = scalars.lastIndex(of: "/") {
            raw = String(scalars[scalars.index(after: slash)...])
        } else {
            raw = rawPath
        }
        guard !raw.isEmpty else { return nil }
        let lowerRaw = raw.rootLowercased()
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
        if let parsed = strictJsonInt(raw) {
            return parsed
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
        // Core XML, HTML5 whitespace & ASCII punctuation
        "amp": "&", "AMP": "&",
        "lt": "<", "LT": "<",
        "gt": ">", "GT": ">",
        "quot": "\"", "QUOT": "\"",
        "apos": "'",
        "Tab": "\t",
        "NewLine": "\n",
        "nbsp": " ", "NonBreakingSpace": " ",
        "NoBreak": "\u{2060}",
        "ensp": "\u{2002}",
        "emsp": "\u{2003}",
        "thinsp": "\u{2009}", "ThinSpace": "\u{2009}",
        "MediumSpace": "\u{205F}",
        "ThickSpace": "\u{205F}\u{200A}",
        "ZeroWidthSpace": "\u{200B}",
        "zwnj": "\u{200C}", "zwj": "\u{200D}", "lrm": "\u{200E}", "rlm": "\u{200F}",
        "shy": "\u{00AD}",
        "excl": "!", "num": "#", "dollar": "$", "percnt": "%",
        "lpar": "(", "rpar": ")", "ast": "*", "plus": "+", "comma": ",",
        "period": ".", "sol": "/", "colon": ":", "semi": ";", "equals": "=",
        "quest": "?", "commat": "@", "lsqb": "[", "bsol": "\\", "rsqb": "]",
        "Hat": "^", "lowbar": "_", "grave": "`", "lcub": "{", "verbar": "|",
        "vert": "|", "rcub": "}", "tilde": "~",
        // Typography, math & punctuation
        "hyphen": "\u{2010}", "dash": "\u{2010}",
        "ndash": "–",
        "mdash": "—",
        "minus": "−",
        "hellip": "…",
        "bdquo": "„",
        "ldquo": "“",
        "rdquo": "”",
        "lsquo": "‘",
        "rsquo": "’",
        "sbquo": "‚",
        "laquo": "«",
        "raquo": "»",
        "lsaquo": "‹",
        "rsaquo": "›",
        "bull": "•",
        "middot": "·",
        "euro": "€",
        "pound": "£",
        "yen": "¥",
        "cent": "¢",
        "curren": "¤",
        "reg": "®", "REG": "®",
        "copy": "©", "COPY": "©",
        "trade": "™", "TRADE": "™",
        "deg": "°",
        "plusmn": "±",
        "times": "×",
        "divide": "÷",
        "micro": "µ",
        "frac14": "¼",
        "frac12": "½",
        "frac34": "¾",
        "sup1": "¹", "sup2": "²", "sup3": "³",
        "ordf": "ª", "ordm": "º",
        "sect": "§",
        "para": "¶",
        "iexcl": "¡",
        "iquest": "¿",
        "brvbar": "¦", "uml": "¨", "macr": "¯", "acute": "´", "cedil": "¸", "not": "¬",
        "permil": "‰", "dagger": "†", "Dagger": "‡",
        "prime": "′", "Prime": "″", "oline": "‾", "frasl": "⁄",
        "larr": "←", "uarr": "↑", "rarr": "→", "darr": "↓", "harr": "↔", "crarr": "↵",
        "loz": "◊", "spades": "♠", "clubs": "♣", "hearts": "♥", "diams": "♦",
        "fnof": "ƒ", "circ": "ˆ",
        // Greek letters
        "Alpha": "Α", "Beta": "Β", "Gamma": "Γ", "Delta": "Δ", "Epsilon": "Ε", "Zeta": "Ζ",
        "Eta": "Η", "Theta": "Θ", "Iota": "Ι", "Kappa": "Κ", "Lambda": "Λ", "Mu": "Μ",
        "Nu": "Ν", "Xi": "Ξ", "Omicron": "Ο", "Pi": "Π", "Rho": "Ρ", "Sigma": "Σ",
        "Tau": "Τ", "Upsilon": "Υ", "Phi": "Φ", "Chi": "Χ", "Psi": "Ψ", "Omega": "Ω",
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "zeta": "ζ",
        "eta": "η", "theta": "θ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ",
        "nu": "ν", "xi": "ξ", "omicron": "ο", "pi": "π", "rho": "ρ", "sigmaf": "ς",
        "sigma": "σ", "tau": "τ", "upsilon": "υ", "phi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        // German, French, Italian & European accented characters
        "Agrave": "À", "Aacute": "Á", "Acirc": "Â", "Atilde": "Ã", "Auml": "Ä", "Aring": "Å", "AElig": "Æ",
        "agrave": "à", "aacute": "á", "acirc": "â", "atilde": "ã", "auml": "ä", "aring": "å", "aelig": "æ",
        "Ccedil": "Ç", "ccedil": "ç",
        "ETH": "Ð", "eth": "ð",
        "Egrave": "È", "Eacute": "É", "Ecirc": "Ê", "Euml": "Ë",
        "egrave": "è", "eacute": "é", "ecirc": "ê", "euml": "ë",
        "Igrave": "Ì", "Iacute": "Í", "Icirc": "Î", "Iuml": "Ï",
        "igrave": "ì", "iacute": "í", "icirc": "î", "iuml": "ï",
        "Ntilde": "Ñ", "ntilde": "ñ",
        "Ograve": "Ò", "Oacute": "Ó", "Ocirc": "Ô", "Otilde": "Õ", "Ouml": "Ö", "Oslash": "Ø", "OElig": "Œ",
        "ograve": "ò", "oacute": "ó", "ocirc": "ô", "otilde": "õ", "ouml": "ö", "oslash": "ø", "oelig": "œ",
        "THORN": "Þ", "thorn": "þ",
        "Ugrave": "Ù", "Uacute": "Ú", "Ucirc": "Û", "Uuml": "Ü",
        "ugrave": "ù", "uacute": "ú", "ucirc": "û", "uuml": "ü",
        "Yacute": "Ý", "Yuml": "Ÿ", "yacute": "ý", "yuml": "ÿ",
        "szlig": "ß",
        "Scaron": "Š", "scaron": "š",
    ]

    private static let entityRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "&(?:#[xX]([0-9a-fA-F]+)|#([0-9]+)|([a-zA-Z][a-zA-Z0-9]*));")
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
                if let code = UInt32(hex, radix: 16), code > 0, let scalar = UnicodeScalar(code) {
                    decoded = String(scalar)
                }
            } else if match.range(at: 2).location != NSNotFound {
                let dec = ns.substring(with: match.range(at: 2))
                if let code = UInt32(dec), code > 0, let scalar = UnicodeScalar(code) {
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
    public static let pageLimit = 3_000_000

    public typealias CatalogFetcher = @Sendable (_ url: String, _ ifModifiedSince: String?) throws -> PublisherResponse
    public typealias CancellableCatalogFetcher = @Sendable (_ url: String, _ ifModifiedSince: String?, _ cancel: any CancellationCheck) throws -> PublisherResponse
    public typealias PageFetcher = @Sendable (_ url: String) throws -> String

    private struct State {
        var byLanguage: [CatalogLanguage: [BookInfo]] = [:]
        var books: [BookInfo] = []
        var pages: [String: PublisherDetails] = [:]
        var attemptedPages: Set<String> = []
    }

    private let directory: URL
    private let cancellableFetcher: CancellableCatalogFetcher
    private let pageFetcher: PageFetcher
    private let refreshLock = NSLock()
    private let state = LockedBox(State())

    public init(
        directory: URL,
        cancellableFetcher: @escaping CancellableCatalogFetcher,
        pageFetcher: PageFetcher? = nil
    ) {
        self.directory = directory
        self.cancellableFetcher = cancellableFetcher
        self.pageFetcher = pageFetcher ?? { url in
            let transport = SecureHttpTransport()
            let data = try transport.get(url: url, maxBytes: Self.pageLimit, allowUrl: PublisherUrls.page)
            return String(decoding: data, as: UTF8.self)
        }
    }

    public convenience init(
        directory: URL,
        fetcher: @escaping CatalogFetcher,
        pageFetcher: PageFetcher? = nil
    ) {
        self.init(
            directory: directory,
            cancellableFetcher: { url, since, cancel in
                try cancel.checkCancelled()
                let response = try fetcher(url, since)
                try cancel.checkCancelled()
                return response
            },
            pageFetcher: pageFetcher
        )
    }

    public convenience init(directory: URL, transport: any HttpTransport) {
        self.init(
            directory: directory,
            cancellableFetcher: { url, since, cancel in
                try transport.conditionalGet(
                    url: url,
                    maxBytes: Self.catalogLimit,
                    allowUrl: PublisherUrls.catalog,
                    ifModifiedSince: since,
                    cancel: cancel
                )
            },
            pageFetcher: { url in
                let data = try transport.get(url: url, maxBytes: Self.pageLimit, allowUrl: PublisherUrls.page)
                return String(decoding: data, as: UTF8.self)
            }
        )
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
        refreshLock.lock()
        defer { refreshLock.unlock() }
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
                guard name.hasRawPrefix("page-"), name.hasRawSuffix(".json") else { continue }
                let article = String(name.unicodeScalars.dropFirst("page-".count).dropLast(".json".count))
                guard let data = try? Data(contentsOf: file),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { continue }
                let isbn = (obj["isbn"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let pagesCount: Int?
                if let rawPages = obj["pages"], !(rawPages is NSNull) {
                    guard let parsed = strictJsonInt(rawPages) else { continue }
                    pagesCount = parsed > 0 ? parsed : nil
                } else {
                    pagesCount = nil
                }
                let cover = (obj["cover"] as? String).flatMap { PublisherUrls.image($0) ? $0 : nil }
                let fetchedAt: Int64
                if let rawFetchedAt = obj["fetchedAt"], !(rawFetchedAt is NSNull) {
                    guard let parsed = strictJsonInt64(rawFetchedAt) else { continue }
                    fetchedAt = parsed
                } else {
                    fetchedAt = 0
                }
                state.withLock {
                    $0.pages[article] = PublisherDetails(isbn: isbn, pages: pagesCount, coverUrl: cover, fetchedAt: fetchedAt)
                }
            }
        }
    }

    @discardableResult
    public func refresh(
        languages: Set<CatalogLanguage> = CatalogLanguage.defaultSet,
        cancel: any CancellationCheck = NoopCancellationCheck.none
    ) throws -> CatalogRefresh {
        try cancel.checkCancelled()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let selected = CatalogLanguage.allCases.filter { languages.contains($0) }
        var refreshed: Set<CatalogLanguage> = []
        var firstError: Error?

        for language in selected {
            try cancel.checkCancelled()
            guard let url = PublisherUrls.catalogUrl(for: language) else { continue }
            do {
                try refresh(language: language, url: url, cancel: cancel)
                refreshed.insert(language)
            } catch is TransferCancelledError {
                throw TransferCancelledError()
            } catch HttpTransportError.cancelled {
                throw TransferCancelledError()
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        try cancel.checkCancelled()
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
        let (age, overflow) = now.subtractingReportingOverflow(details.fetchedAt)
        if overflow {
            return false
        }
        return age >= 0 && age < 7 * 86_400_000
    }

    /// Marks `article` as attempted for this session; returns `true` only on the first attempt.
    public func tryMarkPageAttempted(_ article: String) -> Bool {
        state.withLock { $0.attemptedPages.insert(article).inserted }
    }

    @discardableResult
    public func fetchPage(
        book: BookInfo,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> PublisherDetails {
        let url = book.publisherUrl
        guard PublisherUrls.page(url) else {
            throw BookMetadataError.unexpectedAddress
        }
        let html = try pageFetcher(url)
        let details = try BookMetadataParser.parsePage(html: html, article: book.article, now: now)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let json: [String: Any] = [
            "isbn": details.isbn ?? NSNull(),
            "pages": details.pages ?? NSNull(),
            "cover": details.coverUrl ?? NSNull(),
            "fetchedAt": details.fetchedAt,
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        try atomicWriteFile(data: data, to: directory.appendingPathComponent("page-\(book.article).json"))
        state.withLock { $0.pages[book.article] = details }
        return details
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

    private func refresh(language: CatalogLanguage, url: String, cancel: any CancellationCheck) throws {
        refreshLock.lock()
        defer { refreshLock.unlock() }
        try cancel.checkCancelled()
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

        let response = try cancellableFetcher(url, since, cancel)
        try cancel.checkCancelled()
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
        try cancel.checkCancelled()
        try removeRegularFileIfPresent(at: metaFile)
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
