package io.github.kzahel.tiptoimanager

import android.app.ForegroundServiceStartNotAllowedException
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock

class TransferService : Service() {
    private val app get() = application as ManagerApp
    private val notifications get() = getSystemService(NotificationManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val update = Runnable { updateNotification() }
    private val listener: (TransferQueueSnapshot) -> Unit = { main.post { scheduleUpdate() } }
    private var foreground = false
    private var requestId: Long? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var wakeLockItemId: Long? = null
    private var lastItemId: Long? = null
    private var lastUpdate = 0L

    override fun onCreate() {
        super.onCreate()
        app.transferQueue.addListener(listener)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        requestId = intent?.getLongExtra(REQUEST_ID, 0L)
        val snapshot = app.transferQueue.value
        val item = snapshot.active ?: snapshot.queued.firstOrNull()
        try {
            notifications.createNotificationChannel(NotificationChannel(CHANNEL, t(R.string.label_transfers), NotificationManager.IMPORTANCE_LOW).apply {
                setSound(null, null)
                enableVibration(false)
            })
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIFICATION_ID, notification(item), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, notification(item))
            }
            foreground = true
            lastItemId = item?.id
            lastUpdate = SystemClock.uptimeMillis()
            if (item == null) finishForeground() else keepCpuAwake(item)
        } catch (failure: RuntimeException) {
            if (!startRestricted(failure)) throw failure
            finishForeground()
        }
        return START_NOT_STICKY
    }

    private fun scheduleUpdate() {
        if (!foreground) return
        val snapshot = app.transferQueue.value
        if (!snapshot.isBusy) {
            finishForeground()
            return
        }
        val item = snapshot.active ?: snapshot.queued.firstOrNull()
        main.removeCallbacks(update)
        if (item?.id != lastItemId) updateNotification()
        else main.postAtTime(update, maxOf(SystemClock.uptimeMillis(), lastUpdate + 500))
    }

    private fun updateNotification() {
        if (!foreground) return
        val snapshot = app.transferQueue.value
        val item = snapshot.active ?: snapshot.queued.firstOrNull()
        if (item == null) {
            finishForeground()
            return
        }
        try { keepCpuAwake(item) }
        catch (_: SecurityException) {
            finishForeground()
            return
        }
        try { notifications.notify(NOTIFICATION_ID, notification(item)) }
        catch (_: SecurityException) { /* Transfers also run with notifications disabled. */ }
        lastItemId = item.id
        lastUpdate = SystemClock.uptimeMillis()
    }

    private fun notification(item: TransferItem?): Notification {
        val open = Intent(this, MainActivity::class.java).setAction(OPEN_TRANSFERS)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val pending = PendingIntent.getActivity(this, 0, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val builder = Notification.Builder(this, CHANNEL)
        if (Build.VERSION.SDK_INT >= 31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        return builder.setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(item?.title ?: t(R.string.app_name))
            .setContentText(item?.stage ?: t(R.string.ui_transfer_in_progress))
            .setStyle(Notification.BigTextStyle().bigText(item?.stage ?: t(R.string.ui_transfer_in_progress)))
            .setContentIntent(pending)
            .setProgress(100, item?.percent ?: 0, item?.percent == null)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .build()
    }

    private fun keepCpuAwake(item: TransferItem) {
        val lock = wakeLock ?: getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG)
            .apply { setReferenceCounted(false) }
            .also { wakeLock = it }
        if (wakeLockItemId != item.id || !lock.isHeld) {
            lock.acquire(WAKE_LOCK_TIMEOUT_MS)
            wakeLockItemId = item.id
        }
    }

    private fun releaseForegroundResources() {
        foreground = false
        main.removeCallbacks(update)
        try { wakeLock?.takeIf { it.isHeld }?.release() }
        finally { requestId?.let(app::transferServiceStopped) }
    }

    private fun finishForeground() {
        try {
            if (foreground) stopForeground(STOP_FOREGROUND_REMOVE)
        } finally {
            try { releaseForegroundResources() }
            finally { stopSelf() }
        }
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        try { app.cancelAllTransfers() }
        finally { finishForeground() }
    }

    override fun onDestroy() {
        try { releaseForegroundResources() }
        finally {
            app.transferQueue.removeListener(listener)
            main.removeCallbacksAndMessages(null)
            super.onDestroy()
        }
    }

    override fun onBind(intent: Intent?) = null

    companion object {
        internal const val OPEN_TRANSFERS = "io.github.kzahel.tiptoimanager.OPEN_TRANSFERS"
        private const val CHANNEL = "transfers"
        private const val NOTIFICATION_ID = 1
        private const val REQUEST_ID = "requestId"
        internal const val WAKE_LOCK_TAG = "tiptoimanager:TransferService"
        private const val WAKE_LOCK_TIMEOUT_MS = 60 * 60 * 1000L

        internal fun start(context: Context, request: Long): Boolean {
            val intent = Intent(context, TransferService::class.java).putExtra(REQUEST_ID, request)
            return try { context.startForegroundService(intent) != null }
            catch (failure: RuntimeException) {
                if (!startRestricted(failure)) throw failure
                false
            }
        }

        private fun startRestricted(failure: RuntimeException): Boolean = failure is SecurityException ||
            (Build.VERSION.SDK_INT >= 31 && failure is ForegroundServiceStartNotAllowedException)
    }
}
