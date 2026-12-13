package io.github.kzahel.tiptoimanager

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Locale
import java.util.UUID

data class PenIdentity(val key: String, val serialSuffix: String?, val firmware: String?, val language: String?, val processor: String?) {
    val hasSerial: Boolean get() = key.startsWith("serial:")
    companion object {
        fun parse(bytes: ByteArray): PenIdentity {
            require(bytes.size == 64) { t(R.string.error_this_pen_metadata_format_is_not_supported) }
            fun field(offset: Int): String? {
                val block = bytes.copyOfRange(offset, offset + 16)
                val end = block.indexOfFirst { it == 0.toByte() || it == 255.toByte() }.let { if (it < 0) 16 else it }
                if (block.take(end).any { (it.toInt() and 255) !in 32..126 } ||
                    block.drop(end).any { it != 0.toByte() && it != 255.toByte() && it != 32.toByte() }) return null
                return String(block, 0, end, Charsets.US_ASCII).trim().takeIf { it.isNotEmpty() }
            }
            val serial = field(0)?.uppercase(Locale.ROOT)?.takeIf {
                it.matches(Regex("[A-Z0-9-]{6,16}")) && it.any(Char::isDigit) && it.any { c -> c != '0' && c != '-' }
            }
            val key = serial?.let { "serial:" + sha256("tiptoi-serial-v1:$it".toByteArray()) }
                ?: "metadata:" + sha256(bytes)
            return PenIdentity(key, serial?.takeLast(4), field(16), field(32), field(48))
        }
    }
}

/** [language] is the file's GME header language (`null` when universal or unknown, including older `pens.json`). */
data class SavedPenFile(val name: String, val size: Long, val id: Int?, val problem: String?, val modifiedAt: Long?,
    val language: String? = null)
data class PenProfile(val id: String, val identity: PenIdentity, val name: String, val lastSeen: Long,
    val fingerprint: String, val tree: String, val files: List<SavedPenFile>, val free: Long?,
    val useFamily: Boolean = true, val additions: List<CatalogEntry> = emptyList(), val fingerprints: Set<String> = setOf(fingerprint),
    val totalBytes: Long? = null, val autoInstallQueued: Boolean = false, val autoInstallTapped: Boolean = true) {
    val bytes: Long get() = files.sumOf { it.size }
}

