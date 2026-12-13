package io.github.kzahel.tiptoimanager.ui

import android.net.Uri
import android.os.storage.StorageVolume
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.kzahel.tiptoimanager.AppStatus
import io.github.kzahel.tiptoimanager.BuildConfig
import io.github.kzahel.tiptoimanager.CatalogEntry
import io.github.kzahel.tiptoimanager.LocalGmeInspection
import io.github.kzahel.tiptoimanager.ManagerApp
import io.github.kzahel.tiptoimanager.PenPlan
import io.github.kzahel.tiptoimanager.PenSessionState
import io.github.kzahel.tiptoimanager.PenSnapshot
import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.RemovalBackup
import io.github.kzahel.tiptoimanager.SavedPenFile
import io.github.kzahel.tiptoimanager.UsbConnectionState
import io.github.kzahel.tiptoimanager.resolveConnectStep
import io.github.kzahel.tiptoimanager.t
import kotlinx.coroutines.flow.MutableSharedFlow

/** Platform hooks only the hosting activity can provide (pickers, locale, intents, assets). */
interface PenLibraryPlatform {
    /** `ACTION_OPEN_DOCUMENT_TREE` starting at [drive]'s root, or the manual picker for `null`. */
    fun openFolderPicker(drive: StorageVolume?)
    fun chooseLocalGme(profileId: String, connectionId: String)
    fun chooseCoverPhoto(filename: String)
    fun appLanguageTag(): String
    fun setAppLanguage(language: AppLanguage)
    fun openUrl(url: String)
    fun loadLicenses(): String
    fun driveLabel(drive: StorageVolume): String
    /** A transfer was admitted: the first one may ask for Android 13+ progress notifications. */
    fun onTransferQueued()
}

/** A local file awaiting confirmation, bound to the pen it was chosen for. */
data class PendingLocalGme(val inspection: LocalGmeInspection, val profileId: String, val pen: PenSnapshot)
data class PendingRestore(val backup: RemovalBackup, val profileId: String, val pen: PenSnapshot)

/**
 * Activity-scoped UI state that is not part of any store: USB observation for the connect wizard,
 * the picker flow, session-only dismissals, pending confirmations and snackbar messages. The
 * activity's connection polling only writes [usb]; Compose recomposes readers, nothing is rebuilt.
 */
class AppController(private val app: ManagerApp, val platform: PenLibraryPlatform) {
    var usb by mutableStateOf(UsbConnectionState(false, emptyList()))
        private set
    /** Set by composition; the activity polls USB once per second only while this is true. */
    @Volatile var wizardVisible = false
    var connectReading by mutableStateOf(false)
    var connectProblem by mutableStateOf<ConnectProblem?>(null)
    var connectDetail by mutableStateOf<String?>(null)
    var assumePlugged by mutableStateOf(false)
    var transferSheet by mutableStateOf<Any?>(null)
        private set
    var dismissedTapIds by mutableStateOf(emptySet<Int>())
    var localGme by mutableStateOf<PendingLocalGme?>(null)
    var restore by mutableStateOf<PendingRestore?>(null)
    var driveChoices by mutableStateOf<List<StorageVolume>>(emptyList())
    val messages = MutableSharedFlow<String>(extraBufferCapacity = 8)

    fun message(text: String) { messages.tryEmit(text) }

    fun updateUsb(state: UsbConnectionState) { if (state != usb) usb = state }

    fun openTransfers() { transferSheet = Any() }

    fun dismissTransfers(request: Any) {
        if (transferSheet === request) transferSheet = null
    }

    fun resetConnect() {
        connectReading = false
        connectProblem = null
        connectDetail = null
        assumePlugged = false
        updateUsb(UsbConnectionState(false, emptyList()))
    }

    /** One drive opens the picker at its root; several ask first (an SD card is not a pen). */
    fun openPicker() {
        if (app.demoMode) { message(t(R.string.ui_demo_readonly)); return }
        if (app.busy) { message(t(R.string.connect_busy)); return }
        val drives = usb.drives
        when (drives.size) {
            0 -> platform.openFolderPicker(null)
            1 -> platform.openFolderPicker(drives.single())
            else -> driveChoices = drives
        }
    }

    fun chooseManually() {
        if (app.demoMode) { message(t(R.string.ui_demo_readonly)); return }
        if (app.busy) { message(t(R.string.connect_busy)); return }
        platform.openFolderPicker(null)
    }

