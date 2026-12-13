package io.github.kzahel.tiptoimanager

/*
 * Headless UI decisions for the M3 Compose screens. This file must stay free of `android.*` and
 * `androidx.*` imports so the rules remain JVM-testable and portable to a future KMP/iOS target.
 */

enum class ThemePreference {
    SYSTEM, LIGHT, DARK;

    companion object {
        fun parse(raw: String?): ThemePreference =
            entries.firstOrNull { it.name.equals(raw?.trim(), ignoreCase = true) } ?: SYSTEM
    }
}

/** Public catalog feeds, independent of the app UI language. */
enum class CatalogLanguage(val code: String, val liveSupported: Boolean) {
    DE("de_DE", true), FR("fr_FR", true), IT("it_IT", true), NL("nl_NL", true), RU("ru_RU", true);

    companion object {
        val DEFAULT: Set<CatalogLanguage> = setOf(DE)

        /** Accepts codes or enum names, comma separated. Never returns an empty set. */
        fun parseSet(raw: String?): Set<CatalogLanguage> {
            val parsed = raw.orEmpty().split(',').mapNotNull { token ->
                val value = token.trim()
                entries.firstOrNull { it.code.equals(value, true) || it.name.equals(value, true) }
            }.toSet()
            return parsed.ifEmpty { DEFAULT }
        }

        fun serializeSet(langs: Set<CatalogLanguage>): String =
            langs.ifEmpty { DEFAULT }.sortedBy { it.ordinal }.joinToString(",") { it.code }

        /** Keeps only languages with a live catalog feed so users can never end up with an unusable selection. */
        fun onlySelectable(langs: Set<CatalogLanguage>): Set<CatalogLanguage> =
            langs.filter { it.liveSupported }.toSet().ifEmpty { DEFAULT }

        /**
         * First-run catalog selection from a device language tag (`fr`, `fr-BE`, `nl_NL`): the
         * matching live feed, else [DEFAULT]. Only used until the user picks catalog languages.
         */
        fun defaultForLocale(languageTag: String?): Set<CatalogLanguage> {
            val prefix = languageTag.orEmpty().trim().substringBefore('-').substringBefore('_').lowercase(java.util.Locale.ROOT)
            if (prefix.isEmpty()) return DEFAULT
            return entries.firstOrNull { it.liveSupported && it.code.substringBefore('_') == prefix }?.let(::setOf) ?: DEFAULT
        }

        /**
         * The live catalog for a pen firmware language from `.tiptoi.log` (`GERMAN`, `FRENCH`,
         * `ITALIA`/`ITALIAN`, `DUTCH`, `RUSSIA`/`RUSSIAN`), using [GmeLanguage] normalization;
         * `null` for unknown, blank or feed-less languages (for example `ENGLISH`).
         */
        fun fromPenLanguage(penLanguage: String?): CatalogLanguage? {
            val code = GmeLanguage.canonicalCode(penLanguage) ?: return null
            return entries.firstOrNull { it.liveSupported && it.code.substringBefore('_') == code }
        }
    }
}

enum class ProductKind { BOOK, GAME, AUDIO, CUSTOM, TITLE }

private const val SUPPORT_AUDIO_ID = 14999
private fun supportFile(filename: String, audioId: Int?) =
    audioId == SUPPORT_AUDIO_ID || filename.equals("WissenManage.gme", true)

private val audioCategories = setOf("hörbücher", "hörbuch", "lieder", "hörspiele")
private val gameCategories = setOf(
    "spiele", "spielwelten", "spielfiguren", "puzzle", "jeux", "figurines", "puzzles",
    "spellen", "speelfiguren", "puzzels", "giochi", "animali", "игры", "пазлы",
)
private val bookCategories = setOf("bücher", "adventskalender", "livres", "boeken", "libri", "книги")
private val strongAudioClue = Regex("hörbuch|hoerbuch|hörspiel|hoerspiel|audiobook")
private val gameClue = Regex("""(?:^|[^\p{L}])(?:(?:brett|lern|karten|würfel|gesellschafts)?spiele?|spielwelten?|spielfiguren?|games?|quiz|memory|puzzles?|wettstreit|rallye)(?:$|[^\p{L}])""")
private val audioClue = Regex("lieder|songs|audio")
private val bookClue = Regex("buch|bücher|buecher|book")

