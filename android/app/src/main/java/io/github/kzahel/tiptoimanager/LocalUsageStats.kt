package io.github.kzahel.tiptoimanager

import org.json.JSONObject
import java.io.File
import java.time.Instant
import java.time.ZoneId

/** Transfer categories tracked locally on-device for future prompt timing. */
enum class UsageTransferKind {
    INSTALL,
    AUTO_INSTALL,
    LOCAL_GME_INSTALL,
    SYNC,
    DOWNLOAD,
    REMOVE,
    RESTORE,
}

enum class UsageOutcome {
    SUCCESS,
    FAILURE,
    CANCELED,
}

/** Maps a terminal [TransferItem] to its local usage category. */
internal fun transferKindFor(action: String, automatic: Boolean = false): UsageTransferKind? = when (action) {
    "Install" -> if (automatic) UsageTransferKind.AUTO_INSTALL else UsageTransferKind.INSTALL
    "Install local" -> UsageTransferKind.LOCAL_GME_INSTALL
    "Sync" -> UsageTransferKind.SYNC
    "Download" -> UsageTransferKind.DOWNLOAD
    "Remove" -> UsageTransferKind.REMOVE
    "Restore" -> UsageTransferKind.RESTORE
    else -> null
}

/**
 * Aggregate, privacy-preserving usage counters stored strictly on this device in app-private
 * storage. Never contains pen serials, filenames, book titles, or user identifiers, and is never
 * uploaded over the network.
 */
data class UsageStatsSnapshot(
    val schema: Int = SCHEMA,
    val firstSeenAt: Long? = null,
    val firstVersionCode: Int? = null,
    val lastVersionCode: Int? = null,
    val launchCount: Int = 0,
    val lastLaunchAt: Long? = null,
    val distinctActiveDays: Int = 0,
    val lastActiveDay: String? = null,
    val demoSessionCount: Int = 0,
    val penConnectionCount: Int = 0,
    val firstPenConnectedAt: Long? = null,
    val lastPenConnectedAt: Long? = null,
    val maxKnownPensSeen: Int = 0,
    val connectPickerCancelCount: Int = 0,
    val connectPickerFailureCount: Int = 0,
    val penScanFailureCount: Int = 0,
    val installSuccessCount: Int = 0,
    val installFailureCount: Int = 0,
    val installCancelCount: Int = 0,
    val autoInstallSuccessCount: Int = 0,
    val autoInstallFailureCount: Int = 0,
    val localGmeInstallSuccessCount: Int = 0,
    val localGmeInstallFailureCount: Int = 0,
    val firstInstallSuccessAt: Long? = null,
    val lastInstallSuccessAt: Long? = null,
    val distinctInstallDays: Int = 0,
    val lastInstallDay: String? = null,
    val syncSuccessCount: Int = 0,
    val syncFailureCount: Int = 0,
    val syncCancelCount: Int = 0,
    val downloadSuccessCount: Int = 0,
    val downloadFailureCount: Int = 0,
    val downloadCancelCount: Int = 0,
    val removeSuccessCount: Int = 0,
    val removeFailureCount: Int = 0,
    val removeCancelCount: Int = 0,
    val restoreSuccessCount: Int = 0,
    val restoreFailureCount: Int = 0,
    val restoreCancelCount: Int = 0,
    val catalogRefreshSuccessCount: Int = 0,
    val catalogRefreshFailureCount: Int = 0,
    val coverOverrideCount: Int = 0,
    val totalFailureCount: Int = 0,
    val lastFailureAt: Long? = null,
    val lastPenSuccessAt: Long? = null,
    val consecutivePenSuccesses: Int = 0,
    val consecutivePenFailures: Int = 0,
) {
    companion object {
        const val SCHEMA = 1
    }
}

/**
 * Counts real foreground app sessions without double-counting configuration changes, language
 * recreations, or brief trips to the system USB/file picker.
 */
class ForegroundSessionTracker(
    private val gapMs: Long = DEFAULT_GAP_MS,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private var activeCount = 0
    private var hasStarted = false
    private var backgroundedAt: Long? = null

    @Synchronized
    fun onForeground(): Boolean {
        val wasBackground = activeCount == 0
        activeCount++
        if (!wasBackground) return false
        val now = clock()
        val newSession = !hasStarted || backgroundedAt?.let { now - it >= gapMs } == true
        hasStarted = true
        backgroundedAt = null
        return newSession
    }

    @Synchronized
    fun onBackground() {
        if (activeCount <= 0) return
        activeCount--
        if (activeCount == 0) backgroundedAt = clock()
    }

    companion object {
        const val DEFAULT_GAP_MS = 5 * 60_000L
    }
}

