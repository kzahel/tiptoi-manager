import Foundation

public enum ThemePreference: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case system = "SYSTEM"
    case light = "LIGHT"
    case dark = "DARK"

    public static func parse(_ raw: String?) -> ThemePreference {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return .system
        }
        return allCases.first(where: { $0.rawValue.caseInsensitiveEqual(trimmed) }) ?? .system
    }
}

/// Hosted catalog feeds, independent of the app UI language.
public enum CatalogLanguage: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case de = "DE"
    case fr = "FR"
    case it = "IT"
    case nl = "NL"
    case ru = "RU"

    public var code: String {
        switch self {
        case .de: return "de_DE"
        case .fr: return "fr_FR"
        case .it: return "it_IT"
        case .nl: return "nl_NL"
        case .ru: return "ru_RU"
        }
    }

    public var liveSupported: Bool { true }

    public static let defaultSet: Set<CatalogLanguage> = [.de]

    public static func defaultForLocale(_ languageTag: String?) -> Set<CatalogLanguage> {
        let prefix = languageTag?.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix { $0 != "-" && $0 != "_" }
        guard let prefix, let language = CatalogLanguage(rawValue: prefix.uppercased()), language.liveSupported else {
            return defaultSet
        }
        return [language]
    }

    public static func fromPenLanguage(_ penLanguage: String?) -> CatalogLanguage? {
        guard let code = GmeLanguage.canonicalCode(penLanguage) else { return nil }
        return CatalogLanguage(rawValue: code.uppercased())
    }

    /// Accepts codes or enum names, comma separated. Never returns an empty set.
    public static func parseSet(_ raw: String?) -> Set<CatalogLanguage> {
        let tokens = (raw ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var parsed: Set<CatalogLanguage> = []
        for token in tokens {
            if let match = allCases.first(where: { $0.code.caseInsensitiveEqual(token) || $0.rawValue.caseInsensitiveEqual(token) }) {
                parsed.insert(match)
            }
        }
        return parsed.isEmpty ? defaultSet : parsed
    }

    public static func serializeSet(_ languages: Set<CatalogLanguage>) -> String {
        let effective = languages.isEmpty ? defaultSet : languages
        return allCases.filter { effective.contains($0) }.map(\.code).joined(separator: ",")
    }

    /// Keeps only languages with a live catalog feed so users can never end up with an unusable selection.
    public static func onlySelectable(_ languages: Set<CatalogLanguage>) -> Set<CatalogLanguage> {
        let live = languages.filter(\.liveSupported)
        return live.isEmpty ? defaultSet : live
    }
}

public enum CatalogLanguageVariants {
    public typealias Variant = (language: CatalogLanguage, entry: CatalogEntry)

