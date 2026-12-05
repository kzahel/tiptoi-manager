package io.github.kzahel.tiptoimanager.ui

/**
 * Interim English copy for the M3 Pen screens that has no string resource yet.
 *
 * Everything that already exists in `strings.xml` (for example `connect_*`, `ui_rename_pen`,
 * `ui_remove_from_1_s`) is used through `stringResource`. Only new phrases live here, in one
 * place, so the Slice 6 string expansion can move them into EN/DE/FR/IT resources without
 * hunting through screens or breaking `scripts/i18n.py check` in the meantime.
 */
internal object PenCopy {
    // Connect wizard
    const val STEP_PLUG_IN = "Plug in"
    const val STEP_ALLOW = "Allow access"
    const val STEP_READY = "Ready"
    const val PEN_IS_PLUGGED_IN = "Pen is plugged in"
    const val ALLOW_ONE_LINER =
        "On Android’s next screen, don’t open any folders — just tap Allow / Use this folder at the bottom."
    const val SAF_DIAGRAM_DESCRIPTION =
        "Picture of Android’s folder screen. The Use this folder / Allow button at the bottom is highlighted."
    const val SAF_DRIVE = "TIPTOI"
    const val SAF_FOLDER = "system"
    const val SAF_FILE_1 = "Sample_forest.gme"
    const val SAF_FILE_2 = "Sample_space.gme"
    const val SAF_CALLOUT = "Just tap this button"
    const val SAF_ALLOW = "USE THIS FOLDER / ALLOW"
    const val CABLE_POWER_NOTE =
        "A charging light shows power only, not a data connection. Not every detection problem is the cable, so also try choosing the folder manually."
    const val NOT_A_PEN = "That folder isn’t a tiptoi pen. Choose the pen’s top-level folder, without opening any subfolder."
    fun readySummary(titles: Int, free: String?) =
        listOfNotNull(if (titles == 1) "1 title installed" else "$titles titles installed", free?.let { "$it free" }).joinToString(" · ")

    // Pen Home
    const val MY_PEN = "My pen"
    const val CONNECTION_GUIDE = "Connection guide"
    const val WELCOME_TITLE = "Welcome to Pen Library"
    const val RENAME = "Rename"
    const val SWITCH_PEN = "Switch pen"
    const val CONNECTED = "Connected"
    const val OFFLINE = "Offline"
    fun disconnectedLastSeen(date: String) = "Disconnected · Last seen $date"
    fun lastSeen(date: String) = "Last seen $date"
    fun percentFree(percent: Int) = "$percent% free"
    fun moreTitlesFit(count: Int) = if (count == 1) "~1 more title fits" else "~$count more titles fit"
    fun installedCount(count: Int) = if (count == 1) "1 title installed" else "$count titles installed"
    const val CAPACITY_UNKNOWN = "Total capacity unknown"
    const val STORAGE_DETAILS = "Storage details"

    const val TAP_HEADLINE = "Your child tapped a missing title"
    const val AUTO_INSTALL_TAPPED = "Always download & install tapped titles for this pen"
    const val PUT_ON_PEN = "Put on pen"
    const val TAP_REVIEW_HEADLINE = "A tapped title needs your review"
    fun tapAmbiguous(audioId: Int, files: Int) =
        "The pen asked for audio ID $audioId, which matches $files files. Pick the right one in the Library — it is never installed automatically."
    fun tapUnknown(audioId: Int) =
        "The pen asked for audio ID $audioId, which isn’t in this phone’s catalog. Refresh the catalog or add the title manually."
    const val OPEN_LIBRARY = "Open Library"
    const val DISMISS = "Dismiss"

    fun waitingHeadline(count: Int, pen: String) =
        if (count == 1) "1 title waiting for $pen" else "$count titles waiting for $pen"
    fun waitingDetail(size: String, conflicts: Int) = when (conflicts) {
        0 -> "$size · No conflicts"
        1 -> "$size · 1 conflict needs review"
        else -> "$size · $conflicts conflicts need review"
    }
    fun installWaiting(count: Int) = "Install $count waiting"
    const val REVIEW = "Review"
    fun waitingOffline(count: Int) =
        if (count == 1) "1 title waiting for the next USB connect" else "$count titles waiting for the next USB connect"
    fun waitingOfflineDetail(pen: String, titles: List<String>) =
        "Plug in $pen to install ${titles.joinToString(", ")} with one tap."

    fun installedTitles(count: Int) = "Installed titles ($count)"
    const val SORT_LARGEST = "Largest"
    const val SORT_NEWEST = "Newest file"
    const val SORT_OLDEST = "Oldest file"
    const val SORT_OLDEST_LONG = "Oldest file date"
    const val NO_TITLES = "No titles on this pen yet."

    const val KIND_BOOK = "Book"
    const val KIND_GAME = "Board game"
    const val KIND_AUDIO = "Audio"
    const val KIND_CUSTOM = "Custom"
    const val KIND_TITLE = "Title"

    // Pen Storage
    fun ofTotal(total: String) = "of $total"
    fun percentAvailable(percent: Int) = "$percent% available"
    const val HONEST_DATES_TITLE = "Honest dates"
    const val HONEST_DATES =
        "File dates show when audio was saved, not when a child last played it. Removing a title saves a verified phone backup first."
    fun titlesOn(pen: String) = "Titles on $pen"
    fun filesCount(count: Int) = if (count == 1) "1 file" else "$count files"
    fun fileDate(date: String) = "File date $date"
    fun connectToRemove(pen: String) = "Connect $pen to remove titles. Files can only be removed while the pen is plugged in."
    fun removeBody(title: String, size: String, sharedWarning: String) =
        "$title\nFrees $size on the pen. Before anything is deleted, a backup is saved on this phone and verified with SHA-256, so you can restore it offline later.$sharedWarning"
    const val PROTECTED = "Protected"
}
