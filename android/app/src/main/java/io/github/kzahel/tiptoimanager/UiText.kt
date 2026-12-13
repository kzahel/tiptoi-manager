package io.github.kzahel.tiptoimanager

import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.LocaleList

/** In-app language tags offered by More → App language and `res/xml/locales_config.xml`. */
object AppLocales {
    /** Bundled UI translations; English is the source and fallback. `""` follows the system. */
    val SUPPORTED: List<String> = listOf("en", "de", "fr", "it", "nl", "ru")

    /**
     * The supported primary language of a tag such as `it`, `it-IT`, `it_IT` or a comma-separated
     * locale list (first entry wins); `""` for system/unsupported tags.
     */
    fun primary(tag: String?): String {
        val language = tag.orEmpty().substringBefore(',').trim().substringBefore('-').substringBefore('_').lowercase(java.util.Locale.ROOT)
        return language.takeIf { it in SUPPORTED }.orEmpty()
    }
}

/**
 * Resource lookup for UI and background work; stored values stay language independent.
 *
 * Compose screens read localized copy through [t]/[p] (via the `*Copy` objects) as well as
 * `stringResource`. Both follow the in-app language: API 33+ applies per-app locales to the
 * application resources, and older releases resolve a configuration context from the saved tag.
 * Changing the language recreates the activity, so every visible screen recomposes in the new
 * language. Without an initialized application (plain JVM tests) lookups return a stable marker.
 */
object UiText {
    private var application: Context? = null
    @Volatile private var cached: Pair<String, Context>? = null
    fun initialize(context: Context) { application = context.applicationContext; cached = null }
    fun context(base: Context): Context {
        if (Build.VERSION.SDK_INT >= 33) return base
        val language = base.getSharedPreferences("language", Context.MODE_PRIVATE).getString("tag", "") ?: ""
        if (language.isEmpty()) return base
        val config = Configuration(base.resources.configuration)
        config.setLocales(LocaleList.forLanguageTags(language))
        return base.createConfigurationContext(config)
    }
    /** Application resources in the current app language; the pre-33 override context is reused per tag. */
    private fun resources(): Context? {
        val app = application ?: return null
        if (Build.VERSION.SDK_INT >= 33) return app
        val tag = app.getSharedPreferences("language", Context.MODE_PRIVATE).getString("tag", "") ?: ""
        cached?.takeIf { it.first == tag }?.let { return it.second }
        return context(app).also { cached = tag to it }
    }
    fun language(base: Context): String = if (Build.VERSION.SDK_INT >= 33)
        base.getSystemService(LocaleManager::class.java).applicationLocales.toLanguageTags()
        else base.getSharedPreferences("language", Context.MODE_PRIVATE).getString("tag", "") ?: ""
    fun setLanguage(base: Context, tag: String) {
        require(tag.isEmpty() || tag in AppLocales.SUPPORTED)
        if (Build.VERSION.SDK_INT >= 33) base.getSystemService(LocaleManager::class.java).applicationLocales = LocaleList.forLanguageTags(tag)
        else base.getSharedPreferences("language", Context.MODE_PRIVATE).edit().putString("tag", tag).commit()
        cached = null
    }
    fun text(id: Int, vararg args: Any?): String = resources()?.getString(id, *args) ?: "message:$id"
    fun plural(id: Int, count: Int, vararg args: Any?): String = resources()?.resources?.getQuantityString(id, count, *args) ?: "$count"
    fun quantity(id: Int, count: Int): String = resources()?.resources?.getQuantityString(id, count, count) ?: "$count"
}
fun t(id: Int, vararg args: Any?) = UiText.text(id, *args)
fun p(id: Int, count: Int, vararg args: Any?) = UiText.plural(id, count, *args)
fun q(id: Int, count: Int) = UiText.quantity(id, count)

fun taskText(code: String): String = when (code) {
    "Loading local library" -> t(R.string.task_loading_local_library)
    "Reading pen" -> t(R.string.task_reading_pen)
    "Naming pen" -> t(R.string.task_naming_pen)
    "Forgetting pen" -> t(R.string.task_forgetting_pen)
    "Saving pen selection" -> t(R.string.task_saving_pen_selection)
    "Saving book selection" -> t(R.string.task_saving_book_selection)
    "Downloading catalog" -> t(R.string.task_downloading_catalog)
    "Download" -> t(R.string.task_download)
    "Sync" -> t(R.string.task_sync)
    "Install", "Install local" -> t(R.string.task_install)
    "Switch language" -> t(R.string.task_switch_language)
    "Deleting phone download" -> t(R.string.task_deleting_phone_download)
    "Deleting phone backups" -> t(R.string.task_deleting_phone_backups)
    "Clearing phone audio" -> t(R.string.task_clearing_phone_audio)
    "Remove" -> t(R.string.task_remove)
    "Restore" -> t(R.string.task_restore)
    else -> code
}

/** Localized name of a publisher catalog language (capitalized, list-friendly). */
fun catalogLanguageName(language: CatalogLanguage): String = when (language) {
    CatalogLanguage.DE -> t(R.string.catalog_language_de)
    CatalogLanguage.FR -> t(R.string.catalog_language_fr)
    CatalogLanguage.IT -> t(R.string.catalog_language_it)
    CatalogLanguage.NL -> t(R.string.catalog_language_nl)
    CatalogLanguage.RU -> t(R.string.catalog_language_ru)
}

/**
 * Localized name of a pen firmware language from `.tiptoi.log` (`GERMAN` → German); unknown
 * spellings are shown as-is in title case, blank values are `null`.
 */
fun penLanguageName(raw: String?): String? = when (GmeLanguage.canonicalCode(raw)) {
    "de" -> catalogLanguageName(CatalogLanguage.DE)
    "fr" -> catalogLanguageName(CatalogLanguage.FR)
    "it" -> catalogLanguageName(CatalogLanguage.IT)
    "nl" -> catalogLanguageName(CatalogLanguage.NL)
    "ru" -> catalogLanguageName(CatalogLanguage.RU)
    "en" -> t(R.string.pen_language_en)
    else -> GmeLanguage.normalize(raw)?.lowercase(java.util.Locale.ROOT)?.replaceFirstChar { it.titlecase(java.util.Locale.ROOT) }
}

/** Localized notice naming the catalogs that failed to refresh. */
fun catalogUnavailableText(languages: Collection<CatalogLanguage>): String {
    val sorted = languages.distinct().sortedBy { it.ordinal }
    return p(R.plurals.catalog_feeds_unavailable_1_s_2_d, sorted.size, sorted.joinToString(", ", transform = ::catalogLanguageName), sorted.size)
}