    public static func variants(
        audioId: Int?, cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]]
    ) -> [Variant] {
        guard let audioId, audioId != supportAudioId else { return [] }
        var variants: [Variant] = []
        for language in CatalogLanguage.allCases {
            let matches = (cachedEntriesByLanguage[language] ?? []).filter { $0.id == audioId }
            guard matches.count <= 1 else { return [] }
            guard let entry = matches.first else { continue }
            guard !variants.contains(where: {
                $0.entry.occupiesDestination(name: entry.filename) || entry.occupiesDestination(name: $0.entry.filename)
            }) else { return [] }
            variants.append((language, entry))
        }
        let live = variants.filter { $0.language.liveSupported }
        return live.count >= 2 ? live : []
    }

    /// `variants(audioId:)` for every 1-to-1 audio ID in one pass over the cached feeds, so list
    /// screens don't rescan every feed per row. IDs that don't qualify are absent.
    public static func variantsByAudioId(
        cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]]
    ) -> [Int: [Variant]] {
        var grouped: [Int: [CatalogLanguage: [CatalogEntry]]] = [:]
        for (language, entries) in cachedEntriesByLanguage {
            for entry in entries {
                grouped[entry.id, default: [:]][language, default: []].append(entry)
            }
        }
        var result: [Int: [Variant]] = [:]
        for (id, feeds) in grouped where feeds.count >= 2 {
            let found = variants(audioId: id, cachedEntriesByLanguage: feeds)
            if !found.isEmpty { result[id] = found }
        }
        return result
    }

    /// The variant whose catalog file is `name` with header ID `audioId`, matched by filename (or
    /// legacy spelling) and ID. A renamed or unlisted file with the same ID never matches.
    public static func matching(_ variants: [Variant], name: String, audioId: Int?) -> Variant? {
        let matches = variants.filter { $0.entry.matchesTitleFile(name: name, audioId: audioId) }
        return matches.count == 1 ? matches.first : nil
    }

    /// Which language represents a 1-to-1 book on a single Library card. Active catalog languages
    /// win, in order: the app UI language, the pen's firmware language, German, then catalog order.
    /// When no variant is active, the copy on the pen, then a phone backup, represents the book.
    public static func displayVariant(
        _ variants: [Variant],
        activeLanguages: Set<CatalogLanguage>,
        uiLanguage: CatalogLanguage?,
        penLanguage: String?,
        installed: CatalogLanguage? = nil,
        backedUp: CatalogLanguage? = nil
    ) -> Variant? {
        let active = variants.filter { activeLanguages.contains($0.language) }
        let preferred = [uiLanguage, CatalogLanguage.fromPenLanguage(penLanguage), .de]
        for language in preferred.compactMap({ $0 }) {
            if let match = active.first(where: { $0.language == language }) { return match }
        }
        if let first = active.first { return first }
        for language in [installed, backedUp].compactMap({ $0 }) {
            if let match = variants.first(where: { $0.language == language }) { return match }
        }
        return variants.first
    }

    static func otherVariants(
        filename: String, audioId: Int?, cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]]
    ) -> [Variant] {
        let variants = variants(audioId: audioId, cachedEntriesByLanguage: cachedEntriesByLanguage)
        let matches = variants.filter { $0.entry.matchesTitleFile(name: filename, audioId: audioId) }
        guard matches.count == 1, let match = matches.first else { return [] }
        return variants.filter { $0.language != match.language }
    }

    public static func hasCollision(
        filename: String, audioId: Int?, cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]], penFiles: [SavedPenFile]
    ) -> Bool {
        otherVariants(filename: filename, audioId: audioId, cachedEntriesByLanguage: cachedEntriesByLanguage).contains { variant in
            penFiles.contains { variant.entry.matchesTitleFile(name: $0.name, audioId: $0.id) }
        }
    }

    /// Match catalog filenames as well as the header ID. An adapted file has no header language,
    /// and an unrelated local file with the same ID must never become a removal candidate.
    public static func otherLanguageOnPen(
        viewing entry: CatalogEntry,
        cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]],
        penFiles: [SavedPenFile]
    ) -> (language: CatalogLanguage?, file: SavedPenFile)? {
        let variants = variants(audioId: entry.id, cachedEntriesByLanguage: cachedEntriesByLanguage)
        let files = penFiles.filter { $0.id == entry.id }
        guard variants.contains(where: { $0.entry == entry }),
              files.count == 1, let file = files.first,
              !entry.matchesTitleFile(name: file.name, audioId: file.id)
        else { return nil }
        let matches = variants.filter { $0.entry.matchesTitleFile(name: file.name, audioId: file.id) }
        guard matches.count == 1, let match = matches.first else { return nil }
        return (match.language, file)
    }
}

public enum ProductKind: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case book = "BOOK"
    case game = "GAME"
    case audio = "AUDIO"
    case custom = "CUSTOM"
    case title = "TITLE"
}

private let supportAudioId = 14999
private func isSupportFile(filename: String, audioId: Int?) -> Bool {
    audioId == supportAudioId || filename.caseInsensitiveEqual("WissenManage.gme")
}

private let audioCategories: Set<String> = ["hörbücher", "hörbuch", "lieder", "hörspiele"]
private let gameCategories: Set<String> = [
    "spiele", "spielwelten", "spielfiguren", "puzzle", "jeux", "figurines", "puzzles",
    "spellen", "speelfiguren", "puzzels", "giochi", "animali", "игры", "пазлы",
]
private let bookCategories: Set<String> = ["bücher", "adventskalender", "livres", "boeken", "libri", "книги"]