/** Private local records. No URI or saved inventory is sufficient to authorize a write. */
class PenProfiles(private val file: File) {
    @Volatile var all: List<PenProfile> = emptyList()
        private set
    @Volatile var family: List<CatalogEntry> = emptyList()
        private set
    private var loaded = false
    fun load() {
        if (file.exists()) {
            val root = JSONObject(file.readText())
            require(root.getInt("schema") == 1) { t(R.string.error_unsupported_pen_profile_format) }
            val records = root.getJSONArray("pens").objects().map { json ->
                val identity = json.getJSONObject("identity")
                val key = identity.getString("key")
                require(key.matches(Regex("(serial|metadata):[0-9a-f]{64}")))
                val id = json.getString("id"); UUID.fromString(id)
                val files = json.getJSONArray("files").objects().map {
                    SavedPenFile(it.getString("name"), it.getLong("size"), it.intOrNull("id"), it.stringOrNull("problem"), it.longOrNull("modifiedAt"),
                        it.stringOrNull("language"))
                }
                require(files.all { it.name.endsWith(".gme", true) && it.size >= 0 })
                PenProfile(id, PenIdentity(key, identity.stringOrNull("serialSuffix"), identity.stringOrNull("firmware"),
                    identity.stringOrNull("language"), identity.stringOrNull("processor")), validName(json.getString("name")),
                    json.getLong("lastSeen"), json.getString("fingerprint"), json.getString("tree"), files, json.longOrNull("free"),
                    json.getBoolean("useFamily"), entries(json.getJSONArray("additions")),
                    json.optJSONArray("fingerprints")?.let { a -> (0 until a.length()).map { a.getString(it) }.toSet() } ?: setOf(json.getString("fingerprint")),
                    json.optLong("totalBytes").takeIf { it > 0 }, json.optBoolean("autoInstallQueued", false),
                    json.optBoolean("autoInstallTapped", true))
            }
            require(records.map { it.id }.distinct().size == records.size && records.map { it.identity.key }.distinct().size == records.size)
            val collection = entries(root.getJSONArray("family"))
            all = records; family = collection
        }
        loaded = true
    }
    fun observe(identity: PenIdentity, fingerprint: String, tree: String, files: List<SavedPenFile>, free: Long?, now: Long,
                totalBytes: Long? = null): PenProfile {
        val previous = all.find { it.identity.key == identity.key }
        val profile = PenProfile(previous?.id ?: UUID.randomUUID().toString(), identity, previous?.name ?: nextName(), now,
            fingerprint, tree, files, free, previous?.useFamily ?: true, previous?.additions.orEmpty(), previous?.fingerprints.orEmpty() + fingerprint,
            totalBytes?.takeIf { it > 0 } ?: previous?.totalBytes, previous?.autoInstallQueued ?: false, previous?.autoInstallTapped ?: true)
        save(all.filterNot { it.id == profile.id } + profile, family)
        return profile
    }
    fun rename(id: String, name: String) = update(id) { it.copy(name = validName(name)) }
    fun forget(id: String) = save(all.filterNot { it.id == id }, family)
    fun useFamily(id: String, enabled: Boolean) = update(id) { it.copy(useFamily = enabled) }
    fun setAutoInstallQueued(id: String, enabled: Boolean) = update(id) { it.copy(autoInstallQueued = enabled) }
    fun setAutoInstallTapped(id: String, enabled: Boolean) = update(id) { it.copy(autoInstallTapped = enabled) }
    fun select(entry: CatalogEntry, profileId: String?, enabled: Boolean) {
        if (profileId == null) save(all, withSelection(family, entry, enabled))
        else update(profileId) { it.copy(additions = withSelection(it.additions, entry, enabled)) }
    }
    fun setTargets(entry: CatalogEntry, profileIds: Set<String>, includeFamily: Boolean) {
        require(profileIds.all { id -> all.any { it.id == id } })
        fun changed(old: List<CatalogEntry>, enabled: Boolean) = old.filterNot {
            if (enabled) it.filename.equals(entry.filename, true) else sameSelection(it, entry)
        } + if (enabled) listOf(entry) else emptyList()
        save(all.map { it.copy(additions = changed(it.additions, it.id in profileIds)) }, changed(family, includeFamily))
    }
    /**
     * Pen-checkbox model over the family/additions storage: changes only [profileId]'s effective
     * selection. Deselecting a family title moves it into the other family pens' additions.
     */
    fun setPenSelection(entry: CatalogEntry, profileId: String, selected: Boolean) {
        val pen = all.find { it.id == profileId } ?: error(t(R.string.error_this_pen_profile_no_longer_exists))
        val inherited = family.firstOrNull { pen.useFamily && sameSelection(it, entry) }
        val current = inherited != null || pen.additions.any { sameSelection(it, entry) }
        if (selected == current) return
        if (inherited == null) {
            update(profileId) { it.copy(additions = withSelection(it.additions, entry, selected)) }
            return
        }
        val pens = all.map { profile ->
            when {
                profile.id == profileId -> profile.copy(additions = withSelection(profile.additions, entry, false))
                profile.useFamily && profile.additions.none { sameSelection(it, inherited) } ->
                    profile.copy(additions = profile.additions + inherited)
                else -> profile
            }
        }
        save(pens, family.filterNot { sameSelection(it, entry) })
    }

    /** "All pens": the family collection, plus additions for pens that opted out of the family. */
    fun setAllPensSelection(entry: CatalogEntry, selected: Boolean) {
        val pens = all.map { profile ->
            if (selected && profile.useFamily) profile
            else profile.copy(additions = withSelection(profile.additions, entry, selected))
        }
        save(pens, withSelection(family, entry, selected))
    }

    private fun withSelection(old: List<CatalogEntry>, entry: CatalogEntry, enabled: Boolean): List<CatalogEntry> =
        old.filterNot { sameSelection(it, entry) } +
            if (enabled) listOf(entry) else emptyList()

