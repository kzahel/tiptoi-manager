package io.github.kzahel.tiptoimanager

import android.content.SharedPreferences
import android.net.Uri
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

class PenSessionStore(val profiles: PenProfiles, private val preferences: SharedPreferences) {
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
    val catalogLanguages = ObservableState(
        CatalogLanguage.onlySelectable(CatalogLanguage.parseSet(preferences.getString(CATALOG_LANGUAGES, null))),
    )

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
    }
}