private enum ProductKindPatterns {
    static let strongAudioClue: NSRegularExpression = try! NSRegularExpression(
        pattern: "hörbuch|hoerbuch|hörspiel|hoerspiel|audiobook"
    )
    static let gameClue: NSRegularExpression = try! NSRegularExpression(
        pattern: #"(?:^|[^\p{L}])(?:(?:brett|lern|karten|würfel|gesellschafts)?spiele?|spielwelten?|spielfiguren?|games?|quiz|memory|puzzles?|wettstreit|rallye)(?:$|[^\p{L}])"#
    )
    static let audioClue: NSRegularExpression = try! NSRegularExpression(
        pattern: "lieder|songs|audio"
    )
    static let bookClue: NSRegularExpression = try! NSRegularExpression(
        pattern: "buch|bücher|buecher|book"
    )

    static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        regex.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)) != nil
    }
}

/// Prefers publisher `categories`, then series/title/filename clues. Files absent from the catalog
/// without metadata are `.custom`; the shared support file and anything without a clue stay `.title`.
public func classifyProductKind(
    book: BookInfo?,
    filename: String,
    audioId: Int?,
    inCatalog: Bool
) -> ProductKind {
    if isSupportFile(filename: filename, audioId: audioId) { return .title }
    let categories = (book?.categories ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).rootLowercased() }
    if categories.contains(where: { audioCategories.contains($0) }) { return .audio }
    if categories.contains(where: { gameCategories.contains($0) }) { return .game }
    if categories.contains(where: { bookCategories.contains($0) }) { return .book }
    if book == nil && !inCatalog { return .custom }

    let stem: String
    if let dot = filename.lastIndex(of: ".") {
        stem = String(filename[..<dot])
    } else {
        stem = filename
    }
    let parts = [book?.title, book?.series, stem.replacingOccurrences(of: "_", with: " ")].compactMap { $0 }
    let text = parts.joined(separator: " ").rootLowercased()

    if ProductKindPatterns.matches(ProductKindPatterns.strongAudioClue, in: text) { return .audio }
    if ProductKindPatterns.matches(ProductKindPatterns.gameClue, in: text) { return .game }
    if ProductKindPatterns.matches(ProductKindPatterns.audioClue, in: text) { return .audio }
    if ProductKindPatterns.matches(ProductKindPatterns.bookClue, in: text) { return .book }
    return .title
}

/// Space facts only; no playback history is inferred.
public struct PenStorageSummary: Equatable, Hashable, Sendable {
    public let freeBytes: Int64?
    public let audioBytes: Int64
    public let totalBytes: Int64?
    public let percentFree: Int?
    public let estimatedTitlesRemaining: Int?

    public init(
        freeBytes: Int64?,
        audioBytes: Int64,
        totalBytes: Int64?,
        percentFree: Int?,
        estimatedTitlesRemaining: Int?
    ) {
        self.freeBytes = freeBytes
        self.audioBytes = audioBytes
        self.totalBytes = totalBytes
        self.percentFree = percentFree
        self.estimatedTitlesRemaining = estimatedTitlesRemaining
    }
}

public func summarizePenStorage(
    freeBytes: Int64?,
    audioBytes: Int64,
    totalBytes: Int64? = nil,
    typicalTitleBytes: Int64 = 45 * 1024 * 1024
) -> PenStorageSummary {
    let free = freeBytes.map { max(0, $0) }
    let total = totalBytes.flatMap { $0 > 0 ? $0 : nil }
    let percent: Int?
    if let free, let total {
        // Compare against ceil(total * percent / 100) without overflowing the multiplication.
        var computed = 0
        for p in stride(from: 100, through: 1, by: -1) {
            let p64 = Int64(p)
            let threshold = (total / 100) * p64 + ((total % 100) * p64 + 99) / 100
            if free >= threshold {
                computed = p
                break
            }
        }
        percent = computed
    } else {
        percent = nil
    }
    let titles: Int?
    if let free, typicalTitleBytes > 0 {
        titles = Int(min(free / typicalTitleBytes, Int64(Int32.max)))
    } else {
        titles = nil
    }
    return PenStorageSummary(
        freeBytes: free,
        audioBytes: max(0, audioBytes),
        totalBytes: total,
        percentFree: percent,
        estimatedTitlesRemaining: titles
    )
}

public enum PrimaryTitleAction: String, CaseIterable, Equatable, Hashable, Codable, Sendable {
    case installNow = "INSTALL_NOW"
    case queueForPen = "QUEUE_FOR_PEN"
    case queuedForPen = "QUEUED_FOR_PEN"
    case transferring = "TRANSFERRING"
    case installed = "INSTALLED"
    case restoreOffline = "RESTORE_OFFLINE"
}

