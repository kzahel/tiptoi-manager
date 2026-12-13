package io.github.kzahel.tiptoimanager.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AppNavigatorTest {
    @Test fun startsOnPenHomeAndExitsOnBack() {
        val nav = AppNavigator()
        assertEquals(TopTab.PEN, nav.state.value.tab)
        assertEquals(AppRoute.PenHome, nav.current)
        assertFalse(nav.state.value.canGoBack)
        assertFalse(nav.back())
        assertEquals(AppRoute.PenHome, nav.current)
    }

    @Test fun tabsSwitchAndKeepTheirOwnStacks() {
        val nav = AppNavigator()
        nav.push(AppRoute.PenStorage)
        nav.selectTab(TopTab.LIBRARY)
        assertEquals(AppRoute.Library, nav.current)
        val title = AppRoute.TitleDetail("Bauernhof.gme", 42)
        nav.push(title)
        nav.selectTab(TopTab.MORE)
        assertEquals(AppRoute.More, nav.current)
        nav.selectTab(TopTab.PEN)
        assertEquals(AppRoute.PenStorage, nav.current)
        nav.selectTab(TopTab.LIBRARY)
        assertEquals(title, nav.current)
    }

    @Test fun reselectingTheActiveTabReturnsToItsRoot() {
        val nav = AppNavigator()
        nav.selectTab(TopTab.LIBRARY)
        nav.push(AppRoute.TitleDetail("A.gme", 1))
        nav.push(AppRoute.SyncReview("profile-1"))
        nav.selectTab(TopTab.LIBRARY)
        assertEquals(listOf<AppRoute>(AppRoute.Library), nav.state.value.stack)
    }

    @Test fun pushAndPopChildRoutes() {
        val nav = AppNavigator()
        nav.push(AppRoute.ConnectWizard)
        assertEquals(AppRoute.ConnectWizard, nav.current)
        nav.push(AppRoute.ConnectWizard) // Duplicate top is ignored.
        assertEquals(2, nav.state.value.stack.size)
        assertTrue(nav.pop())
        assertEquals(AppRoute.PenHome, nav.current)
        assertFalse(nav.pop())
    }

    @Test fun replacingALanguageVariantKeepsBackReturningToLibrary() {
        val nav = AppNavigator()
        nav.selectTab(TopTab.LIBRARY)
        val german = AppRoute.TitleDetail("Wir_entdecken_die_Musik.gme", 274)
        val french = AppRoute.TitleDetail("A_la_decouverte_de_la_musique.gme", 274)
        val dutch = AppRoute.TitleDetail("Wij_ontdekken_de_muziek.gme", 274)
        nav.push(german)
        nav.replace(french)
        nav.replace(dutch)
        nav.replace(dutch) // Same route: unchanged.
        assertEquals(listOf(AppRoute.Library, dutch), nav.state.value.stack)
        assertTrue(nav.back())
        assertEquals(AppRoute.Library, nav.current)
        // At a tab root a replacement pushes; a tab root itself is never a replacement.
        nav.replace(french)
        assertEquals(listOf(AppRoute.Library, french), nav.state.value.stack)
        nav.replace(AppRoute.More)
        assertEquals(listOf(AppRoute.Library, french), nav.state.value.stack)
        assertEquals(TopTab.LIBRARY, nav.state.value.tab)
    }

    @Test fun titlesWithSharedAudioIdStayDistinct() {
        val nav = AppNavigator()
        nav.push(AppRoute.TitleDetail("Wissen.gme", 7))
        nav.push(AppRoute.TitleDetail("Quizzen.gme", 7))
        assertEquals(3, nav.state.value.stack.size)
    }

    @Test fun pushingATabRootSwitchesToThatTab() {
        val nav = AppNavigator()
        nav.selectTab(TopTab.MORE)
        nav.push(AppRoute.HelpAbout)
        nav.push(AppRoute.Library)
        assertEquals(TopTab.LIBRARY, nav.state.value.tab)
        assertEquals(listOf<AppRoute>(AppRoute.Library), nav.state.value.stack)
        assertEquals(TopTab.LIBRARY, AppRoute.Library.rootOf)
        assertNull(AppRoute.HelpAbout.rootOf)
    }

    @Test fun backPopsChildrenThenReturnsToPenHomeBeforeExit() {
        val nav = AppNavigator()
        nav.push(AppRoute.PenStorage)
        nav.selectTab(TopTab.MORE)
        nav.push(AppRoute.HelpAbout)

        assertTrue(nav.back())
        assertEquals(AppRoute.More, nav.current)
        assertTrue(nav.back())
        assertEquals(TopTab.PEN, nav.state.value.tab)
        assertEquals(AppRoute.PenHome, nav.current)
        assertFalse(nav.state.value.canGoBack)
        assertFalse(nav.back())
    }

    @Test fun publishesEachChangeToListeners() {
        val nav = AppNavigator()
        val seen = mutableListOf<AppRoute>()
        nav.state.addListener { seen += it.current }
        nav.selectTab(TopTab.LIBRARY)
        nav.push(AppRoute.TitleDetail("A.gme", null))
        nav.back()
        nav.back()
        assertEquals(listOf(AppRoute.Library, AppRoute.TitleDetail("A.gme", null), AppRoute.Library, AppRoute.PenHome), seen)
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectsStacksWithoutTheirRoot() {
        NavigationState(stacks = TopTab.entries.associateWith { listOf(AppRoute.HelpAbout) })
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectsTabRootsOnTheChildStack() {
        val stacks = NavigationState().stacks + (TopTab.PEN to listOf(AppRoute.PenHome, AppRoute.Library))
        NavigationState(stacks = stacks)
    }

    @Test fun takesOwnershipOfTheInitialStacks() {
        val penStack = mutableListOf<AppRoute>(AppRoute.PenHome, AppRoute.PenStorage)
        val nav = AppNavigator(NavigationState(stacks = NavigationState().stacks + (TopTab.PEN to penStack)))
        penStack.clear()
        assertEquals(AppRoute.PenStorage, nav.current)
        assertTrue(nav.back())
        assertEquals(AppRoute.PenHome, nav.current)
    }

    @Test fun navigationStateRoundTripsThroughTheSavedStateCodec() {
        val nav = AppNavigator()
        nav.push(AppRoute.PenStorage)
        nav.push(AppRoute.TitleDetail("Mein_gro\uFFFDer_Adventskalender.gme", 209))
        nav.push(AppRoute.SyncReview("00000000-0000-4000-8000-000000000001"))
        nav.selectTab(TopTab.LIBRARY)
        nav.push(AppRoute.TitleDetail("Custom book.gme", null))
        nav.selectTab(TopTab.MORE)
        nav.push(AppRoute.HelpAbout)
        val saved = NavigationCodec.encode(nav.state.value)
        assertEquals(nav.state.value, NavigationCodec.decode(saved))
        assertEquals(AppRoute.HelpAbout, NavigationCodec.decode(saved)?.current)
    }

    @Test fun malformedSavedNavigationIsRejected() {
        assertNull(NavigationCodec.decode(null))
        assertNull(NavigationCodec.decode(emptyList()))
        assertNull(NavigationCodec.decode(listOf("NOPE")))
        assertNull(NavigationCodec.decode(listOf("PEN", "PEN\u001FUnknown")))
        // A stack that does not start at its root violates NavigationState's invariant.
        assertNull(NavigationCodec.decode(listOf("PEN", "PEN\u001FPenStorage")))
        assertNull(NavigationCodec.decode(listOf("PEN", "PEN\u001FTitleDetail\u001F\u001F1")))
    }
}
