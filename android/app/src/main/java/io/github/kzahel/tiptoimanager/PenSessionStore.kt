package io.github.kzahel.tiptoimanager

import android.content.SharedPreferences
import android.net.Uri
import java.util.Locale
import java.util.UUID

data class PenSessionState(
    val tree: Uri? = null,
    val pen: PenSnapshot? = null,
    val selectedProfileId: String? = null,
    val demoMode: Boolean = false,
    val knownProfiles: List<PenProfile> = emptyList(),
    val displayConnection: PenSnapshot? = null,
    val familySelection: List<CatalogEntry> = emptyList(),
    val connectionId: String = UUID.randomUUID().toString(),
) {
    val viewedProfile get() = knownProfiles.find { it.id == selectedProfileId }
    val viewedPen get() = displayConnection?.takeIf { it.identity.key == viewedProfile?.identity?.key }
    val writablePen get() = viewedPen?.takeIf {
        !demoMode && it.identity.hasSerial && it.fingerprint == viewedProfile?.fingerprint && it.connectionId == connectionId
    }
    val connectedName get() = displayConnection?.let { live -> knownProfiles.find { it.identity.key == live.identity.key }?.name }
    /** Audio IDs read from the connected pen's `system/download.log`; never written back. */
    val pendingTapAudioIds: List<Int> get() = displayConnection?.pendingTapAudioIds.orEmpty()
}

/**
 * [defaultLanguageTag] supplies the device language for the first-run catalog selection
 * ([CatalogLanguage.defaultForLocale]); injectable for deterministic tests.
 */