/// An active transfer always shows inline progress. With a pen connected, a verified phone backup
/// restores without the network; disconnected titles can only be queued for the next connection.
public func resolvePrimaryTitleAction(
    installedOnPen: Bool,
    queuedForPen: Bool,
    isTransferring: Bool,
    penConnected: Bool,
    hasOfflineBackup: Bool
) -> PrimaryTitleAction {
    if isTransferring { return .transferring }
    if installedOnPen { return .installed }
    if penConnected && hasOfflineBackup { return .restoreOffline }
    if penConnected { return .installNow }
    if queuedForPen { return .queuedForPen }
    return .queueForPen
}

private extension CatalogEntry {
    func isInstalledOn(_ file: SavedPenFile) -> Bool {
        file.id == id && matchesFile(name: file.name, audioId: file.id)
    }
}

public enum MultiPenDisclosure {
    public static func showMultiPenControls(knownPenCount: Int) -> Bool {
        knownPenCount > 1
    }

    public struct PenSelectionOption: Equatable, Hashable, Sendable {
        public let profileId: String
        public let name: String
        public let installed: Bool
        public let selected: Bool

        public init(profileId: String, name: String, installed: Bool, selected: Bool) {
            self.profileId = profileId
            self.name = name
            self.installed = installed
            self.selected = selected
        }
    }

    public static func penSelectionOptions(
        entry: CatalogEntry,
        profiles: [PenProfile],
        family: [CatalogEntry]
    ) -> [PenSelectionOption] {
        let inFamily = family.contains { sameSelection($0, entry) }
        return profiles.map { profile in
            PenSelectionOption(
                profileId: profile.id,
                name: profile.name,
                installed: profile.files.contains { entry.isInstalledOn($0) },
                selected: (profile.useFamily && inFamily) || profile.additions.contains { sameSelection($0, entry) }
            )
        }
    }

    public static func isSelectedForAllPens(_ options: [PenSelectionOption]) -> Bool {
        !options.isEmpty && options.allSatisfy(\.selected)
    }
}

/// Read-only interpretation of the pen's `system/download.log`.
public enum PendingTapRequests {
    public static let downloadLogPath = "system/download.log"
    public static let maxLogBytes = 512

    public static func parseDownloadLog(_ data: Data?) -> [Int] {
        guard let data, !data.isEmpty, data.count % 2 == 0, data.count <= maxLogBytes else {
            return []
        }
        let bytes = Array(data)
        var result: [Int] = []
        var seen = Set<Int>()
        var i = 0
        while i < bytes.count {
            let id = Int(bytes[i]) | (Int(bytes[i + 1]) << 8)
            if isTapAudioId(id) && seen.insert(id).inserted {
                result.append(id)
            }
            i += 2
        }
        return result
    }
}

private func isTapAudioId(_ id: Int) -> Bool {
    (1..<0xffff).contains(id) && id != supportAudioId
}

public enum ResolvedTapRequest: Equatable, Hashable, Sendable {
    case ready(audioId: Int, entry: CatalogEntry)
    case ambiguous(audioId: Int, candidates: [CatalogEntry])
    case unknown(audioId: Int)

    public var audioId: Int {
        switch self {
        case .ready(let id, _), .ambiguous(let id, _), .unknown(let id):
            return id
        }
    }
}