/**
 * Prefers publisher `categories` (for example `Spiele` for *Wettstreit im Hexenwald*), then
 * series/title/filename clues. Files absent from the catalog without metadata are [ProductKind.CUSTOM];
 * the shared support file and anything without a clue stay neutral ([ProductKind.TITLE]).
 */
fun classifyProductKind(book: BookInfo?, filename: String, audioId: Int?, inCatalog: Boolean): ProductKind {
    if (supportFile(filename, audioId)) return ProductKind.TITLE
    val categories = book?.categories.orEmpty().map { it.trim().lowercase() }
    when {
        categories.any { it in audioCategories } -> return ProductKind.AUDIO
        categories.any { it in gameCategories } -> return ProductKind.GAME
        categories.any { it in bookCategories } -> return ProductKind.BOOK
    }
    if (book == null && !inCatalog) return ProductKind.CUSTOM
    val text = listOfNotNull(book?.title, book?.series, filename.substringBeforeLast('.').replace('_', ' '))
        .joinToString(" ").lowercase()
    return when {
        strongAudioClue.containsMatchIn(text) -> ProductKind.AUDIO
        gameClue.containsMatchIn(text) -> ProductKind.GAME
        audioClue.containsMatchIn(text) -> ProductKind.AUDIO
        bookClue.containsMatchIn(text) -> ProductKind.BOOK
        else -> ProductKind.TITLE
    }
}

/** Space facts only; no playback history is inferred. */
data class PenStorageSummary(
    val freeBytes: Long?,
    val audioBytes: Long,
    val totalBytes: Long?,
    val percentFree: Int?,
    val estimatedTitlesRemaining: Int?,
)

fun summarizePenStorage(
    freeBytes: Long?,
    audioBytes: Long,
    totalBytes: Long? = null,
    typicalTitleBytes: Long = 45L * 1024 * 1024,
): PenStorageSummary {
    val free = freeBytes?.coerceAtLeast(0)
    val total = totalBytes?.takeIf { it > 0 }
    val percent = if (free != null && total != null) {
        // Compare against ceil(total * percent / 100) without overflowing the multiplication.
        (100 downTo 1).firstOrNull { free >= total / 100 * it + (total % 100 * it + 99) / 100 } ?: 0
    } else null
    val titles = if (free != null && typicalTitleBytes > 0) {
        (free / typicalTitleBytes).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
    } else null
    return PenStorageSummary(free, audioBytes.coerceAtLeast(0), total, percent, titles)
}

enum class PrimaryTitleAction { INSTALL_NOW, QUEUE_FOR_PEN, QUEUED_FOR_PEN, TRANSFERRING, INSTALLED, RESTORE_OFFLINE }

/**
 * An active transfer always shows inline progress. With a pen connected, a verified phone backup
 * restores without the network; disconnected titles can only be queued for the next connection.
 */
fun resolvePrimaryTitleAction(
    installedOnPen: Boolean,
    queuedForPen: Boolean,
    isTransferring: Boolean,
    penConnected: Boolean,
    hasOfflineBackup: Boolean,
): PrimaryTitleAction = when {
    isTransferring -> PrimaryTitleAction.TRANSFERRING
    installedOnPen -> PrimaryTitleAction.INSTALLED
    penConnected && hasOfflineBackup -> PrimaryTitleAction.RESTORE_OFFLINE
    penConnected -> PrimaryTitleAction.INSTALL_NOW
    queuedForPen -> PrimaryTitleAction.QUEUED_FOR_PEN
    else -> PrimaryTitleAction.QUEUE_FOR_PEN
}

private fun CatalogEntry.isInstalledOn(file: SavedPenFile): Boolean =
    file.id == id && matchesFile(file.name, file.id)

