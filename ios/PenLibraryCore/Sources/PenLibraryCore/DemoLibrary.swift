import Foundation

public struct DemoPenFile: Equatable, Hashable, Sendable {
    public let uri: String
    public let name: String
    public let size: Int64
    public let id: Int?
    public let problem: String?
    public let modifiedAt: Int64?

    public init(uri: String, name: String, size: Int64, id: Int?, problem: String?, modifiedAt: Int64?) {
        self.uri = uri
        self.name = name
        self.size = size
        self.id = id
        self.problem = problem
        self.modifiedAt = modifiedAt
    }
}

public struct DemoPenSnapshot: Equatable, Hashable, Sendable {
    public let tree: String
    public let fingerprint: String
    public let files: [DemoPenFile]
    public let free: Int64?
    public let identity: PenIdentity
    public let totalBytes: Int64?

    public init(
        tree: String,
        fingerprint: String,
        files: [DemoPenFile],
        free: Int64?,
        identity: PenIdentity,
        totalBytes: Int64?
    ) {
        self.tree = tree
        self.fingerprint = fingerprint
        self.files = files
        self.free = free
        self.identity = identity
        self.totalBytes = totalBytes
    }
}

/// Localized copy hooks for the public read-only demo library, defaulting to English strings
/// matching Android's `res/values/strings.xml`.
public struct DemoCopy: Equatable, Hashable, Sendable {
    public let homePenName: String
    public let travelPenName: String
    public let forestTitle: String
    public let spaceTitle: String
    public let musicTitle: String
    public let series: String
    public let description: String

    public static let english = DemoCopy(
        homePenName: "Home pen",
        travelPenName: "Travel pen",
        forestTitle: "A walk in the forest",
        spaceTitle: "Space and stars",
        musicTitle: "Music and rhythm",
        series: "Sample book",
        description: "An original sample book used to explore Pen Library. No audio file is included."
    )

    public init(
        homePenName: String,
        travelPenName: String,
        forestTitle: String,
        spaceTitle: String,
        musicTitle: String,
        series: String,
        description: String
    ) {
        self.homePenName = homePenName
        self.travelPenName = travelPenName
        self.forestTitle = forestTitle
        self.spaceTitle = spaceTitle
        self.musicTitle = musicTitle
        self.series = series
        self.description = description
    }
}

/// Public, strictly read-only sample library matching Android's `DemoLibrary`.
/// Never persisted or used as a storage destination.
public enum DemoLibrary {
    public static let entries: [CatalogEntry] = [
        CatalogEntry(id: 901, version: "1", url: "https://example.invalid/forest", filename: "Sample_forest.gme", size: 84_000_000),
        CatalogEntry(id: 902, version: "1", url: "https://example.invalid/space", filename: "Sample_space.gme", size: 126_000_000),
        CatalogEntry(id: 903, version: "1", url: "https://example.invalid/music", filename: "Sample_music.gme", size: 72_000_000),
    ]

    /// Sample capacity so the demo shows the storage meter; real pens report their own total.
    public static let sampleTotalBytes: Int64 = 3_800_000_000

    public static func book(filename: String, copy: DemoCopy = .english) -> BookInfo? {
        guard let index = entries.firstIndex(where: { $0.filename == filename }) else {
            return nil
        }
        let titles = [copy.forestTitle, copy.spaceTitle, copy.musicTitle]
        // The publisher category (protocol data, like the live catalog's German categories) keeps the
        // demo a Book in every UI language; localized series text alone matches no kind clue in FR/IT.
        return BookInfo(
            article: "sample-\(index)",
            title: titles[index],
            series: copy.series,
            description: copy.description,
            shortDescription: "",
            ageFrom: 4,
            ageTo: 8,
            thumbUrl: nil,
            coverUrl: nil,
            audioFiles: [AudioReference(filename: filename)],
            categories: ["Bücher"]
        )
    }

    public static func coverAssetName(article: String) -> String {
        switch article {
        case "sample-0": return "cover_forest"
        case "sample-1": return "cover_space"
        default: return "cover_music"
        }
    }

    public static func pens(copy: DemoCopy = .english) -> [PenProfile] {
        [
            makeProfile(
                id: "00000000-0000-4000-8000-000000000001",
                name: copy.homePenName,
                files: Array(entries.prefix(2)),
                free: 2_900_000_000
            ),
            makeProfile(
                id: "00000000-0000-4000-8000-000000000002",
                name: copy.travelPenName,
                files: Array(entries.suffix(2)),
                free: 3_100_000_000
            ),
        ]
    }

    public static func connected(copy: DemoCopy = .english) -> DemoPenSnapshot {
        let profile = pens(copy: copy)[0]
        return DemoPenSnapshot(
            tree: profile.tree,
            fingerprint: profile.fingerprint,
            files: profile.files.map {
                DemoPenFile(
                    uri: "demo://\($0.name)",
                    name: $0.name,
                    size: $0.size,
                    id: $0.id,
                    problem: $0.problem,
                    modifiedAt: $0.modifiedAt
                )
            },
            free: profile.free,
            identity: profile.identity,
            totalBytes: profile.totalBytes
        )
    }

    private static func makeProfile(
        id: String,
        name: String,
        files: [CatalogEntry],
        free: Int64
    ) -> PenProfile {
        PenProfile(
            id: id,
            identity: PenIdentity(key: "serial:sample-\(id)", serialSuffix: nil, firmware: nil, language: nil, processor: nil),
            name: name,
            lastSeen: 1_793_520_000_000,
            fingerprint: "sample-\(id)",
            tree: "demo://\(id)",
            files: files.enumerated().map { idx, entry in
                SavedPenFile(
                    name: entry.filename,
                    size: entry.size,
                    id: entry.id,
                    problem: nil,
                    modifiedAt: 1_788_307_200_000 + Int64(idx) * 86_400_000
                )
            },
            free: free,
            totalBytes: sampleTotalBytes
        )
    }
}
