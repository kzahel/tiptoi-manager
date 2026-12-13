package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.AudioRetention
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.R
import io.github.kzahel.tiptoimanager.catalogLanguageName
import io.github.kzahel.tiptoimanager.catalogUnavailableText
import io.github.kzahel.tiptoimanager.p
import io.github.kzahel.tiptoimanager.penLanguageName
import io.github.kzahel.tiptoimanager.t

/**
 * Localized copy for the M3 Library and Title Details screens. Every phrase is an EN/DE/FR/IT
 * string resource resolved through [t]/[p] in the current app language; see [PenCopy].
 */
internal object LibraryCopy {
    /** Title Details: reassurance when adaptation is on, otherwise a warning that the pen may ignore the file. */
    fun languageNote(note: TitleLanguageNote): String {
        val audio = catalogLanguageName(note.audioLanguage)
        val pen = penLanguageName(note.penLanguage) ?: note.penLanguage
        return if (note.adapted) t(R.string.lib_language_adapted_1_s_2_s, audio, pen)
        else t(R.string.lib_language_warning_1_s_2_s, audio, pen)
    }

    // Title Details: per-book audio language
    val AUDIO_LANGUAGE get() = t(R.string.lib_audio_language)
    val AUDIO_LANGUAGE_BODY get() = t(R.string.lib_audio_language_body)
    /** Spoken chip label: the localized language name, plus "on the pen" for the installed one. */
    fun languageVariantDescription(variant: TitleLanguageVariant) =
        if (variant.onPen) installedLanguageDescription(variant.language) else catalogLanguageName(variant.language)

    fun installedLanguageDescription(language: CatalogLanguage) =
        t(R.string.lib_language_variant_on_pen_1_s, catalogLanguageName(language))
    fun switchNotice(offer: LanguageSwitchOffer, pen: String?): String {
        val notice = t(R.string.lib_switch_notice_1_s_2_s_3_s, catalogLanguageName(offer.from.language),
            pen ?: t(R.string.ui_selected_pen), catalogLanguageName(offer.to))
        return if (offer.adapted) t(R.string.ui_two_sentences, notice, t(R.string.lib_switch_adapted)) else notice
    }
    fun switchTo(language: CatalogLanguage) = t(R.string.lib_switch_to_1_s, catalogLanguageName(language))
    fun switchConfirmTitle(language: CatalogLanguage) = t(R.string.lib_switch_confirm_title_1_s, catalogLanguageName(language))
    fun switchConfirmBody(offer: LanguageSwitchOffer, pen: String?, newSize: String) = t(
        R.string.lib_switch_confirm_body_1_s_2_s_3_s_4_s_5_s, catalogLanguageName(offer.from.language), offer.from.file.name,
        pen ?: t(R.string.ui_selected_pen), catalogLanguageName(offer.to), newSize,
    )
    val SWITCH_CONFIRM get() = t(R.string.lib_switch_confirm)

    // Library header and browsing
    val GRID_VIEW get() = t(R.string.lib_grid_view)
    val LIST_VIEW get() = t(R.string.lib_list_view)
    /** Compact catalog codes (`DE + FR`) shown on the pill; the spoken description is localized. */
    fun catalogLanguagesPill(langs: Set<CatalogLanguage>) =
        langs.sortedBy { it.ordinal }.joinToString(" + ") { it.name }
    fun catalogLanguagesDescription(langs: Set<CatalogLanguage>) =
        t(R.string.lib_catalog_languages_description_1_s, langs.sortedBy { it.ordinal }.joinToString(", ") { languageName(it) })
    val FILTER_ALL get() = t(R.string.lib_filter_all)
    val FILTER_ON_PEN get() = t(R.string.lib_filter_on_pen)
    val FILTER_GAMES get() = t(R.string.lib_filter_games)
    val FILTER_BOOKS get() = t(R.string.lib_filter_books)
    val FILTER_QUEUED get() = t(R.string.lib_filter_queued)
    val FILTER_BACKUPS get() = t(R.string.lib_filter_backups)
    fun withCount(label: String, count: Int) = t(R.string.lib_label_count_1_s_2_d, label, count)
    fun resultCount(count: Int) = p(R.plurals.lib_result_count, count, count)
    val CLEAR_SEARCH get() = t(R.string.lib_clear_search)
    val NO_MATCHING_TITLES get() = t(R.string.lib_no_matching_titles)
    val EMPTY_LIBRARY_TITLE get() = t(R.string.ui_load_your_library)
    val EMPTY_LIBRARY_BODY get() = t(R.string.lib_empty_library_body)
    val REFRESHING get() = t(R.string.lib_refreshing)

