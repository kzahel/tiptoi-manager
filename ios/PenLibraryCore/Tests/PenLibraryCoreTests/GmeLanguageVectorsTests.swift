import Foundation
import Testing
@testable import PenLibraryCore

@Suite("Shared GME language vectors")
struct GmeLanguageVectorsTests {
    private struct Vectors: Decodable {
        struct Header: Decodable {
            let name: String
            let hex: String
            let size: Int64
            let expectedId: Int
            let sha256: String
            let languageOffset: Int?
            let language: String?
            let canonicalCode: String?
            let compatibleWithGermanPen: Bool
        }

        struct Canonical: Decodable {
            let raw: String?
            let code: String?
        }

        struct Compatibility: Decodable {
            let gmeLanguage: String?
            let penLanguage: String?
            let compatible: Bool
        }

        struct CatalogLanguageMatch: Decodable {
            let catalogLanguage: String
            let penLanguage: String?
            let matches: Bool
            let differsFromKnownPen: Bool
        }

        struct Adapt: Decodable {
            let name: String
            let inputHex: String
            let inputSha256: String
            let languageOffset: Int
            let expectedId: Int
            let outputHex: String
            let outputSha256: String
            let outputChecksumHex: String
        }

        struct RejectedAdaptation: Decodable {
            let name: String
            let hex: String
            let reason: String
        }

        struct StreamingAdapt: Decodable {
            let name: String
            let headerHex: String
            let size: Int
            let payload: String
            let expectedId: Int
            let languageOffset: Int
            let inputSha256: String
            let inputChecksumHex: String
            let outputSha256: String
            let outputChecksumHex: String
        }

        struct Tap: Decodable {
            struct Candidate: Decodable {
                let id: Int
                let version: String
                let url: String
                let filename: String
                let size: Int64
                let language: String

                var entry: CatalogEntry {
                    CatalogEntry(id: id, version: version, url: url, filename: filename, size: size)
                }
            }

            let name: String
            let audioIds: [Int]
            let catalog: [Candidate]
            let installedFiles: [SavedPenFile]
            let penLanguage: String?
            let expected: [TapOutcome]
        }

        let version: Int
        let headerCases: [Header]
        let canonicalCases: [Canonical]
        let compatibilityCases: [Compatibility]
        let catalogLanguageCases: [CatalogLanguageMatch]
        let adaptCases: [Adapt]
        let adaptRejectCases: [RejectedAdaptation]
        let streamingAdaptCases: [StreamingAdapt]
        let tapCases: [Tap]
    }

    private struct TapOutcome: Equatable, Decodable {
        let kind: String
        let audioId: Int
        var filename: String? = nil
        var filenames: [String]? = nil
    }

    private func loadVectors() throws -> Vectors {
        let repo = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let data = try Data(contentsOf: repo.appendingPathComponent("shared/test-vectors/gme-language.json"))
        let vectors = try JSONDecoder().decode(Vectors.self, from: data)
        try #require(vectors.version == 1)
        return vectors
    }

    private func bytes(_ hex: String) throws -> Data {
        let ascii = Array(hex.utf8)
        try #require(ascii.count.isMultiple(of: 2))
        return try Data(stride(from: 0, to: ascii.count, by: 2).map {
            try #require(UInt8(String(decoding: ascii[$0..<($0 + 2)], as: UTF8.self), radix: 16))
        })
    }

    private func catalogLanguage(_ code: String) throws -> CatalogLanguage {
        try #require(CatalogLanguage.allCases.first { $0.code == code })
    }

    private func withFiles(_ source: Data, _ test: (URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("source.gme")
        try source.write(to: input)
        try test(input, root.appendingPathComponent("adapted.gme"))
        #expect(try Data(contentsOf: input) == source)
    }

    @Test func headerVectors() throws {
        #expect(GmeFormat.headerLanguageReadCount == 96)
        for item in try loadVectors().headerCases {
            let data = try bytes(item.hex)
            let result = try GmeFormat.inspect(data: data, expectedSize: item.size, expectedId: item.expectedId)
            #expect(result == GmeResult(id: item.expectedId, size: item.size, sha256: item.sha256, language: item.language), "\(item.name)")
            #expect(GmeFormat.languageOffset(header: data) == item.languageOffset, "\(item.name)")
            #expect(GmeLanguage.canonicalCode(result.language) == item.canonicalCode, "\(item.name)")
            #expect(GmeLanguage.isCompatible(gmeLanguage: result.language, penLanguage: "GERMAN") == item.compatibleWithGermanPen, "\(item.name)")
        }
    }

    @Test func compatibilityVectors() throws {
        let vectors = try loadVectors()
        for item in vectors.canonicalCases {
            #expect(GmeLanguage.canonicalCode(item.raw) == item.code, "\(String(describing: item.raw))")
        }
        for item in vectors.compatibilityCases {
            #expect(GmeLanguage.isCompatible(gmeLanguage: item.gmeLanguage, penLanguage: item.penLanguage) == item.compatible, "\(item)")
        }
        for item in vectors.catalogLanguageCases {
            let language = try catalogLanguage(item.catalogLanguage)
            #expect(GmeLanguage.catalogLanguageMatchesPen(language, penLanguage: item.penLanguage) == item.matches, "\(item)")
            #expect(GmeLanguage.differsFromPen(language, penLanguage: item.penLanguage) == item.differsFromKnownPen, "\(item)")
        }
    }

    @Test func adaptationVectors() throws {
        for item in try loadVectors().adaptCases {
            let input = try bytes(item.inputHex)
            let size = Int64(input.count)
            #expect(GmeFormat.languageOffset(header: input) == item.languageOffset, "\(item.name)")
            try withFiles(input) { source, destination in
                let result = try GmeFormat.adaptLanguageToUniversal(
                    source: source, destination: destination,
                    expectedSize: size, expectedId: item.expectedId, expectedSha256: item.inputSha256
                )
                let output = try Data(contentsOf: destination)
                #expect(output == (try bytes(item.outputHex)), "\(item.name)")
                #expect(output.suffix(4) == (try bytes(item.outputChecksumHex)), "\(item.name)")
                #expect(result == GmeResult(id: item.expectedId, size: size, sha256: item.outputSha256), "\(item.name)")
            }
        }
    }

    @Test func rejectedAdaptationVectors() throws {
        let errors: [String: GmeError] = [
            "checksum": .checksumMismatch, "size": .headerIncomplete,
            "magic": .unrecognizedMagic, "languageOffset": .headerIncomplete,
        ]
        for item in try loadVectors().adaptRejectCases {
            let error = try #require(errors[item.reason])
            try withFiles(bytes(item.hex)) { source, destination in
                #expect(throws: error, "\(item.name)") {
                    try GmeFormat.adaptLanguageToUniversal(source: source, destination: destination)
                }
                #expect(!FileManager.default.fileExists(atPath: destination.path), "\(item.name)")
            }
        }
    }