    fun onPickerCanceled() {
        connectReading = false
        connectProblem = ConnectProblem.CANCELED
        connectDetail = null
        app.recordPickerCanceled()
    }

    fun onPickerFailed(detail: String) {
        connectReading = false
        connectProblem = ConnectProblem.NOT_A_PEN
        connectDetail = detail
        app.recordPickerFailed()
    }

    /** A persisted read/write grant was taken; scanning it decides whether it is a pen. */
    fun onFolderGranted(uri: Uri) {
        if (app.selectTree(uri)) {
            connectReading = true
            connectProblem = null
            connectDetail = null
        } else {
            onPickerFailed(t(R.string.connect_busy))
        }
    }

    internal fun onStatus(status: AppStatus) {
        if (connectReading && !status.busy) {
            connectReading = false
            if (status.failure) { connectProblem = ConnectProblem.NOT_A_PEN; connectDetail = status.message }
        }
    }

    fun onLocalGmePicked(uri: Uri, profileId: String, connectionId: String) {
        val session = app.penSession.state.value
        val pen = session.writablePen
        if (session.selectedProfileId != profileId || pen?.connectionId != connectionId) {
            message(t(R.string.error_the_selected_pen_changed_review_the_destination_again))
            return
        }
        app.inspectLocalGme(uri) { localGme = PendingLocalGme(it, profileId, pen) }
    }

    fun onCoverPicked(filename: String, uri: Uri?) {
        if (uri == null) return
        app.setCoverOverride(filename, uri) { error ->
            message(if (error == null) AppCopy.COVER_SAVED else AppCopy.coverFailed(error.message))
        }
    }

    /** Queues one transfer and, if it was admitted, lets the activity ask for notifications once. */
    fun startTransfer(enqueue: () -> Unit) {
        val admitted = app.canQueueTransfer && !app.demoMode
        enqueue()
        if (admitted) platform.onTransferQueued()
    }

    fun putOnPen(entry: CatalogEntry, session: PenSessionState) {
        // The demo pen looks connected but is read-only: say so rather than "connect and scan".
        if (session.demoMode) { message(t(R.string.ui_demo_readonly)); return }
        val profile = session.viewedProfile
        val pen = session.writablePen
        if (profile == null || pen == null) {
            message(if (session.viewedPen?.identity?.hasSerial == false) t(R.string.ui_serial_unavailable_identity_unverified)
                else t(R.string.error_connect_1_s_and_scan_it_before_writing, profile?.name ?: t(R.string.ui_selected_pen)))
            return
        }
        startTransfer { app.putOnPen(entry, profile.id, pen) }
    }

    /** Selection and settings writes share the operation worker with transfers. */
    fun whenIdle(action: () -> Unit) {
        if (app.busy && !app.demoMode) message(AppCopy.WAIT_FOR_TRANSFER) else action()
    }
}

private val NavigatorSaver = Saver<AppNavigator, ArrayList<String>>(
    save = { NavigationCodec.encode(it.state.value) },
    restore = { AppNavigator(NavigationCodec.decode(it) ?: NavigationState()) },
)

private fun routeStateKey(tab: TopTab, index: Int, route: AppRoute): String = "${tab.name}:$index:$route"

/**
 * The whole app in Compose: three tabs over [PenScaffold], every route wired to [ManagerApp]
 * through its existing safety checks, styled bottom sheets for confirmations, and system Back
 * through [AppNavigator] (an open sheet closes first; then child routes; then Pen Home; then exit).
 */