    // Status badges and card actions
    val BADGE_ON_PEN get() = t(R.string.lib_badge_on_pen)
    fun onPenBadge(language: CatalogLanguage?) =
        if (language == null) BADGE_ON_PEN else t(R.string.ui_dot_1_s_2_s, BADGE_ON_PEN, language.name)
    val BADGE_QUEUED get() = t(R.string.lib_badge_queued)
    val BADGE_BACKUP get() = t(R.string.lib_badge_backup)
    val BADGE_TRANSFERRING get() = t(R.string.lib_badge_transferring)
    fun quickInstall(title: String) = t(R.string.lib_quick_install_1_s, title)
    fun quickQueue(title: String) = t(R.string.lib_quick_queue_1_s, title)

    // Catalog languages
    val CATALOG_LANGUAGES get() = t(R.string.lib_catalog_languages)
    val CATALOG_LANGUAGES_BODY get() = t(R.string.lib_catalog_languages_body)
    fun languageName(lang: CatalogLanguage) = catalogLanguageName(lang)
    fun languageRow(lang: CatalogLanguage) = t(R.string.lib_language_row_1_s_2_s, languageName(lang), lang.code)
    val FEED_LIVE get() = t(R.string.lib_feed_live)
    val FEED_PENDING get() = t(R.string.lib_feed_pending)
    val LAST_LANGUAGE get() = t(R.string.lib_last_language)
    fun catalogFailure(languages: Set<CatalogLanguage>) = catalogUnavailableText(languages)

    // Title Details: primary action area
    fun installingOn(pen: String?) = if (pen != null) t(R.string.lib_installing_on_1_s, pen) else t(R.string.ui_working)
    fun transferAction(action: String, pen: String?) = if (pen != null) t(R.string.ui_dot_1_s_2_s, action, pen) else action
    fun waitingInQueue(position: Int) =
        if (position <= 1) t(R.string.lib_waiting_next) else t(R.string.lib_waiting_position_1_d, position)
    fun installedOn(pen: String?) = if (pen != null) t(R.string.lib_installed_on_1_s, pen) else t(R.string.ui_on_your_pen)
    val INSTALLED_DETAIL get() = t(R.string.lib_installed_detail)
    fun installedOffline(pen: String?) =
        if (pen != null) t(R.string.lib_installed_offline_1_s, pen) else t(R.string.lib_installed_offline)
    val REMOVE_ELLIPSIS get() = t(R.string.lib_remove_ellipsis)
    val SHARED_SUPPORT get() = t(R.string.lib_shared_support)
    val PUT_ON_PEN get() = t(R.string.pen_put_on_pen)
    fun putOnPenSize(size: String) = t(R.string.lib_put_on_pen_1_s, size)
    fun retentionSubtitle(retention: AudioRetention, cached: Boolean) = when {
        cached -> t(R.string.lib_retention_cached)
        retention == AudioRetention.TRANSFER_ONLY -> t(R.string.lib_retention_transfer_only)
        else -> t(R.string.lib_retention_keep)
    }
    fun notEnoughSpace(pen: String?) =
        if (pen != null) t(R.string.lib_not_enough_space_on_1_s, pen) else t(R.string.lib_not_enough_space)
    val NOT_IN_CATALOG get() = t(R.string.lib_not_in_catalog)
    val UNPLUGGED_TITLE get() = t(R.string.lib_unplugged_title)
    fun unpluggedBody(pen: String?) =
        if (pen != null) t(R.string.lib_unplugged_body_1_s, pen) else t(R.string.lib_unplugged_body)
    val NO_PEN_BODY get() = t(R.string.lib_no_pen_body)
    val QUEUE_FOR_NEXT_CONNECT get() = t(R.string.lib_queue_for_next_connect)
    fun queuedFor(pen: String?) = if (pen != null) t(R.string.lib_queued_for_1_s, pen) else BADGE_QUEUED
    fun queuedBody(pen: String?) =
        if (pen != null) t(R.string.lib_queued_body_1_s, pen) else t(R.string.lib_queued_body)
    val REMOVE_FROM_QUEUE get() = t(R.string.lib_remove_from_queue)
    val RESTORE_OFFLINE get() = t(R.string.lib_restore_offline)
    val RESTORE_OFFLINE_BODY get() = t(R.string.lib_restore_offline_body)
    fun removeTitle(pen: String?) =
        if (pen != null) t(R.string.ui_remove_from_1_s, pen) else t(R.string.ui_remove_from_pen)