/// Resolves read-only tap requests against the active catalog. A pen's known language can
/// narrow several candidates to one, and a compatible installed file settles an ambiguous request.
/// A single active candidate is also settled when the pen already holds a playable copy of another
/// language of the same 1-to-1 book (`cachedEntriesByLanguage`, including inactive feeds), matched
/// by catalog filename, so a stale `download.log` ID never offers a second language beside it.
public func resolveTapRequests(
    audioIds: [Int],
    catalog: [CatalogEntry],
    installedFiles: [SavedPenFile],
    penLanguage: String? = nil,
    entryLanguages: [CatalogEntry: CatalogLanguage] = [:],
    cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]] = [:]
) -> [ResolvedTapRequest] {
    var seenIds = Set<Int>()
    return audioIds.compactMap { id in
        guard isTapAudioId(id), seenIds.insert(id).inserted else { return nil }
        let candidates = tapCandidates(audioId: id, catalog: catalog)
        guard let first = candidates.first else { return .unknown(audioId: id) }
        if candidates.count == 1 {
            if installedFiles.contains(where: first.isInstalledOn) { return nil }
            let variants = CatalogLanguageVariants.variants(audioId: id, cachedEntriesByLanguage: cachedEntriesByLanguage)
            let playableVariantOnPen = !variants.isEmpty && installedFiles.contains { file in
                GmeLanguage.isCompatible(gmeLanguage: file.language, penLanguage: penLanguage) &&
                    CatalogLanguageVariants.matching(variants, name: file.name, audioId: file.id) != nil
            }
            return playableVariantOnPen ? nil : .ready(audioId: id, entry: first)
        }
        if installedFiles.contains(where: {
            $0.id == id && GmeLanguage.isCompatible(gmeLanguage: $0.language, penLanguage: penLanguage)
        }) {
            return nil
        }
        guard let narrowed = narrowByPenLanguage(candidates, penLanguage: penLanguage, entryLanguages: entryLanguages) else {
            return .ambiguous(audioId: id, candidates: candidates)
        }
        return installedFiles.contains(where: { narrowed.occupiesDestination(name: $0.name) })
            ? nil : .ready(audioId: id, entry: narrowed)
    }
}

private func tapCandidates(audioId: Int, catalog: [CatalogEntry]) -> [CatalogEntry] {
    var seen = Set<CatalogEntry>()
    return catalog.filter { $0.id == audioId && !isSupportFile(filename: $0.filename, audioId: $0.id) && seen.insert($0).inserted }
}

private func narrowByPenLanguage(
    _ candidates: [CatalogEntry],
    penLanguage: String?,
    entryLanguages: [CatalogEntry: CatalogLanguage]
) -> CatalogEntry? {
    guard candidates.count > 1, GmeLanguage.canonicalCode(penLanguage) != nil else { return nil }
    let matches = candidates.filter {
        guard let language = entryLanguages[$0] else { return false }
        return GmeLanguage.catalogLanguageMatchesPen(language, penLanguage: penLanguage)
    }
    return matches.count == 1 ? matches.first : nil
}

public let autoInstallReserve: Int64 = 4 * 1024 * 1024

/// `matchingCandidates` contains every candidate for the request before choosing an entry.
public func canAutoInstallEntry(
    entry: CatalogEntry,
    matchingCandidates: [CatalogEntry],
    installedFiles: [SavedPenFile],
    freeBytes: Int64?,
    autoEnabled: Bool,
    cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]] = [:],
    safetyMarginBytes: Int64 = autoInstallReserve
) -> Bool {
    guard autoEnabled else { return false }
    var uniqueCandidates: [CatalogEntry] = []
    var seen = Set<CatalogEntry>()
    for c in matchingCandidates {
        if seen.insert(c).inserted { uniqueCandidates.append(c) }
    }
    guard uniqueCandidates.count == 1, uniqueCandidates.first == entry else { return false }
    guard BookActions.removable(filename: entry.filename, id: entry.id),
          entry.size > 0,
          safetyMarginBytes >= 0,
          let freeBytes,
          freeBytes >= safetyMarginBytes,
          freeBytes - safetyMarginBytes >= entry.size
    else { return false }

    return !installedFiles.contains { entry.occupiesDestination(name: $0.name) } &&
        !CatalogLanguageVariants.hasCollision(
            filename: entry.filename, audioId: entry.id,
            cachedEntriesByLanguage: cachedEntriesByLanguage, penFiles: installedFiles
        )
}

/// The guided connection flow: 1. Plug in, 2. Allow access, 3. Ready.
public enum ConnectStep: Int, CaseIterable, Equatable, Hashable, Sendable {
    case plugIn = 1
    case allowAccess = 2
    case ready = 3

    public var number: Int { rawValue }
}

/// A recognized pen with no pending read or error is ready. A mounted removable volume, a read in
/// progress, or a failed/canceled picker stays on the access step so the user can retry; otherwise
/// the wizard waits for the plug. A mounted volume is never assumed to be the pen.
public func resolveConnectStep(
    volumeMounted: Bool,
    reading: Bool,
    needsRetry: Bool,
    penReady: Bool
) -> ConnectStep {
    if penReady && !reading && !needsRetry { return .ready }
    if volumeMounted || reading || needsRetry { return .allowAccess }
    return .plugIn
}