/**
 * Durable on-device usage counters backed by an atomic JSON file. All I/O failures are swallowed so
 * bookkeeping can never interfere with pen discovery, transfers, or app startup.
 */
class LocalUsageStats(
    private val file: File,
    private val clock: () -> Long = System::currentTimeMillis,
    private val zoneId: ZoneId = ZoneId.systemDefault(),
) {
    val state = ObservableState(UsageStatsSnapshot())
    val snapshot: UsageStatsSnapshot get() = state.value
    private var loaded = false

    @Synchronized
    fun load() {
        val parsed = if (file.exists()) {
            runCatching { decode(JSONObject(file.readText())) }.getOrDefault(UsageStatsSnapshot())
        } else {
            UsageStatsSnapshot()
        }
        loaded = true
        state.publish(parsed)
    }

    @Synchronized
    fun recordLaunch(versionCode: Int? = null) = update { current, now, day ->
        current.touchActive(now, day).copy(
            firstVersionCode = current.firstVersionCode ?: versionCode?.takeIf { it > 0 },
            lastVersionCode = versionCode?.takeIf { it > 0 } ?: current.lastVersionCode,
            launchCount = current.launchCount + 1,
            lastLaunchAt = now,
        )
    }

    @Synchronized
    fun recordDemoEntered() = update { current, now, day ->
        current.touchActive(now, day).copy(demoSessionCount = current.demoSessionCount + 1)
    }

    @Synchronized
    fun recordKnownPenCount(knownPenCount: Int) {
        if (knownPenCount <= 0) return
        if (!loaded) load()
        if (knownPenCount <= state.value.maxKnownPensSeen) return
        update { current, _, _ ->
            current.copy(maxKnownPensSeen = maxOf(current.maxKnownPensSeen, knownPenCount))
        }
    }

    @Synchronized
    fun recordPenConnected(knownPenCount: Int) = update { current, now, day ->
        current.touchActive(now, day).copy(
            penConnectionCount = current.penConnectionCount + 1,
            firstPenConnectedAt = current.firstPenConnectedAt ?: now,
            lastPenConnectedAt = now,
            maxKnownPensSeen = maxOf(current.maxKnownPensSeen, knownPenCount.coerceAtLeast(0)),
        )
    }

    @Synchronized
    fun recordPickerCanceled() = update { current, now, day ->
        current.touchActive(now, day).copy(connectPickerCancelCount = current.connectPickerCancelCount + 1)
    }

    @Synchronized
    fun recordPickerFailed() = update { current, now, day ->
        current.touchActive(now, day).recordFailure(now).copy(
            connectPickerFailureCount = current.connectPickerFailureCount + 1,
        )
    }

    @Synchronized
    fun recordPenScanFailed() = update { current, now, day ->
        current.touchActive(now, day).recordFailure(now).copy(
            penScanFailureCount = current.penScanFailureCount + 1,
        )
    }

    /** Records one book verified and finalized onto a real pen as part of a batch Sync. */
    @Synchronized
    fun recordSyncBookInstalled() = update { current, now, day ->
        current.touchActive(now, day).recordInstallSuccess(now, day)
    }

    @Synchronized
    fun recordTransfer(kind: UsageTransferKind, outcome: UsageOutcome) = update { current, now, day ->
        val active = current.touchActive(now, day)
        when (kind) {
            UsageTransferKind.INSTALL -> when (outcome) {
                UsageOutcome.SUCCESS -> active.recordInstallSuccess(now, day)
                UsageOutcome.FAILURE -> active.recordPenFailure(now).copy(installFailureCount = active.installFailureCount + 1)
                UsageOutcome.CANCELED -> active.copy(installCancelCount = active.installCancelCount + 1)
            }
            UsageTransferKind.AUTO_INSTALL -> when (outcome) {
                UsageOutcome.SUCCESS -> active.recordInstallSuccess(now, day)
                    .copy(autoInstallSuccessCount = active.autoInstallSuccessCount + 1)
                UsageOutcome.FAILURE -> active.recordPenFailure(now).copy(
                    installFailureCount = active.installFailureCount + 1,
                    autoInstallFailureCount = active.autoInstallFailureCount + 1,
                )
                UsageOutcome.CANCELED -> active.copy(installCancelCount = active.installCancelCount + 1)
            }
            UsageTransferKind.LOCAL_GME_INSTALL -> when (outcome) {
                UsageOutcome.SUCCESS -> active.recordInstallSuccess(now, day)
                    .copy(localGmeInstallSuccessCount = active.localGmeInstallSuccessCount + 1)
                UsageOutcome.FAILURE -> active.recordPenFailure(now).copy(
                    installFailureCount = active.installFailureCount + 1,
                    localGmeInstallFailureCount = active.localGmeInstallFailureCount + 1,
                )
                UsageOutcome.CANCELED -> active.copy(installCancelCount = active.installCancelCount + 1)
            }
            UsageTransferKind.SYNC -> when (outcome) {
                // Individual books inside a sync already advance installSuccessCount & consecutivePenSuccesses.
                UsageOutcome.SUCCESS -> active.copy(
                    syncSuccessCount = active.syncSuccessCount + 1,
                    lastPenSuccessAt = now,
                    consecutivePenFailures = 0,
                )
                UsageOutcome.FAILURE -> active.recordPenFailure(now).copy(syncFailureCount = active.syncFailureCount + 1)
                UsageOutcome.CANCELED -> active.copy(syncCancelCount = active.syncCancelCount + 1)
            }
            UsageTransferKind.DOWNLOAD -> when (outcome) {
                UsageOutcome.SUCCESS -> active.copy(downloadSuccessCount = active.downloadSuccessCount + 1)
                UsageOutcome.FAILURE -> active.recordFailure(now).copy(downloadFailureCount = active.downloadFailureCount + 1)
                UsageOutcome.CANCELED -> active.copy(downloadCancelCount = active.downloadCancelCount + 1)
            }
            UsageTransferKind.REMOVE -> when (outcome) {
                UsageOutcome.SUCCESS -> active.recordPenSuccess(now).copy(removeSuccessCount = active.removeSuccessCount + 1)
                UsageOutcome.FAILURE -> active.recordPenFailure(now).copy(removeFailureCount = active.removeFailureCount + 1)
                UsageOutcome.CANCELED -> active.copy(removeCancelCount = active.removeCancelCount + 1)
            }
            UsageTransferKind.RESTORE -> when (outcome) {
                UsageOutcome.SUCCESS -> active.recordPenSuccess(now).copy(restoreSuccessCount = active.restoreSuccessCount + 1)
                UsageOutcome.FAILURE -> active.recordPenFailure(now).copy(restoreFailureCount = active.restoreFailureCount + 1)
                UsageOutcome.CANCELED -> active.copy(restoreCancelCount = active.restoreCancelCount + 1)
            }
        }
    }

    @Synchronized
    fun recordCatalogRefresh(success: Boolean) = update { current, now, day ->
        val active = current.touchActive(now, day)
        if (success) active.copy(catalogRefreshSuccessCount = active.catalogRefreshSuccessCount + 1)
        else active.recordFailure(now).copy(catalogRefreshFailureCount = active.catalogRefreshFailureCount + 1)
    }

    @Synchronized
    fun recordCoverOverride() = update { current, now, day ->
        current.touchActive(now, day).copy(coverOverrideCount = current.coverOverrideCount + 1)
    }

    private fun update(transform: (UsageStatsSnapshot, Long, String) -> UsageStatsSnapshot) {
        if (!loaded) load()
        val now = clock()
        val day = Instant.ofEpochMilli(now).atZone(zoneId).toLocalDate().toString()
        val next = transform(state.value, now, day)
        state.publish(next)
        runCatching { atomicWrite(file, encode(next).toString().toByteArray()) }
    }

    private fun UsageStatsSnapshot.touchActive(now: Long, day: String): UsageStatsSnapshot {
        val newDay = lastActiveDay == null || day > lastActiveDay
        return copy(
            firstSeenAt = firstSeenAt ?: now,
            distinctActiveDays = if (newDay) distinctActiveDays + 1 else distinctActiveDays,
            lastActiveDay = if (newDay) day else lastActiveDay,
        )
    }

    private fun UsageStatsSnapshot.recordInstallSuccess(now: Long, day: String): UsageStatsSnapshot {
        val newInstallDay = lastInstallDay == null || day > lastInstallDay
        return recordPenSuccess(now).copy(
            installSuccessCount = installSuccessCount + 1,
            firstInstallSuccessAt = firstInstallSuccessAt ?: now,
            lastInstallSuccessAt = now,
            distinctInstallDays = if (newInstallDay) distinctInstallDays + 1 else distinctInstallDays,
            lastInstallDay = if (newInstallDay) day else lastInstallDay,
        )
    }

    private fun UsageStatsSnapshot.recordPenSuccess(now: Long): UsageStatsSnapshot = copy(
        lastPenSuccessAt = now,
        consecutivePenSuccesses = consecutivePenSuccesses + 1,
        consecutivePenFailures = 0,
    )

    private fun UsageStatsSnapshot.recordFailure(now: Long): UsageStatsSnapshot = copy(
        totalFailureCount = totalFailureCount + 1,
        lastFailureAt = now,
    )

    private fun UsageStatsSnapshot.recordPenFailure(now: Long): UsageStatsSnapshot = recordFailure(now).copy(
        consecutivePenSuccesses = 0,
        consecutivePenFailures = consecutivePenFailures + 1,
    )

    companion object {
        private fun encode(s: UsageStatsSnapshot): JSONObject = JSONObject()
            .put("schema", s.schema)
            .put("firstSeenAt", s.firstSeenAt)
            .put("firstVersionCode", s.firstVersionCode)
            .put("lastVersionCode", s.lastVersionCode)
            .put("launchCount", s.launchCount)
            .put("lastLaunchAt", s.lastLaunchAt)
            .put("distinctActiveDays", s.distinctActiveDays)
            .put("lastActiveDay", s.lastActiveDay)
            .put("demoSessionCount", s.demoSessionCount)
            .put("penConnectionCount", s.penConnectionCount)
            .put("firstPenConnectedAt", s.firstPenConnectedAt)
            .put("lastPenConnectedAt", s.lastPenConnectedAt)
            .put("maxKnownPensSeen", s.maxKnownPensSeen)
            .put("connectPickerCancelCount", s.connectPickerCancelCount)
            .put("connectPickerFailureCount", s.connectPickerFailureCount)
            .put("penScanFailureCount", s.penScanFailureCount)
            .put("installSuccessCount", s.installSuccessCount)
            .put("installFailureCount", s.installFailureCount)
            .put("installCancelCount", s.installCancelCount)
            .put("autoInstallSuccessCount", s.autoInstallSuccessCount)
            .put("autoInstallFailureCount", s.autoInstallFailureCount)
            .put("localGmeInstallSuccessCount", s.localGmeInstallSuccessCount)
            .put("localGmeInstallFailureCount", s.localGmeInstallFailureCount)
            .put("firstInstallSuccessAt", s.firstInstallSuccessAt)
            .put("lastInstallSuccessAt", s.lastInstallSuccessAt)
            .put("distinctInstallDays", s.distinctInstallDays)
            .put("lastInstallDay", s.lastInstallDay)
            .put("syncSuccessCount", s.syncSuccessCount)
            .put("syncFailureCount", s.syncFailureCount)
            .put("syncCancelCount", s.syncCancelCount)
            .put("downloadSuccessCount", s.downloadSuccessCount)
            .put("downloadFailureCount", s.downloadFailureCount)
            .put("downloadCancelCount", s.downloadCancelCount)
            .put("removeSuccessCount", s.removeSuccessCount)
            .put("removeFailureCount", s.removeFailureCount)
            .put("removeCancelCount", s.removeCancelCount)
            .put("restoreSuccessCount", s.restoreSuccessCount)
            .put("restoreFailureCount", s.restoreFailureCount)
            .put("restoreCancelCount", s.restoreCancelCount)
            .put("catalogRefreshSuccessCount", s.catalogRefreshSuccessCount)
            .put("catalogRefreshFailureCount", s.catalogRefreshFailureCount)
            .put("coverOverrideCount", s.coverOverrideCount)
            .put("totalFailureCount", s.totalFailureCount)
            .put("lastFailureAt", s.lastFailureAt)
            .put("lastPenSuccessAt", s.lastPenSuccessAt)
            .put("consecutivePenSuccesses", s.consecutivePenSuccesses)
            .put("consecutivePenFailures", s.consecutivePenFailures)

        private fun decode(root: JSONObject): UsageStatsSnapshot {
            val schema = root.optInt("schema", 0)
            require(schema == UsageStatsSnapshot.SCHEMA) { "Unsupported usage stats schema: $schema" }
            fun nonNeg(key: String) = root.optInt(key, 0).coerceAtLeast(0)
            fun optLong(key: String) = if (!root.has(key) || root.isNull(key)) null else root.optLong(key)
            fun optInt(key: String) = if (!root.has(key) || root.isNull(key)) null else root.optInt(key)
            fun optDay(key: String) = if (!root.has(key) || root.isNull(key)) null else root.optString(key).takeIf { it.matches(DAY_PATTERN) }
            return UsageStatsSnapshot(
                schema = schema,
                firstSeenAt = optLong("firstSeenAt"),
                firstVersionCode = optInt("firstVersionCode"),
                lastVersionCode = optInt("lastVersionCode"),
                launchCount = nonNeg("launchCount"),
                lastLaunchAt = optLong("lastLaunchAt"),
                distinctActiveDays = nonNeg("distinctActiveDays"),
                lastActiveDay = optDay("lastActiveDay"),
                demoSessionCount = nonNeg("demoSessionCount"),
                penConnectionCount = nonNeg("penConnectionCount"),
                firstPenConnectedAt = optLong("firstPenConnectedAt"),
                lastPenConnectedAt = optLong("lastPenConnectedAt"),
                maxKnownPensSeen = nonNeg("maxKnownPensSeen"),
                connectPickerCancelCount = nonNeg("connectPickerCancelCount"),
                connectPickerFailureCount = nonNeg("connectPickerFailureCount"),
                penScanFailureCount = nonNeg("penScanFailureCount"),
                installSuccessCount = nonNeg("installSuccessCount"),
                installFailureCount = nonNeg("installFailureCount"),
                installCancelCount = nonNeg("installCancelCount"),
                autoInstallSuccessCount = nonNeg("autoInstallSuccessCount"),
                autoInstallFailureCount = nonNeg("autoInstallFailureCount"),
                localGmeInstallSuccessCount = nonNeg("localGmeInstallSuccessCount"),
                localGmeInstallFailureCount = nonNeg("localGmeInstallFailureCount"),
                firstInstallSuccessAt = optLong("firstInstallSuccessAt"),
                lastInstallSuccessAt = optLong("lastInstallSuccessAt"),
                distinctInstallDays = nonNeg("distinctInstallDays"),
                lastInstallDay = optDay("lastInstallDay"),
                syncSuccessCount = nonNeg("syncSuccessCount"),
                syncFailureCount = nonNeg("syncFailureCount"),
                syncCancelCount = nonNeg("syncCancelCount"),
                downloadSuccessCount = nonNeg("downloadSuccessCount"),
                downloadFailureCount = nonNeg("downloadFailureCount"),
                downloadCancelCount = nonNeg("downloadCancelCount"),
                removeSuccessCount = nonNeg("removeSuccessCount"),
                removeFailureCount = nonNeg("removeFailureCount"),
                removeCancelCount = nonNeg("removeCancelCount"),
                restoreSuccessCount = nonNeg("restoreSuccessCount"),
                restoreFailureCount = nonNeg("restoreFailureCount"),
                restoreCancelCount = nonNeg("restoreCancelCount"),
                catalogRefreshSuccessCount = nonNeg("catalogRefreshSuccessCount"),
                catalogRefreshFailureCount = nonNeg("catalogRefreshFailureCount"),
                coverOverrideCount = nonNeg("coverOverrideCount"),
                totalFailureCount = nonNeg("totalFailureCount"),
                lastFailureAt = optLong("lastFailureAt"),
                lastPenSuccessAt = optLong("lastPenSuccessAt"),
                consecutivePenSuccesses = nonNeg("consecutivePenSuccesses"),
                consecutivePenFailures = nonNeg("consecutivePenFailures"),
            )
        }

        private val DAY_PATTERN = Regex("\\d{4}-\\d{2}-\\d{2}")
    }
}
