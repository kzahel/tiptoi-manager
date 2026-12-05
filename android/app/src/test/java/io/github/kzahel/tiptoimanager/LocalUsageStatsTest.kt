package io.github.kzahel.tiptoimanager

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.time.Instant
import java.time.ZoneOffset

class LocalUsageStatsTest {
    @get:Rule val temporary = TemporaryFolder()

    @Test fun roundTripsEveryCounterAndTimestampAcrossReloads() {
        var now = Instant.parse("2026-12-05T10:00:00Z").toEpochMilli()
        val file = File(temporary.newFolder(), "usage-stats.json")
        val stats = LocalUsageStats(file, { now }, ZoneOffset.UTC)
        stats.load()

        stats.recordLaunch(versionCode = 109)
        stats.recordDemoEntered()
        stats.recordPickerCanceled()
        stats.recordPickerFailed()
        stats.recordPenScanFailed()
        stats.recordCatalogRefresh(success = true)
        stats.recordCatalogRefresh(success = false)
        stats.recordCoverOverride()
        stats.recordPenConnected(knownPenCount = 1)

        // Manual, automatic, local GME, and sync book installs across two separate days.
        stats.recordTransfer(UsageTransferKind.INSTALL, UsageOutcome.SUCCESS)
        stats.recordTransfer(UsageTransferKind.AUTO_INSTALL, UsageOutcome.SUCCESS)
        stats.recordTransfer(UsageTransferKind.LOCAL_GME_INSTALL, UsageOutcome.SUCCESS)
        stats.recordTransfer(UsageTransferKind.INSTALL, UsageOutcome.CANCELED)
        stats.recordTransfer(UsageTransferKind.DOWNLOAD, UsageOutcome.SUCCESS)
        stats.recordTransfer(UsageTransferKind.DOWNLOAD, UsageOutcome.FAILURE)
        stats.recordTransfer(UsageTransferKind.DOWNLOAD, UsageOutcome.CANCELED)
        stats.recordTransfer(UsageTransferKind.REMOVE, UsageOutcome.SUCCESS)
        stats.recordTransfer(UsageTransferKind.REMOVE, UsageOutcome.CANCELED)
        stats.recordTransfer(UsageTransferKind.RESTORE, UsageOutcome.SUCCESS)
        stats.recordTransfer(UsageTransferKind.RESTORE, UsageOutcome.CANCELED)

        now = Instant.parse("2026-12-06T18:30:00Z").toEpochMilli()
        stats.recordLaunch(versionCode = 110)
        stats.recordPenConnected(knownPenCount = 2)
        stats.recordSyncBookInstalled()
        stats.recordSyncBookInstalled()
        stats.recordTransfer(UsageTransferKind.SYNC, UsageOutcome.SUCCESS)
        stats.recordTransfer(UsageTransferKind.SYNC, UsageOutcome.CANCELED)

        val expected = stats.snapshot
        assertEquals(109, expected.firstVersionCode)
        assertEquals(110, expected.lastVersionCode)
        assertEquals(2, expected.launchCount)
        assertEquals(2, expected.distinctActiveDays)
        assertEquals("2026-12-06", expected.lastActiveDay)
        assertEquals(1, expected.demoSessionCount)
        assertEquals(2, expected.penConnectionCount)
        assertEquals(2, expected.maxKnownPensSeen)
        assertEquals(1, expected.connectPickerCancelCount)
        assertEquals(1, expected.connectPickerFailureCount)
        assertEquals(1, expected.penScanFailureCount)
        assertEquals(5, expected.installSuccessCount)
        assertEquals(1, expected.autoInstallSuccessCount)
        assertEquals(1, expected.localGmeInstallSuccessCount)
        assertEquals(1, expected.installCancelCount)
        assertEquals(2, expected.distinctInstallDays)
        assertEquals("2026-12-06", expected.lastInstallDay)
        assertEquals(1, expected.syncSuccessCount)
        assertEquals(1, expected.syncCancelCount)
        assertEquals(1, expected.downloadSuccessCount)
        assertEquals(1, expected.downloadFailureCount)
        assertEquals(1, expected.downloadCancelCount)
        assertEquals(1, expected.removeSuccessCount)
        assertEquals(1, expected.removeCancelCount)
        assertEquals(1, expected.restoreSuccessCount)
        assertEquals(1, expected.restoreCancelCount)
        assertEquals(1, expected.catalogRefreshSuccessCount)
        assertEquals(1, expected.catalogRefreshFailureCount)
        assertEquals(1, expected.coverOverrideCount)
        assertEquals(4, expected.totalFailureCount)
        assertEquals(7, expected.consecutivePenSuccesses)
        assertEquals(0, expected.consecutivePenFailures)
        assertEquals(now, expected.lastPenSuccessAt)

        val reloaded = LocalUsageStats(file, { now }, ZoneOffset.UTC)
        reloaded.load()
        assertEquals(expected, reloaded.snapshot)
    }

