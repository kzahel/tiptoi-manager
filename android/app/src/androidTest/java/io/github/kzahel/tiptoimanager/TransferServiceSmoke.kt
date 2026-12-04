package io.github.kzahel.tiptoimanager

import android.app.ActivityManager
import android.app.Instrumentation
import android.app.Notification
import android.app.NotificationManager
import android.content.Intent
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.TextView
import java.io.File
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Exercises the real service and app queue with synthetic tasks and app-cache files only. */
internal class TransferServiceSmoke(private val runner: Instrumentation, private val app: ManagerApp) {
    private val services = app.getSystemService(ActivityManager::class.java)
    private val notifications = app.getSystemService(NotificationManager::class.java)

    fun run(): String {
        val activity = runner.startActivitySync(Intent(app, MainActivity::class.java)
            .setAction(TransferService.OPEN_TRANSFERS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        val partial = File(app.cacheDir, "transfer-smoke-${UUID.randomUUID()}.part")
        val copying = CountDownLatch(1)
        val release = CountDownLatch(1)
        try {
            runner.waitForIdleSync()
            runner.runOnMainSync {
                app.enqueue("Install", filename = "virtual-transfer.gme", title = "Virtual transfer") {
                    AudioTransfers.temporary(partial) {
                        it.writeText("Synthetic transfer fixture")
                        progress("Verifying", 50)
                        copying.countDown()
                        check(release.await(20, TimeUnit.SECONDS))
                        cancellation.checkCancelled()
                    }
                    "Done"
                }
            }
            check(copying.await(10, TimeUnit.SECONDS))
            until("foreground service and CPU wake lock") { service()?.foreground == true && hasTransferWakeLock() }
            runner.runOnMainSync { check(app.stopService(Intent(app, TransferService::class.java))) }
            until("service destruction and wake lock release") { service() == null && !hasTransferWakeLock() }
            runner.runOnMainSync {
                app.enqueue("Install", filename = "virtual-next.gme", title = "Next transfer") {
                    check(!partial.exists())
                    "Done"
                }
            }
            check(app.transferQueue.value.queued.size == 1)
            runner.waitForIdleSync()
            runner.runOnMainSync {
                check(activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON != 0)
                val views = descendants(activity.findViewById(android.R.id.content)).toList()
                check(views.filterIsInstance<Button>().any { it.isEnabled && it.text == t(R.string.ui_cancel) })
                check(views.filterIsInstance<TextView>().any { it.text == q(R.plurals.ui_queued_transfers, 1) })
            }
            until("foreground service restart and wake lock") { service()?.foreground == true && hasTransferWakeLock() }
            val permissionEnabled = notifications.areNotificationsEnabled()
            if (permissionEnabled) {
                until("progress notification") {
                    notifications.activeNotifications.any { status ->
                        val notification = status.notification
                        notification.extras.getCharSequence(Notification.EXTRA_TITLE) == "Virtual transfer" &&
                            notification.extras.getCharSequence(Notification.EXTRA_TEXT) == "Verifying" &&
                            notification.extras.getInt(Notification.EXTRA_PROGRESS) == 50 && notification.contentIntent != null
                    }
                }
            }
            runner.runOnMainSync { check(activity.moveTaskToBack(true)) }
            runner.waitForIdleSync()
            check(service()?.foreground == true && hasTransferWakeLock())
            runner.runOnMainSync { app.cancelActiveTransfer() }
            release.countDown()
            until("queue drain, service stop and wake lock release") {
                !app.busy && service() == null && !hasTransferWakeLock()
            }
            val recent = app.transferQueue.value.recent
            check(recent.first { it.filename == "virtual-transfer.gme" }.state == TransferState.CANCELED)
            check(recent.first { it.filename == "virtual-next.gme" }.state == TransferState.COMPLETED)
            check(!partial.exists())
            val notificationState = if (permissionEnabled) "progress notification verified" else "notifications disabled"
            return "Transfer queue, foreground service restart, background wake lock, cancellation and idle cleanup passed ($notificationState).\n"
        } finally {
            runner.runOnMainSync { app.cancelAllTransfers(); activity.finish() }
            release.countDown()
            until("synthetic transfer cleanup") { !app.busy }
            check(!partial.exists())
        }
    }

    private fun hasTransferWakeLock(): Boolean {
        val output = runner.uiAutomation.executeShellCommand("dumpsys power")
        return ParcelFileDescriptor.AutoCloseInputStream(output).bufferedReader().useLines { lines ->
            lines.dropWhile { !it.startsWith("Wake Locks:") }.drop(1).takeWhile { it.startsWith("  ") }
                .any { "PARTIAL_WAKE_LOCK" in it && "'${TransferService.WAKE_LOCK_TAG}'" in it }
        }
    }

    private fun descendants(root: View): Sequence<View> = sequence {
        yield(root)
        if (root is ViewGroup) {
            for (index in 0 until root.childCount) yieldAll(descendants(root.getChildAt(index)))
        }
    }

    @Suppress("DEPRECATION") // Android still exposes this app's own services.
    private fun service() = services.getRunningServices(Int.MAX_VALUE).firstOrNull {
        it.service.className == TransferService::class.java.name
    }

    private fun until(description: String, condition: () -> Boolean) {
        val deadline = SystemClock.uptimeMillis() + 10_000
        while (!condition()) {
            check(SystemClock.uptimeMillis() < deadline) { "Timed out waiting for $description." }
            SystemClock.sleep(50)
        }
    }
}