object MultiPenDisclosure {
    fun showMultiPenControls(knownPenCount: Int): Boolean = knownPenCount > 1

    data class PenSelectionOption(val profileId: String, val name: String, val installed: Boolean, val selected: Boolean)

    fun penSelectionOptions(entry: CatalogEntry, profiles: List<PenProfile>, family: List<CatalogEntry>): List<PenSelectionOption> {
        val inFamily = family.any { sameSelection(it, entry) }
        return profiles.map { profile ->
            PenSelectionOption(
                profileId = profile.id,
                name = profile.name,
                installed = profile.files.any(entry::isInstalledOn),
                selected = (profile.useFamily && inFamily) || profile.additions.any { sameSelection(it, entry) },
            )
        }
    }

    fun isSelectedForAllPens(options: List<PenSelectionOption>): Boolean = options.isNotEmpty() && options.all { it.selected }
}

/**
 * Read-only interpretation of the pen's `system/download.log`. Hardware evidence covers one
 * request (`d1 00` = audio ID 209); multi-item queues are not assumed beyond preserving order.
 */
object PendingTapRequests {
    const val DOWNLOAD_LOG = "system/download.log"
    const val MAX_LOG_BYTES = 512

    fun parseDownloadLog(bytes: ByteArray?): List<Int> {
        if (bytes == null || bytes.isEmpty() || bytes.size % 2 != 0 || bytes.size > MAX_LOG_BYTES) return emptyList()
        return (bytes.indices step 2).map { i -> (bytes[i].toInt() and 0xff) or ((bytes[i + 1].toInt() and 0xff) shl 8) }
            .filter(::isTapAudioId)
            .distinct()
    }
}

private fun isTapAudioId(id: Int): Boolean = id in 1 until 0xffff && id != SUPPORT_AUDIO_ID

sealed interface ResolvedTapRequest {
    val audioId: Int
    data class Ready(override val audioId: Int, val entry: CatalogEntry) : ResolvedTapRequest
    data class Ambiguous(override val audioId: Int, val candidates: List<CatalogEntry>) : ResolvedTapRequest
    data class Unknown(override val audioId: Int) : ResolvedTapRequest
}

/**
 * Never guesses: [ResolvedTapRequest.Ready] needs exactly one non-support catalog entry for the ID.
 * Several filenames (companions, figures) or several versions of one filename are ambiguous.
 *
 * [catalog] must be the active catalog languages only. With several candidates (for example
 * audio ID 274 in the DE, FR and NL catalogs), a known [penLanguage] that matches exactly one
 * candidate's catalog language in [entryLanguages] narrows the request to that entry. Once a file
 * with the tapped audio ID that the pen will play is installed, a multi-candidate request is settled
 * and yields nothing, because `system/download.log` is never rewritten and would otherwise keep a
 * stale review card. A file plays when its header [SavedPenFile.language] is universal (including
 * adapted copies) or compatible with [penLanguage] ([GmeLanguage.isCompatible]). An unadapted
 * foreign file (for example a `FRENCH` header on a `GERMAN` pen) does not settle the request, so
 * the pen-language title is still offered; a narrowed entry whose own filename is already on the
 * pen is never offered, because installing it would collide with the existing file. With one
 * active candidate, a different file settles the request only if it is a playable sibling from
 * the cached one-to-one variants.
 */
