package io.github.kzahel.tiptoimanager.ui

import android.content.Context
import android.view.KeyEvent
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import io.github.kzahel.tiptoimanager.CatalogLanguage
import io.github.kzahel.tiptoimanager.MainActivity
import io.github.kzahel.tiptoimanager.ManagerApp
import io.github.kzahel.tiptoimanager.PenSessionStore
import io.github.kzahel.tiptoimanager.PenStorage
import io.github.kzahel.tiptoimanager.PublisherUrls
import io.github.kzahel.tiptoimanager.VirtualPenController
import io.github.kzahel.tiptoimanager.sha256
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** MainActivity, Compose navigation, cached catalog loading and real SAF scans of a disposable pen. */
@RunWith(AndroidJUnit4::class)
class VirtualPenLanguageSwitchE2eTest {
    @get:Rule(order = 0) val locale = AppLocaleRule("en")
    @get:Rule(order = 1) val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val app get() = instrumentation.targetContext.applicationContext as ManagerApp
    private val preferences get() = app.getSharedPreferences("manager", Context.MODE_PRIVATE)
    private val originals = mutableMapOf<File, ByteArray?>()
    private var originalPreferences: Map<String, String?>? = null
    private var originalLanguages = CatalogLanguage.DEFAULT
    private var originalDemo = false
    private var fixtureProfileId: String? = null
    private var fixtureBackup: File? = null

    @Before fun seedCatalogsAndAttachPen() {
        compose.waitUntil(20_000) { !app.busy }
        check(app.pen == null) { "Run the virtual-pen test without a connected pen." }
        originalDemo = app.demoMode
        originalLanguages = app.catalogLanguages.value
        originalPreferences = listOf("tree", "selectedProfile", PenSessionStore.CATALOG_LANGUAGES,
            PenSessionStore.AUTO_CATALOG_LANGUAGES).associateWith { preferences.getString(it, null) }
        for (language in CatalogLanguage.entries) {
            for (file in listOf(catalogFile(language), validatorFile(language))) {
                originals[file] = file.takeIf { it.isFile }?.readBytes()
            }
        }
        // Give the fixture a fresh offline cache so startup/foreground rechecks need no network.
        seed(CatalogLanguage.DE, GERMAN_FILE, GERMAN_TITLE)
        seed(CatalogLanguage.FR, FRENCH_FILE, FRENCH_TITLE)
        app.library.load(CatalogLanguage.DEFAULT)
        compose.runOnUiThread { app.setCatalogLanguages(CatalogLanguage.DEFAULT) }
        for (language in CatalogLanguage.entries - setOf(CatalogLanguage.DE, CatalogLanguage.FR)) {
            catalogFile(language).delete()
            validatorFile(language).delete()
        }
        app.library.load(CatalogLanguage.DEFAULT)
        val tree = VirtualPenController.attachPen(ROOT, metadata(), mapOf(GERMAN_FILE to gme("GERMAN")),
            freeBytesOverride = 64L * 1024 * 1024)
        compose.runOnUiThread {
            app.setDemo(false)
            assertTrue(app.selectTree(tree))
        }
        compose.waitUntil(10_000) { !app.busy && app.viewedPen?.files?.singleOrNull()?.name == GERMAN_FILE }
        fixtureProfileId = checkNotNull(app.viewedProfile?.id)
        // The JVM suite covers automatic installs. Keep them disabled while checking the review UI.
        app.penSession.editProfiles { setAutoInstallTapped(checkNotNull(fixtureProfileId), false) }
    }

