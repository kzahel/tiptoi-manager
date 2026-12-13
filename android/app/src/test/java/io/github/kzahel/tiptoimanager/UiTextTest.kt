package io.github.kzahel.tiptoimanager

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

class UiTextTest {
    @Test fun parsesSupportedAppLanguages() {
        assertEquals(listOf("en", "de", "fr", "it", "nl", "ru"), AppLocales.SUPPORTED)
        assertEquals("it", AppLocales.primary("it"))
        assertEquals("it", AppLocales.primary("it-IT"))
        assertEquals("it", AppLocales.primary("it_CH"))
        assertEquals("it", AppLocales.primary(" IT-it ,de-DE"))
        assertEquals("de", AppLocales.primary("de-AT,it"))
        assertEquals("fr", AppLocales.primary("fr"))
        assertEquals("nl", AppLocales.primary("nl-NL"))
        assertEquals("nl", AppLocales.primary("nl_BE"))
        assertEquals("ru", AppLocales.primary("ru-RU"))
        assertEquals("en", AppLocales.primary("en-GB"))
        assertEquals("", AppLocales.primary("es-ES"))
        assertEquals("", AppLocales.primary(""))
        assertEquals("", AppLocales.primary(null))
    }

    @Test fun withoutAnApplicationLookupsReturnAStableMarker() {
        assertEquals("message:${R.string.pen_my_pen}", t(R.string.pen_my_pen))
        assertEquals("3", p(R.plurals.pen_titles_installed, 3, 3))
    }

    /** Every advertised app language ships a complete catalog and is listed in the Android locale config. */
    @Test fun everySupportedLanguageHasAResourceCatalogAndLocaleConfigEntry() {
        val res = listOf(File("src/main/res"), File("app/src/main/res")).first { it.isDirectory }
        val source = names(File(res, "values/strings.xml"), sourceOnly = true)
        AppLocales.SUPPORTED.filter { it != "en" }.forEach { tag ->
            assertEquals("values-$tag", source, names(File(res, "values-$tag/strings.xml"), sourceOnly = false))
        }
        val config = File(res, "xml/locales_config.xml").readText()
        AppLocales.SUPPORTED.forEach { tag -> assertTrue(tag, config.contains("android:name=\"$tag\"")) }
    }

    private fun names(file: File, sourceOnly: Boolean): Set<String> {
        val document = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file)
        val root = document.documentElement
        return (0 until root.childNodes.length).map { root.childNodes.item(it) }
            .filterIsInstance<org.w3c.dom.Element>()
            .filterNot { sourceOnly && it.getAttribute("translatable") == "false" }
            .map { it.getAttribute("name") }.toSet()
    }
}