    @Test fun tracksFailureStreaksAndResetsCleanlyOnRecovery() {
        var now = Instant.parse("2026-12-05T12:00:00Z").toEpochMilli()
        val stats = LocalUsageStats(File(temporary.newFolder(), "usage-stats.json"), { now }, ZoneOffset.UTC)

        stats.recordTransfer(UsageTransferKind.INSTALL, UsageOutcome.SUCCESS)
        stats.recordTransfer(UsageTransferKind.INSTALL, UsageOutcome.SUCCESS)
        assertEquals(2, stats.snapshot.consecutivePenSuccesses)
        assertEquals(0, stats.snapshot.consecutivePenFailures)

        // User cancel neither increments failures nor resets the positive streak.
        stats.recordTransfer(UsageTransferKind.INSTALL, UsageOutcome.CANCELED)
        assertEquals(2, stats.snapshot.consecutivePenSuccesses)
        assertEquals(0, stats.snapshot.totalFailureCount)
        assertNull(stats.snapshot.lastFailureAt)

        // Pen write failures break the success streak and record lastFailureAt.
        now += 60_000L
        stats.recordTransfer(UsageTransferKind.AUTO_INSTALL, UsageOutcome.FAILURE)
        assertEquals(0, stats.snapshot.consecutivePenSuccesses)
        assertEquals(1, stats.snapshot.consecutivePenFailures)
        assertEquals(1, stats.snapshot.installFailureCount)
        assertEquals(1, stats.snapshot.autoInstallFailureCount)
        assertEquals(1, stats.snapshot.totalFailureCount)
        assertEquals(now, stats.snapshot.lastFailureAt)

        now += 60_000L
        stats.recordTransfer(UsageTransferKind.LOCAL_GME_INSTALL, UsageOutcome.FAILURE)
        stats.recordTransfer(UsageTransferKind.REMOVE, UsageOutcome.FAILURE)
        stats.recordTransfer(UsageTransferKind.RESTORE, UsageOutcome.FAILURE)
        stats.recordTransfer(UsageTransferKind.SYNC, UsageOutcome.FAILURE)
        assertEquals(5, stats.snapshot.consecutivePenFailures)
        assertEquals(2, stats.snapshot.installFailureCount)
        assertEquals(1, stats.snapshot.localGmeInstallFailureCount)
        assertEquals(1, stats.snapshot.removeFailureCount)
        assertEquals(1, stats.snapshot.restoreFailureCount)
        assertEquals(1, stats.snapshot.syncFailureCount)
        assertEquals(5, stats.snapshot.totalFailureCount)

        // A later verified install resets consecutivePenFailures back to zero.
        now += 60_000L
        stats.recordTransfer(UsageTransferKind.INSTALL, UsageOutcome.SUCCESS)
        assertEquals(1, stats.snapshot.consecutivePenSuccesses)
        assertEquals(0, stats.snapshot.consecutivePenFailures)
        assertEquals(now, stats.snapshot.lastPenSuccessAt)
    }

    @Test fun partialSyncFailureKeepsCommittedBooksAndRecordsFailure() {
        var now = Instant.parse("2026-12-05T15:00:00Z").toEpochMilli()
        val stats = LocalUsageStats(File(temporary.newFolder(), "usage-stats.json"), { now }, ZoneOffset.UTC)

        stats.recordSyncBookInstalled()
        stats.recordSyncBookInstalled()
        now += 30_000L
        stats.recordTransfer(UsageTransferKind.SYNC, UsageOutcome.FAILURE)

        assertEquals(2, stats.snapshot.installSuccessCount)
        assertEquals(0, stats.snapshot.syncSuccessCount)
        assertEquals(1, stats.snapshot.syncFailureCount)
        assertEquals(0, stats.snapshot.consecutivePenSuccesses)
        assertEquals(1, stats.snapshot.consecutivePenFailures)
        assertEquals(now, stats.snapshot.lastFailureAt)
    }