    @After fun cleanUp() {
        val saved = originalPreferences ?: return
        var watchStopped = false
        try {
            compose.waitUntil(20_000) { !app.busy }
            compose.runOnUiThread {
                app.stopConnectionWatch()
                watchStopped = true
                val testTree = app.tree?.authority == "${app.packageName}.virtualpen" &&
                    app.tree?.lastPathSegment == ROOT
                if (testTree) app.penSession.clearConnection()
                val profileId = fixtureProfileId ?: app.knownProfiles.firstOrNull {
                    it.tree.endsWith("/tree/$ROOT")
                }?.id
                if (profileId != null) app.penSession.editProfiles { forget(profileId) }
                app.penSession.setCatalogLanguages(originalLanguages)
                val editor = preferences.edit()
                for ((key, value) in saved) {
                    if (value == null) editor.remove(key) else editor.putString(key, value)
                }
                check(editor.commit())
                app.penSession.load()
                app.setDemo(originalDemo)
            }
        } finally {
            try {
                VirtualPenController.reset()
                fixtureBackup?.let { check(it.deleteRecursively()) }
                app.backups.load()
                app.phoneStorage.updateUsage()
                for ((file, previous) in originals) {
                    if (previous == null) file.delete() else file.writeBytes(previous)
                }
                app.library.load(originalLanguages)
            } finally {
                if (watchStopped) compose.runOnUiThread { app.startConnectionWatch() }
            }
        }
    }

    @Test fun libraryOpensTheInstalledFrenchVariantAfterReplugAndPenHomeHasNoStaleTap() {
        selectTab(TopTab.LIBRARY)
        assertSingleLibraryCard()
        node(LibraryTags.card(BOOK_KEY)).assert(hasText(GERMAN_TITLE)).performClick()
        node(LibraryTags.DETAIL_TITLE).assertTextEquals(GERMAN_TITLE)
        node(LibraryTags.COVER_PAGER).assertIsDisplayed()
        node(LibraryTags.COVER_LANGUAGE).assertTextEquals("DE")
        languageChip(CatalogLanguage.DE).assertIsSelected()
        languageChip(CatalogLanguage.FR).assertIsNotSelected()
        node(LibraryTags.COVER_PAGER).performScrollTo().performTouchInput { swipeLeft() }
        node(LibraryTags.DETAIL_TITLE).assertTextEquals(FRENCH_TITLE)
        node(LibraryTags.COVER_LANGUAGE).assertTextEquals("FR")
        languageChip(CatalogLanguage.FR).assertIsSelected().assertContentDescriptionEquals("French")
        languageChip(CatalogLanguage.DE).assertIsNotSelected().assertContentDescriptionEquals("German · on the pen").performClick()
        node(LibraryTags.DETAIL_TITLE).assertTextEquals(GERMAN_TITLE)
        node(LibraryTags.COVER_LANGUAGE).assertTextEquals("DE")
        back()

        // Simulate the switch's verified DE backup before mounting the adapted FR fixture.
        val germanPen = checkNotNull(app.viewedPen)
        val backup = PenStorage(app.contentResolver).remove(germanPen, germanPen.files.single(), app.backups.directory) { _, _ -> }
        fixtureBackup = backup.directory
        app.backups.load()
        app.phoneStorage.updateUsage()
        VirtualPenController.detach(ROOT)
        compose.waitUntil(10_000) { app.pen == null }
        VirtualPenController.attachPen(ROOT, metadata(), mapOf(FRENCH_FILE to gme(null)),
            freeBytesOverride = 64L * 1024 * 1024,
            systemFiles = mapOf("download.log" to byteArrayOf(0x12, 0x01)))
        compose.runOnUiThread { app.refreshPen() }
        compose.waitUntil(10_000) { !app.busy && app.viewedPen?.files?.singleOrNull()?.name == FRENCH_FILE }
        val frenchPen = checkNotNull(app.viewedPen)
        assertEquals(listOf(AUDIO_ID), frenchPen.pendingTapAudioIds)
        assertNull(frenchPen.files.single().language)

        assertSingleLibraryCard()
        compose.onNodeWithText("On pen · FR", useUnmergedTree = true).assertIsDisplayed()
        node(LibraryTags.card(BOOK_KEY)).assert(hasText(GERMAN_TITLE)).performClick()
        node(LibraryTags.DETAIL_TITLE).assertTextEquals(FRENCH_TITLE)
        node(LibraryTags.COVER_LANGUAGE).assertTextEquals("FR")
        node(LibraryTags.INSTALLED_CARD).performScrollTo().assertIsDisplayed()
        languageChip(CatalogLanguage.FR).assertIsSelected().assertContentDescriptionEquals("French · on the pen")
        languageChip(CatalogLanguage.DE).assertIsNotSelected().assertContentDescriptionEquals("German")
        back()

        selectTab(TopTab.PEN)
        node(PenScreenTags.PEN_HOME).assertIsDisplayed()
        assertTrue(app.pendingTapRequests.isEmpty())
        node(PenScreenTags.TAP_CARD).assertDoesNotExist()
        node(PenScreenTags.TAP_REVIEW_CARD).assertDoesNotExist()
        compose.onNode(hasScrollToIndexAction()).performScrollToNode(hasTestTag(PenScreenTags.INSTALLED_SEARCH))
        node(PenScreenTags.INSTALLED_SEARCH).performTextInput("entdecken")
        compose.onNode(hasScrollToIndexAction()).performScrollToNode(hasTestTag(PenScreenTags.titleRow(FRENCH_FILE)))
        node(PenScreenTags.titleRow(FRENCH_FILE)).assertIsDisplayed().performClick()
        node(LibraryTags.DETAIL_TITLE).assertTextEquals(FRENCH_TITLE)
        node(LibraryTags.COVER_LANGUAGE).assertTextEquals("FR")
    }

