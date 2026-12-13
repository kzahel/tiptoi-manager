package io.github.kzahel.tiptoimanager

import android.app.Application
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import java.io.File
import java.util.concurrent.Executors

/**
 * Observable app-level activity for the Compose shell. [busy] tracks pen and local storage work,
 * including transfers. [refreshingCatalog] tracks an explicit catalog refresh independently.
 * [task] is the internal work label while local work runs.
 * [revision] changes with every notification so a repeated failure message is shown again.
 */
data class AppStatus(
    val busy: Boolean = false,
    val task: String? = null,
    val message: String = "",
    val failure: Boolean = false,
    val revision: Long = 0,
    val refreshingCatalog: Boolean = false,
)

/** A user-chosen local `.gme` file after header and checksum inspection, before any pen write. */
data class LocalGmeInspection(
    val uri: Uri, val displayName: String?, val audioId: Int?, val sizeBytes: Long?, val error: String?, val sha256: String? = null,
)

data class TransferInfo(
    val action: String, val bookKey: String?, val filename: String, val title: String,
    val stage: String = t(R.string.msg_preparing), val percent: Int? = null, val running: Boolean = true,
    val failed: Boolean = false, val target: String? = null, val canceled: Boolean = false,
)

class ManagerApp : Application() {
    companion object {
        /** Persisted More → Play books in any language preference (default on, D22). */
        const val ADAPT_FOREIGN_LANGUAGE_AUDIO = "adaptForeignLanguageAudio"
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val catalogExecutor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val detailsWorker = Executors.newFixedThreadPool(2)
    private val coverWorker = Executors.newSingleThreadExecutor()
    private val statsExecutor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "usage-stats").apply { isDaemon = true }
    }
    private val preferences by lazy { getSharedPreferences("manager", MODE_PRIVATE) }
    val usageStats by lazy { LocalUsageStats(File(filesDir, "usage-stats.json")) }
    private val sessionTracker = ForegroundSessionTracker()
    @Volatile private var lastRecordedConnectionId: String? = null
    val penSession by lazy { PenSessionStore(PenProfiles(File(filesDir, "pens.json")), preferences) }
    val library by lazy {
        LibraryStore(filesDir, BookMetadataStore(File(filesDir, "book-metadata")))
    }
    val phoneStorage by lazy {
        val saved = runCatching { preferences.getString("audioRetention", null) }.getOrNull()
        val hasExistingState = AudioRetention.entries.none { it.name == saved } && hasExistingUserState()
        val retention = resolveInitialAudioRetention(saved, hasExistingState)
        // Persist the first resolution so later local state cannot flip a new install's default.
        if (saved != retention.name) preferences.edit().putString("audioRetention", retention.name).apply()
        PhoneStorageStore(
            filesDir, retention,
            adaptForeignLanguageAudio = preferences.getBoolean(ADAPT_FOREIGN_LANGUAGE_AUDIO, true),
            saveAdaptForeignLanguageAudio = { preferences.edit().putBoolean(ADAPT_FOREIGN_LANGUAGE_AUDIO, it).apply() },
        ) { preferences.edit().putString("audioRetention", it.name).apply() }
    }

    /** An updated install can still have the old implicit default without any saved local content. */
    private fun hasExistingUserState(): Boolean =
        listOf("pens.json", "catalog.csv").any { File(filesDir, it).exists() } ||
            listOf("downloads", "pen-backups", "book-metadata").any { File(filesDir, it).list()?.isNotEmpty() == true } ||
            preferences.contains("tree") || preferences.contains("selectedProfile") ||
            runCatching { packageManager.getPackageInfo(packageName, 0) }.getOrNull()?.let {
                it.firstInstallTime > 0 && it.lastUpdateTime > it.firstInstallTime
            } == true
    val storage by lazy { PenStorage(contentResolver) }
    private val bookTransfers by lazy {
        BookTransfers(contentResolver, storage, penSession, library, phoneStorage) {
            recordUsage { recordSyncBookInstalled() }
        }
    }

    val profiles get() = penSession.profiles
    val selectedProfileId get() = penSession.state.value.selectedProfileId
    val demoMode get() = penSession.state.value.demoMode
    val knownProfiles get() = penSession.knownProfiles
    val familySelection get() = penSession.state.value.familySelection
    fun targets(profile: PenProfile) = penSession.targets(profile)
    val displayConnection get() = penSession.state.value.displayConnection
    val viewedProfile get() = penSession.state.value.viewedProfile
    val viewedPen get() = penSession.state.value.viewedPen
    val visibleFiles get() = viewedProfile?.files.orEmpty()
    val connectedName get() = penSession.state.value.connectedName
    val tree get() = penSession.state.value.tree
    val pen get() = penSession.state.value.pen
    val themePreference get() = penSession.themePreference
    val catalogLanguages get() = penSession.catalogLanguages
    fun setThemePreference(value: ThemePreference) = penSession.setThemePreference(value)
    fun setCatalogLanguages(value: Set<CatalogLanguage>) {
        val previous = catalogLanguages.value
        penSession.setCatalogLanguages(value)
        val selected = catalogLanguages.value
        library.setActiveLanguages(selected)
        val added = selected - previous
        if (added.isNotEmpty()) scheduleCatalogCheck(added)
    }

    /**
     * Until the user picks catalog languages, a connected pen's known firmware language becomes the
     * Library selection ([PenSessionStore.adoptPenLanguageIfDefault]); a manual choice always wins.
     * The newly active feed gets a silent background check when it is missing or stale.
     */
    private fun adoptPenCatalogLanguage(session: PenSessionState) {
        if (session.demoMode) return
        val language = session.pen?.identity?.language ?: return
        val previous = catalogLanguages.value
        if (!penSession.adoptPenLanguageIfDefault(language)) return
        val selected = catalogLanguages.value
        library.setActiveLanguages(selected)
        main.post { scheduleCatalogCheck(selected - previous) }
    }

    /**
     * Missing-title taps for the connected pen, matched without guessing against the active catalog
     * languages only (never disabled cached locales), narrowed by the pen's own language.
     */
    val pendingTapRequests: List<ResolvedTapRequest>
        get() = library.state.value.let {
            pendingTapRequests(it.catalog, it.entryLanguages, it.cachedCatalogsByLanguage)
        }

    internal fun pendingTapRequests(
        entries: List<CatalogEntry>,
        entryLanguages: Map<CatalogEntry, CatalogLanguage>,
        cachedCatalogsByLanguage: Map<CatalogLanguage, List<CatalogEntry>>,
    ): List<ResolvedTapRequest> {
        val connection = displayConnection ?: return emptyList()
        return resolveTapRequests(connection.pendingTapAudioIds, entries,
            connection.files.map { SavedPenFile(it.name, it.size, it.id, it.problem, it.modifiedAt, it.language) },
            connection.identity.language, entryLanguages, cachedCatalogsByLanguage)
    }

    val downloads get() = phoneStorage.downloads
    val backups get() = phoneStorage.backups
    val phoneAudio get() = phoneStorage.phoneAudio
    val audioRetention get() = phoneStorage.state.value.audioRetention
    val audioUsage get() = phoneStorage.state.value.audioUsage
    val adaptForeignLanguageAudio get() = phoneStorage.state.value.adaptForeignLanguageAudio
    fun cache(entry: CatalogEntry) = phoneStorage.cache(entry)
    fun cached(entry: CatalogEntry) = phoneStorage.cached(entry, demoMode)
    fun backup(filename: String, entry: CatalogEntry? = null) = phoneStorage.backup(filename, entry, viewedProfile, demoMode)

    val catalog get() = library.catalog
    val metadata get() = library.metadata
    val covers get() = library.covers
    val coverOverrides get() = library.coverOverrides
    val pendingPublisherPages get() = library.state.value.pendingPublisherPages
    fun catalogEntry(filename: String, id: Int?) = library.catalogEntry(filename, id)
    fun books(filename: String, id: Int?) = library.books(filename, id)
    fun book(filename: String, id: Int?) = library.book(filename, id)
    fun coverBook(filename: String, id: Int?) = library.coverBook(filename, id)
    fun title(entry: CatalogEntry) = library.title(entry)

    @Volatile private var working = false
    private var startupFinished = false
    private var foregroundCatalogCheckPending = false
    private var refreshingCatalog = false
    val canQueueTransfer get() = !working
    val busy get() = working || queueView.isBusy || transferQueue.value.isBusy
    @Volatile var status = t(R.string.msg_connect_a_pen_to_get_started)
        private set
    var failure = false
        private set
    @Volatile private var currentTask: String? = null
    private var statusRevision = 0L
    val appStatus = ObservableState(AppStatus(message = status))

    /** Main thread: publishes [appStatus] and re-checks opt-in automatic installs. */
    private fun notifyChanged() {
        appStatus.publish(AppStatus(busy, currentTask, status, failure, ++statusRevision, refreshingCatalog))
        maybeAutoInstall()
    }

    internal var transferNotificationsPrompted = false
    private var nextServiceRequest = 0L
    private var foregroundRequest: Long? = null
    private val queue = TransferQueue(executor, onFinished = ::onTransferFinished)
    val transferQueue get() = queue.state
    @Volatile private var queueView = TransferQueueSnapshot()
    private fun displayedTransfer(snapshot: TransferQueueSnapshot) =
        snapshot.active ?: snapshot.queued.firstOrNull() ?: snapshot.recent.firstOrNull()
    val transfer: TransferInfo?
        get() = displayedTransfer(queueView)?.let { item ->
            val canceled = item.state == TransferState.CANCELED
            TransferInfo(item.action, item.bookKey, item.filename, item.title,
                when (item.state) {
                    TransferState.CANCELED -> item.error ?: t(R.string.ui_transfer_canceled)
                    TransferState.FAILED -> item.error ?: t(R.string.msg_operation_failed_reconnect_and_try_again)
                    else -> item.stage
                }, item.percent, item.state == TransferState.RUNNING || item.state == TransferState.QUEUED,
                item.state == TransferState.FAILED, item.target, canceled)
        }

    override fun onCreate() {
        super.onCreate()
        UiText.initialize(this)
        recordUsage { load() }
        transferQueue.addListener { snapshot -> main.post { showQueue(snapshot) } }
        penSession.state.addListener { session ->
            val live = session.pen
            if (live != null && live.connectionId != lastRecordedConnectionId) {
                lastRecordedConnectionId = live.connectionId
                val knownCount = profiles.all.size
                recordUsage { recordPenConnected(knownCount) }
            }
            adoptPenCatalogLanguage(session)
            main.post { maybeAutoInstall() }
        }
        val usbChanged = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                @Suppress("DEPRECATION")
                val device = intent.getParcelableExtra<UsbDevice>(UsbManager.EXTRA_DEVICE)
                if (device != null && !UsbConnection.isMassStorage(device)) return
                connectionEpoch++
                if (intent.action == UsbManager.ACTION_USB_DEVICE_DETACHED) {
                    penSession.clearConnection()
                    status = t(R.string.msg_usb_disconnected_saved_inventories_are_still_available)
                    notifyChanged()
                } else {
                    probeConnection()
                }
            }
        }
        val filter = IntentFilter(UsbManager.ACTION_USB_DEVICE_DETACHED).apply { addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED) }
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(usbChanged, filter, Context.RECEIVER_NOT_EXPORTED)
        else registerReceiver(usbChanged, filter)
        work("Loading local library", onComplete = {
            startupFinished = true
            scheduleCatalogCheck()
        }) {
            val localAudio = phoneStorage
            penSession.load()
            val knownCount = profiles.all.size
            if (knownCount > 0) recordUsage { recordKnownPenCount(knownCount) }
            localAudio.load()
            library.load(penSession.catalogLanguages.value)
            status = if (catalog.isEmpty()) t(R.string.msg_refresh_the_catalog_to_browse_books) else t(R.string.msg_catalog_loaded_from_this_phone)
            val sessionId = penSession.state.value.connectionId
            discover()?.let {
                penSession.record(it, true, sessionId)
                connectedName?.let { name -> status = t(R.string.ui_connected_sentence, name) }
            }
        }
    }

    private fun showQueue(snapshot: TransferQueueSnapshot) {
        val previous = queueView
        val before = displayedTransfer(previous)
        val after = displayedTransfer(snapshot)
        queueView = snapshot
        if (snapshot.active != null && snapshot.active.id != previous.active?.id) requestTransferService()
        val info = transfer
        if (info != null) {
            status = info.stage
            failure = info.failed
        }
        if (before?.id != after?.id || before?.state != after?.state || before?.filename != after?.filename ||
            previous.queued.size != snapshot.queued.size || previous.isBusy != snapshot.isBusy) notifyChanged()
    }

    internal fun requestTransferService() {
        if (foregroundRequest != null || !transferQueue.value.isBusy) return
        val request = ++nextServiceRequest
        foregroundRequest = request
        if (!TransferService.start(this, request)) transferServiceStopped(request)
    }

    internal fun transferServiceStopped(request: Long) {
        if (foregroundRequest == request) foregroundRequest = null
    }

    fun cancelActiveTransfer() {
        val item = displayedTransfer(queueView) ?: return
        if (item.state == TransferState.RUNNING || item.state == TransferState.QUEUED) queue.cancel(item.id)
    }

    internal fun cancelAllTransfers() = queue.cancelAll()

    private fun recordUsage(action: LocalUsageStats.() -> Unit) {
        statsExecutor.execute { runCatching { usageStats.action() } }
    }

    private fun onTransferFinished(item: TransferItem) {
        val kind = transferKindFor(item.action, item.automatic) ?: return
        val outcome = when (item.state) {
            TransferState.COMPLETED -> UsageOutcome.SUCCESS
            TransferState.FAILED -> UsageOutcome.FAILURE
            TransferState.CANCELED -> UsageOutcome.CANCELED
            else -> return
        }
        recordUsage { recordTransfer(kind, outcome) }
    }

    internal fun onActivityForegrounded() {
        if (sessionTracker.onForeground()) {
            recordUsage { recordLaunch(BuildConfig.VERSION_CODE) }
        }
        scheduleCatalogCheck()
    }

    internal fun onActivityBackgrounded() {
        sessionTracker.onBackground()
    }

    internal fun recordPickerCanceled() = recordUsage { recordPickerCanceled() }

    internal fun recordPickerFailed() = recordUsage { recordPickerFailed() }

    fun setDemo(enabled: Boolean) {
        if (busy || enabled == demoMode) return
        if (enabled) recordUsage { recordDemoEntered() }
        connectionEpoch++
        penSession.setDemo(enabled)
        library.setDemo(enabled)
        failure = false
        notifyChanged()
    }

    fun selectTree(value: Uri): Boolean {
        if (busy || demoMode) return false
        val sessionId = penSession.state.value.connectionId
        work("Reading pen", onFailure = { recordUsage { recordPenScanFailed() } }) {
            penSession.record(storage.scan(value), true, sessionId)
        }
        return true
    }

    fun refreshPen() = work("Reading pen", onFailure = { recordUsage { recordPenScanFailed() } }) {
        val sessionId = penSession.state.value.connectionId
        val snapshot = discover() ?: run {
            penSession.clearConnection(sessionId)
            error(t(R.string.error_no_pen_found_in_the_granted_usb_folders_connect_a_pen_or_choose_its))
        }
        penSession.record(snapshot, true, sessionId)
        status = p(R.plurals.msg_1_s_scanned_2_d_files, snapshot.files.size, connectedName, snapshot.files.size)
    }

    private fun candidates(): List<Uri> = (listOfNotNull(tree) + profiles.all.map { Uri.parse(it.tree) } +
        contentResolver.persistedUriPermissions.filter { it.isReadPermission && it.isWritePermission }.map { it.uri }).distinct()

    private fun discover(): PenSnapshot? = candidates().firstNotNullOfOrNull { runCatching { storage.scan(it) }.getOrNull() }

    fun selectProfile(id: String, notify: Boolean = true) {
        if (busy && notify) return
        penSession.selectProfile(id)
        if (notify) notifyChanged()
    }

    fun renameProfile(id: String, name: String) = work("Naming pen") { penSession.editProfiles { rename(id, name) } }
    fun forgetProfile(id: String) = work("Forgetting pen") {
        val profile = profiles.all.find { it.id == id } ?: error(t(R.string.error_pen_profile_not_found))
        check(pen?.identity?.key != profile.identity.key) { t(R.string.error_disconnect_this_pen_before_forgetting_its_profile) }
        penSession.editProfiles { forget(id) }
    }

    fun setAutoInstallQueued(id: String, enabled: Boolean) = work("Saving pen selection") {
        penSession.editProfiles { setAutoInstallQueued(id, enabled) }
    }

    fun setAutoInstallTapped(id: String, enabled: Boolean) = work("Saving pen selection") {
        penSession.editProfiles { setAutoInstallTapped(id, enabled) }
    }

    fun setPenSelection(entry: CatalogEntry, profileId: String, selected: Boolean) = work("Saving book selection") {
        penSession.editProfiles { setPenSelection(entry, profileId, selected) }
    }

    fun setAllPensSelection(entry: CatalogEntry, selected: Boolean) = work("Saving book selection") {
        penSession.editProfiles { setAllPensSelection(entry, selected) }
    }

    fun setFamilyEnabled(id: String, enabled: Boolean) = work("Saving pen selection") {
        penSession.editProfiles { useFamily(id, enabled) }
    }

    fun selectContent(entry: CatalogEntry, profileId: String?, enabled: Boolean) = work("Saving book selection") {
        penSession.editProfiles { select(entry, profileId, enabled) }
    }

    fun setContentTargets(entry: CatalogEntry, profileIds: Set<String>, includeFamily: Boolean) = work("Saving book selection") {
        penSession.editProfiles { setTargets(entry, profileIds, includeFamily) }
    }

    fun plan(): PenPlan? = viewedProfile?.let { PenPlan.create(it, targets(it)) }

    private fun destination(expectedProfileId: String?, approved: PenSnapshot?): PenSnapshot {
        val session = penSession.state.value
        check(!session.demoMode) { t(R.string.ui_demo_readonly) }
        check(expectedProfileId != null && session.selectedProfileId == expectedProfileId) {
            t(R.string.error_the_selected_pen_changed_review_the_destination_again)
        }
        val current = session.viewedPen
        check(approved != null && current != null) { t(R.string.error_connect_1_s_and_scan_it_before_writing, session.viewedProfile?.name ?: t(R.string.ui_selected_pen)) }
        check(current.identity.hasSerial) { t(R.string.ui_serial_unavailable_identity_unverified) }
        check(session.viewedProfile?.fingerprint == current.fingerprint && current.connectionId == approved.connectionId &&
            current.identity.key == approved.identity.key && current.fingerprint == approved.fingerprint && current.tree == approved.tree) {
            t(R.string.error_the_connected_pen_changed_scan_again)
        }
        return current
    }

    private var watching = false
    private var probing = false
    @Volatile private var connectionEpoch = 0L
    private val watch = object : Runnable {
        override fun run() { if (watching) { probeConnection(); main.postDelayed(this, 3000) } }
    }
    fun startConnectionWatch() { if (!watching) { watching = true; main.post(watch) } }
    fun stopConnectionWatch() { watching = false; main.removeCallbacks(watch) }
    private fun probeConnection() {
        if (demoMode || busy || probing) return
        probing = true
        val epoch = connectionEpoch
        val sessionId = penSession.state.value.connectionId
        executor.execute {
            try {
                if (!demoMode && !busy) {
                    val match = candidates().firstNotNullOfOrNull { uri -> runCatching { uri to storage.identify(uri).first }.getOrNull() }
                    if (!demoMode && !busy && epoch == connectionEpoch) {
                        if (match == null && pen != null) { penSession.clearConnection(sessionId); main.post { notifyChanged() } }
                        else if (match != null && (pen?.tree != match.first || pen?.fingerprint != match.second)) {
                            val snapshot = storage.scan(match.first)
                            if (!demoMode && !busy && epoch == connectionEpoch) {
                                penSession.record(snapshot, true, sessionId)
                                main.post { notifyChanged() }
                            }
                        }
                    }
                }
            } catch (_: Exception) { /* Keep saved inventories; the explicit Scan action reports errors. */ }
            finally { main.post { probing = false } }
        }
    }

    private fun scheduleCatalogCheck(languages: Set<CatalogLanguage>? = null) {
        if (!startupFinished || demoMode || !library.hasCachedCatalog ||
            !library.hasStaleCatalog(languages ?: library.activeLanguages)) return
        if (languages == null) {
            if (foregroundCatalogCheckPending) return
            foregroundCatalogCheckPending = true
        }
        catalogExecutor.execute {
            val result = runCatching { library.refreshIfStale(languages) }.getOrNull()
            main.post {
                if (languages == null) foregroundCatalogCheckPending = false
                if (result?.refreshed?.isNotEmpty() == true) covers.clearFailures()
            }
        }
    }

    fun refreshCatalog() {
        if (!startupFinished || refreshingCatalog || readOnly()) return
        refreshingCatalog = true
        if (!busy) {
            status = t(R.string.task_downloading_catalog)
            failure = false
        }
        notifyChanged()
        catalogExecutor.execute {
            val result = runCatching { library.refresh(force = true) }
            val refreshed = result.getOrNull()?.refreshed.orEmpty()
            val unavailable = result.getOrNull()?.unavailable.orEmpty()
            val failed = result.isFailure || (refreshed.isEmpty() && unavailable.isNotEmpty())
            if (!demoMode) recordUsage { recordCatalogRefresh(!failed) }
            main.post {
                refreshingCatalog = false
                if (refreshed.isNotEmpty()) covers.clearFailures()
                if (!busy && !demoMode) {
                    failure = failed
                    status = when {
                        result.isFailure -> result.exceptionOrNull()?.message
                            ?: t(R.string.msg_operation_failed_reconnect_and_try_again)
                        failed -> catalogUnavailableText(unavailable)
                        else -> {
                            val count = catalog.size
                            val message = p(R.plurals.msg_catalog_refreshed_1_d_content_files_including_companion_files, count, count)
                            if (unavailable.isEmpty()) message else
                                t(R.string.ui_two_sentences, message, catalogUnavailableText(unavailable))
                        }
                    }
                }
                notifyChanged()
            }
        }
    }

    fun requestPublisherDetails(book: BookInfo) {
        if (!library.beginPublisherDetails(book)) return
        detailsWorker.execute {
            try { runCatching { metadata.fetchPage(book) } }
            finally { library.endPublisherDetails(book) }
        }
    }

    /**
     * Stores a photo-picker image as this filename's local cover. Runs off the main thread and
     * reports on the main thread. The photo stays app-private: never uploaded or written to a pen.
     */
    fun setCoverOverride(filename: String, uri: Uri, onDone: (Throwable?) -> Unit = {}) {
        if (readOnly()) return
        coverWorker.execute {
            val error = runCatching {
                val input = contentResolver.openInputStream(uri) ?: error(t(R.string.ui_couldn_t_complete_the_action))
                input.use { coverOverrides.setOverride(filename, it) }
            }.exceptionOrNull()
            if (error == null) recordUsage { recordCoverOverride() }
            main.post { onDone(error) }
        }
    }

    fun removeCoverOverride(filename: String, onDone: (Throwable?) -> Unit = {}) {
        if (readOnly()) return
        coverWorker.execute {
            val error = runCatching { coverOverrides.removeOverride(filename) }.exceptionOrNull()
            main.post { onDone(error) }
        }
    }

    /** Cancels one running or waiting transfer by ID (inline Cancel on Title Details). */
    fun cancelTransfer(id: Long) = queue.cancel(id)

    fun download(entry: CatalogEntry) = enqueue("Download", entry) { with(bookTransfers) { download(entry) } }

    /**
     * One-tap **Put on pen** for the viewed, connected pen, honoring the retention mode: a saved
     * phone copy installs directly; otherwise Transfer only downloads a temporary copy, and Keep
     * downloads saves a verified phone copy first and then installs it, in one queued transfer.
     */
    fun putOnPen(entry: CatalogEntry, expectedProfileId: String? = selectedProfileId, approved: PenSnapshot? = viewedPen) =
        putOnPen(entry, expectedProfileId, approved, null)

    private fun putOnPen(entry: CatalogEntry, profileId: String?, approved: PenSnapshot?, requiredReserve: Long?,
                         automatic: Boolean = false) =
        enqueuePenTransfer("Install", profileId, approved, entry, automatic = automatic) { pen ->
            with(bookTransfers) {
                when {
                    cached(entry) -> install(entry, pen, requiredReserve)
                    audioRetention == AudioRetention.TRANSFER_ONLY -> downloadAndInstall(entry, pen, requiredReserve)
                    else -> downloadKeepAndInstall(entry, pen, requiredReserve)
                }
            }
        }

    private val autoInstallGuard = AutoInstallSessionGuard()

    /**
     * Opt-in automatic loading, evaluated once per connection session after a verified pen with a
     * recognized serial becomes ready and the app is idle. Only [planAutoInstalls] picks (which
     * pass [canAutoInstallEntry]) are queued, each through the usual destination checks.
     */
    private fun maybeAutoInstall() {
        if (Looper.myLooper() != Looper.getMainLooper()) { main.post { maybeAutoInstall() }; return }
        val session = penSession.state.value
        if (session.demoMode || busy || !canQueueTransfer) return
        val profile = session.viewedProfile ?: return
        val live = session.viewedPen ?: return
        if (!live.identity.hasSerial || profile.fingerprint != live.fingerprint) return
        val key = live.connectionId ?: return
        if (!autoInstallGuard.claim(key) || (!profile.autoInstallQueued && !profile.autoInstallTapped)) return
        val targets = targets(profile)
        val liveFiles = live.files.map { SavedPenFile(it.name, it.size, it.id, it.problem, it.modifiedAt, it.language) }
        val libraryState = library.state.value
        val entries = libraryState.catalog
        val entryLanguages = libraryState.entryLanguages
        val cachedFeeds = libraryState.cachedCatalogsByLanguage
        val penLanguage = live.identity.language
        val requests = resolveTapRequests(live.pendingTapAudioIds, entries, liveFiles, penLanguage, entryLanguages, cachedFeeds)
        val picks = planAutoInstalls(profile, liveFiles, live.free, PenPlan.create(profile, targets), targets, requests, entries,
            penLanguage = penLanguage, entryLanguages = entryLanguages, cachedCatalogsByLanguage = cachedFeeds)
        picks.forEach { putOnPen(it.entry, profile.id, live, AUTO_INSTALL_RESERVE, automatic = true) }
    }

    /**
     * Reads a user-chosen local file off the main thread: display name, size, and the GME header
     * and trailing checksum. Nothing is written to the pen; [installLocal] re-validates everything.
     */
    fun inspectLocalGme(uri: Uri, onDone: (LocalGmeInspection) -> Unit) {
        detailsWorker.execute {
            val result = runCatching {
                var name: String? = null
                var declared: Long? = null
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
                    if (it.moveToFirst()) {
                        name = if (it.isNull(0)) null else it.getString(0)
                        declared = if (it.isNull(1)) null else it.getLong(1)
                    }
                }
                val header = contentResolver.openInputStream(uri)?.buffered()?.use { input ->
                    Gme.inspect(input) { bytes -> require(bytes <= 2_000_000_000L) { t(R.string.error_local_gme_too_large) } }
                } ?: error(t(R.string.error_file_cannot_be_opened))
                LocalGmeInspection(uri, name, header.id, header.size.takeIf { it > 0 } ?: declared, null, header.sha256)
            }.getOrElse { LocalGmeInspection(uri, null, null, null, it.message ?: t(R.string.error_choose_a_gme_file)) }
            main.post { onDone(result) }
        }
    }

    fun applySelection(plan: PenPlan, approved: PenSnapshot? = viewedPen) =
        enqueuePenTransfer("Sync", plan.profileId, approved, filename = "@selection", title = t(R.string.msg_selected_books)) { pen ->
            with(bookTransfers) { applySelection(plan, pen) }
        }

    fun install(entry: CatalogEntry, expectedProfileId: String? = selectedProfileId, approved: PenSnapshot? = viewedPen) =
        enqueuePenTransfer("Install", expectedProfileId, approved, entry) { pen ->
            with(bookTransfers) { install(entry, pen) }
        }

    fun installLocal(inspection: LocalGmeInspection, expectedProfileId: String, approved: PenSnapshot? = viewedPen) =
        enqueuePenTransfer("Install local", expectedProfileId, approved, filename = "@local", title = t(R.string.ui_install_gme)) { pen ->
            with(bookTransfers) { installLocal(inspection, pen) }
        }

    fun downloadAndInstall(entry: CatalogEntry, expectedProfileId: String? = selectedProfileId, approved: PenSnapshot? = viewedPen) =
        enqueuePenTransfer("Install", expectedProfileId, approved, entry) { pen ->
            with(bookTransfers) { downloadAndInstall(entry, pen) }
        }

    fun remove(file: PenFile, expectedProfileId: String? = selectedProfileId, approved: PenSnapshot? = viewedPen) =
        enqueuePenTransfer("Remove", expectedProfileId, approved, filename = file.name,
            title = book(file.name, file.id)?.title ?: file.name, audioId = file.id) { pen ->
            with(bookTransfers) { remove(file, pen) }
        }

    /**
     * Title Details **Switch to <language>** after its destructive confirmation: [newEntry] replaces
     * [oldFile], the same 1-to-1 book in another language, with backup-before-removal and full
     * read-back ([BookTransfers.switchBookLanguage]).
     */
    fun switchBookLanguage(oldFile: PenFile, newEntry: CatalogEntry, expectedProfileId: String? = selectedProfileId,
                           approved: PenSnapshot? = viewedPen) =
        enqueuePenTransfer("Switch language", expectedProfileId, approved, newEntry) { pen ->
            with(bookTransfers) { switchBookLanguage(oldFile, newEntry, pen) }
        }

    fun restore(backup: RemovalBackup, expectedProfileId: String? = selectedProfileId, approved: PenSnapshot? = viewedPen) =
        enqueuePenTransfer("Restore", expectedProfileId, approved, filename = backup.filename,
            title = book(backup.filename, backup.audioId)?.title ?: backup.filename, audioId = backup.audioId) { pen ->
            with(bookTransfers) { restore(backup, pen) }
        }

    private fun enqueuePenTransfer(label: String, profileId: String?, approved: PenSnapshot?,
                                   entry: CatalogEntry? = null, filename: String = requireNotNull(entry).filename,
                                   title: String = entry?.let(::title) ?: filename, audioId: Int? = entry?.id,
                                   automatic: Boolean = false,
                                   action: TransferTask.(PenSnapshot) -> String) =
        enqueue(label, entry, filename, title, knownProfiles.find { it.id == profileId }?.name, audioId, automatic) {
            val selected = destination(profileId, approved)
            checkingDestination { destination(profileId, approved) }.action(selected)
        }

    fun updateAudioRetention(value: AudioRetention) {
        if (busy || readOnly()) return
        phoneStorage.setRetention(value)
        notifyChanged()
    }

    /** Applies to installs queued afterwards; the phone's downloaded files are never modified. */
    fun setAdaptForeignLanguageAudio(enabled: Boolean) {
        if (readOnly()) return
        phoneStorage.setAdaptForeignLanguageAudio(enabled)
        notifyChanged()
    }

    fun deletePhoneDownload(file: File) = work("Deleting phone download") {
        phoneAudio.deleteDownload(file)
        status = t(R.string.msg_phone_download_deleted)
    }

    fun deletePhoneBackups(filename: String) = work("Deleting phone backups") {
        phoneAudio.deleteBackups(filename)
        status = t(R.string.msg_phone_backups_deleted)
    }

    fun deleteTitleBackups(confirmed: RemovalBackup, entry: CatalogEntry?) = work("Deleting phone backups") {
        phoneAudio.deleteTitleBackups(confirmed, entry)
        status = t(R.string.msg_phone_backups_deleted)
    }

    fun clearPhoneAudio(includeBackups: Boolean) = work("Clearing phone audio") {
        if (includeBackups) phoneAudio.clearAll() else { phoneAudio.clearDownloads(); phoneAudio.clearTemporary() }
        status = if (includeBackups) t(R.string.msg_all_phone_audio_deleted) else t(R.string.msg_phone_downloads_deleted_pen_backups_kept)
    }

    private fun readOnly(): Boolean {
        if (!demoMode) return false
        status = t(R.string.ui_demo_readonly)
        failure = true
        notifyChanged()
        return true
    }

    internal fun enqueue(label: String, entry: CatalogEntry? = null, filename: String = requireNotNull(entry).filename,
                        title: String = entry?.let(::title) ?: filename, target: String? = null, audioId: Int? = entry?.id,
                        automatic: Boolean = false, action: TransferTask.() -> String) {
        if (working || readOnly()) return
        queue.enqueue(label, filename, title, t(R.string.msg_preparing), entry?.cacheKey, target, audioId, automatic) {
            val result = runCatching { action() }
            // Bookkeeping can fail after a verified write has committed.
            runCatching { phoneStorage.updateUsage() }
            result.getOrThrow()
        }
        requestTransferService()
    }

    private fun work(label: String, onComplete: () -> Unit = {}, onFailure: () -> Unit = {}, action: () -> Unit) {
        if (busy || readOnly()) return
        working = true
        currentTask = label
        status = taskText(label)
        failure = false
        notifyChanged()
        executor.execute {
            val error = runCatching(action).exceptionOrNull()
            if (error != null) runCatching(onFailure)
            val usageError = runCatching { phoneStorage.updateUsage() }.exceptionOrNull()
            main.post {
                (error ?: usageError)?.let {
                    status = it.message ?: t(R.string.msg_operation_failed_reconnect_and_try_again)
                    failure = true
                }
                working = false
                currentTask = null
                onComplete()
                notifyChanged()
            }
        }
    }
}