fun resolveTapRequests(
    audioIds: List<Int>,
    catalog: List<CatalogEntry>,
    installedFiles: List<SavedPenFile>,
    penLanguage: String? = null,
    entryLanguages: Map<CatalogEntry, CatalogLanguage> = emptyMap(),
    cachedCatalogsByLanguage: Map<CatalogLanguage, List<CatalogEntry>> = emptyMap(),
): List<ResolvedTapRequest> =
    audioIds.distinct().filter(::isTapAudioId).mapNotNull { id ->
        val candidates = catalog.filter { it.id == id && !supportFile(it.filename, it.id) }.distinct()
        val entry = candidates.singleOrNull()
        when {
            entry != null -> {
                val variants = CatalogLanguageVariants.forAudioId(id, cachedCatalogsByLanguage)
                val playableVariant = installedFiles.any { file ->
                    file.id == id && GmeLanguage.isCompatible(file.language, penLanguage) &&
                        variants.any { (_, variant) -> variant.matchesTitleFile(file.name, file.id) }
                }
                if (installedFiles.any(entry::isInstalledOn) || playableVariant) null else ResolvedTapRequest.Ready(id, entry)
            }
            candidates.isEmpty() -> ResolvedTapRequest.Unknown(id)
            installedFiles.any { it.id == id && GmeLanguage.isCompatible(it.language, penLanguage) } -> null
            else -> when (val narrowed = narrowByPenLanguage(candidates, penLanguage, entryLanguages)) {
                null -> ResolvedTapRequest.Ambiguous(id, candidates)
                else -> if (installedFiles.any { narrowed.occupiesDestination(it.name) }) null
                    else ResolvedTapRequest.Ready(id, narrowed)
            }
        }
    }

/** The single candidate whose catalog language matches a known pen language, else `null`. */
internal fun narrowByPenLanguage(
    candidates: List<CatalogEntry>,
    penLanguage: String?,
    entryLanguages: Map<CatalogEntry, CatalogLanguage>,
): CatalogEntry? {
    if (candidates.size < 2 || GmeLanguage.canonicalCode(penLanguage) == null) return null
    return candidates.filter { candidate ->
        entryLanguages[candidate]?.let { GmeLanguage.catalogLanguageMatchesPen(it, penLanguage) } == true
    }.singleOrNull()
}

/** Every non-support candidate for a tapped ID, or only the pen-language match when that is unambiguous. */
internal fun tapCandidates(
    audioId: Int,
    catalog: List<CatalogEntry>,
    penLanguage: String?,
    entryLanguages: Map<CatalogEntry, CatalogLanguage>,
): List<CatalogEntry> {
    val all = catalog.filter { it.id == audioId && !supportFile(it.filename, it.id) }.distinct()
    return narrowByPenLanguage(all, penLanguage, entryLanguages)?.let(::listOf) ?: all
}

/** The single installed file of another language variant that a 1-to-1 language switch would replace. */
data class OtherLanguageOnPen(val file: SavedPenFile, val language: CatalogLanguage)

/**
 * Per-book audio language variants discovered across **all** cached catalogs (including languages
 * not shown in Browse). Only 1-to-1 books qualify: every cached language lists at most one file
 * for the audio ID, so multi-file companion sets (figures, Wissen & Quizzen, Spielwelt bases)
 * never qualify. Only the active catalog can supply a candidate for a tap request.
 */
object CatalogLanguageVariants {
    /**
     * Variants in [CatalogLanguage.entries] order when [audioId] is a non-support ID listed in two
     * or more cached languages, with exactly one entry per language and distinct filenames;
     * otherwise empty.
     *
     * [cachedByLanguage] must be each cached feed's own, **un-deduplicated** entry list: counting
     * after cross-feed deduplication would hide a companion. If DE lists `A.gme` and FR lists
     * `A.gme` + `B.gme` for one audio ID, deduplication leaves DE `A` / FR `B` and would look
     * 1-to-1, while FR really ships two files.
     */
    fun forAudioId(audioId: Int?, cachedByLanguage: Map<CatalogLanguage, List<CatalogEntry>>): List<Pair<CatalogLanguage, CatalogEntry>> {
        if (audioId == null || !isTapAudioId(audioId)) return emptyList()
        val byLanguage = cachedByLanguage
            .mapValues { (_, entries) -> entries.filter { it.id == audioId } }
            .filterValues { it.isNotEmpty() }
        if (byLanguage.size < 2 || byLanguage.values.any { it.size != 1 }) return emptyList()
        if (byLanguage.values.any { supportFile(it.single().filename, audioId) }) return emptyList()
        val variants = CatalogLanguage.entries.mapNotNull { language -> byLanguage[language]?.single()?.let { language to it } }
        if (variants.map { it.second.filename.lowercase(java.util.Locale.ROOT) }.distinct().size != variants.size) return emptyList()
        return variants
    }