@Composable
fun PenLibraryApp(app: ManagerApp, controller: AppController) {
    val navigator = rememberSaveable(saver = NavigatorSaver) { AppNavigator() }
    val nav by navigator.state.collectAsComposeState()
    val stateHolder = rememberSaveableStateHolder()
    val penHomeListState = rememberLazyListState()
    val penStorageListState = rememberLazyListState()
    val libraryGridState = rememberLazyGridState()
    val libraryListState = rememberLazyListState()
    var libraryBrowse by rememberSaveable(stateSaver = LibraryBrowseStateSaver) { mutableStateOf(LibraryBrowseState()) }
    val moreScrollState = rememberScrollState()
    val seenRouteKeys = remember { mutableSetOf<String>() }
    val activeRouteKeys = remember(nav) {
        nav.stacks.flatMap { (tab, stack) -> stack.mapIndexed { index, route -> routeStateKey(tab, index, route) } }.toSet()
    }
    val currentRouteKey = routeStateKey(nav.tab, nav.stack.lastIndex, nav.current)
    LaunchedEffect(activeRouteKeys) {
        seenRouteKeys.addAll(activeRouteKeys)
        val removed = seenRouteKeys.filter { it !in activeRouteKeys }
        removed.forEach { key ->
            stateHolder.removeState(key)
            seenRouteKeys.remove(key)
        }
    }
    val session = app.penSession.state.collectAsComposeState().value
    val status by app.appStatus.collectAsComposeState()
    val transfers by app.transferQueue.collectAsComposeState()
    val snackbar = remember { SnackbarHostState() }

    LaunchedEffect(controller) { controller.messages.collect { snackbar.showSnackbar(it) } }
    LaunchedEffect(status.busy, status.failure) { controller.onStatus(status) }
    // A failed save, scan or transfer is announced once; details stay in the transfer sheet.
    var shownFailure by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(status.failure, status.message, status.busy) {
        if (!status.failure) shownFailure = null
        else if (!status.busy && status.message != shownFailure && !controller.connectReading && nav.current != AppRoute.ConnectWizard) {
            shownFailure = status.message
            controller.message(status.message)
        }
    }
    SideEffect { controller.wizardVisible = nav.current == AppRoute.ConnectWizard }
    BackHandler(enabled = nav.canGoBack) { navigator.back() }

    val penModel = app.penScreenModel(session, controller.dismissedTapIds)
    val badge = penModel.tapPrompts.size + (penModel.waiting?.takeIf { penModel.connected }?.count ?: 0)
    fun openConnect() {
        if (session.demoMode) { controller.message(t(R.string.ui_demo_readonly)); return }
        controller.resetConnect()
        if (nav.tab != TopTab.PEN) navigator.selectTab(TopTab.PEN)
        navigator.push(AppRoute.ConnectWizard)
    }
    fun openTitle(route: AppRoute.TitleDetail) = navigator.push(route)

    PenScaffold(
        activeTab = nav.tab,
        pendingBadgeCount = badge,
        transferSnapshot = transfers,
        onSelectTab = navigator::selectTab,
        onOpenTransfers = controller::openTransfers,
        tabLabel = { tab ->
            when (tab) {
                TopTab.PEN -> AppCopy.TAB_PEN
                TopTab.LIBRARY -> AppCopy.TAB_LIBRARY
                TopTab.MORE -> AppCopy.TAB_MORE
            }
        },
        topBar = { if (session.demoMode) DemoBanner(onExit = { app.setDemo(false) }) },
    ) { padding ->
        // The navigation bar and transfer pill are opaque, so content stops above them: scrolled
        // and lazily laid out items are never hidden underneath, and taps cannot land on the bar.
        val inner = PaddingValues()
        Box(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding().testTag(AppTags.CONTENT)) {
            // Hoisted scroll/browse states + SaveableStateProvider keep each tab's and back-stack
            // entry's scroll position, search, and filter state alive when child routes are pushed.
            key(currentRouteKey) {
            stateHolder.SaveableStateProvider(currentRouteKey) {
            when (val route = nav.current) {
                AppRoute.ConnectWizard -> ConnectRoute(app, controller, session.pen != null && !session.demoMode, inner,
                    onBack = { navigator.back() }, onFinish = { navigator.push(AppRoute.PenHome) })
                AppRoute.PenHome -> PenHomeScreen(
                    model = penModel,
                    onConnect = ::openConnect,
                    onSelectPen = { id -> controller.whenIdle { app.selectProfile(id) } },
                    onRename = { id, name -> controller.whenIdle { app.renameProfile(id, name) } },
                    onOpenStorage = { navigator.push(AppRoute.PenStorage) },
                    onOpenTitle = ::openTitle,
                    onInstallTapped = { controller.putOnPen(it.entry, session) },
                    onDismissTap = { controller.dismissedTapIds = controller.dismissedTapIds + it },
                    onAutoInstallTappedChange = { value ->
                        session.viewedProfile?.let { profile -> controller.whenIdle { app.setAutoInstallTapped(profile.id, value) } }
                    },
                    onInstallWaiting = {
                        val profile = session.viewedProfile
                        val pen = session.writablePen
                        if (session.demoMode) {
                            controller.message(t(R.string.ui_demo_readonly))
                        } else if (profile != null && pen != null && penModel.waiting?.canInstallNow == true) {
                            controller.startTransfer { app.applySelection(PenPlan.create(profile, app.targets(profile)), pen) }
                        }
                    },
                    onReviewWaiting = { session.selectedProfileId?.let { navigator.push(AppRoute.SyncReview(it)) } },
                    onOpenLibrary = { navigator.selectTab(TopTab.LIBRARY) },
                    contentPadding = inner,
                    listState = penHomeListState,
                )
                AppRoute.PenStorage -> PenStorageScreen(
                    model = penModel,
                    onBack = { navigator.back() },
                    onOpenTitle = ::openTitle,
                    onRemove = { title ->
                        val profile = session.viewedProfile
                        val pen = session.writablePen
                        val file = pen?.files?.find { it.name.equals(title.filename, true) && it.id == title.audioId }
                        if (profile != null && pen != null && file != null) controller.startTransfer { app.remove(file, profile.id, pen) }
                    },
                    onConnect = ::openConnect,
                    contentPadding = inner,
                    canRemove = session.writablePen != null,
                    connectionId = session.writablePen?.connectionId,
                    listState = penStorageListState,
                )
                AppRoute.Library -> LibraryRoute(app, controller, session, status, libraryBrowse, { libraryBrowse = it },
                    libraryGridState, libraryListState, ::openTitle, inner)
                is AppRoute.TitleDetail -> TitleDetailRoute(app, controller, session, route, onBack = { navigator.back() },
                    onReplace = navigator::replace, inner)
                is AppRoute.SyncReview -> SyncReviewRoute(app, controller, route, ::openTitle, ::openConnect, onBack = { navigator.back() }, inner)
                AppRoute.More -> MoreRoute(app, controller, status, onHelp = { navigator.push(AppRoute.HelpAbout) }, inner, moreScrollState)
                AppRoute.HelpAbout -> HelpAboutScreen(
                    versionName = BuildConfig.VERSION_NAME,
                    onBack = { navigator.back() },
                    onConnect = ::openConnect,
                    onOpenLibrary = { navigator.selectTab(TopTab.LIBRARY) },
                    onOpenUrl = controller.platform::openUrl,
                    loadLicenses = controller.platform::loadLicenses,
                    contentPadding = inner,
                )
            }
            }
            }
            SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter))
        }
    }

    controller.transferSheet?.let { request ->
        key(request) {
            TransferQueueSheet(transfers, onCancelActive = app::cancelTransfer, onDismiss = { controller.dismissTransfers(request) })
        }
    }
    if (controller.driveChoices.isNotEmpty()) {
        PenModalSheet(
            onDismiss = { controller.driveChoices = emptyList() },
            title = stringResource(R.string.connect_choose_drive),
            modifier = Modifier.testTag(AppTags.DRIVE_SHEET),
        ) {
            Text(AppCopy.DRIVE_SHEET_BODY, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            controller.driveChoices.forEach { drive ->
                OutlinedButton(
                    onClick = { controller.driveChoices = emptyList(); controller.platform.openFolderPicker(drive) },
                    modifier = Modifier.fillMaxWidth().heightIn(min = MinTouchTarget),
                ) { Text(controller.platform.driveLabel(drive)) }
            }
        }
    }
    controller.localGme?.let { pending ->
        val profile = session.viewedProfile
        val pen = session.writablePen
        val bound = profile?.id == pending.profileId && pen?.connectionId == pending.pen.connectionId
        val inspection = pending.inspection
        val review = reviewLocalGme(
            inspection.displayName, inspection.audioId, inspection.sizeBytes, inspection.error,
            pen?.files.orEmpty().map { SavedPenFile(it.name, it.size, it.id, it.problem, it.modifiedAt, it.language) },
            pen?.free, penConnected = bound && !session.demoMode,
        )
        LocalGmeSheet(
            review, profile?.name?.takeIf { bound },
            onConfirm = {
                controller.localGme = null
                if (bound) controller.startTransfer { app.installLocal(inspection, pending.profileId, pending.pen) }
            },
            onDismiss = { controller.localGme = null },
        )
    }
    controller.restore?.let { pending ->
        val profile = session.viewedProfile
        if (profile?.id == pending.profileId && session.writablePen?.connectionId == pending.pen.connectionId) {
            val filename = pending.backup.filename
            val book = pending.backup.audioId?.let {
                "$filename · ${stringResource(R.string.ui_audio_id_1_s, it.toString())}"
            } ?: filename
            ActionConfirmSheet(
                title = stringResource(R.string.ui_restore_to_1_s, profile.name),
                body = stringResource(R.string.ui_1_s_2_s_from_this_phone_s_backup_existing_filenames_are_preserved,
                    book, sizeText(pending.backup.size)),
                confirmLabel = stringResource(R.string.ui_restore),
                onConfirm = {
                    controller.restore = null
                    controller.startTransfer { app.restore(pending.backup, pending.profileId, pending.pen) }
                },
                onDismiss = { controller.restore = null },
            )
        } else {
            LaunchedEffect(pending) { controller.restore = null }
        }
    }
}

