package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.AudioRetention
import io.github.kzahel.tiptoimanager.CatalogLanguage

/**
 * Interim English copy for the M3 Library and Title Details screens that has no string
 * resource yet. Existing localized resources (`ui_load_catalog`, `ui_refresh_catalog`,
 * `ui_search_titles_or_ids`, `ui_file_details`, `ui_phone_copies`, `ui_age_range`, …) are used
 * through `stringResource`. Only new phrases live here so the Slice 6 EN/DE/FR/IT expansion can
 * move them into resources in one place without breaking `scripts/i18n.py check` meanwhile.
 */
internal object LibraryCopy {
    // Library header and browsing
    const val GRID_VIEW = "Grid view"
    const val LIST_VIEW = "List view"
    fun catalogLanguagesPill(langs: Set<CatalogLanguage>) =
        langs.sortedBy { it.ordinal }.joinToString(" + ") { it.name }
    fun catalogLanguagesDescription(langs: Set<CatalogLanguage>) =
        "Catalog languages: ${langs.sortedBy { it.ordinal }.joinToString(", ") { languageName(it) }}"
    const val FILTER_ALL = "All"
    const val FILTER_ON_PEN = "On pen"
    const val FILTER_GAMES = "Board Games"
    const val FILTER_BOOKS = "Books"
    const val FILTER_QUEUED = "Queued"
    const val FILTER_BACKUPS = "Backups"
    fun withCount(label: String, count: Int) = "$label ($count)"
    fun resultCount(count: Int) = if (count == 1) "1 title" else "$count titles"
    const val CLEAR_SEARCH = "Clear search"
    const val NO_MATCHING_TITLES = "No matching titles."
    const val EMPTY_LIBRARY_TITLE = "Load your library"
    const val EMPTY_LIBRARY_BODY =
        "Download the publisher’s catalog once to browse every title with covers. Your pens and phone copies are not sent anywhere."
    const val REFRESHING = "Refreshing catalog…"
    const val METADATA_NOTICE_TITLE = "Book details unavailable"

    // Status badges and card actions
    const val BADGE_ON_PEN = "On pen"
    const val BADGE_QUEUED = "Queued"
    const val BADGE_BACKUP = "Backup"
    const val BADGE_TRANSFERRING = "Transferring"
    fun quickInstall(title: String) = "Put $title on pen"
    fun quickQueue(title: String) = "Queue $title for next connect"

    // Catalog languages
    const val CATALOG_LANGUAGES = "Catalog languages"
    const val CATALOG_LANGUAGES_BODY =
        "Which publisher catalogs to browse. This is independent of the app’s display language."
    fun languageName(lang: CatalogLanguage) = when (lang) {
        CatalogLanguage.DE -> "German"
        CatalogLanguage.FR -> "French"
        CatalogLanguage.IT -> "Italian"
    }
    fun languageRow(lang: CatalogLanguage) = "${languageName(lang)} (${lang.code})"
    const val FEED_LIVE = "Live"
    const val FEED_PENDING = "Publisher feed pending"
    const val LAST_LANGUAGE = "Keep at least one catalog language selected."
    fun pendingNotice(pending: List<CatalogLanguage>) =
        "${pending.joinToString(" and ") { languageName(it) }} publisher ${if (pending.size == 1) "feed isn’t" else "feeds aren’t"} live yet. " +
            "German titles stay listed while German is selected."
    const val LIVE_HIDDEN_NOTICE =
        "No live catalog is selected, so publisher titles are hidden. Custom files on your pen still show. Select German to browse the catalog."
    const val CHANGE = "Change"

