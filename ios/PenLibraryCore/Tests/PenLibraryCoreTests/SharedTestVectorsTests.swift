import Foundation
import Testing
@testable import PenLibraryCore

@Suite("Shared Cross-Platform Test Vectors")
struct SharedTestVectorsTests {
    private func vectorsDirectory() throws -> URL {
        // ios/PenLibraryCore/Tests/PenLibraryCoreTests/SharedTestVectorsTests.swift -> repo root
        let thisFile = URL(fileURLWithPath: #filePath)
        let repoRoot = thisFile
            .deletingLastPathComponent() // PenLibraryCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // PenLibraryCore
            .deletingLastPathComponent() // ios
            .deletingLastPathComponent() // repo root
        let dir = repoRoot.appendingPathComponent("shared/test-vectors", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: dir.path), "Expected shared/test-vectors at \(dir.path)")
        return dir
    }

    private func loadJSON(_ name: String) throws -> [String: Any] {
        let url = try vectorsDirectory().appendingPathComponent(name)
        let data = try Data(contentsOf: url)
        let obj = try JSONSerialization.jsonObject(with: data)
        return try #require(obj as? [String: Any])
    }

    private func hexToData(_ hex: String) throws -> Data {
        try #require(hex.count % 2 == 0)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            let byte = try #require(UInt8(hex[idx..<next], radix: 16))
            bytes.append(byte)
            idx = next
        }
        return Data(bytes)
    }

    private func parseEntry(_ dict: [String: Any]) throws -> CatalogEntry {
        CatalogEntry(
            id: try #require((dict["id"] as? NSNumber)?.intValue),
            version: try #require(dict["version"] as? String),
            url: try #require(dict["url"] as? String),
            filename: try #require(dict["filename"] as? String),
            size: try #require((dict["size"] as? NSNumber)?.int64Value)
        )
    }

    private func parseSavedFile(_ dict: [String: Any]) throws -> SavedPenFile {
        SavedPenFile(
            name: try #require(dict["name"] as? String),
            size: try #require((dict["size"] as? NSNumber)?.int64Value),
            id: (dict["id"] as? NSNumber)?.intValue,
            problem: dict["problem"] as? String,
            modifiedAt: (dict["modifiedAt"] as? NSNumber)?.int64Value
        )
    }

    @Test func tiptoiLogVectors() throws {
        let root = try loadJSON("tiptoi_log.json")
        let validCases = try #require(root["valid"] as? [[String: Any]])
        var byName: [String: (PenIdentity, String)] = [:]

        for c in validCases {
            let name = try #require(c["name"] as? String)
            let bytes = try hexToData(try #require(c["hex"] as? String))
            let identity = try PenIdentity.parse(bytes)
            let fingerprint = PenIdentity.sessionFingerprint(bytes)

            #expect(identity.hasSerial == (c["hasSerial"] as? Bool), Comment(rawValue: "\(name): hasSerial"))
            #expect(identity.key == (c["key"] as? String), Comment(rawValue: "\(name): key"))
            #expect(identity.serialSuffix == (c["serialSuffix"] as? String), Comment(rawValue: "\(name): serialSuffix"))
            #expect(identity.firmware == (c["firmware"] as? String), Comment(rawValue: "\(name): firmware"))
            #expect(identity.language == (c["language"] as? String), Comment(rawValue: "\(name): language"))
            #expect(identity.processor == (c["processor"] as? String), Comment(rawValue: "\(name): processor"))
            #expect(fingerprint == (c["fingerprint"] as? String), Comment(rawValue: "\(name): fingerprint"))
            byName[name] = (identity, fingerprint)
        }

        let invalidLengths = try #require(root["invalidLength"] as? [[String: Any]])
        for c in invalidLengths {
            let bytes = try hexToData(try #require(c["hex"] as? String))
            #expect(throws: TiptoiLogError.self) {
                _ = try PenIdentity.parse(bytes)
            }
        }

        let stabilityGroups = try #require(root["stabilityGroups"] as? [[String: Any]])
        for group in stabilityGroups {
            let names = try #require(group["cases"] as? [String])
            let resolved = try names.map { try #require(byName[$0]) }
            if (group["sameKey"] as? Bool) == true {
                #expect(Set(resolved.map(\.0.key)).count == 1)
            }
            if (group["distinctFingerprints"] as? Bool) == true {
                #expect(Set(resolved.map(\.1)).count == resolved.count)
            }
        }
    }

    @Test func gmeFormatVectors() throws {
        let root = try loadJSON("gme_format.json")
        let validCases = try #require(root["valid"] as? [[String: Any]])
        for c in validCases {
            let name = try #require(c["name"] as? String)
            let data = try hexToData(try #require(c["hex"] as? String))
            let expectedId = try #require((c["expectedId"] as? NSNumber)?.intValue)
            let expectedSize = try #require((c["expectedSize"] as? NSNumber)?.int64Value)
            let expectedSha = try #require(c["sha256"] as? String)

            #expect(try GmeFormat.productId(header: data) == expectedId, Comment(rawValue: name))
            let result = try GmeFormat.inspect(data: data, expectedSize: expectedSize, expectedId: expectedId)
            #expect(result.id == expectedId, Comment(rawValue: name))
            #expect(result.size == expectedSize, Comment(rawValue: name))
            #expect(result.sha256 == expectedSha, Comment(rawValue: name))
        }

        let invalidCases = try #require(root["invalid"] as? [[String: Any]])
        for c in invalidCases {
            let name = try #require(c["name"] as? String)
            let reason = try #require(c["reason"] as? String)
            let data = try hexToData(try #require(c["hex"] as? String))
            let headerValid = try #require(c["headerValid"] as? Bool)
            if headerValid {
                let headerId = try #require((c["headerId"] as? NSNumber)?.intValue)
                #expect(try GmeFormat.productId(header: data) == headerId, Comment(rawValue: name))
            } else {
                do {
                    _ = try GmeFormat.productId(header: data)
                    Issue.record("Expected header error for \(name)")
                } catch let error as GmeError {
                    switch reason {
                    case "header_incomplete":
                        #expect(error == .headerIncomplete, Comment(rawValue: name))
                    case "bad_magic":
                        #expect(error == .unrecognizedMagic, Comment(rawValue: name))
                    case "unsupported_product_id":
                        #expect(error == .unsupportedProductId, Comment(rawValue: name))
                    default:
                        Issue.record("Unexpected header failure reason \(reason) for \(name)")
                    }
                }
            }
            let expectedSize = (c["expectedSize"] as? NSNumber)?.int64Value
            let expectedId = (c["expectedId"] as? NSNumber)?.intValue
            do {
                _ = try GmeFormat.inspect(data: data, expectedSize: expectedSize, expectedId: expectedId)
                Issue.record("Expected inspect error for \(name)")
            } catch let error as GmeError {
                switch reason {
                case "header_incomplete", "file_incomplete":
                    #expect(error == .fileIncomplete, Comment(rawValue: name))
                case "bad_magic":
                    #expect(error == .unrecognizedMagic, Comment(rawValue: name))
                case "unsupported_product_id":
                    #expect(error == .unsupportedProductId, Comment(rawValue: name))
                case "id_mismatch":
                    if case .productIdMismatch(let exp, let act) = error {
                        #expect(exp == expectedId, Comment(rawValue: name))
                        #expect(act == (c["headerId"] as? NSNumber)?.intValue, Comment(rawValue: name))
                    } else {
                        Issue.record("Expected productIdMismatch for \(name), got \(error)")
                    }
                case "size_larger":
                    #expect(error == .fileLargerThanExpected, Comment(rawValue: name))
                case "size_smaller":
                    if case .sizeMismatch(let exp, let act) = error {
                        #expect(exp == expectedSize, Comment(rawValue: name))
                        #expect(act == Int64(data.count), Comment(rawValue: name))
                    } else {
                        Issue.record("Expected sizeMismatch for \(name), got \(error)")
                    }
                case "checksum_mismatch":
                    #expect(error == .checksumMismatch, Comment(rawValue: name))
                default:
                    Issue.record("Unknown failure reason \(reason) for \(name)")
                }
            }
        }

        // 32-bit unsigned checksum wrap vector (> 4 GiB byte sum).
        let wrapCases = try #require(root["checksumWrap"] as? [[String: Any]])
        for c in wrapCases {
            let name = try #require(c["name"] as? String)
            let header = try hexToData(try #require(c["headerHex"] as? String))
            let repeatByte = UInt8(try #require((c["repeatByte"] as? NSNumber)?.intValue))
            let repeatCount = try #require((c["repeatCount"] as? NSNumber)?.intValue)
            let trailer = try hexToData(try #require(c["trailerHex"] as? String))
            let corruptTrailer = try hexToData(try #require(c["corruptTrailerHex"] as? String))
            let expectedId = try #require((c["expectedId"] as? NSNumber)?.intValue)
            let expectedSize = try #require((c["expectedSize"] as? NSNumber)?.int64Value)
            let expectedSha = try #require(c["sha256"] as? String)

            func inspectSynthetic(trailerBytes: Data) throws -> GmeResult {
                let fullChunk = Data(repeating: repeatByte, count: 64 * 1024)
                var stage = 0
                var remaining = repeatCount
                return try GmeFormat.inspectStream(
                    readChunk: {
                        switch stage {
                        case 0:
                            stage = 1
                            return header
                        case 1:
                            if remaining <= 0 {
                                stage = 2
                                return trailerBytes
                            }
                            let n = min(remaining, fullChunk.count)
                            remaining -= n
                            return n == fullChunk.count ? fullChunk : Data(repeating: repeatByte, count: n)
                        default:
                            return nil
                        }
                    },
                    expectedSize: expectedSize,
                    expectedId: expectedId
                )
            }

            let ok = try inspectSynthetic(trailerBytes: trailer)
            #expect(ok.id == expectedId, Comment(rawValue: name))
            #expect(ok.size == expectedSize, Comment(rawValue: name))
            #expect(ok.sha256 == expectedSha, Comment(rawValue: name))

            #expect(throws: GmeError.checksumMismatch) {
                _ = try inspectSynthetic(trailerBytes: corruptTrailer)
            }
        }
    }

    @Test func csvAndCatalogVectors() throws {
        let root = try loadJSON("csv_and_catalog.json")

        let csv = try #require(root["csv"] as? [String: Any])
        let utf8Entries = try Catalog.parse(try hexToData(try #require(csv["utf8Hex"] as? String)))
        let latin1Entries = try Catalog.parse(try hexToData(try #require(csv["latin1Hex"] as? String)))
        #expect(utf8Entries == latin1Entries)

        let expectedEntries = try #require(csv["expectedEntries"] as? [[String: Any]])
        try #require(utf8Entries.count == expectedEntries.count)
        for (i, exp) in expectedEntries.enumerated() {
            let actual = utf8Entries[i]
            #expect(actual.id == (exp["id"] as? NSNumber)?.intValue)
            #expect(actual.version == (exp["version"] as? String))
            #expect(actual.url == (exp["url"] as? String))
            #expect(actual.filename == (exp["filename"] as? String))
            #expect(actual.size == (exp["size"] as? NSNumber)?.int64Value)
            #expect(actual.title == (exp["title"] as? String))
            #expect(actual.cacheKey == (exp["cacheKey"] as? String))
            #expect(actual.legacyFilename == (exp["legacyFilename"] as? String))
        }

        let unclosed = try #require(csv["invalidUnclosedQuote"] as? String)
        #expect(throws: CatalogError.incompleteQuotedField) {
            _ = try Catalog.parse(unclosed)
        }

        let legacyCases = try #require(root["legacyMatching"] as? [[String: Any]])
        for c in legacyCases {
            let entry = try parseEntry(try #require(c["entry"] as? [String: Any]))
            #expect(entry.legacyFilename == (c["expectedLegacyFilename"] as? String))
            let checks = try #require(c["checks"] as? [[String: Any]])
            for check in checks {
                let file = try #require(check["name"] as? String)
                let audioId = (check["audioId"] as? NSNumber)?.intValue
                #expect(entry.matchesFile(name: file, audioId: audioId) == (check["matchesFile"] as? Bool))
                #expect(entry.matchesTitleFile(name: file, audioId: audioId) == (check["matchesTitleFile"] as? Bool))
                #expect(entry.conflictsWithFile(name: file, audioId: audioId) == (check["conflictsWithFile"] as? Bool))
                #expect(entry.occupiesDestination(name: file) == (check["occupiesDestination"] as? Bool))
            }
            if let legacyName = checks.compactMap({ $0["name"] as? String }).first(where: { $0.contains("\u{FFFD}") }) {
                let legacyEntry = CatalogEntry(id: entry.id, version: entry.version, url: entry.url, filename: legacyName, size: entry.size)
                #expect(legacyEntry.repairSavedFilename().filename == (c["repairFromLegacy"] as? String))
            }
        }

        let pub = try #require(root["publisherCatalog"] as? [String: Any])
        let books = try BookMetadataParser.parseCatalog(try #require(pub["json"] as? String))
        #expect(books.map(\.article) == (pub["expectedArticles"] as? [String]))
        let expectedBooks = try #require(pub["expectedBooks"] as? [[String: Any]])
        try #require(books.count == expectedBooks.count)
        for (i, exp) in expectedBooks.enumerated() {
            let actual = books[i]
            #expect(actual.article == (exp["article"] as? String))
            #expect(actual.title == (exp["title"] as? String))
            #expect(actual.series == (exp["series"] as? String))
            #expect(actual.description == (exp["description"] as? String))
            #expect(actual.shortDescription == (exp["shortDescription"] as? String))
            #expect(actual.ageFrom == (exp["ageFrom"] as? NSNumber)?.intValue)
            #expect(actual.ageTo == (exp["ageTo"] as? NSNumber)?.intValue)
            #expect(actual.thumbUrl == (exp["thumbUrl"] as? String))
            #expect(actual.coverUrl == (exp["coverUrl"] as? String))
            #expect(actual.publisherUrl == (exp["shopUrl"] as? String))
            #expect(actual.categories == (exp["categories"] as? [String]))
            let rawAudio = try #require(exp["audioFiles"] as? [[String: Any]])
            let expectedAudio = try rawAudio.map {
                AudioReference(filename: try #require($0["filename"] as? String), catalogFileId: $0["catalogFileId"] as? String)
            }
            #expect(actual.audioFiles == expectedAudio)
        }

        let joins = try #require(pub["filenameJoins"] as? [[String: Any]])
        for join in joins {
            let filename = try #require(join["filename"] as? String)
            let expected = try #require(join["expectedArticles"] as? [String])
            #expect(BookMetadataParser.matching(books: books, filename: filename).map(\.article) == expected)
        }

        let emptyJson = try #require(pub["emptyCatalogJson"] as? String)
        #expect(throws: BookMetadataError.unexpectedCatalogSize(0)) {
            _ = try BookMetadataParser.parseCatalog(emptyJson)
        }

        let v1 = try #require(root["catalogV1"] as? [String: Any])
        let expectedLocale = try #require(v1["expectedLocale"] as? String)
        let v1Data = try JSONSerialization.data(withJSONObject: try #require(v1["payload"] as? [String: Any]))
        let hosted = try BookMetadataParser.parseCatalogV1(String(decoding: v1Data, as: UTF8.self), expectedLocale: expectedLocale)
        #expect(hosted.locale == expectedLocale)
        let fields = try #require(v1["payload"] as? [String: Any])
        #expect(hosted.updatedAt == fields["updatedAt"] as? String)
        #expect(hosted.sourceUpdatedAt == fields["sourceUpdatedAt"] as? String)
        let v1Files = try #require(v1["expectedFiles"] as? [[String: Any]])
        #expect(try v1Files.map(parseEntry) == hosted.entries)
        let v1Books = try #require(v1["expectedBooks"] as? [[String: Any]])
        #expect(try JSONDecoder().decode([BookInfo].self, from: JSONSerialization.data(withJSONObject: v1Books)) == hosted.books)
        #expect(hosted.books.map(\.publisherUrl) == v1Books.map { $0["publisherUrl"] as? String })
        for invalid in try #require(v1["invalid"] as? [[String: Any]]) {
            let name = try #require(invalid["name"] as? String)
            let locale = try #require(invalid["expectedLocale"] as? String)
            let data = try JSONSerialization.data(withJSONObject: try #require(invalid["payload"] as? [String: Any]))
            #expect(throws: BookMetadataError.self, Comment(rawValue: name)) {
                _ = try BookMetadataParser.parseCatalogV1(String(decoding: data, as: UTF8.self), expectedLocale: locale)
            }
        }

        let isbnCases = try #require(root["isbn"] as? [[String: Any]])
        for c in isbnCases {
            let val = try #require(c["value"] as? String)
            let valid = try #require(c["valid"] as? Bool)
            #expect(BookMetadataParser.validIsbn(val) == valid, Comment(rawValue: val))
        }

        let page = try #require(root["publisherPage"] as? [String: Any])
        let article = try #require(page["article"] as? String)
        let pages = try #require(page["pages"] as? Int)
        for label in try #require(page["labels"] as? [String]) {
            let html = """
                <script type="application/ld+json">{"@type":"Product","mpn":"\(article)"}</script>
                <div>\(label):</div><div>\(pages)</div>
                """
            #expect(try BookMetadataParser.parsePage(html: html, article: article).pages == pages, Comment(rawValue: label))
        }

        let allow = try #require(root["urlAllowlists"] as? [String: Any])
        let validators: [(String, (String) -> Bool)] = [
            ("catalogDownload", Catalog.allowedUrl),
            ("csvDownload", Catalog.allowedCsvUrl),
            ("hostedCatalog", PublisherUrls.catalogIndex),
            ("gmeDownload", Catalog.allowedGmeUrl),
            ("publisherCatalog", PublisherUrls.catalog),
            ("publisherImage", PublisherUrls.image),
            ("publisherPage", PublisherUrls.page),
        ]
        for (key, validator) in validators {
            for c in try #require(allow[key] as? [[String: Any]]) {
                let url = try #require(c["url"] as? String)
                let allowed = try #require(c["allowed"] as? Bool)
                #expect(validator(url) == allowed, Comment(rawValue: "\(key): \(url)"))
                if allowed {
                    #expect(Content.isAllowedUrl(url), Comment(rawValue: url))
                }
            }
        }

        let unicode = try #require(root["unicodeParity"] as? [String: Any])
        for c in try #require(unicode["safeFilenameCases"] as? [[String: Any]]) {
            let name = try #require(c["name"] as? String)
            let filename = try #require(c["filename"] as? String)
            let safe = try #require(c["safe"] as? Bool)
            #expect(Catalog.safeFilename(filename) == safe, Comment(rawValue: name))
        }
        for c in try #require(unicode["nfcVsNfdCorroboration"] as? [[String: Any]]) {
            let name = try #require(c["name"] as? String)
            let entry = try parseEntry(try #require(c["entry"] as? [String: Any]))
            let expected = c["expectedLegacyFilename"] as? String
            if let expected {
                let actual = try #require(entry.legacyFilename, Comment(rawValue: name))
                #expect(actual.rawScalarEqual(expected), Comment(rawValue: name))
            } else {
                #expect(entry.legacyFilename == nil, Comment(rawValue: name))
            }
        }
        for c in try #require(unicode["caseInsensitiveOccupancy"] as? [[String: Any]]) {
            let name = try #require(c["name"] as? String)
            let entry = try parseEntry(try #require(c["entry"] as? [String: Any]))
            let candidate = try #require(c["candidate"] as? String)
            let occupies = try #require(c["occupies"] as? Bool)
            #expect(entry.occupiesDestination(name: candidate) == occupies, Comment(rawValue: name))
        }
        let distinctIds = try #require(unicode["csvDistinctAudioIdsSameFile"] as? [String: Any])
        let parsedDistinct = try Catalog.parse(try #require(distinctIds["csv"] as? String))
        let expectedDistinctIds = try #require(distinctIds["expectedIds"] as? [Int])
        #expect(parsedDistinct.map(\.id) == expectedDistinctIds)
    }

    @Test func downloadLogVectors() throws {
        let root = try loadJSON("download_log.json")

        for c in try #require(root["parseCases"] as? [[String: Any]]) {
            let name = try #require(c["name"] as? String)
            let data = try hexToData(try #require(c["hex"] as? String))
            let expected = try #require(c["expectedIds"] as? [Int])
            #expect(PendingTapRequests.parseDownloadLog(data) == expected, Comment(rawValue: name))
        }

        for c in try #require(root["resolveCases"] as? [[String: Any]]) {
            let name = try #require(c["name"] as? String)
            let audioIds = try #require(c["audioIds"] as? [Int])
            let catalog = try (try #require(c["catalog"] as? [[String: Any]])).map(parseEntry)
            let installed = try (try #require(c["installedFiles"] as? [[String: Any]])).map(parseSavedFile)
            let resolved = resolveTapRequests(audioIds: audioIds, catalog: catalog, installedFiles: installed)
            let expected = try #require(c["expected"] as? [[String: Any]])

            try #require(resolved.count == expected.count, Comment(rawValue: name))
            for (i, exp) in expected.enumerated() {
                let actual = resolved[i]
                let expectedAudioId = try #require((exp["audioId"] as? NSNumber)?.intValue)
                #expect(actual.audioId == expectedAudioId)
                let kind = try #require(exp["kind"] as? String)
                switch kind {
                case "ready":
                    if case .ready(_, let entry) = actual {
                        let expectedName = try #require(exp["filename"] as? String)
                        #expect(entry.filename.rawScalarEqual(expectedName))
                    } else {
                        Issue.record("Expected ready for \(name)[\(i)]")
                    }
                case "ambiguous":
                    if case .ambiguous(_, let candidates) = actual {
                        let expectedNames = try #require(exp["filenames"] as? [String])
                        try #require(candidates.count == expectedNames.count)
                        for (candidate, expName) in zip(candidates, expectedNames) {
                            #expect(candidate.filename.rawScalarEqual(expName), Comment(rawValue: name))
                        }
                    } else {
                        Issue.record("Expected ambiguous for \(name)[\(i)]")
                    }
                case "unknown":
                    if case .unknown = actual {
                        // ok
                    } else {
                        Issue.record("Expected unknown for \(name)[\(i)]")
                    }
                default:
                    Issue.record("Unexpected kind \(kind)")
                }
            }
        }

        for c in try #require(root["autoInstallCases"] as? [[String: Any]]) {
            let name = try #require(c["name"] as? String)
            let entry = try parseEntry(try #require(c["entry"] as? [String: Any]))
            let candidates = try (try #require(c["matchingCandidates"] as? [[String: Any]])).map(parseEntry)
            let installed = try (try #require(c["installedFiles"] as? [[String: Any]])).map(parseSavedFile)
            let free = (c["freeBytes"] as? NSNumber)?.int64Value
            let enabled = try #require(c["autoEnabled"] as? Bool)
            let expected = try #require(c["expected"] as? Bool)

            #expect(
                canAutoInstallEntry(
                    entry: entry,
                    matchingCandidates: candidates,
                    installedFiles: installed,
                    freeBytes: free,
                    autoEnabled: enabled
                ) == expected,
                Comment(rawValue: name)
            )
        }
    }

    @Test func syncAndCleanupVectors() throws {
        let root = try loadJSON("sync_and_cleanup.json")

        for c in try #require(root["penPlans"] as? [[String: Any]]) {
            let name = try #require(c["name"] as? String)
            let files = try (try #require(c["installedFiles"] as? [[String: Any]])).map(parseSavedFile)
            let targets = try (try #require(c["targets"] as? [[String: Any]])).map(parseEntry)
            let profile = PenProfile(
                id: "00000000-0000-4000-8000-000000000001",
                identity: PenIdentity(key: "serial:" + String(repeating: "a", count: 64), serialSuffix: "1234", firmware: nil, language: nil, processor: nil),
                name: "Test Pen",
                lastSeen: 1000,
                fingerprint: String(repeating: "b", count: 64),
                tree: "fixture://tree",
                files: files,
                free: 100_000_000
            )
            let plan = PenPlan.create(profile: profile, targets: targets)
            #expect(plan.items.map(\.state.rawValue) == (c["expectedStates"] as? [String]), Comment(rawValue: name))
            #expect(plan.bytes == (c["expectedAddBytes"] as? NSNumber)?.int64Value, Comment(rawValue: name))
            #expect(plan.conflicts == (c["expectedConflicts"] as? NSNumber)?.intValue, Comment(rawValue: name))
        }

        for c in try #require(root["installSpace"] as? [[String: Any]]) {
            let name = try #require(c["name"] as? String)
            let result = hasInstallSpace(
                free: (c["free"] as? NSNumber)?.int64Value,
                size: try #require((c["size"] as? NSNumber)?.int64Value),
                requiredReserve: (c["requiredReserve"] as? NSNumber)?.int64Value
            )
            #expect(result == (c["expected"] as? Bool), Comment(rawValue: name))
        }

        for c in try #require(root["removalProtection"] as? [[String: Any]]) {
            let filename = try #require(c["filename"] as? String)
            let id = (c["id"] as? NSNumber)?.intValue
            #expect(BookActions.removable(filename: filename, id: id) == (c["removable"] as? Bool), Comment(rawValue: filename))
        }

        let sorting = try #require(root["fileSorting"] as? [String: Any])
        struct SortItem { let title: String; let size: Int64; let date: Int64? }
        let items = try (try #require(sorting["items"] as? [[String: Any]])).map {
            SortItem(
                title: try #require($0["title"] as? String),
                size: try #require(($0["size"] as? NSNumber)?.int64Value),
                date: ($0["date"] as? NSNumber)?.int64Value
            )
        }
        let expectedSorting = try #require(sorting["expected"] as? [String: [String]])
        for sort in PenSort.allCases {
            let ordered = sort.order(items, title: \.title, size: \.size, date: \.date).map(\.title)
            #expect(ordered == expectedSorting[sort.rawValue], Comment(rawValue: sort.rawValue))
        }

        for c in try #require(root["bookPrimaryActions"] as? [[String: Any]]) {
            let name = try #require(c["name"] as? String)
            let action = BookActions.primary(
                onPen: try #require(c["onPen"] as? Bool),
                removable: try #require(c["removable"] as? Bool),
                backup: try #require(c["backup"] as? Bool),
                downloaded: try #require(c["downloaded"] as? Bool),
                connected: try #require(c["connected"] as? Bool),
                inCatalog: try #require(c["inCatalog"] as? Bool),
                free: (c["free"] as? NSNumber)?.int64Value,
                bytes: try #require((c["bytes"] as? NSNumber)?.int64Value),
                transferOnly: try #require(c["transferOnly"] as? Bool)
            )
            #expect(action.rawValue == (c["expected"] as? String), Comment(rawValue: name))
        }

        for c in try #require(root["retentionDefaults"] as? [[String: Any]]) {
            let result = resolveInitialAudioRetention(
                savedPreference: c["savedPreference"] as? String,
                hasExistingUserState: try #require(c["hasExistingUserState"] as? Bool)
            )
            #expect(result.rawValue == (c["expected"] as? String))
        }

        let backupSection = try #require(root["latestBackupSelection"] as? [String: Any])
        let backups = try (try #require(backupSection["backups"] as? [[String: Any]])).map { dict in
            RemovalBackup(
                directory: URL(fileURLWithPath: "/tmp/\(try #require(dict["id"] as? String))"),
                filename: try #require(dict["filename"] as? String),
                size: try #require((dict["size"] as? NSNumber)?.int64Value),
                audioId: (dict["audioId"] as? NSNumber)?.intValue,
                sourceDate: (dict["sourceDate"] as? NSNumber)?.int64Value,
                fingerprint: try #require(dict["fingerprint"] as? String),
                sha256: try #require(dict["sha256"] as? String),
                savedAt: try #require((dict["savedAt"] as? NSNumber)?.int64Value),
                identityKey: dict["identityKey"] as? String
            )
        }
        for query in try #require(backupSection["queries"] as? [[String: Any]]) {
            let name = try #require(query["name"] as? String)
            let entry: CatalogEntry? = try (query["catalogEntry"] as? [String: Any]).map(parseEntry)
            let selected = latestBackup(
                backups: backups,
                filename: try #require(query["filename"] as? String),
                fingerprint: query["fingerprint"] as? String,
                identityKey: query["identityKey"] as? String,
                fingerprints: Set((query["fingerprints"] as? [String]) ?? []),
                catalogEntry: entry
            )
            #expect(selected?.directory.lastPathComponent == (query["expectedId"] as? String), Comment(rawValue: name))
        }
    }
}
