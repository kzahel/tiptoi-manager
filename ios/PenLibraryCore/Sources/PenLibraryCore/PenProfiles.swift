import Foundation

public enum PenProfilesError: Error, Equatable, Sendable {
    case unsupportedSchema(Int)
    case invalidProfileData
    case invalidPenName
    case profileNotFound(String)
    case notLoaded
    case destinationChanged
}

public struct SavedPenFile: Equatable, Hashable, Codable, Sendable {
    public let name: String
    public let size: Int64
    public let id: Int?
    public let problem: String?
    public let modifiedAt: Int64?
    public let language: String?

    public init(name: String, size: Int64, id: Int?, problem: String?, modifiedAt: Int64?, language: String? = nil) {
        self.name = name
        self.size = size
        self.id = id
        self.problem = problem
        self.modifiedAt = modifiedAt
        self.language = language
    }

    public static func == (lhs: SavedPenFile, rhs: SavedPenFile) -> Bool {
        lhs.name.rawScalarEqual(rhs.name) &&
            lhs.size == rhs.size &&
            lhs.id == rhs.id &&
            lhs.modifiedAt == rhs.modifiedAt &&
            lhs.language == rhs.language &&
            (lhs.problem == nil && rhs.problem == nil ||
                (lhs.problem != nil && rhs.problem != nil && lhs.problem!.rawScalarEqual(rhs.problem!)))
    }

    public func hash(into hasher: inout Hasher) {
        hashRawScalars(name, into: &hasher)
        hasher.combine(size)
        hasher.combine(id)
        hasher.combine(modifiedAt)
        hasher.combine(language)
        if let problem {
            hashRawScalars(problem, into: &hasher)
        } else {
            hasher.combine(0 as UInt8)
        }
    }
}

public struct PenProfile: Equatable, Hashable, Sendable {
    public let id: String
    public let identity: PenIdentity
    public let name: String
    public let lastSeen: Int64
    public let fingerprint: String
    public let tree: String
    public let files: [SavedPenFile]
    public let free: Int64?
    public let useFamily: Bool
    public let additions: [CatalogEntry]
    public let fingerprints: Set<String>
    public let totalBytes: Int64?
    public let autoInstallQueued: Bool
    public let autoInstallTapped: Bool

    public var bytes: Int64 {
        files.reduce(0) { $0 + $1.size }
    }

    public init(
        id: String,
        identity: PenIdentity,
        name: String,
        lastSeen: Int64,
        fingerprint: String,
        tree: String,
        files: [SavedPenFile],
        free: Int64?,
        useFamily: Bool = true,
        additions: [CatalogEntry] = [],
        fingerprints: Set<String>? = nil,
        totalBytes: Int64? = nil,
        autoInstallQueued: Bool = false,
        autoInstallTapped: Bool = true
    ) {
        self.id = id
        self.identity = identity
        self.name = name
        self.lastSeen = lastSeen
        self.fingerprint = fingerprint
        self.tree = tree
        self.files = files
        self.free = free
        self.useFamily = useFamily
        self.additions = additions
        self.fingerprints = fingerprints ?? [fingerprint]
        self.totalBytes = totalBytes
        self.autoInstallQueued = autoInstallQueued
        self.autoInstallTapped = autoInstallTapped
    }
}

/// Selection identity includes the filename (case-insensitive), audio ID, and catalog revision (`cacheKey`).
public func sameSelection(_ a: CatalogEntry, _ b: CatalogEntry) -> Bool {
    a.filename.caseInsensitiveEqual(b.filename) && a.id == b.id && a.cacheKey == b.cacheKey
}

public enum PlanState: String, Equatable, Hashable, Codable, Sendable {
    case present = "PRESENT"
    case add = "ADD"
    case conflict = "CONFLICT"
}

public struct PlanItem: Equatable, Hashable, Sendable {
    public let entry: CatalogEntry
    public let state: PlanState
    public let languageConflict: Bool

