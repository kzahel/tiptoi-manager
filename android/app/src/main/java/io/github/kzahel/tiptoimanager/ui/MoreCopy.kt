package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.p
import io.github.kzahel.tiptoimanager.t

/*
 * Localized copy for the app frame, Sync Review, More and Help & about. Every phrase is an
 * EN/DE/FR/IT string resource resolved through `t`/`p` in the current app language; see PenCopy.
 */

internal object AppCopy {
    val TAB_PEN get() = t(R.string.app_tab_pen)
    /** `ui_library` is the legacy all-caps drawer section header, so tabs and titles use this. */
    val TAB_LIBRARY get() = t(R.string.app_tab_library)
    val TAB_MORE get() = t(R.string.app_tab_more)
    val WAIT_FOR_TRANSFER get() = t(R.string.app_wait_for_transfer)
    val COVER_SAVED get() = t(R.string.app_cover_saved)
    val COVER_REMOVED get() = t(R.string.app_cover_removed)
    fun coverFailed(detail: String?) =
        if (detail != null) t(R.string.app_cover_failed_1_s, detail) else t(R.string.app_cover_failed)
    val DRIVE_SHEET_BODY get() = t(R.string.app_drive_sheet_body)
}

internal object SyncCopy {
    fun title(pen: String) = t(R.string.sync_title_1_s, pen)
    val ADDITIONS get() = t(R.string.sync_additions)
    fun additionsSummary(count: Int, size: String) = p(R.plurals.sync_additions_summary, count, count, size)
    fun alreadyInstalled(count: Int) = p(R.plurals.sync_already_installed, count, count)
    val CONFLICTS get() = t(R.string.sync_conflicts)
    val CONFLICT_FILENAME get() = t(R.string.sync_conflict_filename)
    val CONFLICT_LEGACY get() = t(R.string.sync_conflict_legacy)
    val CONFLICT_SELECTION get() = t(R.string.sync_conflict_selection)
    val EXTRA_SAFE_TITLE get() = t(R.string.sync_extra_safe_title)
    fun extraSafe(count: Int) =
        if (count == 0) t(R.string.sync_extra_safe_none) else p(R.plurals.sync_extra_safe, count, count)
    fun syncButton(count: Int) = p(R.plurals.sync_button, count, count)
    fun spaceLine(free: String?, needed: String) =
        if (free == null) t(R.string.sync_space_unknown_1_s, needed) else t(R.string.sync_space_line_1_s_2_s, needed, free)
    fun downloadsNeeded(count: Int) =
        if (count == 0) t(R.string.sync_ready_offline_all) else p(R.plurals.sync_downloads_needed, count, count)
    fun blocked(block: SyncBlock, pen: String): String? = when (block) {
        SyncBlock.NONE -> null
        SyncBlock.DEMO -> t(R.string.sync_blocked_demo)
        SyncBlock.NOTHING_TO_ADD -> null
        SyncBlock.OFFLINE -> t(R.string.sync_blocked_offline_1_s, pen)
        SyncBlock.OTHER_PEN_CONNECTED -> t(R.string.sync_blocked_other_pen_1_s, pen)
        SyncBlock.NOT_SELECTED -> t(R.string.sync_blocked_not_selected_1_s, pen)
        SyncBlock.UNVERIFIED_SERIAL -> t(R.string.sync_blocked_unverified)
        SyncBlock.SESSION_CHANGED -> t(R.string.sync_blocked_session_changed)
        SyncBlock.CONFLICTS -> t(R.string.sync_blocked_conflicts)
        SyncBlock.NOT_ENOUGH_SPACE -> t(R.string.sync_blocked_space_1_s, pen)
        SyncBlock.BUSY -> t(R.string.sync_blocked_busy)
    }
    val READY_OFFLINE_SHORT get() = t(R.string.ui_ready_offline)
    val SHARED_ID get() = t(R.string.sync_shared_id)
}

