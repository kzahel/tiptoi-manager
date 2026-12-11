package io.github.kzahel.tiptoimanager

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.storage.StorageVolume
import android.provider.DocumentsContract
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.lifecycle.lifecycleScope
import io.github.kzahel.tiptoimanager.ui.AppController
import io.github.kzahel.tiptoimanager.ui.AppLanguage
import io.github.kzahel.tiptoimanager.ui.LocalCoverImages
import io.github.kzahel.tiptoimanager.ui.PenLibraryApp
import io.github.kzahel.tiptoimanager.ui.PenLibraryPlatform
import io.github.kzahel.tiptoimanager.ui.PenLibraryTheme
import io.github.kzahel.tiptoimanager.ui.collectAsComposeState
import io.github.kzahel.tiptoimanager.ui.isDark
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Thin Compose host. Owns only what needs an Activity: ActivityResult launchers (USB folder grant,
 * local `.gme`, cover photo, notification permission), the transfer-notification intent, the
 * foreground connection probe and USB polling, keep-screen-on, and edge-to-edge system bars.
 * Everything visible is [PenLibraryApp].
 */
class MainActivity : ComponentActivity(), PenLibraryPlatform {
    private val app get() = application as ManagerApp
    private lateinit var controller: AppController
    private var coverFilename: String? = null
    private var localGmeTarget: Pair<String, String>? = null
    private var usbPolling: Job? = null

