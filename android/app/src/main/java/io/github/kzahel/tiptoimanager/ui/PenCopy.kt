package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.p
import io.github.kzahel.tiptoimanager.penLanguageName
import io.github.kzahel.tiptoimanager.t

/**
 * Localized copy for the M3 Pen screens (Connect wizard, Pen Home, Pen Storage).
 *
 * Every phrase is an Android string resource translated into EN/DE/FR/IT and checked by
 * `scripts/i18n.py check`. Properties are getters over [t]/[p], so they always resolve in the
 * current app language (switching it recreates the activity) and Compose tests can assert the
 * same localized text the screens show.
 */
internal object PenCopy {
    // Connect wizard
    val STEP_PLUG_IN get() = t(R.string.pen_step_plug_in)
    val STEP_ALLOW get() = t(R.string.pen_step_allow)
    val STEP_READY get() = t(R.string.pen_step_ready)
    val PEN_IS_PLUGGED_IN get() = t(R.string.pen_is_plugged_in)
    /** The Android button names, bolded inside [ALLOW_ONE_LINER]. */
    val ALLOW_BUTTON_NAMES get() = t(R.string.pen_allow_button_names)
    val ALLOW_ONE_LINER get() = t(R.string.pen_allow_one_liner_1_s, ALLOW_BUTTON_NAMES)
    val SAF_DIAGRAM_DESCRIPTION get() = t(R.string.pen_saf_diagram_description)
    // Sample drive, folder and file names drawn in the folder-picker diagram; real names, not translated.
    const val SAF_DRIVE = "TIPTOI"
    const val SAF_FOLDER = "system"
    const val SAF_FILE_1 = "Sample_forest.gme"
    const val SAF_FILE_2 = "Sample_space.gme"
    val SAF_CALLOUT get() = t(R.string.pen_saf_callout)
    val SAF_ALLOW get() = t(R.string.pen_saf_allow)
    val CABLE_POWER_NOTE get() = t(R.string.pen_cable_power_note)
    val NOT_A_PEN get() = t(R.string.pen_not_a_pen)
    fun readySummary(titles: Int, free: String?) =
        listOfNotNull(installedCount(titles), free?.let { t(R.string.ui_1_s_free, it) }).joinToString(" · ")

    // Pen Home
    val MY_PEN get() = t(R.string.pen_my_pen)
    val CONNECTION_GUIDE get() = t(R.string.pen_connection_guide)
    val WELCOME_TITLE get() = t(R.string.pen_welcome_title)
    val RENAME get() = t(R.string.pen_rename)
    val SWITCH_PEN get() = t(R.string.pen_switch_pen)
    val CONNECTED get() = t(R.string.pen_connected)
    val OFFLINE get() = t(R.string.pen_offline)
    fun disconnectedLastSeen(date: String) = t(R.string.pen_disconnected_last_seen_1_s, date)
    fun lastSeen(date: String) = t(R.string.pen_last_seen_1_s, date)
    fun percentFree(percent: Int) = t(R.string.pen_percent_free_1_d, percent)
    fun moreTitlesFit(count: Int) = p(R.plurals.pen_more_titles_fit, count, count)
    fun installedCount(count: Int) = p(R.plurals.pen_titles_installed, count, count)
    val CAPACITY_UNKNOWN get() = t(R.string.pen_capacity_unknown)
    /** `Pen language: German`, or `null` when `.tiptoi.log` has no language. */
    fun penLanguage(raw: String?): String? = penLanguageName(raw)?.let { t(R.string.pen_language_1_s, it) }
    val STORAGE_DETAILS get() = t(R.string.pen_storage_details)

    val TAP_HEADLINE get() = t(R.string.pen_tap_headline)
    val AUTO_INSTALL_TAPPED get() = t(R.string.pen_auto_install_tapped)
    val PUT_ON_PEN get() = t(R.string.pen_put_on_pen)
    val TAP_REVIEW_HEADLINE get() = t(R.string.pen_tap_review_headline)
    fun tapAmbiguous(audioId: Int, files: Int) = p(R.plurals.pen_tap_ambiguous, files, audioId, files)
    fun tapUnknown(audioId: Int) = t(R.string.pen_tap_unknown_1_d, audioId)
    val OPEN_LIBRARY get() = t(R.string.pen_open_library)
    val DISMISS get() = t(R.string.pen_dismiss)

    fun waitingHeadline(count: Int, pen: String) = p(R.plurals.pen_waiting_headline, count, count, pen)
    fun waitingDetail(size: String, conflicts: Int) =
        if (conflicts == 0) t(R.string.pen_waiting_no_conflicts_1_s, size)
        else p(R.plurals.pen_waiting_conflicts, conflicts, conflicts, size)
    fun installWaiting(count: Int) = p(R.plurals.pen_install_waiting, count, count)
    val REVIEW get() = t(R.string.pen_review)
    fun waitingOffline(count: Int) = p(R.plurals.pen_waiting_offline, count, count)
    fun waitingOfflineDetail(pen: String, titles: List<String>) =
        t(R.string.pen_waiting_offline_detail_1_s_2_s, pen, titles.joinToString(", "))

    fun installedTitles(count: Int) = t(R.string.pen_installed_titles_1_d, count)
    val SORT_LARGEST get() = t(R.string.pen_sort_largest)
    val SORT_NEWEST get() = t(R.string.pen_sort_newest)
    val SORT_OLDEST get() = t(R.string.pen_sort_oldest)
    val SORT_OLDEST_LONG get() = t(R.string.pen_sort_oldest_long)
    val NO_TITLES get() = t(R.string.pen_no_titles)

    val KIND_BOOK get() = t(R.string.kind_book)
    val KIND_GAME get() = t(R.string.kind_game)
    val KIND_AUDIO get() = t(R.string.kind_audio)
    val KIND_CUSTOM get() = t(R.string.kind_custom)
    val KIND_TITLE get() = t(R.string.kind_title)

    // Pen Storage
    fun ofTotal(total: String) = t(R.string.pen_of_total_1_s, total)
    fun percentAvailable(percent: Int) = t(R.string.pen_percent_available_1_d, percent)
    val HONEST_DATES_TITLE get() = t(R.string.pen_honest_dates_title)
    val HONEST_DATES get() = t(R.string.pen_honest_dates)
    fun titlesOn(pen: String) = t(R.string.pen_titles_on_1_s, pen)
    fun filesCount(count: Int) = p(R.plurals.pen_files_count, count, count)
    fun fileDate(date: String) = t(R.string.pen_file_date_1_s, date)
    fun connectToRemove(pen: String) = t(R.string.pen_connect_to_remove_1_s, pen)
    fun removeBody(title: String, size: String, sharedWarning: String) =
        t(R.string.pen_remove_body_1_s_2_s_3_s, title, size, sharedWarning)
    val PROTECTED get() = t(R.string.pen_protected)
}