    private fun node(tag: String) = compose.onNodeWithTag(tag)
    private fun languageChip(language: CatalogLanguage) = node(LibraryTags.languageVariant(language)).performScrollTo()
    private fun selectTab(tab: TopTab) { node(PenTags.tab(tab)).performClick() }

    private fun assertSingleLibraryCard() {
        node(LibraryTags.GRID).assertIsDisplayed()
        val card = SemanticsMatcher("Library card") {
            it.config.getOrNull(SemanticsProperties.TestTag)?.startsWith("library-card-") == true
        }
        compose.onAllNodes(card).assertCountEquals(1)
    }

    private fun back() {
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitForIdle()
    }

    private fun catalogFile(language: CatalogLanguage) = File(app.filesDir, "catalog-v1-${language.code}.json")
    private fun validatorFile(language: CatalogLanguage) = File(app.filesDir, "catalog-v1-meta-${language.code}.json")

    private fun seed(language: CatalogLanguage, filename: String, title: String) {
        val payload = """{"schemaVersion":1,"locale":"${language.code}","files":[
          {"audioId":$AUDIO_ID,"filename":"$filename","version":"1","sizeBytes":$FILE_SIZE,
           "url":"https://files.tiptoi.ravensburger.cloud/applications/$filename"}
        ],"products":[{"article":"${27401 + language.ordinal}","title":"$title","files":[{"filename":"$filename"}]}]}""".toByteArray()
        catalogFile(language).writeBytes(payload)
        validatorFile(language).writeText(JSONObject()
            .put("url", PublisherUrls.catalogIndexUrl(language))
            .put("sha256", sha256(payload))
            .put("checkedAtMs", System.currentTimeMillis()).toString())
    }

    private fun metadata() = ByteArray(64).apply {
        "VIRTUAL-L274".toByteArray().copyInto(this)
        "GERMAN".toByteArray().copyInto(this, destinationOffset = 32)
    }

    private fun gme(language: String?): ByteArray {
        val bytes = ByteArray(FILE_SIZE)
        val words = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        words.putInt(0x08, 0x238b)
        words.putInt(0x14, AUDIO_ID)
        language?.toByteArray()?.copyInto(bytes, destinationOffset = 0x21)
        val checksumOffset = bytes.size - Int.SIZE_BYTES
        words.putInt(checksumOffset, (0 until checksumOffset).sumOf { bytes[it].toInt() and 0xff })
        return bytes
    }

    private companion object {
        const val ROOT = "virtual-library-language-switch"
        const val AUDIO_ID = 274
        const val FILE_SIZE = 512
        const val BOOK_KEY = "catalog:language-variants:$AUDIO_ID"
        const val GERMAN_FILE = "Wir_entdecken_die_Musik.gme"
        const val FRENCH_FILE = "A_la_decouverte_de_la_musique.gme"
        const val GERMAN_TITLE = "Wir entdecken die Musik"
        const val FRENCH_TITLE = "À la découverte de la musique"
    }
}