/// Explicit saved choices win. Upgrading users with existing local state keep the historical
/// `.keep` default; brand-new installs start with `.transferOnly`.
public func resolveInitialAudioRetention(
    savedPreference: String?,
    hasExistingUserState: Bool
) -> AudioRetention {
    if let savedPreference, let match = AudioRetention.allCases.first(where: { $0.rawValue == savedPreference }) {
        return match
    }
    return hasExistingUserState ? .keep : .transferOnly
}

/// Why an opt-in automatic install picked a title.
public enum AutoInstallSource: String, Equatable, Hashable, Sendable {
    case queued = "QUEUED"
    case tapped = "TAPPED"
}

public struct AutoInstallPick: Equatable, Hashable, Sendable {
    public let entry: CatalogEntry
    public let source: AutoInstallSource

    public init(entry: CatalogEntry, source: AutoInstallSource) {
        self.entry = entry
        self.source = source
    }
}

/// Titles that are safe to install without asking on a verified pen connection, in order: waiting
/// planned additions (when `profile.autoInstallQueued`) and then child-tapped `.ready` requests
/// (when `profile.autoInstallTapped`). Every pick passes `canAutoInstallEntry` against the files
/// and free space left after earlier picks, so a batch never overcommits the pen.
public func planAutoInstalls(
    profile: PenProfile,
    liveFiles: [SavedPenFile],
    freeBytes: Int64?,
    plan: PenPlan?,
    targets: [CatalogEntry],
    tapRequests: [ResolvedTapRequest],
    catalog: [CatalogEntry],
    penLanguage: String? = nil,
    entryLanguages: [CatalogEntry: CatalogLanguage] = [:],
    cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]] = [:],
    safetyMarginBytes: Int64 = autoInstallReserve
) -> [AutoInstallPick] {
    guard profile.identity.hasSerial, let initialFree = freeBytes else { return [] }
    var picks: [AutoInstallPick] = []
    var files = liveFiles
    var free = initialFree

    func consider(entry: CatalogEntry, candidates: [CatalogEntry], enabled: Bool, source: AutoInstallSource) {
        if picks.contains(where: { $0.entry.occupiesDestination(name: entry.filename) }) { return }
        guard canAutoInstallEntry(
            entry: entry,
            matchingCandidates: candidates,
            installedFiles: files,
            freeBytes: free,
            autoEnabled: enabled,
            cachedEntriesByLanguage: cachedEntriesByLanguage,
            safetyMarginBytes: safetyMarginBytes
        ) else { return }
        picks.append(AutoInstallPick(entry: entry, source: source))
        files.append(SavedPenFile(name: entry.filename, size: entry.size, id: entry.id, problem: nil, modifiedAt: nil))
        free -= entry.size
    }

    if profile.autoInstallQueued,
       let plan,
       plan.profileId == profile.id,
       plan.identityKey == profile.identity.key,
       plan.fingerprint == profile.fingerprint {
        for entry in plan.additions {
            let competing = targets.filter {
                entry.occupiesDestination(name: $0.filename) || $0.occupiesDestination(name: entry.filename)
            }
            consider(entry: entry, candidates: competing, enabled: true, source: .queued)
        }
    }

    if profile.autoInstallTapped {
        for request in tapRequests {
            if case .ready(let audioId, let entry) = request {
                let all = tapCandidates(audioId: audioId, catalog: catalog)
                let narrowed = narrowByPenLanguage(all, penLanguage: penLanguage, entryLanguages: entryLanguages)
                consider(
                    entry: entry,
                    candidates: narrowed.map { [$0] } ?? all,
                    enabled: true,
                    source: .tapped
                )
            }
        }
    }

    return picks
}

/// Automatic installs are evaluated once per connection session (a USB attach-to-detach cycle of
/// one pen identity and metadata fingerprint). A failed, canceled, or partial batch is never
/// retried in the same session; a replug starts a new session.
public final class AutoInstallSessionGuard: @unchecked Sendable {
    private let evaluated = LockedBox<String?>(nil)

    public init() {}

    /// Returns `true` once for the current connection, including when both opt-ins are off.
    public func claim(connectionId: String) -> Bool {
        evaluated.withLock { current in
            if current == connectionId { return false }
            current = connectionId
            return true
        }
    }
}