    fun targets(profile: PenProfile): List<CatalogEntry> =
        ((if (profile.useFamily) family else emptyList()) + profile.additions).distinctBy { Triple(it.filename.lowercase(), it.id, it.cacheKey) }
    private fun update(id: String, transform: (PenProfile) -> PenProfile) {
        require(all.any { it.id == id }) { t(R.string.error_this_pen_profile_no_longer_exists) }
        save(all.map { if (it.id == id) transform(it) else it }, family)
    }
    private fun nextName(): String {
        var number = 1
        while (all.any { it.name == "Pen $number" }) number++
        return "Pen $number"
    }
    private fun save(pens: List<PenProfile>, selected: List<CatalogEntry>) {
        check(loaded) { t(R.string.error_load_pen_profiles_successfully_before_changing_them) }
        val root = JSONObject().put("schema", 1).put("family", encodeEntries(selected))
        root.put("pens", JSONArray(pens.map { pen ->
            JSONObject().put("id", pen.id).put("identity", JSONObject().put("key", pen.identity.key)
                .put("serialSuffix", pen.identity.serialSuffix).put("firmware", pen.identity.firmware)
                .put("language", pen.identity.language).put("processor", pen.identity.processor))
                .put("name", pen.name).put("lastSeen", pen.lastSeen).put("fingerprint", pen.fingerprint).put("tree", pen.tree)
                .put("free", pen.free).put("useFamily", pen.useFamily).put("additions", encodeEntries(pen.additions)).put("fingerprints", JSONArray(pen.fingerprints.toList()))
                .put("totalBytes", pen.totalBytes).put("autoInstallQueued", pen.autoInstallQueued).put("autoInstallTapped", pen.autoInstallTapped)
                .put("files", JSONArray(pen.files.map { entry -> JSONObject().put("name", entry.name).put("size", entry.size)
                    .put("id", entry.id).put("problem", entry.problem).put("modifiedAt", entry.modifiedAt)
                    .put("language", entry.language) }))
        }))
        atomicWrite(file, root.toString().toByteArray())
        all = pens; family = selected
    }
    private fun entries(array: JSONArray): List<CatalogEntry> = array.objects().map {
        CatalogEntry(it.getInt("id"), it.getString("version"), it.getString("url"), it.getString("filename"), it.getLong("size")).repairSavedFilename().also { entry ->
            require(Catalog.safeFilename(entry.filename) && Catalog.allowedUrl(entry.url) && entry.size in 28..2_000_000_000L && entry.id in 1..14999)
        }
    }
    private fun encodeEntries(entries: List<CatalogEntry>) = JSONArray(entries.map {
        JSONObject().put("id", it.id).put("version", it.version).put("url", it.url).put("filename", it.filename).put("size", it.size)
    })
    companion object {
        fun validName(name: String): String = name.trim().also {
            require(it.isNotEmpty() && it.length <= 40 && it.none { c -> c.isISOControl() }) { t(R.string.error_use_a_name_with_1_40_characters) }
        }
    }
}

private fun JSONArray.objects(): List<JSONObject> = (0 until length()).map { getJSONObject(it) }
private fun JSONObject.stringOrNull(key: String) = if (isNull(key)) null else getString(key)
private fun JSONObject.longOrNull(key: String) = if (isNull(key)) null else getLong(key)
private fun JSONObject.intOrNull(key: String) = if (isNull(key)) null else getInt(key)
/** Selection identity includes the filename, audio ID and catalog revision. */
internal fun sameSelection(a: CatalogEntry, b: CatalogEntry): Boolean =
    a.filename.equals(b.filename, true) && a.id == b.id && a.cacheKey == b.cacheKey

enum class PlanState { PRESENT, ADD, CONFLICT }
data class PlanItem(val entry: CatalogEntry, val state: PlanState)
data class PenPlan(val profileId: String, val identityKey: String, val fingerprint: String, val items: List<PlanItem>) {
    val additions: List<CatalogEntry> get() = items.filter { it.state == PlanState.ADD }.map { it.entry }
    val conflicts: Int get() = items.count { it.state == PlanState.CONFLICT }
    val bytes: Long get() = additions.sumOf { it.size }
    fun requireDestination(profileId: String, identityKey: String, fingerprint: String) {
        check(this.profileId == profileId && this.identityKey == identityKey && this.fingerprint == fingerprint) {
            t(R.string.msg_the_destination_pen_changed_review_this_pen_s_selection_again)
        }
    }
    companion object {
        fun create(profile: PenProfile, targets: List<CatalogEntry>): PenPlan {
            val items = targets.map { entry ->
                val existing = profile.files.find { it.name.equals(entry.filename, true) }
                    ?: profile.files.find { entry.conflictsWithFile(it.name, it.id) }
                val conflictingSelection = targets.any {
                    !sameSelection(it, entry) && (entry.occupiesDestination(it.filename) || it.occupiesDestination(entry.filename))
                }
                PlanItem(entry, when {
                    conflictingSelection -> PlanState.CONFLICT
                    existing == null -> PlanState.ADD
                    existing.id == entry.id && existing.size == entry.size && existing.problem == null -> PlanState.PRESENT
                    else -> PlanState.CONFLICT
                })
            }
            return PenPlan(profile.id, profile.identity.key, profile.fingerprint, items)
        }
    }
}