    public init(entry: CatalogEntry, state: PlanState, languageConflict: Bool = false) {
        self.entry = entry
        self.state = state
        self.languageConflict = languageConflict
    }
}

public struct PenPlan: Equatable, Hashable, Sendable {
    public let profileId: String
    public let identityKey: String
    public let fingerprint: String
    public let items: [PlanItem]

    public var additions: [CatalogEntry] {
        items.filter { $0.state == .add }.map(\.entry)
    }

    public var conflicts: Int {
        items.filter { $0.state == .conflict }.count
    }

    public var bytes: Int64 {
        additions.reduce(0) { $0 + $1.size }
    }

    public init(profileId: String, identityKey: String, fingerprint: String, items: [PlanItem]) {
        self.profileId = profileId
        self.identityKey = identityKey
        self.fingerprint = fingerprint
        self.items = items
    }

    public func requireDestination(profileId: String, identityKey: String, fingerprint: String) throws {
        guard self.profileId == profileId,
              self.identityKey == identityKey,
              self.fingerprint == fingerprint
        else {
            throw PenProfilesError.destinationChanged
        }
    }

    public static func create(
        profile: PenProfile, targets: [CatalogEntry], cachedEntriesByLanguage: [CatalogLanguage: [CatalogEntry]] = [:]
    ) -> PenPlan {
        let items: [PlanItem] = targets.map { entry in
            let existing = profile.files.first(where: { $0.name.caseInsensitiveEqual(entry.filename) })
                ?? profile.files.first(where: { entry.conflictsWithFile(name: $0.name, audioId: $0.id) })
            let conflictingSelection = targets.contains { other in
                !sameSelection(other, entry) &&
                    (entry.occupiesDestination(name: other.filename) || other.occupiesDestination(name: entry.filename))
            }
            let state: PlanState
            if conflictingSelection {
                state = .conflict
            } else if let existing {
                if existing.id == entry.id && existing.size == entry.size && existing.problem == nil {
                    state = .present
                } else {
                    state = .conflict
                }
            } else {
                let languageConflict = CatalogLanguageVariants.otherVariants(
                    filename: entry.filename, audioId: entry.id, cachedEntriesByLanguage: cachedEntriesByLanguage
                ).contains { variant in
                    profile.files.contains { variant.entry.matchesTitleFile(name: $0.name, audioId: $0.id) } ||
                        targets.contains { variant.entry.matchesTitleFile(name: $0.filename, audioId: $0.id) }
                }
                return PlanItem(entry: entry, state: languageConflict ? .conflict : .add, languageConflict: languageConflict)
            }
            return PlanItem(entry: entry, state: state)
        }
        return PenPlan(
            profileId: profile.id,
            identityKey: profile.identity.key,
            fingerprint: profile.fingerprint,
            items: items
        )
    }
}

/// Private local records matching Android's `pens.json` schema 1.
/// No URI or saved inventory is sufficient to authorize a write.
public final class PenProfilesStore: @unchecked Sendable {
    private struct State {
        var all: [PenProfile] = []
        var family: [CatalogEntry] = []
        var loaded = false
    }

    private let fileURL: URL
    private let state = LockedBox(State())

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var all: [PenProfile] {
        state.withLock { $0.all }
    }

    public var family: [CatalogEntry] {
        state.withLock { $0.family }
    }