    // Title Details: hero
    fun editions(count: Int) = p(R.plurals.lib_editions, count, count)
    val ADD_LOCAL_PHOTO get() = t(R.string.lib_add_local_photo)
    val CHANGE_LOCAL_PHOTO get() = t(R.string.lib_change_local_photo)
    val ABOUT get() = t(R.string.lib_about)
    val EDITION_NOT_CHOSEN get() = t(R.string.lib_edition_not_chosen)

    // Multi-pen
    val WHICH_PENS get() = t(R.string.lib_which_pens)
    val WHICH_PENS_BODY get() = t(R.string.lib_which_pens_body)
    val ALL_PENS get() = t(R.string.lib_all_pens)
    val PEN_ON get() = BADGE_ON_PEN
    val PEN_QUEUED get() = BADGE_QUEUED
    val PEN_NOT_SELECTED get() = t(R.string.lib_pen_not_selected)

    // Secondary actions and sheets
    val FILE_DETAILS get() = t(R.string.ui_file_details)
    val PHONE_COPIES get() = t(R.string.ui_phone_copies)
    val EDITIONS_TITLE get() = t(R.string.lib_editions_title)
    val EDITIONS_BODY get() = t(R.string.lib_editions_body)
    fun article(article: String) = t(R.string.ui_article, article)
    val SELECTED get() = t(R.string.lib_selected)

    val FILENAME get() = t(R.string.lib_filename)
    val AUDIO_ID get() = t(R.string.lib_audio_id)
    val CATALOG_VERSION get() = t(R.string.lib_catalog_version)
    val PRODUCT_TYPE get() = t(R.string.lib_product_type)
    val PUBLISHER_ARTICLE get() = t(R.string.lib_publisher_article)
    val ISBN get() = t(R.string.lib_isbn_verified)
    val PAGES get() = t(R.string.lib_pages)
    val FILE_MODIFIED get() = t(R.string.lib_file_modified)
    val BACKUP_SAVED get() = t(R.string.lib_backup_saved)
    val NOT_AVAILABLE get() = t(R.string.lib_not_available)
    val LOADING get() = t(R.string.lib_loading)
    val UNREADABLE get() = t(R.string.msg_unreadable_header)
    val NOT_IN_CATALOG_SHORT get() = t(R.string.lib_not_in_catalog_short)

    val PHONE_COPIES_BODY get() = t(R.string.lib_phone_copies_body)
    val DOWNLOAD_COPY get() = t(R.string.lib_download_copy)
    val BACKUP_COPY get() = t(R.string.lib_backup_copy)
    fun savedSize(size: String) = t(R.string.lib_saved_size_1_s, size)
    fun backupSaved(date: String, size: String) = t(R.string.lib_backup_saved_1_s_2_s, date, size)
    val SAVE_PHONE_COPY get() = t(R.string.lib_save_phone_copy)
    val RESTORE_BACKUP get() = t(R.string.ui_restore_to_pen)
    val DELETE_DOWNLOAD get() = t(R.string.ui_delete_phone_download)
    val DELETE_BACKUPS get() = t(R.string.ui_delete_pen_backups)
    val NO_PHONE_COPIES get() = t(R.string.lib_no_phone_copies)
    val TRANSFER_ONLY_NOTE get() = t(R.string.lib_transfer_only_note)
    fun deleteDownloadBody(title: String, size: String) =
        t(R.string.ui_1_s_2_s_on_this_phone_the_pen_and_pen_backups_are_unchanged, title, size)
    fun deleteBackupsBody(title: String) = t(R.string.lib_delete_backups_body_1_s, title)

    val COVER_PHOTO_TITLE get() = t(R.string.lib_cover_photo_title)
    val COVER_PHOTO_BODY get() = t(R.string.lib_cover_photo_body)
    val CHOOSE_PHOTO get() = t(R.string.lib_choose_photo)
    val REMOVE_PHOTO get() = t(R.string.lib_remove_photo)
    val DONE get() = t(R.string.ui_done)
}
