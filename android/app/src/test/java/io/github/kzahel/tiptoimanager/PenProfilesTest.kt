package io.github.kzahel.tiptoimanager

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class PenProfilesTest {
    @get:Rule val temporary = TemporaryFolder()
    private fun metadata(serial: String, firmware: String = "7GE0026", language: String = "GERMAN") = ByteArray(64) { 255.toByte() }.apply {
        listOf(serial, firmware, language, "CPU").forEachIndexed { index, field -> field.toByteArray().copyInto(this, index * 16) }
    }
    private fun entry(name: String, id: Int = 77, size: Long = 30) = CatalogEntry(id, "1", "https://cdn.ravensburger.de/db/applications/$name", name, size)
    private fun store(): PenProfiles = PenProfiles(File(temporary.newFolder(), "pens.json")).apply { load() }
    private fun observe(store: PenProfiles, serial: String, files: List<SavedPenFile> = emptyList(), firmware: String = "7GE0026") =
        metadata(serial, firmware).let { store.observe(PenIdentity.parse(it), sha256(it), "content://fixture/tree/same-volume", files, 1_000_000, 123) }

    @Test fun serialIdentityIgnoresFirmwareLanguageAndPaddingButSessionHashDoesNot() {
        val original = metadata("AB123456")
        val updated = metadata("AB123456", "7GE0027", "FRENCH")
        assertEquals(PenIdentity.parse(original).key, PenIdentity.parse(updated).key)
        assertNotEquals(sha256(original), sha256(updated))
        assertNotEquals(PenIdentity.parse(original).key, PenIdentity.parse(metadata("CD654321")).key)
        assertEquals("3456", PenIdentity.parse(original).serialSuffix)
        assertEquals("7GE0027", PenIdentity.parse(updated).firmware)
        val nullPadded = original.copyOf().apply { fill(0, 8, 16) }
        assertEquals(PenIdentity.parse(original).key, PenIdentity.parse(nullPadded).key)
        assertFalse(PenIdentity.parse(ByteArray(64)).hasSerial)
        assertThrows(IllegalArgumentException::class.java) { PenIdentity.parse(ByteArray(63)) }
    }

    @Test fun namesAndSeparateInventoriesSurviveReconnectFirmwareUpdatesAndReload() {
        val root = temporary.newFolder(); val file = File(root, "pens.json")
        val store = PenProfiles(file).apply { load() }
        val one = observe(store, "AB123456", listOf(SavedPenFile("One.gme", 30, 77, null, 100, language = "FRENCH")))
        val two = observe(store, "CD654321", listOf(SavedPenFile("Two.gme", 40, 78, null, null)))
        store.rename(one.id, "Bedroom"); store.rename(two.id, "Travel")
        val update = observe(store, "AB123456", one.files, "7GE0027")
        assertEquals(one.id, update.id); assertEquals("Bedroom", update.name)
        val reloaded = PenProfiles(file).apply { load() }
        assertEquals(2, reloaded.all.size)
        assertEquals(listOf("One.gme"), reloaded.all.single { it.id == one.id }.files.map { it.name })
        assertEquals(listOf("Two.gme"), reloaded.all.single { it.id == two.id }.files.map { it.name })
        assertEquals("FRENCH", reloaded.all.single { it.id == one.id }.files.single().language)
        assertNull(reloaded.all.single { it.id == two.id }.files.single().language)
        assertTrue(reloaded.all.single { it.id == one.id }.fingerprints.contains(one.fingerprint))
        assertFalse(file.readText().contains("AB123456"))
    }

    @Test fun selectionsAreSharedOrIndividualAndNeverDeduplicateByAudioId() {
        val file = File(temporary.newFolder(), "pens.json")
        val store = PenProfiles(file).apply { load() }; val one = observe(store, "AB123456"); val two = observe(store, "CD654321")
        val a = entry("A.gme"); val b = entry("B.gme")
        store.setTargets(a, setOf(one.id), false)
        store.setTargets(b, emptySet(), true)
        assertEquals(setOf("A.gme", "B.gme"), store.targets(store.all.single { it.id == one.id }).map { it.filename }.toSet())
        assertEquals(listOf("B.gme"), store.targets(store.all.single { it.id == two.id }).map { it.filename })
        store.useFamily(two.id, false)
        assertTrue(store.targets(store.all.single { it.id == two.id }).isEmpty())
        val loaded = PenProfiles(file).apply { load() }
        assertEquals(listOf(b), loaded.family)
        assertEquals(listOf(a), loaded.all.single { it.id == one.id }.additions)
        assertFalse(loaded.all.single { it.id == two.id }.useFamily)
        store.forget(two.id)
        assertEquals(1, store.all.size); assertEquals(listOf(b), store.family)
    }

    @Test fun plansOnlyAddMissingFilesPreserveExtrasAndBlockConflicts() {
        val store = store()
        val profile = observe(store, "AB123456", listOf(SavedPenFile("A.gme", 30, 77, null, 100),
            SavedPenFile("Extra.gme", 50, 90, null, 100), SavedPenFile("Bad.gme", 31, 77, null, 100)))
        val plan = PenPlan.create(profile, listOf(entry("a.gme"), entry("New.gme"), entry("Bad.gme")))
        assertEquals(listOf(PlanState.PRESENT, PlanState.ADD, PlanState.CONFLICT), plan.items.map { it.state })
        assertEquals(listOf("New.gme"), plan.additions.map { it.filename })
        assertEquals(30, plan.bytes.toInt()); assertEquals(1, plan.conflicts)
        val versions = PenPlan.create(profile, listOf(entry("New.gme"), entry("New.gme").copy(version = "2")))
        assertEquals(2, versions.conflicts)
    }

    @Test fun oldSelectionsUseCorrectedNamesWithoutAddingDuplicatePenFiles() {
        val file = File(temporary.newFolder(), "pens.json")
        val original = PenProfiles(file).apply { load() }
        val old = CatalogEntry(209, "20220415", "https://cdn.ravensburger.de/db/applications/Mein_gro%C3%9Fer_Adventskalender_RL.gme",
            "Mein_gro�er_Adventskalender_RL.gme", 39359840)
        val installed = SavedPenFile(old.filename, old.size, old.id, null, null)
        val profile = observe(original, "AB123456", listOf(installed))
        original.setTargets(old, setOf(profile.id), true)

        val loaded = PenProfiles(file).apply { load() }
        val saved = loaded.all.single()
        val target = loaded.targets(saved).single()
        assertEquals("Mein_großer_Adventskalender_RL.gme", target.filename)
        assertEquals(old.cacheKey, target.cacheKey)
        assertEquals(loaded.family.single(), saved.additions.single())
        assertEquals(installed, saved.files.single())
        assertEquals(PlanState.PRESENT, PenPlan.create(saved, listOf(target)).items.single().state)
        val wrongSize = saved.copy(files = listOf(installed.copy(size = old.size - 1)))
        assertEquals(PlanState.CONFLICT, PenPlan.create(wrongSize, listOf(target)).items.single().state)
        val unreadable = saved.copy(files = listOf(installed.copy(id = null, problem = "unreadable_header")))
        assertEquals(PlanState.CONFLICT, PenPlan.create(unreadable, listOf(target)).items.single().state)
        val unrelated = saved.copy(files = listOf(installed.copy(id = 193)))
        assertEquals(PlanState.ADD, PenPlan.create(unrelated, listOf(target)).items.single().state)
    }

    @Test fun stalePlansCannotTargetAnotherPenOrAnUpdatedSession() {
        val store = store(); val one = observe(store, "AB123456"); val two = observe(store, "CD654321")
        val plan = PenPlan.create(one, listOf(entry("A.gme")))
        plan.requireDestination(one.id, one.identity.key, one.fingerprint)
        assertThrows(IllegalStateException::class.java) { plan.requireDestination(two.id, two.identity.key, two.fingerprint) }
        assertThrows(IllegalStateException::class.java) { plan.requireDestination(one.id, two.identity.key, one.fingerprint) }
        assertThrows(IllegalStateException::class.java) { plan.requireDestination(one.id, one.identity.key, "new-session") }
    }

    @Test fun existingSchemaOneFilesLoadWithDefaultsForNewFields() {
        val file = File(temporary.newFolder(), "pens.json")
        val key = "serial:" + "a".repeat(64)
        file.writeText("""{"schema":1,"family":[],"pens":[{"id":"00000000-0000-4000-8000-000000000001",
            "identity":{"key":"$key","serialSuffix":"3456","firmware":null,"language":null,"processor":null},
            "name":"Bedroom","lastSeen":1,"fingerprint":"f","tree":"content://fixture/tree","free":10,
            "useFamily":true,"additions":[],"files":[{"name":"Old.gme","size":30,"id":77,"problem":null,"modifiedAt":1}]}]}""")
        val profile = PenProfiles(file).apply { load() }.all.single()
        assertNull(profile.totalBytes)
        assertFalse(profile.autoInstallQueued)
        assertTrue(profile.autoInstallTapped)
        assertEquals(setOf("f"), profile.fingerprints)
        assertNull(profile.files.single().language)
    }

    @Test fun autoInstallFlagsAndCapacityPersistAndSurviveReconnect() {
        val file = File(temporary.newFolder(), "pens.json")
        val store = PenProfiles(file).apply { load() }
        val bytes = metadata("AB123456")
        val one = store.observe(PenIdentity.parse(bytes), sha256(bytes), "content://fixture/tree", emptyList(), 1_000, 1, 4_000_000_000)
        val two = observe(store, "CD654321")
        store.setAutoInstallQueued(one.id, true)
        store.setAutoInstallTapped(one.id, false)
        // A reconnect without capacity information keeps the known capacity and explicit auto-load choices.
        observe(store, "AB123456")
        val loaded = PenProfiles(file).apply { load() }
        val first = loaded.all.single { it.id == one.id }; val second = loaded.all.single { it.id == two.id }
        assertEquals(4_000_000_000L, first.totalBytes)
        assertTrue(first.autoInstallQueued); assertFalse(first.autoInstallTapped)
        assertFalse(second.autoInstallQueued); assertTrue(second.autoInstallTapped)
        assertNull(second.totalBytes)
        store.setAutoInstallQueued(one.id, false)
        store.setAutoInstallTapped(two.id, false)
        val reloaded = PenProfiles(file).apply { load() }
        assertFalse(reloaded.all.single { it.id == one.id }.autoInstallQueued)
        assertFalse(reloaded.all.single { it.id == two.id }.autoInstallTapped)
        assertThrows(IllegalArgumentException::class.java) { store.setAutoInstallTapped("missing", true) }
    }

    @Test fun penCheckboxesMapOntoFamilyAndAdditionsStorage() {
        val file = File(temporary.newFolder(), "pens.json")
        val store = PenProfiles(file).apply { load() }
        val one = observe(store, "AB123456"); val two = observe(store, "CD654321"); val three = observe(store, "EF987654")
        val a = entry("A.gme")
        fun selected() = MultiPenDisclosure.penSelectionOptions(a, store.all, store.family).associate { it.profileId to it.selected }

        store.setAllPensSelection(a, true)
        assertEquals(listOf(a), store.family)
        assertTrue(selected().values.all { it })
        assertTrue(store.all.all { it.additions.isEmpty() })

        // Unchecking one pen demotes the family title into the other pens' additions.
        store.setPenSelection(a, two.id, false)
        assertEquals(mapOf(one.id to true, two.id to false, three.id to true), selected())
        assertTrue(store.family.isEmpty())
        assertEquals(listOf(a), store.all.single { it.id == one.id }.additions)
        assertTrue(store.all.single { it.id == two.id }.additions.isEmpty())

        store.setPenSelection(a, two.id, true)
        assertTrue(selected().values.all { it })
        store.setPenSelection(a, two.id, true) // idempotent
        assertEquals(listOf(a), store.all.single { it.id == two.id }.additions)

        store.setAllPensSelection(a, false)
        assertTrue(selected().values.none { it })
        assertTrue(store.family.isEmpty() && store.all.all { it.additions.isEmpty() })

        // A pen that opted out of the family still gets "All pens" titles through its additions.
        store.useFamily(three.id, false)
        store.setAllPensSelection(a, true)
        assertTrue(selected().values.all { it })
        assertEquals(listOf(a), store.all.single { it.id == three.id }.additions)
        assertTrue(store.all.single { it.id == one.id }.additions.isEmpty())

        // Other versions of the same filename on other pens are not touched by a deselect.
        val b = entry("B.gme"); val bNew = b.copy(version = "2")
        store.setPenSelection(bNew, one.id, true)
        store.setPenSelection(b, two.id, true)
        store.setPenSelection(b, two.id, false)
        assertEquals(listOf(bNew), store.all.single { it.id == one.id }.additions)
        assertTrue(store.all.single { it.id == two.id }.additions.isEmpty())

        val loaded = PenProfiles(file).apply { load() }
        assertEquals(store.family, loaded.family)
        assertEquals(store.all.map { it.additions }, loaded.all.map { it.additions })
        assertThrows(IllegalStateException::class.java) { store.setPenSelection(a, "missing", true) }
    }

    @Test fun uncheckingOptedOutPenLeavesFamilySelectionIntact() {
        val store = store()
        val one = observe(store, "AB123456"); val two = observe(store, "CD654321")
        val a = entry("A.gme")
        store.useFamily(two.id, false)
        store.setAllPensSelection(a, true)

        store.setPenSelection(a, two.id, false)

        assertEquals(listOf(a), store.family)
        assertEquals(listOf(a), store.targets(store.all.single { it.id == one.id }))
        assertTrue(store.targets(store.all.single { it.id == two.id }).isEmpty())
        assertEquals(listOf(a), store.targets(observe(store, "EF987654")))
    }

    @Test fun checkingPensPreservesExplicitSelectionsAndExposesIncompatibleVersions() {
        val store = store()
        val pen = observe(store, "AB123456")
        val a = entry("A.gme")
        val newVersion = a.copy(version = "2")
        val otherId = newVersion.copy(id = 78)
        fun profile() = store.all.single()

        store.setPenSelection(a, pen.id, true)
        store.setPenSelection(newVersion, pen.id, true)
        store.setAllPensSelection(otherId, true)
        store.setAllPensSelection(a, true)

        val targets = store.targets(profile())
        assertEquals(3, targets.size)
        assertEquals(setOf(a, newVersion, otherId), targets.toSet())
        assertEquals(3, PenPlan.create(profile(), targets).conflicts)
        store.useFamily(pen.id, false)
        assertEquals(listOf(a, newVersion), store.targets(profile()))
    }

    @Test fun corruptProfilesAreNotSilentlyOverwrittenAndNamesAreValidated() {
        val file = File(temporary.newFolder(), "pens.json").apply { writeText("broken") }
        val store = PenProfiles(file)
        assertThrows(Exception::class.java) { store.load() }
        assertThrows(IllegalStateException::class.java) { observe(store, "AB123456") }
        assertEquals("broken", file.readText())
        assertThrows(IllegalArgumentException::class.java) { PenProfiles.validName(" ") }
        assertThrows(IllegalArgumentException::class.java) { PenProfiles.validName("a\nb") }
        assertEquals("Bedroom", PenProfiles.validName(" Bedroom "))
    }
}