class PenSessionStore(
    val profiles: PenProfiles,
    private val preferences: SharedPreferences,
    defaultLanguageTag: () -> String? = { Locale.getDefault().language },
) {
    private var tree = preferences.getString("tree", null)?.let(Uri::parse)
    private var pen: PenSnapshot? = null
    private var realSelection = preferences.getString("selectedProfile", null)
    private var demoSelection: String? = null
    val state = ObservableState(PenSessionState(tree = tree, selectedProfileId = realSelection))
    private var connectionId = state.value.connectionId

    val knownProfiles get() = if (state.value.demoMode) DemoLibrary.pens else profiles.all
    fun targets(profile: PenProfile): List<CatalogEntry> =
        if (state.value.demoMode) DemoLibrary.entries else profiles.targets(profile)

    @Synchronized
    internal fun load() {
        profiles.load()
        tree = preferences.getString("tree", null)?.let(Uri::parse)
        realSelection = preferences.getString("selectedProfile", null)
        if (profiles.all.none { it.id == realSelection }) realSelection = profiles.all.firstOrNull()?.id
        publish()
    }

    @Synchronized
    internal fun setDemo(enabled: Boolean) {
        demoSelection = if (enabled) DemoLibrary.pens.first().id else null
        publish()
    }

    @Synchronized
    internal fun selectProfile(id: String) {
        require(knownProfiles.any { it.id == id })
        if (demoSelection != null) demoSelection = id else saveSelection(id)
        publish()
    }

    @Synchronized
    internal fun clearConnection(expectedConnectionId: String? = null) {
        if (expectedConnectionId != null && connectionId != expectedConnectionId) return
        connectionId = UUID.randomUUID().toString()
        pen = null
        publish()
    }

    @Synchronized
    internal fun record(snapshot: PenSnapshot, select: Boolean? = null, expectedConnectionId: String? = null) {
        if (expectedConnectionId != null && connectionId != expectedConnectionId) return
        val choose = select ?: (pen?.identity?.key != snapshot.identity.key)
        val changedIdentity = pen?.let { current ->
            current.identity.key != snapshot.identity.key || current.fingerprint != snapshot.fingerprint || current.tree != snapshot.tree
        } == true
        val profile = profiles.observe(snapshot.identity, snapshot.fingerprint, snapshot.tree.toString(), snapshot.files.map {
            SavedPenFile(it.name, it.size, it.id, it.problem, it.modifiedAt, it.language)
        }, snapshot.free, System.currentTimeMillis(), snapshot.totalBytes)
        if (changedIdentity) connectionId = UUID.randomUUID().toString()
        pen = snapshot.copy(connectionId = connectionId)
        tree = snapshot.tree
        preferences.edit().putString("tree", snapshot.tree.toString()).apply()
        if (choose || profiles.all.none { it.id == realSelection }) saveSelection(profile.id)
        publish()
    }

    @Synchronized
    internal fun editProfiles(edit: PenProfiles.() -> Unit) {
        profiles.edit()
        if (profiles.all.none { it.id == realSelection }) {
            saveSelection(profiles.all.firstOrNull { it.identity.key == pen?.identity?.key }?.id ?: profiles.all.firstOrNull()?.id)
        }
        publish()
    }

    /** App-wide display preferences, observable directly by Compose. */
    val themePreference = ObservableState(ThemePreference.parse(preferences.getString(THEME_PREFERENCE, null)))
    /**
     * The user's explicit choice ([CATALOG_LANGUAGES]) wins. Until one exists, the last language
     * adopted from a connected pen ([AUTO_CATALOG_LANGUAGES]) or else the device locale is used.
     */
    val catalogLanguages = ObservableState(
        (preferences.getString(CATALOG_LANGUAGES, null) ?: preferences.getString(AUTO_CATALOG_LANGUAGES, null))
            ?.let { CatalogLanguage.onlySelectable(CatalogLanguage.parseSet(it)) }
            ?: CatalogLanguage.onlySelectable(CatalogLanguage.defaultForLocale(defaultLanguageTag())),
    )

    /** True once the user has chosen catalog languages; automatic defaults never change them afterwards. */
    val hasManualCatalogLanguages: Boolean get() = preferences.contains(CATALOG_LANGUAGES)

    /**
     * While the user has never chosen catalog languages, a connected pen's known firmware
     * language with a live feed becomes the selection (persisted only as the automatic default,
     * so a later manual choice still wins). Returns true when the selection changed.
     */
    @Synchronized
    internal fun adoptPenLanguageIfDefault(penLanguage: String?): Boolean {
        if (hasManualCatalogLanguages) return false
        val language = CatalogLanguage.fromPenLanguage(penLanguage) ?: return false
        val adopted = setOf(language)
        if (catalogLanguages.value == adopted) return false
        preferences.edit().putString(AUTO_CATALOG_LANGUAGES, CatalogLanguage.serializeSet(adopted)).apply()
        catalogLanguages.publish(adopted)
        return true
    }

    @Synchronized
    internal fun setThemePreference(value: ThemePreference) {
        preferences.edit().putString(THEME_PREFERENCE, value.name).apply()
        themePreference.publish(value)
    }

    @Synchronized
    internal fun setCatalogLanguages(value: Set<CatalogLanguage>) {
        val selectable = CatalogLanguage.onlySelectable(value)
        val serialized = CatalogLanguage.serializeSet(selectable)
        preferences.edit().putString(CATALOG_LANGUAGES, serialized).apply()
        catalogLanguages.publish(selectable)
    }

    private fun saveSelection(id: String?) {
        realSelection = id
        preferences.edit().putString("selectedProfile", id).apply()
    }

    private fun publish() {
        val demo = demoSelection != null
        state.publish(PenSessionState(tree, pen, demoSelection ?: realSelection, demo,
            if (demo) DemoLibrary.pens else profiles.all, if (demo) DemoLibrary.connected else pen,
            if (demo) DemoLibrary.entries else profiles.family, connectionId))
    }

    companion object {
        const val THEME_PREFERENCE = "themePreference"
        const val CATALOG_LANGUAGES = "catalogLanguages"
        /** Automatic (pen-language) default; never treated as a manual choice. */
        const val AUTO_CATALOG_LANGUAGES = "autoCatalogLanguages"
    }
}
