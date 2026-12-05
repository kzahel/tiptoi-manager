package io.github.kzahel.tiptoimanager.ui

import io.github.kzahel.tiptoimanager.ObservableState

/** The three approved M2/M3 bottom-bar destinations. */
enum class TopTab {
    PEN, LIBRARY, MORE;

    val root: AppRoute
        get() = when (this) {
            PEN -> AppRoute.PenHome
            LIBRARY -> AppRoute.Library
            MORE -> AppRoute.More
        }
}

/** Every M2/M3 screen. Child routes carry only stable keys, never live objects. */
sealed interface AppRoute {
    data object ConnectWizard : AppRoute
    data object PenHome : AppRoute
    data object PenStorage : AppRoute
    data object Library : AppRoute

    /** Titles are keyed by filename and audio ID together; one ID can belong to several files. */
    data class TitleDetail(val filename: String, val audioId: Int?) : AppRoute
    data class SyncReview(val profileId: String) : AppRoute
    data object More : AppRoute
    data object HelpAbout : AppRoute

    /** The tab whose root this route is, or `null` for child routes. */
    val rootOf: TopTab? get() = TopTab.entries.firstOrNull { it.root == this }
}

/** One back stack per tab; each stack always starts with that tab's root. */
data class NavigationState(
    val tab: TopTab = TopTab.PEN,
    val stacks: Map<TopTab, List<AppRoute>> = TopTab.entries.associateWith { listOf(it.root) },
) {
    init {
        for (tab in TopTab.entries) {
            val stack = stacks[tab]
            require(stack != null && stack.firstOrNull() == tab.root && stack.count { it.rootOf != null } == 1) {
                "The $tab stack must start at its root and contain only child routes after it."
            }
        }
    }

    val stack: List<AppRoute> get() = stacks.getValue(tab)
    val current: AppRoute get() = stack.last()

    /** False only on Pen Home, where system Back leaves the app. */
    val canGoBack: Boolean get() = stack.size > 1 || tab != TopTab.PEN
}

/**
 * Headless back-stack owner for the Compose shell (no Compose or Android imports).
 *
 * Re-selecting the active tab returns to its root. Back pops the active tab's children,
 * then returns from Library/More to Pen Home, then reports that the app may exit.
 */
class AppNavigator(initial: NavigationState = NavigationState()) {
    private val lock = Any()
    val state = ObservableState(initial.copy(stacks = initial.stacks.mapValues { (_, stack) -> stack.toList() }))
    val current: AppRoute get() = state.value.current

    fun selectTab(tab: TopTab) = update { nav ->
        if (nav.tab == tab) nav.withStack(tab, listOf(tab.root)) else nav.copy(tab = tab)
    }

    /** Pushes a child onto the active tab. A tab root switches to that tab at its root instead. */
    fun push(route: AppRoute) = update { nav ->
        val tab = route.rootOf
        when {
            tab != null -> nav.copy(tab = tab).withStack(tab, listOf(tab.root))
            nav.current == route -> nav
            else -> nav.withStack(nav.tab, nav.stack + route)
        }
    }

    /** Pops one child from the active tab. Returns false when the tab is already at its root. */
    fun pop(): Boolean = synchronized(lock) {
        val nav = state.value
        if (nav.stack.size <= 1) return false
        state.publish(nav.withStack(nav.tab, nav.stack.dropLast(1)))
        true
    }

    /** Handles system Back. Returns false when the caller should let the app exit. */
    fun back(): Boolean = synchronized(lock) {
        if (pop()) return true
        val nav = state.value
        if (nav.tab == TopTab.PEN) return false
        state.publish(nav.copy(tab = TopTab.PEN).withStack(TopTab.PEN, listOf(AppRoute.PenHome)))
        true
    }

    private fun update(transform: (NavigationState) -> NavigationState) {
        synchronized(lock) { state.publish(transform(state.value)) }
    }

    private fun NavigationState.withStack(tab: TopTab, stack: List<AppRoute>) = copy(stacks = stacks + (tab to stack))
}