    /** A different variant is installed, regardless of its header language or removability. */
    fun hasCollision(
        filename: String,
        audioId: Int?,
        cachedByLanguage: Map<CatalogLanguage, List<CatalogEntry>>,
        installedFiles: List<SavedPenFile>,
    ): Boolean {
        val variants = forAudioId(audioId, cachedByLanguage)
        val own = variants.singleOrNull { (_, variant) -> variant.matchesTitleFile(filename, audioId) } ?: return false
        return variants.any { variant ->
            variant != own && installedFiles.any { variant.second.matchesTitleFile(it.name, it.id) }
        }
    }

    /**
     * Another language of the same 1-to-1 book that is on the pen while [entry] is not, so a
     * plain install would put two files with one audio ID on the pen. Requires [entry] to be one
     * of [variants], its destination to be free, and exactly one readable pen file with the audio
     * ID that **positively matches another catalog variant** by filename (or its legacy spelling)
     * and audio ID. A file is never replaced on header language alone: an unlisted or renamed file
     * (`MyBook.gme` with ID 274), companions and duplicates are `null`.
     */
    fun otherLanguageOnPen(
        entry: CatalogEntry,
        variants: List<Pair<CatalogLanguage, CatalogEntry>>,
        installedFiles: List<SavedPenFile>,
    ): OtherLanguageOnPen? {
        val own = variants.firstOrNull { it.second == entry }?.first ?: return null
        if (installedFiles.any { entry.occupiesDestination(it.name) || entry.matchesTitleFile(it.name, it.id) }) return null
        val file = installedFiles.filter { it.id == entry.id }.singleOrNull() ?: return null
        if (file.problem != null || !BookActions.removable(file.name, file.id)) return null
        val language = variants.firstOrNull { (_, variant) -> variant.matchesTitleFile(file.name, file.id) }?.first ?: return null
        return if (language == own) null else OtherLanguageOnPen(file, language)
    }
}

internal const val AUTO_INSTALL_RESERVE = 4L * 1024 * 1024

/**
 * [matchingCandidates] contains every candidate for the request before choosing an entry. For a
 * tap, match by audio ID. For a queued title, check the selection for competing destination files.
 */
fun canAutoInstallEntry(
    entry: CatalogEntry,
    matchingCandidates: List<CatalogEntry>,
    installedFiles: List<SavedPenFile>,
    freeBytes: Long?,
    autoEnabled: Boolean,
    safetyMarginBytes: Long = AUTO_INSTALL_RESERVE,
    cachedCatalogsByLanguage: Map<CatalogLanguage, List<CatalogEntry>> = emptyMap(),
): Boolean {
    if (!autoEnabled || matchingCandidates.distinct().singleOrNull() != entry ||
        !BookActions.removable(entry.filename, entry.id) || entry.size <= 0 ||
        safetyMarginBytes < 0 || freeBytes == null || freeBytes < safetyMarginBytes ||
        freeBytes - safetyMarginBytes < entry.size) return false

    return installedFiles.none { entry.occupiesDestination(it.name) } &&
        !CatalogLanguageVariants.hasCollision(entry.filename, entry.id, cachedCatalogsByLanguage, installedFiles)
}

/** The guided connection flow: 1. Plug in, 2. Allow access, 3. Ready. */
enum class ConnectStep {
    PLUG_IN, ALLOW_ACCESS, READY;

    val number: Int get() = ordinal + 1
}

/**
 * A recognized pen with no pending read or error is ready. A mounted removable volume, a read in
 * progress, or a failed/canceled picker stays on the access step so the user can retry; otherwise
 * the wizard waits for the plug. A mounted volume is never assumed to be the pen.
 */
fun resolveConnectStep(volumeMounted: Boolean, reading: Boolean, needsRetry: Boolean, penReady: Boolean): ConnectStep = when {
    penReady && !reading && !needsRetry -> ConnectStep.READY
    volumeMounted || reading || needsRetry -> ConnectStep.ALLOW_ACCESS
    else -> ConnectStep.PLUG_IN
}

