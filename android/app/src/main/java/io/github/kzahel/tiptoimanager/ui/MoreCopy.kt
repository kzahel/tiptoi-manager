package io.github.kzahel.tiptoimanager.ui

/**
 * Interim English copy for the app frame, Sync Review, More and Help & about that has no string
 * resource yet. Existing localized resources (`ui_clear_downloads`, `ui_forget_1_s`,
 * `ui_install_gme`, `ui_language`, `label_help_about`, …) are used through `stringResource`.
 * Only new phrases live here so the Slice 6 EN/DE/FR/IT expansion can move them into resources in
 * one place without breaking `scripts/i18n.py check` meanwhile.
 */
internal object AppCopy {
    const val TAB_PEN = "Pen"
    /** `ui_library` is the legacy all-caps drawer section header, so tabs and titles use this. */
    const val TAB_LIBRARY = "Library"
    const val TAB_MORE = "More"
    const val WAIT_FOR_TRANSFER = "Wait for the current task to finish, then try again."
    const val COVER_SAVED = "Cover photo saved on this phone."
    const val COVER_REMOVED = "Cover photo removed."
    fun coverFailed(detail: String?) = "Couldn’t use that photo" + (detail?.let { ": $it" } ?: ".")
    const val DRIVE_SHEET_BODY = "Several removable drives are mounted. Choose the one that is your pen; an SD card is not a pen."
}

internal object SyncCopy {
    fun title(pen: String) = "Sync review · $pen"
    const val ADDITIONS = "Titles to add"
    fun additionsSummary(count: Int, size: String) = (if (count == 1) "1 title" else "$count titles") + " · $size"
    fun alreadyInstalled(count: Int) = if (count == 1) "1 selected title is already on the pen." else "$count selected titles are already on the pen."
    const val CONFLICTS = "Conflicts (refused)"
    const val CONFLICT_FILENAME = "A different file with this name is on the pen. It will not be overwritten."
    const val CONFLICT_LEGACY = "The pen has this title under an older filename spelling. It will not be overwritten."
    const val CONFLICT_SELECTION = "Two selected versions use this filename. Keep only one selected."
    const val EXTRA_SAFE_TITLE = "Extra files stay safe"
    fun extraSafe(count: Int) = when (count) {
        0 -> "Sync only adds missing titles. Nothing on the pen is changed or removed."
        1 -> "1 file on the pen isn’t in this selection. Sync only adds titles, so it stays on the pen."
        else -> "$count files on the pen aren’t in this selection. Sync only adds titles, so they stay on the pen."
    }
    fun syncButton(count: Int) = if (count == 1) "Sync 1 title" else "Sync $count titles"
    fun spaceLine(free: String?, needed: String) = if (free == null) "Needs $needed · free space unknown" else "Needs $needed · $free free"
    fun downloadsNeeded(count: Int) = when (count) {
        0 -> "Everything is ready offline."
        1 -> "1 title will be downloaded first."
        else -> "$count titles will be downloaded first."
    }
    fun blocked(block: SyncBlock, pen: String): String? = when (block) {
        SyncBlock.NONE -> null
        SyncBlock.DEMO -> "This is a sample library. Exit the demo and connect a real pen to sync."
        SyncBlock.NOTHING_TO_ADD -> null
        SyncBlock.OFFLINE -> "$pen isn’t connected. Plug it in to sync; nothing is written to a saved inventory."
        SyncBlock.OTHER_PEN_CONNECTED -> "A different pen is connected. Plug in $pen to sync it."
        SyncBlock.NOT_SELECTED -> "Switch to $pen first, then review again."
        SyncBlock.UNVERIFIED_SERIAL -> "This pen’s serial couldn’t be read, so sync is turned off for safety."
        SyncBlock.SESSION_CHANGED -> "The connected pen changed. Rescan it, then review again."
        SyncBlock.CONFLICTS -> "Resolve the conflicts below before syncing. Existing files are never overwritten."
        SyncBlock.NOT_ENOUGH_SPACE -> "Not enough free space on $pen. Remove a title or unselect some titles."
        SyncBlock.BUSY -> "Wait for the current task to finish."
    }
    const val READY_OFFLINE_SHORT = "Ready offline"
    const val SHARED_ID = "Shares its audio ID with other files"
}