    public static func validName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 40,
              trimmed.unicodeScalars.allSatisfy({ !isISOControl($0) })
        else {
            throw PenProfilesError.invalidPenName
        }
        return trimmed
    }

    public func load() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw PenProfilesError.invalidProfileData
            }
            guard let schema = strictJsonInt(root["schema"]) else {
                throw PenProfilesError.invalidProfileData
            }
            guard schema == 1 else {
                throw PenProfilesError.unsupportedSchema(schema)
            }
            guard let rawPens = root["pens"] as? [[String: Any]],
                  let rawFamily = root["family"] as? [[String: Any]]
            else {
                throw PenProfilesError.invalidProfileData
            }

            var records: [PenProfile] = []
            for json in rawPens {
                guard let identityObj = json["identity"] as? [String: Any],
                      let key = identityObj["key"] as? String,
                      Self.isValidIdentityKey(key),
                      let id = json["id"] as? String,
                      UUID(uuidString: id) != nil,
                      let rawName = json["name"] as? String,
                      let lastSeen = strictJsonInt64(json["lastSeen"]),
                      let fingerprint = json["fingerprint"] as? String,
                      let tree = json["tree"] as? String,
                      let useFamily = strictJsonBool(json["useFamily"]),
                      let rawAdditions = json["additions"] as? [[String: Any]],
                      let rawFiles = json["files"] as? [[String: Any]]
                else {
                    throw PenProfilesError.invalidProfileData
                }

                let validProfileName = try Self.validName(rawName)
                let files: [SavedPenFile] = try rawFiles.map { fileObj in
                    guard let name = fileObj["name"] as? String,
                          let size = strictJsonInt64(fileObj["size"]),
                          name.hasAsciiCaseInsensitiveSuffix(".gme"),
                          size >= 0
                    else {
                        throw PenProfilesError.invalidProfileData
                    }
                    let audioId: Int?
                    if let rawId = fileObj["id"], !(rawId is NSNull) {
                        guard let parsed = strictJsonInt(rawId) else { throw PenProfilesError.invalidProfileData }
                        audioId = parsed
                    } else {
                        audioId = nil
                    }
                    let problem = fileObj["problem"] as? String
                    let modifiedAt: Int64?
                    if let rawMod = fileObj["modifiedAt"], !(rawMod is NSNull) {
                        guard let parsed = strictJsonInt64(rawMod) else { throw PenProfilesError.invalidProfileData }
                        modifiedAt = parsed
                    } else {
                        modifiedAt = nil
                    }
                    return SavedPenFile(
                        name: name, size: size, id: audioId, problem: problem,
                        modifiedAt: modifiedAt, language: fileObj["language"] as? String
                    )
                }

                let identity = PenIdentity(
                    key: key,
                    serialSuffix: identityObj["serialSuffix"] as? String,
                    firmware: identityObj["firmware"] as? String,
                    language: identityObj["language"] as? String,
                    processor: identityObj["processor"] as? String
                )
                let additions = try Self.decodeEntries(rawAdditions)
                let fingerprints: Set<String>
                if let rawFps = json["fingerprints"] as? [String] {
                    fingerprints = Set(rawFps)
                } else {
                    fingerprints = [fingerprint]
                }
                let free: Int64?
                if let rawFree = json["free"], !(rawFree is NSNull) {
                    guard let parsed = strictJsonInt64(rawFree) else { throw PenProfilesError.invalidProfileData }
                    free = parsed
                } else {
                    free = nil
                }
                let totalBytes: Int64?
                if let rawTotal = json["totalBytes"], !(rawTotal is NSNull) {
                    guard let parsed = strictJsonInt64(rawTotal) else { throw PenProfilesError.invalidProfileData }
                    totalBytes = parsed > 0 ? parsed : nil
                } else {
                    totalBytes = nil
                }
                let autoInstallQueued = strictJsonBool(json["autoInstallQueued"]) ?? false
                let autoInstallTapped = strictJsonBool(json["autoInstallTapped"]) ?? true

                records.append(PenProfile(
                    id: id,
                    identity: identity,
                    name: validProfileName,
                    lastSeen: lastSeen,
                    fingerprint: fingerprint,
                    tree: tree,
                    files: files,
                    free: free,
                    useFamily: useFamily,
                    additions: additions,
                    fingerprints: fingerprints,
                    totalBytes: totalBytes,
                    autoInstallQueued: autoInstallQueued,
                    autoInstallTapped: autoInstallTapped
                ))
            }

            let distinctIds = Set(records.map(\.id))
            let distinctKeys = Set(records.map(\.identity.key))
            guard distinctIds.count == records.count && distinctKeys.count == records.count else {
                throw PenProfilesError.invalidProfileData
            }
            let collection = try Self.decodeEntries(rawFamily)
            state.withLock {
                $0.all = records
                $0.family = collection
                $0.loaded = true
            }
        } else {
            state.withLock {
                $0.loaded = true
            }
        }
    }

    @discardableResult
    public func observe(
        identity: PenIdentity,
        fingerprint: String,
        tree: String,
        files: [SavedPenFile],
        free: Int64?,
        now: Int64,
        totalBytes: Int64? = nil
    ) throws -> PenProfile {
        try state.withLock { s in
            let previous = s.all.first(where: { $0.identity.key == identity.key })
            var fps = previous?.fingerprints ?? []
            fps.insert(fingerprint)
            let resolvedTotal = totalBytes.flatMap { $0 > 0 ? $0 : nil } ?? previous?.totalBytes
            let profile = PenProfile(
                id: previous?.id ?? UUID().uuidString.lowercased(),
                identity: identity,
                name: previous?.name ?? Self.nextName(in: s.all),
                lastSeen: now,
                fingerprint: fingerprint,
                tree: tree,
                files: files,
                free: free,
                useFamily: previous?.useFamily ?? true,
                additions: previous?.additions ?? [],
                fingerprints: fps,
                totalBytes: resolvedTotal,
                autoInstallQueued: previous?.autoInstallQueued ?? false,
                autoInstallTapped: previous?.autoInstallTapped ?? true
            )
            let updated = s.all.filter { $0.id != profile.id } + [profile]
            try saveLocked(&s, pens: updated, selected: s.family)
            return profile
        }
    }

    public func rename(id: String, name: String) throws {
        let valid = try Self.validName(name)
        try update(id: id) { pen in
            PenProfile(
                id: pen.id, identity: pen.identity, name: valid, lastSeen: pen.lastSeen,
                fingerprint: pen.fingerprint, tree: pen.tree, files: pen.files, free: pen.free,
                useFamily: pen.useFamily, additions: pen.additions, fingerprints: pen.fingerprints,
                totalBytes: pen.totalBytes, autoInstallQueued: pen.autoInstallQueued,
                autoInstallTapped: pen.autoInstallTapped
            )
        }
    }

    public func forget(id: String) throws {
        try state.withLock { s in
            try saveLocked(&s, pens: s.all.filter { $0.id != id }, selected: s.family)
        }
    }

    public func useFamily(id: String, enabled: Bool) throws {
        try update(id: id) { pen in
            PenProfile(
                id: pen.id, identity: pen.identity, name: pen.name, lastSeen: pen.lastSeen,
                fingerprint: pen.fingerprint, tree: pen.tree, files: pen.files, free: pen.free,
                useFamily: enabled, additions: pen.additions, fingerprints: pen.fingerprints,
                totalBytes: pen.totalBytes, autoInstallQueued: pen.autoInstallQueued,
                autoInstallTapped: pen.autoInstallTapped
            )
        }
    }

    public func setAutoInstallQueued(id: String, enabled: Bool) throws {
        try update(id: id) { pen in
            PenProfile(
                id: pen.id, identity: pen.identity, name: pen.name, lastSeen: pen.lastSeen,
                fingerprint: pen.fingerprint, tree: pen.tree, files: pen.files, free: pen.free,
                useFamily: pen.useFamily, additions: pen.additions, fingerprints: pen.fingerprints,
                totalBytes: pen.totalBytes, autoInstallQueued: enabled,
                autoInstallTapped: pen.autoInstallTapped
            )
        }
    }

    public func setAutoInstallTapped(id: String, enabled: Bool) throws {
        try update(id: id) { pen in
            PenProfile(
                id: pen.id, identity: pen.identity, name: pen.name, lastSeen: pen.lastSeen,
                fingerprint: pen.fingerprint, tree: pen.tree, files: pen.files, free: pen.free,
                useFamily: pen.useFamily, additions: pen.additions, fingerprints: pen.fingerprints,
                totalBytes: pen.totalBytes, autoInstallQueued: pen.autoInstallQueued,
                autoInstallTapped: enabled
            )
        }
    }

    public func select(entry: CatalogEntry, profileId: String?, enabled: Bool) throws {
        if let profileId {
            try update(id: profileId) { pen in
                PenProfile(
                    id: pen.id, identity: pen.identity, name: pen.name, lastSeen: pen.lastSeen,
                    fingerprint: pen.fingerprint, tree: pen.tree, files: pen.files, free: pen.free,
                    useFamily: pen.useFamily, additions: Self.withSelection(pen.additions, entry: entry, enabled: enabled),
                    fingerprints: pen.fingerprints, totalBytes: pen.totalBytes,
                    autoInstallQueued: pen.autoInstallQueued, autoInstallTapped: pen.autoInstallTapped
                )
            }
        } else {
            try state.withLock { s in
                try saveLocked(&s, pens: s.all, selected: Self.withSelection(s.family, entry: entry, enabled: enabled))
            }
        }
    }

    public func setTargets(entry: CatalogEntry, profileIds: Set<String>, includeFamily: Bool) throws {
        try state.withLock { s in
            guard profileIds.allSatisfy({ pid in s.all.contains { $0.id == pid } }) else {
                throw PenProfilesError.profileNotFound(profileIds.first ?? "")
            }
            func changed(_ old: [CatalogEntry], enabled: Bool) -> [CatalogEntry] {
                let filtered = old.filter {
                    enabled ? !$0.filename.caseInsensitiveEqual(entry.filename) : !sameSelection($0, entry)
                }
                return enabled ? filtered + [entry] : filtered
            }
            let updatedPens = s.all.map { pen in
                PenProfile(
                    id: pen.id, identity: pen.identity, name: pen.name, lastSeen: pen.lastSeen,
                    fingerprint: pen.fingerprint, tree: pen.tree, files: pen.files, free: pen.free,
                    useFamily: pen.useFamily, additions: changed(pen.additions, enabled: profileIds.contains(pen.id)),
                    fingerprints: pen.fingerprints, totalBytes: pen.totalBytes,
                    autoInstallQueued: pen.autoInstallQueued, autoInstallTapped: pen.autoInstallTapped
                )
            }
            try saveLocked(&s, pens: updatedPens, selected: changed(s.family, enabled: includeFamily))
        }
    }

    /// Pen-checkbox model over the family/additions storage: changes only `profileId`'s effective
    /// selection. Deselecting a family title moves it into the other family pens' additions.
    public func setPenSelection(entry: CatalogEntry, profileId: String, selected: Bool) throws {
        try state.withLock { s in
            guard let pen = s.all.first(where: { $0.id == profileId }) else {
                throw PenProfilesError.profileNotFound(profileId)
            }
            let inherited = pen.useFamily ? s.family.first(where: { sameSelection($0, entry) }) : nil
            let current = inherited != nil || pen.additions.contains(where: { sameSelection($0, entry) })
            if selected == current { return }

            guard let inherited else {
                let updatedPens = s.all.map { profile -> PenProfile in
                    guard profile.id == profileId else { return profile }
                    return PenProfile(
                        id: profile.id, identity: profile.identity, name: profile.name, lastSeen: profile.lastSeen,
                        fingerprint: profile.fingerprint, tree: profile.tree, files: profile.files, free: profile.free,
                        useFamily: profile.useFamily, additions: Self.withSelection(profile.additions, entry: entry, enabled: selected),
                        fingerprints: profile.fingerprints, totalBytes: profile.totalBytes,
                        autoInstallQueued: profile.autoInstallQueued, autoInstallTapped: profile.autoInstallTapped
                    )
                }
                try saveLocked(&s, pens: updatedPens, selected: s.family)
                return
            }

            let updatedPens = s.all.map { profile -> PenProfile in
                if profile.id == profileId {
                    return PenProfile(
                        id: profile.id, identity: profile.identity, name: profile.name, lastSeen: profile.lastSeen,
                        fingerprint: profile.fingerprint, tree: profile.tree, files: profile.files, free: profile.free,
                        useFamily: profile.useFamily, additions: Self.withSelection(profile.additions, entry: entry, enabled: false),
                        fingerprints: profile.fingerprints, totalBytes: profile.totalBytes,
                        autoInstallQueued: profile.autoInstallQueued, autoInstallTapped: profile.autoInstallTapped
                    )
                } else if profile.useFamily && !profile.additions.contains(where: { sameSelection($0, inherited) }) {
                    return PenProfile(
                        id: profile.id, identity: profile.identity, name: profile.name, lastSeen: profile.lastSeen,
                        fingerprint: profile.fingerprint, tree: profile.tree, files: profile.files, free: profile.free,
                        useFamily: profile.useFamily, additions: profile.additions + [inherited],
                        fingerprints: profile.fingerprints, totalBytes: profile.totalBytes,
                        autoInstallQueued: profile.autoInstallQueued, autoInstallTapped: profile.autoInstallTapped
                    )
                } else {
                    return profile
                }
            }
            try saveLocked(&s, pens: updatedPens, selected: s.family.filter { !sameSelection($0, entry) })
        }
    }

    /// "All pens": the family collection, plus additions for pens that opted out of the family.
    public func setAllPensSelection(entry: CatalogEntry, selected: Bool) throws {
        try state.withLock { s in
            let updatedPens = s.all.map { profile -> PenProfile in
                if selected && profile.useFamily {
                    return profile
                }
                return PenProfile(
                    id: profile.id, identity: profile.identity, name: profile.name, lastSeen: profile.lastSeen,
                    fingerprint: profile.fingerprint, tree: profile.tree, files: profile.files, free: profile.free,
                    useFamily: profile.useFamily, additions: Self.withSelection(profile.additions, entry: entry, enabled: selected),
                    fingerprints: profile.fingerprints, totalBytes: profile.totalBytes,
                    autoInstallQueued: profile.autoInstallQueued, autoInstallTapped: profile.autoInstallTapped
                )
            }
            try saveLocked(&s, pens: updatedPens, selected: Self.withSelection(s.family, entry: entry, enabled: selected))
        }
    }

    private struct TargetSelectionKey: Hashable {
        let lowerFilename: RawStringKey
        let id: Int
        let cacheKey: RawStringKey
    }

    public func targets(for profile: PenProfile) -> [CatalogEntry] {
        let combined = (profile.useFamily ? family : []) + profile.additions
        var result: [CatalogEntry] = []
        var seen = Set<TargetSelectionKey>()
        for entry in combined {
            let key = TargetSelectionKey(
                lowerFilename: RawStringKey(entry.filename.rootLowercased()),
                id: entry.id,
                cacheKey: RawStringKey(entry.cacheKey)
            )
            if seen.insert(key).inserted {
                result.append(entry)
            }
        }
        return result
    }

    private func update(id: String, transform: (PenProfile) -> PenProfile) throws {
        try state.withLock { s in
            guard s.all.contains(where: { $0.id == id }) else {
                throw PenProfilesError.profileNotFound(id)
            }
            let updated = s.all.map { $0.id == id ? transform($0) : $0 }
            try saveLocked(&s, pens: updated, selected: s.family)
        }
    }

    private func saveLocked(_ s: inout State, pens: [PenProfile], selected: [CatalogEntry]) throws {
        guard s.loaded else {
            throw PenProfilesError.notLoaded
        }
        let root: [String: Any] = [
            "schema": 1,
            "family": Self.encodeEntries(selected),
            "pens": pens.map { pen -> [String: Any] in
                var identityDict: [String: Any] = ["key": pen.identity.key]
                identityDict["serialSuffix"] = pen.identity.serialSuffix ?? NSNull()
                identityDict["firmware"] = pen.identity.firmware ?? NSNull()
                identityDict["language"] = pen.identity.language ?? NSNull()
                identityDict["processor"] = pen.identity.processor ?? NSNull()

                let penDict: [String: Any] = [
                    "id": pen.id,
                    "identity": identityDict,
                    "name": pen.name,
                    "lastSeen": pen.lastSeen,
                    "fingerprint": pen.fingerprint,
                    "tree": pen.tree,
                    "free": pen.free ?? NSNull(),
                    "useFamily": pen.useFamily,
                    "additions": Self.encodeEntries(pen.additions),
                    "fingerprints": Array(pen.fingerprints).sorted(),
                    "totalBytes": pen.totalBytes ?? NSNull(),
                    "autoInstallQueued": pen.autoInstallQueued,
                    "autoInstallTapped": pen.autoInstallTapped,
                    "files": pen.files.map { file -> [String: Any] in
                        [
                            "name": file.name,
                            "size": file.size,
                            "id": file.id ?? NSNull(),
                            "problem": file.problem ?? NSNull(),
                            "modifiedAt": file.modifiedAt ?? NSNull(),
                            "language": file.language ?? NSNull(),
                        ]
                    },
                ]
                return penDict
            },
        ]
        let data = try JSONSerialization.data(withJSONObject: root)
        try atomicWriteFile(data: data, to: fileURL)
        s.all = pens
        s.family = selected
    }

    private static func withSelection(_ old: [CatalogEntry], entry: CatalogEntry, enabled: Bool) -> [CatalogEntry] {
        let filtered = old.filter { !sameSelection($0, entry) }
        return enabled ? filtered + [entry] : filtered
    }

    private static func nextName(in profiles: [PenProfile]) -> String {
        var number = 1
        while profiles.contains(where: { $0.name == "Pen \(number)" }) {
            number += 1
        }
        return "Pen \(number)"
    }

    private static func decodeEntries(_ array: [[String: Any]]) throws -> [CatalogEntry] {
        try array.map { obj in
            guard let id = strictJsonInt(obj["id"]),
                  let version = obj["version"] as? String,
                  let url = obj["url"] as? String,
                  let filename = obj["filename"] as? String,
                  let size = strictJsonInt64(obj["size"])
            else {
                throw PenProfilesError.invalidProfileData
            }
            let entry = CatalogEntry(id: id, version: version, url: url, filename: filename, size: size).repairSavedFilename()
            guard Catalog.safeFilename(entry.filename),
                  Catalog.allowedUrl(entry.url),
                  (28...2_000_000_000).contains(entry.size),
                  (1...14999).contains(entry.id)
            else {
                throw PenProfilesError.invalidProfileData
            }
            return entry
        }
    }

    private static func encodeEntries(_ entries: [CatalogEntry]) -> [[String: Any]] {
        entries.map {
            [
                "id": $0.id,
                "version": $0.version,
                "url": $0.url,
                "filename": $0.filename,
                "size": $0.size,
            ]
        }
    }

    private static func isValidIdentityKey(_ key: String) -> Bool {
        let prefixLen: Int
        if key.hasPrefix("serial:") {
            prefixLen = 7
        } else if key.hasPrefix("metadata:") {
            prefixLen = 9
        } else {
            return false
        }
        let hash = key.dropFirst(prefixLen)
        guard hash.count == 64 else { return false }
        return hash.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57) || (s.value >= 97 && s.value <= 102)
        }
    }

    private static func isISOControl(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        return v <= 0x1F || (v >= 0x7F && v <= 0x9F)
    }
}