internal object MoreCopy {
    val TITLE get() = AppCopy.TAB_MORE
    val SECTION_AUTO get() = t(R.string.more_section_auto)
    fun autoForPen(pen: String) = t(R.string.more_auto_for_1_s, pen)
    val AUTO_QUEUED get() = t(R.string.more_auto_queued)
    val AUTO_TAPPED get() = t(R.string.more_auto_tapped)
    val AUTO_EXPLAINER get() = t(R.string.more_auto_explainer)
    val AUTO_NO_PEN get() = t(R.string.more_auto_no_pen)
    val SECTION_CATALOG get() = t(R.string.more_section_catalog)
    val CATALOG_LANGUAGES get() = t(R.string.lib_catalog_languages)
    val ADAPT_LANGUAGE get() = t(R.string.more_adapt_language)
    val ADAPT_LANGUAGE_NOTE get() = t(R.string.more_adapt_language_note)
    val APPEARANCE get() = t(R.string.more_appearance)
    val THEME_SYSTEM get() = t(R.string.more_theme_system)
    val THEME_LIGHT get() = t(R.string.more_theme_light)
    val THEME_DARK get() = t(R.string.more_theme_dark)
    val LANGUAGE_SHEET_BODY get() = t(R.string.more_language_sheet_body)
    val SECTION_STORAGE get() = t(R.string.more_section_storage)
    val RETENTION_TRANSFER_ONLY get() = t(R.string.label_transfer_only)
    val RETENTION_KEEP get() = t(R.string.label_keep_downloads)
    val RETENTION_SHEET_BODY get() = t(R.string.more_retention_sheet_body)
    fun usageLine(downloads: String, backups: String) = t(R.string.more_usage_1_s_2_s, downloads, backups)
    val BACKUPS get() = t(R.string.more_backups)
    val NO_BACKUPS get() = t(R.string.more_no_backups)
    fun backupLine(size: String, date: String, revisions: Int): String {
        val line = t(R.string.more_backup_line_1_s_2_s, size, date)
        return if (revisions > 1) t(R.string.ui_dot_1_s_2_s, line, p(R.plurals.more_backup_copies, revisions, revisions)) else line
    }
    val ON_PEN get() = t(R.string.lib_badge_on_pen)
    val RESTORE_TO_PEN get() = t(R.string.ui_restore_to_pen)
    val DELETE_BACKUP get() = t(R.string.more_delete_backup)
    val CLEAR_DOWNLOADS_NOTE get() = t(R.string.more_clear_downloads_note)
    val CLEAR_ALL_NOTE get() = t(R.string.more_clear_all_note)
    val SECTION_TOOLS get() = t(R.string.more_section_tools)
    val CUSTOM_GME get() = t(R.string.more_custom_gme)
    val CUSTOM_GME_NEEDS_PEN get() = t(R.string.more_custom_gme_needs_pen)
    val FORGET_PEN get() = t(R.string.more_forget_pen)
    val FORGET_NEEDS_DISCONNECT get() = t(R.string.more_forget_needs_disconnect)
    val FORGET_NOTE get() = t(R.string.more_forget_note)
    val DEMO_MODE get() = t(R.string.more_demo_mode)
    val DEMO_NOTE get() = t(R.string.more_demo_note)
    val HELP get() = t(R.string.label_help_about)
    val BUSY_NOTE get() = t(R.string.more_busy_note)
    // Local GME confirmation
    val LOCAL_TITLE get() = t(R.string.more_local_title)
    val LOCAL_AUDIO_ID get() = t(R.string.lib_audio_id)
    val LOCAL_SIZE get() = t(R.string.more_local_size)
    val LOCAL_DESTINATION get() = t(R.string.more_local_destination)
    val LOCAL_NOT_OVERWRITE_OK get() = t(R.string.more_local_not_overwrite_ok)
    val LOCAL_EXISTS get() = t(R.string.more_local_exists)
    val LOCAL_BAD_NAME get() = t(R.string.more_local_bad_name)
    val LOCAL_NO_SPACE get() = t(R.string.more_local_no_space)
    val LOCAL_FAILED get() = t(R.string.more_local_failed)
    val LOCAL_VERIFY_NOTE get() = t(R.string.more_local_verify_note)
    val UNKNOWN get() = t(R.string.ui_unknown)
}

internal object HelpCopy {
    val PRIVACY_TITLE get() = t(R.string.help_privacy_title)
    val PRIVACY_BODY get() = t(R.string.help_privacy_body)
    val LICENSES_TITLE get() = t(R.string.ui_open_source_licenses)
    val SETUP_TITLE get() = t(R.string.help_setup_title)
}