    @Test func streamingAdaptationVectors() throws {
        for item in try loadVectors().streamingAdaptCases {
            var input = try bytes(item.headerHex)
            #expect(GmeFormat.languageOffset(header: input) == item.languageOffset, "\(item.name)")
            #expect(item.payload.hasPrefix("byte[i] = (i * 31 + 7) mod 256"))
            input.append(contentsOf: (input.count..<(item.size - 4)).map { UInt8(truncatingIfNeeded: $0 * 31 + 7) })
            input.append(try bytes(item.inputChecksumHex))

            var expected = input
            expected.resetBytes(in: item.languageOffset..<GmeFormat.headerLanguageReadCount)
            expected.replaceSubrange((item.size - 4)..<item.size, with: try bytes(item.outputChecksumHex))
            try withFiles(input) { source, destination in
                var progress: [Int64] = []
                let result = try GmeFormat.adaptLanguageToUniversal(
                    source: source, destination: destination,
                    expectedSize: Int64(item.size), expectedId: item.expectedId, expectedSha256: item.inputSha256,
                    progress: { progress.append($0) }
                )
                #expect(try Data(contentsOf: destination) == expected, "\(item.name)")
                #expect(result == GmeResult(id: item.expectedId, size: Int64(item.size), sha256: item.outputSha256), "\(item.name)")
                #expect(progress == [65_536, 131_072, 196_608, Int64(item.size)], "\(item.name)")
            }
        }
    }

    @Test func adaptationRejectsUnexpectedUpstreamAndCleansUpOnCancellation() throws {
        let item = try #require(loadVectors().adaptCases.first)
        let data = try bytes(item.inputHex)
        try withFiles(data) { source, destination in
            #expect(throws: GmeError.sourceChangedDuringAdaptation) {
                try GmeFormat.adaptLanguageToUniversal(source: source, destination: destination, expectedSha256: item.outputSha256)
            }
            #expect(throws: GmeError.productIdMismatch(expected: 0, actual: item.expectedId)) {
                try GmeFormat.adaptLanguageToUniversal(source: source, destination: destination, expectedId: 0)
            }
            #expect(!FileManager.default.fileExists(atPath: destination.path))
            var cancelled = false
            #expect(throws: GmeError.cancelled) {
                try GmeFormat.adaptLanguageToUniversal(
                    source: source, destination: destination,
                    cancel: { cancelled }, progress: { _ in cancelled = true }
                )
            }
            #expect(!FileManager.default.fileExists(atPath: destination.path))
            #expect(throws: POSIXError.self) {
                try GmeFormat.adaptLanguageToUniversal(source: source, destination: source)
            }
        }
    }

    @Test func tapVectors() throws {
        for item in try loadVectors().tapCases {
            var languages: [CatalogEntry: CatalogLanguage] = [:]
            for candidate in item.catalog {
                languages[candidate.entry] = try catalogLanguage(candidate.language)
            }
            let results = resolveTapRequests(
                audioIds: item.audioIds,
                catalog: item.catalog.map(\.entry),
                installedFiles: item.installedFiles,
                penLanguage: item.penLanguage,
                entryLanguages: languages
            )
            let actual = results.map { request in
                switch request {
                case .ready(let id, let entry):
                    return TapOutcome(kind: "ready", audioId: id, filename: entry.filename)
                case .ambiguous(let id, let candidates):
                    return TapOutcome(kind: "ambiguous", audioId: id, filenames: candidates.map(\.filename))
                case .unknown(let id):
                    return TapOutcome(kind: "unknown", audioId: id)
                }
            }
            #expect(actual == item.expected, "\(item.name)")
        }
    }
}
