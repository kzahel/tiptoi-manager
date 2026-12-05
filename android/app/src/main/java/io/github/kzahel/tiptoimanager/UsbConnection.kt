package io.github.kzahel.tiptoimanager

import android.content.Context
import android.content.Intent
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import android.provider.DocumentsContract

data class UsbConnectionState(val attached: Boolean, val drives: List<StorageVolume>)

/** Observe mounting without opening a USB interface or claiming the system's driver. */
object UsbConnection {
    fun observe(context: Context): UsbConnectionState {
        val devices = context.getSystemService(UsbManager::class.java)?.deviceList?.values.orEmpty()
        val attached = devices.any(::isMassStorage)
        val drives = context.getSystemService(StorageManager::class.java)?.storageVolumes.orEmpty()
            .filter { !it.isPrimary && it.isRemovable && it.state == Environment.MEDIA_MOUNTED }
        // Android exposes removable volumes separately from USB devices. With several
        // volumes, let the user choose: a removable SD card is not necessarily this pen.
        return UsbConnectionState(attached, drives)
    }

    fun isMassStorage(device: UsbDevice): Boolean =
        device.deviceClass == UsbConstants.USB_CLASS_MASS_STORAGE ||
            (0 until device.interfaceCount).any { device.getInterface(it).interfaceClass == UsbConstants.USB_CLASS_MASS_STORAGE }

    private const val EXTERNAL_STORAGE_AUTHORITY = "com.android.externalstorage.documents"

    /** The attached drive's root folder as a picker starting point (`EXTRA_INITIAL_URI`), when Android names it. */
    fun pickerInitialUri(drive: StorageVolume): Uri? =
        drive.uuid?.let { DocumentsContract.buildDocumentUri(EXTERNAL_STORAGE_AUTHORITY, "$it:") }

    /**
     * `ACTION_OPEN_DOCUMENT_TREE` starting at [drive]'s root (Android 10+ builds this from the
     * volume itself), else at that drive's root document or the [previous] granted folder.
     */
    fun folderIntent(drive: StorageVolume?, previous: Uri?): Intent {
        val intent = if (drive != null && Build.VERSION.SDK_INT >= 29) drive.createOpenDocumentTreeIntent()
            else Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        if (!intent.hasExtra(DocumentsContract.EXTRA_INITIAL_URI)) {
            (drive?.let(::pickerInitialUri) ?: previous)?.let { intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, it) }
        }
        return intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
    }
}