    @Test fun dayCountersStayMonotonicIfClockMovesBackwards() {
        var now = Instant.parse("2026-12-10T10:00:00Z").toEpochMilli()
        val stats = LocalUsageStats(File(temporary.newFolder(), "usage-stats.json"), { now }, ZoneOffset.UTC)

        stats.recordLaunch(109)
        stats.recordTransfer(UsageTransferKind.INSTALL, UsageOutcome.SUCCESS)
        assertEquals(1, stats.snapshot.distinctActiveDays)
        assertEquals(1, stats.snapshot.distinctInstallDays)

        // Backward clock jump must not inflate active or install day counts.
        now = Instant.parse("2026-12-09T10:00:00Z").toEpochMilli()
        stats.recordLaunch(109)
        stats.recordTransfer(UsageTransferKind.INSTALL, UsageOutcome.SUCCESS)
        assertEquals(1, stats.snapshot.distinctActiveDays)
        assertEquals("2026-12-10", stats.snapshot.lastActiveDay)
        assertEquals(1, stats.snapshot.distinctInstallDays)
        assertEquals("2026-12-10", stats.snapshot.lastInstallDay)

        // Forward day counts cleanly.
        now = Instant.parse("2026-12-11T08:00:00Z").toEpochMilli()
        stats.recordLaunch(109)
        stats.recordTransfer(UsageTransferKind.INSTALL, UsageOutcome.SUCCESS)
        assertEquals(2, stats.snapshot.distinctActiveDays)
        assertEquals(2, stats.snapshot.distinctInstallDays)
    }

    @Test fun seedsKnownPenCountForUpgradersWithoutInflatingConnections() {
        val stats = LocalUsageStats(File(temporary.newFolder(), "usage-stats.json"), { 1_000L }, ZoneOffset.UTC)
        stats.load()

        stats.recordKnownPenCount(2)
        assertEquals(2, stats.snapshot.maxKnownPensSeen)
        assertEquals(0, stats.snapshot.penConnectionCount)
        assertEquals(0, stats.snapshot.launchCount)

        // Smaller count does not lower the recorded maximum.
        stats.recordKnownPenCount(1)
        assertEquals(2, stats.snapshot.maxKnownPensSeen)
    }

    @Test fun recoversFromCorruptOrUnsupportedFileAndSwallowsWriteErrors() {
        val dir = temporary.newFolder()
        val file = File(dir, "usage-stats.json")
        file.writeText("{not valid json")
        val corrupt = LocalUsageStats(file, { 5_000L }, ZoneOffset.UTC)
        corrupt.load()
        assertEquals(UsageStatsSnapshot(), corrupt.snapshot)

        file.writeText("""{"schema":999,"launchCount":42}""")
        val futureSchema = LocalUsageStats(file, { 5_000L }, ZoneOffset.UTC)
        futureSchema.load()
        assertEquals(UsageStatsSnapshot(), futureSchema.snapshot)

        // Target path is a directory, so persistence fails, yet recording never throws.
        val unwritable = LocalUsageStats(temporary.newFolder(), { 5_000L }, ZoneOffset.UTC)
        unwritable.recordLaunch(109)
        assertEquals(1, unwritable.snapshot.launchCount)
    }

    @Test fun foregroundSessionTrackerIgnoresShortBackgroundTrips() {
        var now = 1_000_000L
        val tracker = ForegroundSessionTracker(gapMs = 5 * 60_000L) { now }

        assertTrue(tracker.onForeground())
        // Rotation / language recreate / brief SAF folder picker trip (< 5 min) is the same session.
        tracker.onBackground()
        now += 45_000L
        assertFalse(tracker.onForeground())

        // Overlapping foreground (e.g. second activity) does not double-count.
        assertFalse(tracker.onForeground())
        tracker.onBackground()
        now += 10 * 60_000L
        assertFalse(tracker.onForeground())

        // Returning after being fully backgrounded for >= 5 minutes starts a new session.
        tracker.onBackground()
        tracker.onBackground()
        now += 5 * 60_000L
        assertTrue(tracker.onForeground())
    }

    @Test fun mapsAllTransferActionsAndAutoFlag() {
        assertEquals(UsageTransferKind.INSTALL, transferKindFor("Install", automatic = false))
        assertEquals(UsageTransferKind.AUTO_INSTALL, transferKindFor("Install", automatic = true))
        assertEquals(UsageTransferKind.LOCAL_GME_INSTALL, transferKindFor("Install local"))
        assertEquals(UsageTransferKind.SYNC, transferKindFor("Sync"))
        assertEquals(UsageTransferKind.DOWNLOAD, transferKindFor("Download"))
        assertEquals(UsageTransferKind.REMOVE, transferKindFor("Remove"))
        assertEquals(UsageTransferKind.RESTORE, transferKindFor("Restore"))
        assertNull(transferKindFor("Unknown"))
    }
}