internal object MoreCopy {
    const val TITLE = "More"
    const val SECTION_AUTO = "Automatic loading"
    fun autoForPen(pen: String) = "For $pen"
    const val AUTO_QUEUED = "Auto-install queued titles on connect"
    const val AUTO_TAPPED = "Auto-load child-tapped missing books"
    const val AUTO_EXPLAINER =
        "Off by default. When on, titles load only if the match is unambiguous, they fit with a safety margin, and no existing file would be overwritten."
    const val AUTO_NO_PEN = "Connect a pen to set automatic loading for it."
    const val SECTION_CATALOG = "Catalog & language"
    const val CATALOG_LANGUAGES = "Catalog languages"
    const val APPEARANCE = "Appearance"
    const val THEME_SYSTEM = "System"
    const val THEME_LIGHT = "Light"
    const val THEME_DARK = "Dark"
    const val LANGUAGE_SHEET_BODY = "Changes the app’s menus and messages. Book audio and the catalog languages are separate."
    const val SECTION_STORAGE = "Phone storage & backups"
    const val RETENTION_TRANSFER_ONLY = "Transfer only"
    const val RETENTION_KEEP = "Keep downloads"
    const val RETENTION_SHEET_BODY =
        "Transfer only discards each temporary download after a verified install. Keep downloads saves a reusable copy for offline installs and other pens."
    fun usageLine(downloads: String, backups: String) = "Downloads $downloads · Backups $backups"
    const val BACKUPS = "Removal backups"
    const val NO_BACKUPS = "No removal backups on this phone."
    fun backupLine(size: String, date: String, revisions: Int) =
        "$size · saved $date" + if (revisions > 1) " · $revisions copies" else ""
    const val ON_PEN = "On pen"
    const val RESTORE_TO_PEN = "Restore to pen"
    const val DELETE_BACKUP = "Delete backup"
    const val CLEAR_DOWNLOADS_NOTE = "Keeps removal backups."
    const val CLEAR_ALL_NOTE = "Also erases every removal backup."
    const val SECTION_TOOLS = "Tools & support"
    const val CUSTOM_GME = "Install a custom .gme file"
    const val CUSTOM_GME_NEEDS_PEN = "Connect a pen to install your own file."
    const val FORGET_PEN = "Forget pen"
    const val FORGET_NEEDS_DISCONNECT = "Unplug this pen first. Forgetting only deletes this phone’s profile; the pen is never touched."
    const val FORGET_NOTE = "Deletes only this phone’s profile. The pen is never touched."
    const val DEMO_MODE = "Demo mode"
    const val DEMO_NOTE = "Explore with a read-only sample library."
    const val HELP = "Help & about"
    const val BUSY_NOTE = "Settings unlock when the current task finishes."
    // Local GME confirmation
    const val LOCAL_TITLE = "Install this file?"
    const val LOCAL_AUDIO_ID = "Audio ID"
    const val LOCAL_SIZE = "Size"
    const val LOCAL_DESTINATION = "Saved on pen as"
    const val LOCAL_NOT_OVERWRITE_OK = "No file with this name is on the pen. Nothing will be overwritten."
    const val LOCAL_EXISTS = "A file with this name is already on the pen. It will not be overwritten; remove it first to replace it."
    const val LOCAL_BAD_NAME = "This filename can’t be used on the pen. Rename the file so it ends in .gme without special characters."
    const val LOCAL_NO_SPACE = "Not enough free space on the pen for this file."
    const val LOCAL_FAILED = "This isn’t a valid tiptoi .gme file."
    const val LOCAL_VERIFY_NOTE = "The file is copied to a temporary name, read back and verified before it gets its final name."
    const val UNKNOWN = "Unknown"
}

internal object HelpCopy {
    const val PRIVACY_TITLE = "Your data stays on this phone"
    const val PRIVACY_BODY =
        "No account, no analytics and no app server. Pen names, inventories, selections, downloads and backups are stored only on this phone. The app talks directly to Ravensburger’s public servers to load the catalog, covers and audio."
    const val LICENSES_TITLE = "Open-source licenses"
    const val SETUP_TITLE = "Setup"
}