@Composable
private fun DemoBanner(onExit: () -> Unit) {
    Surface(color = MaterialTheme.colorScheme.primaryContainer, contentColor = MaterialTheme.colorScheme.onPrimaryContainer) {
        Row(
            Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.statusBars).padding(start = 16.dp, end = 8.dp).testTag(AppTags.DEMO_BANNER),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(stringResource(R.string.ui_demo_banner), style = MaterialTheme.typography.labelLarge, modifier = Modifier.weight(1f))
            TextButton(onClick = onExit, modifier = Modifier.heightIn(min = MinTouchTarget).testTag(AppTags.EXIT_DEMO)) {
                Text(stringResource(R.string.ui_exit_demo))
            }
        }
    }
}

@Composable
private fun ConnectRoute(
    app: ManagerApp,
    controller: AppController,
    penReady: Boolean,
    contentPadding: PaddingValues,
    onBack: () -> Unit,
    onFinish: () -> Unit,
) {
    val session by app.penSession.state.collectAsComposeState()
    val usb = controller.usb
    val step = resolveConnectStep(
        volumeMounted = controller.assumePlugged || usb.attached || usb.drives.isNotEmpty(),
        reading = controller.connectReading,
        needsRetry = controller.connectProblem != null,
        penReady = penReady,
    )
    val connected = session.pen?.let { live -> session.knownProfiles.find { it.identity.key == live.identity.key } }
    ConnectWizardScreen(
        step = step,
        onContinue = { controller.assumePlugged = true },
        onOpenPicker = controller::openPicker,
        onChooseManually = controller::chooseManually,
        onFinish = {
            connected?.let { app.selectProfile(it.id) }
            onFinish()
        },
        onBack = onBack,
        problem = controller.connectProblem,
        problemDetail = controller.connectDetail,
        reading = controller.connectReading,
        penName = connected?.name,
        readySummary = connected?.let { PenCopy.readySummary(it.files.size, it.free?.let { free -> sizeText(free) }) },
        contentPadding = contentPadding,
    )
}