    private val requestTransferNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}
    private val folderPicker = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        onFolderResult(result.resultCode, result.data)
    }
    private val localGmePicker = registerForActivityResult(object : ActivityResultContracts.OpenDocument() {
        override fun createIntent(context: Context, input: Array<String>): Intent = super.createIntent(context, input)
            .putExtra(DocumentsContract.EXTRA_INITIAL_URI,
                DocumentsContract.buildDocumentUri("com.android.providers.downloads.documents", "downloads"))
    }) { uri ->
        val target = localGmeTarget
        localGmeTarget = null
        if (uri != null && target != null) controller.onLocalGmePicked(uri, target.first, target.second)
    }
    private val coverPicker = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val filename = coverFilename
        coverFilename = null
        if (filename != null) controller.onCoverPicked(filename, uri)
    }

    override fun attachBaseContext(base: Context) { super.attachBaseContext(UiText.context(base)) }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        controller = AppController(app, this)
        coverFilename = savedInstanceState?.getString(STATE_COVER_FILENAME)
        localGmeTarget = savedInstanceState?.getString(STATE_LOCAL_GME_PROFILE)?.let { profileId ->
            savedInstanceState.getString(STATE_LOCAL_GME_CONNECTION)?.let { profileId to it }
        }
        if (savedInstanceState?.getBoolean(STATE_TRANSFERS_OPEN) ?: opensTransfers(intent)) controller.openTransfers()
        setContent {
            val theme by app.themePreference.collectAsComposeState()
            val dark = theme.isDark()
            DisposableEffect(dark) {
                // Transparent bars with icon contrast that follows the in-app theme, not only the system's.
                enableEdgeToEdge(
                    statusBarStyle = SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT) { dark },
                    navigationBarStyle = SystemBarStyle.auto(LIGHT_SCRIM, DARK_SCRIM) { dark },
                )
                onDispose {}
            }
            val transfers by app.transferQueue.collectAsComposeState()
            val status by app.appStatus.collectAsComposeState()
            val keepScreenOn = transfers.isBusy || status.busy || status.refreshingCatalog
            LaunchedEffect(keepScreenOn) {
                if (keepScreenOn) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
            PenLibraryTheme(theme) {
                CompositionLocalProvider(LocalCoverImages provides app.covers) {
                    PenLibraryApp(app, controller)
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (opensTransfers(intent)) controller.openTransfers()
    }

    override fun onStart() {
        super.onStart()
        app.onActivityForegrounded()
    }

    override fun onResume() {
        super.onResume()
        app.startConnectionWatch()
        app.requestTransferService()
        usbPolling = lifecycleScope.launch {
            while (true) {
                if (controller.wizardVisible) {
                    val observation = withContext(Dispatchers.IO) { UsbConnection.observe(this@MainActivity) }
                    controller.updateUsb(observation)
                }
                delay(1000)
            }
        }
    }

    override fun onPause() {
        usbPolling?.cancel()
        app.stopConnectionWatch()
        super.onPause()
    }

    override fun onStop() {
        app.onActivityBackgrounded()
        super.onStop()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString(STATE_COVER_FILENAME, coverFilename)
        outState.putString(STATE_LOCAL_GME_PROFILE, localGmeTarget?.first)
        outState.putString(STATE_LOCAL_GME_CONNECTION, localGmeTarget?.second)
        outState.putBoolean(STATE_TRANSFERS_OPEN, controller.transferSheet != null)
        super.onSaveInstanceState(outState)
    }

    private fun opensTransfers(intent: Intent?) =
        intent?.action == TransferService.OPEN_TRANSFERS || intent?.getBooleanExtra(EXTRA_OPEN_TRANSFERS, false) == true

    private fun onFolderResult(resultCode: Int, data: Intent?) {
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) { controller.onPickerCanceled(); return }
        try {
            val flags = data.flags and (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            check(flags == (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)) { t(R.string.ui_read_and_write_access_are_needed) }
            contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            controller.onFolderGranted(uri)
        } catch (e: Exception) {
            controller.onPickerFailed(e.message ?: t(R.string.ui_access_was_not_granted))
        }
    }

    // PenLibraryPlatform

    override fun openFolderPicker(drive: StorageVolume?) {
        if (app.demoMode || app.busy) return
        controller.connectProblem = null
        controller.connectDetail = null
        val intent = UsbConnection.folderIntent(drive, if (drive == null) app.tree else null)
        try { folderPicker.launch(intent) } catch (e: ActivityNotFoundException) { controller.onPickerFailed(e.message ?: t(R.string.ui_access_was_not_granted)) }
    }

    override fun chooseLocalGme(profileId: String, connectionId: String) {
        val session = app.penSession.state.value
        if (!app.canQueueTransfer || session.selectedProfileId != profileId || session.writablePen?.connectionId != connectionId) return
        localGmeTarget = profileId to connectionId
        // File managers may report .gme as an unknown MIME type.
        try { localGmePicker.launch(arrayOf("*/*")) } catch (_: ActivityNotFoundException) { localGmeTarget = null }
    }

    override fun chooseCoverPhoto(filename: String) {
        if (app.demoMode) return
        coverFilename = filename
        try { coverPicker.launch(arrayOf("image/*")) } catch (_: ActivityNotFoundException) { coverFilename = null }
    }

    override fun appLanguageTag(): String = UiText.language(this)

    override fun setAppLanguage(language: AppLanguage) {
        if (app.busy) return
        UiText.setLanguage(this, language.tag)
        recreate()
    }

    override fun openUrl(url: String) {
        try { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } catch (_: ActivityNotFoundException) { }
    }

    override fun loadLicenses(): String {
        val notices = assets.open("NOTICE.txt").bufferedReader().use { it.readText() }
        val licenses = listOf("MIT.txt", "Apache-2.0.txt", "jsoup-MIT.txt", "desugar-GPL-2-with-classpath.txt")
            .joinToString("\n\n") { name -> assets.open(name).bufferedReader().use { it.readText() } }
        return t(R.string.ui_1_s_2_s, notices, licenses)
    }

    override fun driveLabel(drive: StorageVolume): String = drive.getDescription(this)

    override fun onTransferQueued() {
        if (Build.VERSION.SDK_INT >= 33 && !app.transferNotificationsPrompted &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            app.transferNotificationsPrompted = true
            requestTransferNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }

    companion object {
        /** Relaunch extra equivalent to [TransferService.OPEN_TRANSFERS]. */
        const val EXTRA_OPEN_TRANSFERS = "io.github.kzahel.tiptoimanager.extra.OPEN_TRANSFERS"
        private const val STATE_COVER_FILENAME = "coverFilename"
        private const val STATE_LOCAL_GME_PROFILE = "localGmeProfile"
        private const val STATE_LOCAL_GME_CONNECTION = "localGmeConnection"
        private const val STATE_TRANSFERS_OPEN = "transfersOpen"
        private val LIGHT_SCRIM = Color.argb(0xE6, 0xF6, 0xF8, 0xF5)
        private val DARK_SCRIM = Color.argb(0x80, 0x0E, 0x15, 0x13)
    }
}