/**
 * Explicit saved choices win. Upgrading users with existing local state keep the historical
 * [AudioRetention.KEEP] default; brand-new installs start with [AudioRetention.TRANSFER_ONLY].
 */
fun resolveInitialAudioRetention(savedPreference: String?, hasExistingUserState: Boolean): AudioRetention =
    AudioRetention.entries.firstOrNull { it.name == savedPreference }
        ?: if (hasExistingUserState) AudioRetention.KEEP else AudioRetention.TRANSFER_ONLY

/** Why an opt-in automatic install picked a title. */
enum class AutoInstallSource { QUEUED, TAPPED }

data class AutoInstallPick(val entry: CatalogEntry, val source: AutoInstallSource)

/**
 * Titles that are safe to install without asking on a verified pen connection, in order: waiting
 * planned additions (when [PenProfile.autoInstallQueued]) and then child-tapped `Ready` requests
 * (when [PenProfile.autoInstallTapped]). Every pick passes [canAutoInstallEntry] against the files
 * and free space left after earlier picks, so a batch never overcommits the pen. A pen without a
 * recognized serial, a plan for another profile, or unknown free space yields nothing.
 * `system/download.log` is only ever read by the caller, never written.
 */
fun planAutoInstalls(
    profile: PenProfile,
    liveFiles: List<SavedPenFile>,
    freeBytes: Long?,
    plan: PenPlan?,
    targets: List<CatalogEntry>,
    tapRequests: List<ResolvedTapRequest>,
    catalog: List<CatalogEntry>,
    safetyMarginBytes: Long = AUTO_INSTALL_RESERVE,
    penLanguage: String? = null,
    entryLanguages: Map<CatalogEntry, CatalogLanguage> = emptyMap(),
    cachedCatalogsByLanguage: Map<CatalogLanguage, List<CatalogEntry>> = emptyMap(),
): List<AutoInstallPick> {
    if (!profile.identity.hasSerial || freeBytes == null) return emptyList()
    val picks = mutableListOf<AutoInstallPick>()
    val files = liveFiles.toMutableList()
    var free: Long = freeBytes
    fun consider(entry: CatalogEntry, candidates: List<CatalogEntry>, enabled: Boolean, source: AutoInstallSource) {
        if (picks.any { it.entry.occupiesDestination(entry.filename) }) return
        if (!canAutoInstallEntry(entry, candidates, files, free, enabled, safetyMarginBytes, cachedCatalogsByLanguage)) return
        picks += AutoInstallPick(entry, source)
        files += SavedPenFile(entry.filename, entry.size, entry.id, null, null)
        free -= entry.size
    }
    if (profile.autoInstallQueued && plan != null && plan.profileId == profile.id &&
        plan.identityKey == profile.identity.key && plan.fingerprint == profile.fingerprint) {
        for (entry in plan.additions) {
            val competing = targets.filter {
                entry.occupiesDestination(it.filename) || it.occupiesDestination(entry.filename)
            }
            consider(entry, competing, true, AutoInstallSource.QUEUED)
        }
    }
    if (profile.autoInstallTapped) {
        for (request in tapRequests.filterIsInstance<ResolvedTapRequest.Ready>()) {
            consider(request.entry, tapCandidates(request.audioId, catalog, penLanguage, entryLanguages), true, AutoInstallSource.TAPPED)
        }
    }
    return picks
}

/**
 * Automatic installs are evaluated once per connection session (a USB attach-to-detach cycle of
 * one pen identity and metadata fingerprint). A failed, canceled or partial batch is never
 * retried in the same session, so a persistent error cannot loop; a replug starts a new session.
 */
class AutoInstallSessionGuard {
    private var evaluated: String? = null

    /** Returns true once for the current connection, including when both opt-ins are off. */
    fun claim(connectionId: String): Boolean {
        if (evaluated == connectionId) return false
        evaluated = connectionId
        return true
    }
}
