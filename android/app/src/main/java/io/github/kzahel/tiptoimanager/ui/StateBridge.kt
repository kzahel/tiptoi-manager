package io.github.kzahel.tiptoimanager.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalConfiguration
import io.github.kzahel.tiptoimanager.AppLocales
import io.github.kzahel.tiptoimanager.ManagerApp
import io.github.kzahel.tiptoimanager.ObservableState
import io.github.kzahel.tiptoimanager.PenPlan
import io.github.kzahel.tiptoimanager.PenSessionState

/**
 * Observes a store snapshot (`PenSessionStore`, `LibraryStore`, `PhoneStorageStore`,
 * `TransferQueue`) as Compose [State], so only readers of the snapshot recompose.
 *
 * Publishers notify on their own thread; snapshot-state writes are thread-safe and the
 * recomposer applies them on the next frame. Each write re-reads the source under one lock,
 * so a value read during registration can never overwrite a newer published value.
 */
@Composable
fun <T> ObservableState<T>.collectAsComposeState(): State<T> {
    val source = this
    val state = remember(source) { mutableStateOf(source.value) }
    DisposableEffect(source) {
        val lock = Any()
        val sync = { synchronized(lock) { state.value = source.value } }
        val listener: (T) -> Unit = { sync() }
        source.addListener(listener)
        sync()
        onDispose { source.removeListener(listener) }
    }
    return state
}

/** Each screen re-resolves its cover sources after a local attach, replacement, or removal. */
@Composable
private fun ManagerApp.observedTitleLookup(): TitleLookup {
    val coverRevision = coverOverrides.revision.collectAsComposeState().value
    return remember(this, demoMode, coverRevision) { titleLookup() }
}

@Composable
fun ManagerApp.librarySnapshot(refreshing: Boolean = false): LibrarySnapshot {
    val session = penSession.state.collectAsComposeState().value
    val libraryState = library.state.collectAsComposeState().value
    val phoneState = phoneStorage.state.collectAsComposeState().value
    val transfers = transferQueue.collectAsComposeState().value
    val demo = session.demoMode
    val cachedFiles = remember(this, demo, phoneState, transfers.recent.firstOrNull()?.id) {
        if (demo) emptyList() else downloads.listFiles().orEmpty().filter { it.isFile }
    }
    val cachedDownloads = remember(cachedFiles) { cachedFiles.associate { it.name to it.length() } }
    val cachedDownloadIds = remember(cachedFiles) { cachedFiles.associate { it.name to phoneStorage.cachedProductId(it) } }
    return LibrarySnapshot(
        catalog = libraryState.catalog,
        profiles = session.knownProfiles,
        viewedProfileId = session.selectedProfileId,
        penConnected = session.viewedPen != null,
        family = session.familySelection,
        backups = if (demo) emptyList() else phoneState.backups,
        cachedDownloads = cachedDownloads,
        cachedDownloadIds = cachedDownloadIds,
        transfers = transfers,
        catalogLanguages = libraryState.activeLanguages,
        entryLanguages = libraryState.entryLanguages,
        cachedCatalog = if (demo) libraryState.catalog else libraryState.cachedCatalog,
        cachedEntryLanguages = if (demo) emptyMap() else libraryState.cachedEntryLanguages,
        cachedCatalogsByLanguage = if (demo) emptyMap() else libraryState.cachedCatalogsByLanguage,
        unavailableCatalogs = libraryState.unavailableCatalogs,
        audioRetention = phoneState.audioRetention,
        adaptForeignLanguageAudio = phoneState.adaptForeignLanguageAudio,
        refreshing = refreshing,
        demoMode = demo,
        uiLanguageTag = AppLocales.primary(LocalConfiguration.current.locales[0]?.toLanguageTag()),
    )
}

@Composable
fun ManagerApp.libraryScreenModel(refreshing: Boolean = false): LibraryScreenModel =
    buildLibraryScreenModel(librarySnapshot(refreshing), observedTitleLookup())

@Composable
fun ManagerApp.titleDetailModel(route: AppRoute.TitleDetail, selectedEdition: Int? = null): TitleDetailModel =
    buildTitleDetailModel(route, librarySnapshot(), observedTitleLookup(), selectedEdition)

/** One model for Pen Home and Pen Storage from the current session snapshot. */
@Composable
fun ManagerApp.penScreenModel(session: PenSessionState, dismissedTapIds: Set<Int>): PenScreenModel {
    val profile = session.viewedProfile
    val libraryState = library.state.collectAsComposeState().value
    // Only active entries can be offered for a tap. Cached siblings can settle an existing request.
    val cachedFeeds = if (session.demoMode) emptyMap() else libraryState.cachedCatalogsByLanguage
    val transfers = transferQueue.collectAsComposeState().value
    return buildPenScreenModel(
        profiles = session.knownProfiles,
        viewedProfileId = session.selectedProfileId,
        connectedIdentityKey = session.displayConnection?.identity?.key,
        plan = profile?.let { PenPlan.create(it, targets(it)) },
        tapRequests = if (session.viewedPen != null) {
            pendingTapRequests(libraryState.catalog, libraryState.entryLanguages, cachedFeeds)
        } else emptyList(),
        dismissedTapIds = dismissedTapIds,
        lookup = observedTitleLookup(),
        transfers = transfers,
        cachedCatalogsByLanguage = cachedFeeds,
    )
}