    // Title Details: primary action area
    fun installingOn(pen: String?) = if (pen != null) "Installing on $pen…" else "Working…"
    fun transferAction(action: String, pen: String?) = if (pen != null) "$action · $pen" else action
    fun waitingInQueue(position: Int) = if (position <= 1) "Waiting — next in queue" else "Waiting — #$position in queue"
    fun installedOn(pen: String?) = if (pen != null) "Installed on $pen" else "On your pen"
    const val INSTALLED_DETAIL = "Ready to play · Read-back verified"
    fun installedOffline(pen: String?) = "Saved inventory${pen?.let { " of $it" }.orEmpty()} · Connect the pen to remove it"
    const val REMOVE_ELLIPSIS = "Remove…"
    const val SHARED_SUPPORT = "Shared support file — protected from removal"
    const val PUT_ON_PEN = "Put on pen"
    fun putOnPenSize(size: String) = "Put on pen ($size)"
    fun retentionSubtitle(retention: AudioRetention, cached: Boolean) = when {
        cached -> "Installs from this phone’s saved copy with SHA-256 read-back verification."
        retention == AudioRetention.TRANSFER_ONLY -> "Transfer only: downloads, installs and verifies in one step. No phone copy is kept."
        else -> "Keep downloads: saves a reusable phone copy, then installs with SHA-256 read-back verification."
    }
    fun notEnoughSpace(pen: String?) = "This title may not fit${pen?.let { " on $it" }.orEmpty()}. Free some space first."
    const val NOT_IN_CATALOG = "This file isn’t in the publisher catalog, so it can’t be downloaded. Restore it from a phone backup or install a .gme file from More."
    const val UNPLUGGED_TITLE = "Pen isn’t plugged in"
    fun unpluggedBody(pen: String?) =
        "Queue it now and install it with one tap when you connect${pen?.let { " $it" }.orEmpty()}."
    const val NO_PEN_BODY = "Connect your pen once so the app can recognize it. Then titles can be queued while it’s unplugged."
    const val QUEUE_FOR_NEXT_CONNECT = "Queue for next connect"
    fun queuedFor(pen: String?) = if (pen != null) "Queued for $pen" else "Queued"
    fun queuedBody(pen: String?) =
        "It will be ready for one-tap install as soon as you plug in${pen?.let { " $it" } ?: " your pen"}."
    const val REMOVE_FROM_QUEUE = "Remove from queue"
    const val RESTORE_OFFLINE = "Restore to pen (Offline)"
    const val RESTORE_OFFLINE_BODY = "A verified backup of this title is saved on this phone, so no download is needed."
    fun removeTitle(pen: String?) = if (pen != null) "Remove from $pen?" else "Remove from pen?"

    // Title Details: hero
    fun editions(count: Int) = "$count editions"
    const val ADD_LOCAL_PHOTO = "Add local photo cover"
    const val CHANGE_LOCAL_PHOTO = "Change local photo cover"
    const val ABOUT = "About this title"
    const val EDITION_NOT_CHOSEN = "Several editions share this audio file. Choose yours to see its description."

    // Multi-pen
    const val WHICH_PENS = "Which pens should have this title?"
    const val WHICH_PENS_BODY = "Checked pens get it on their next connect."
    const val ALL_PENS = "All pens"
    const val PEN_ON = "On pen"
    const val PEN_QUEUED = "Queued"
    const val PEN_NOT_SELECTED = "Not selected"

    // Secondary actions and sheets
    const val FILE_DETAILS = "File details"
    const val PHONE_COPIES = "Phone copies"
    const val EDITIONS_TITLE = "Choose your edition"
    const val EDITIONS_BODY =
        "The pen plays the same audio for each of these printed editions. Your choice only changes the cover and details shown here."
    fun article(article: String) = "Article $article"
    const val SELECTED = "Selected"

    const val FILENAME = "Filename"
    const val AUDIO_ID = "Audio ID"
    const val CATALOG_VERSION = "Catalog version"
    const val PRODUCT_TYPE = "Product type"
    const val PUBLISHER_ARTICLE = "Publisher article"
    const val ISBN = "ISBN (verified)"
    const val PAGES = "Pages"
    const val FILE_MODIFIED = "Pen file modified"
    const val BACKUP_SAVED = "Phone backup saved"
    const val NOT_AVAILABLE = "Not available"
    const val LOADING = "Loading…"
    const val UNREADABLE = "Unreadable header"
    const val NOT_IN_CATALOG_SHORT = "Not in catalog"

    const val PHONE_COPIES_BODY = "Audio saved on this phone. Deleting a phone copy never changes the pen."
    const val DOWNLOAD_COPY = "Phone download"
    const val BACKUP_COPY = "Verified pen backup"
    fun savedSize(size: String) = "$size on this phone"
    fun backupSaved(date: String, size: String) = "Saved $date · $size"
    const val SAVE_PHONE_COPY = "Save a phone copy"
    const val RESTORE_BACKUP = "Restore to pen"
    const val DELETE_DOWNLOAD = "Delete phone download"
    const val DELETE_BACKUPS = "Delete pen backups"
    const val NO_PHONE_COPIES = "No copies of this title are saved on this phone."
    const val TRANSFER_ONLY_NOTE = "Transfer only is on, so new downloads aren’t kept. Change it in More."
    fun deleteDownloadBody(title: String, size: String) = "$title\n$size on this phone. The pen and pen backups are unchanged."
    fun deleteBackupsBody(title: String) =
        "$title\nDeleted backups can’t be restored. The pen and phone downloads are unchanged."

    const val COVER_PHOTO_TITLE = "Local cover photo"
    const val COVER_PHOTO_BODY =
        "Pick a photo of your printed book or custom print-out. It stays only on this phone: it is never uploaded or copied to a pen."
    const val CHOOSE_PHOTO = "Choose photo"
    const val REMOVE_PHOTO = "Remove photo"
    const val DONE = "Done"
}