@Composable
private fun LibraryRoute(
    app: ManagerApp,
    controller: AppController,
    session: PenSessionState,
    status: AppStatus,
    browse: LibraryBrowseState,
    onBrowseChange: (LibraryBrowseState) -> Unit,
    gridState: LazyGridState,
    listState: LazyListState,
    onOpenTitle: (AppRoute.TitleDetail) -> Unit,
    contentPadding: PaddingValues,
) {
    LibraryScreen(
        model = app.libraryScreenModel(status.refreshingCatalog),
        browse = browse,
        onBrowseChange = onBrowseChange,
        onOpenTitle = onOpenTitle,
        onQuickAction = quick@{ item, action ->
            val entry = item.entry ?: return@quick
            when (action) {
                QuickAction.INSTALL -> controller.putOnPen(entry, session)
                QuickAction.QUEUE -> app.selectedProfileId?.let { id -> controller.whenIdle { app.setPenSelection(entry, id, true) } }
            }
        },
        onRefreshCatalog = app::refreshCatalog,
        onCatalogLanguagesChange = app::setCatalogLanguages,
        contentPadding = contentPadding,
        gridState = gridState,
        listState = listState,
    )
}

@Composable
private fun TitleDetailRoute(
    app: ManagerApp,
    controller: AppController,
    session: PenSessionState,
    route: AppRoute.TitleDetail,
    onBack: () -> Unit,
    onReplace: (AppRoute.TitleDetail) -> Unit,
    contentPadding: PaddingValues,
) {
    var edition by rememberSaveable(route) { mutableStateOf<Int?>(null) }
    val model = app.titleDetailModel(route, edition)
    val profile = session.viewedProfile
    val pen = session.writablePen
    // Up to five editions' publisher pages (ISBN, pages); LibraryStore keeps the 7-day freshness
    // and attempt-once rules, so reopening never loops on a failing page.
    fun requestDetails() {
        if (model.demoMode || model.problem != null) return
        app.books(model.coverFilename, model.audioId).take(5).forEach(app::requestPublisherDetails)
    }
    LaunchedEffect(route, model.demoMode) { requestDetails() }
    TitleDetailScreen(
        model = model,
        actions = TitleDetailActions(
            onBack = onBack,
            onPutOnPen = { model.entry?.let { controller.putOnPen(it, session) } },
            onQueueForPen = { model.entry?.let { entry -> model.viewedProfileId?.let { id -> controller.whenIdle { app.setPenSelection(entry, id, true) } } } },
            onRemoveFromQueue = { model.entry?.let { entry -> model.viewedProfileId?.let { id -> controller.whenIdle { app.setPenSelection(entry, id, false) } } } },
            onCancelTransfer = app::cancelTransfer,
            onRemoveFromPen = remove@{
                if (session.demoMode) { controller.message(t(R.string.ui_demo_readonly)); return@remove }
                if (profile == null || pen == null) return@remove
                val installed = model.installedFile ?: return@remove
                val file = pen.files.find { it.name.equals(installed.name, true) && it.id == installed.id } ?: return@remove
                controller.startTransfer { app.remove(file, profile.id, pen) }
            },
            onRestoreBackup = restore@{
                if (profile == null || pen == null) return@restore
                val backup = model.phoneCopies.backup ?: return@restore
                controller.restore = PendingRestore(backup, profile.id, pen)
            },
            onSelectEdition = { edition = it },
            onSetPenSelection = { id, selected -> model.entry?.let { entry -> controller.whenIdle { app.setPenSelection(entry, id, selected) } } },
            onSetAllPens = { selected -> model.entry?.let { entry -> controller.whenIdle { app.setAllPensSelection(entry, selected) } } },
            onOpenFileDetails = ::requestDetails,
            onOpenPublisherPage = if (model.demoMode) null else controller.platform::openUrl,
            onSavePhoneCopy = { model.entry?.let { entry -> controller.startTransfer { app.download(entry) } } },
            onDeleteDownload = { entry: CatalogEntry -> controller.whenIdle { app.deletePhoneDownload(app.cache(entry)) } },
            onDeleteBackups = { backup: RemovalBackup, entry: CatalogEntry? -> controller.whenIdle { app.deleteTitleBackups(backup, entry) } },
            onChooseCoverPhoto = controller.platform::chooseCoverPhoto,
            onRemoveCoverPhoto = { filename ->
                app.removeCoverOverride(filename) { error ->
                    controller.message(if (error == null) AppCopy.COVER_REMOVED else AppCopy.coverFailed(error.message))
                }
            },
            onSelectLanguage = onReplace,
            onSwitchLanguage = switch@{
                if (session.demoMode) { controller.message(t(R.string.ui_demo_readonly)); return@switch }
                if (profile == null || pen == null) return@switch
                val entry = model.entry ?: return@switch
                val old = model.languageSwitch?.from?.file ?: return@switch
                // Bound to the live scan the user confirmed against; the transfer rechecks everything.
                val file = pen.files.find { it.name.equals(old.name, true) && it.id == old.id && it.size == old.size } ?: return@switch
                controller.startTransfer { app.switchBookLanguage(file, entry, profile.id, pen) }
            },
        ),
        contentPadding = contentPadding,
        connectionId = pen?.connectionId,
        // The read-only demo keeps its actions tappable; each tap explains that nothing is written.
        canWriteToPen = pen != null || session.demoMode,
    )
}

@Composable
private fun SyncReviewRoute(
    app: ManagerApp,
    controller: AppController,
    route: AppRoute.SyncReview,
    onOpenTitle: (AppRoute.TitleDetail) -> Unit,
    onConnect: () -> Unit,
    onBack: () -> Unit,
    contentPadding: PaddingValues,
) {
    val session = app.penSession.state.collectAsComposeState().value
    val status by app.appStatus.collectAsComposeState()
    val library by app.library.state.collectAsComposeState()
    val phone by app.phoneStorage.state.collectAsComposeState()
    val profile = session.knownProfiles.find { it.id == route.profileId }
    if (profile == null) {
        // The profile was forgotten; leave rather than review a stale pen.
        LaunchedEffect(route) { onBack() }
        return
    }
    val live = session.displayConnection?.let { LivePen(it.identity.key, it.fingerprint, it.free) }
    val model = remember(profile, session, library.catalog, phone, status, app.canQueueTransfer) {
        buildSyncReviewModel(
            profile = profile,
            targets = app.targets(profile),
            selectedProfileId = session.selectedProfileId,
            live = live,
            catalog = library.catalog,
            cached = app::cached,
            title = app::title,
            canQueueTransfer = app.canQueueTransfer,
            demoMode = session.demoMode,
        )
    }
    SyncReviewScreen(
        model = model,
        onBack = onBack,
        onSync = { reviewed ->
            val pen = session.writablePen
            if (reviewed.canSync && pen != null) controller.startTransfer { app.applySelection(reviewed.plan, pen) }
        },
        onOpenTitle = onOpenTitle,
        onConnect = onConnect,
        contentPadding = contentPadding,
    )
}

@Composable
private fun MoreRoute(
    app: ManagerApp,
    controller: AppController,
    status: AppStatus,
    onHelp: () -> Unit,
    contentPadding: PaddingValues,
    scrollState: ScrollState,
) {
    val session = app.penSession.state.collectAsComposeState().value
    val phone by app.phoneStorage.state.collectAsComposeState()
    val languages by app.catalogLanguages.collectAsComposeState()
    val theme by app.themePreference.collectAsComposeState()
    val library by app.library.state.collectAsComposeState()
    val profile = session.viewedProfile
    val model = buildMoreScreenModel(
        viewed = profile,
        penConnected = session.viewedPen != null,
        liveFiles = session.viewedPen?.files.orEmpty().map { SavedPenFile(it.name, it.size, it.id, it.problem, it.modifiedAt, it.language) },
        catalogLanguages = languages,
        appLanguageTag = controller.platform.appLanguageTag(),
        theme = theme,
        retention = phone.audioRetention,
        usage = phone.audioUsage,
        backups = phone.backups,
        backupTitle = { backup ->
            app.book(backup.filename, backup.audioId)?.title
                ?: library.catalog.find { it.matchesTitleFile(backup.filename, backup.audioId) }?.title
                ?: backup.filename.removeSuffix(".gme").replace('_', ' ')
        },
        demoMode = session.demoMode,
        busy = status.busy,
        canQueueTransfer = app.canQueueTransfer,
        versionName = BuildConfig.VERSION_NAME,
        adaptForeignLanguageAudio = phone.adaptForeignLanguageAudio,
    )
    MoreScreen(
        model = model,
        actions = MoreActions(
            onAutoInstallQueued = { value -> profile?.let { controller.whenIdle { app.setAutoInstallQueued(it.id, value) } } },
            onAutoInstallTapped = { value -> profile?.let { controller.whenIdle { app.setAutoInstallTapped(it.id, value) } } },
            onCatalogLanguages = app::setCatalogLanguages,
            onAdaptForeignLanguage = app::setAdaptForeignLanguageAudio,
            onAppLanguage = { language -> controller.whenIdle { controller.platform.setAppLanguage(language) } },
            onTheme = app::setThemePreference,
            onRetention = { value -> controller.whenIdle { app.updateAudioRetention(value) } },
            onRestoreBackup = { backup ->
                val pen = session.writablePen
                if (profile != null && pen != null) controller.restore = PendingRestore(backup, profile.id, pen)
            },
            onDeleteBackup = { backup -> controller.whenIdle { app.deleteTitleBackups(backup, null) } },
            onClearDownloads = { controller.whenIdle { app.clearPhoneAudio(false) } },
            onClearAll = { controller.whenIdle { app.clearPhoneAudio(true) } },
            onInstallCustomGme = {
                val connectionId = session.writablePen?.connectionId
                if (profile != null && connectionId != null) controller.platform.chooseLocalGme(profile.id, connectionId)
            },
            onForgetPen = { id -> controller.whenIdle { app.forgetProfile(id) } },
            onDemo = { enabled -> controller.whenIdle { app.setDemo(enabled) } },
            onHelp = onHelp,
        ),
        contentPadding = contentPadding,
        scrollState = scrollState,
    )
}
