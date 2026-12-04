package io.github.kzahel.tiptoimanager

import java.util.concurrent.CopyOnWriteArraySet

/** Read the current value after registering. Updates call listeners on the publishing thread. */
class ObservableState<T>(initial: T) {
    private val listeners = CopyOnWriteArraySet<(T) -> Unit>()

    @Volatile var value: T = initial
        private set

    fun addListener(listener: (T) -> Unit) { listeners.add(listener) }
    fun removeListener(listener: (T) -> Unit) { listeners.remove(listener) }

    // Publishers serialize updates to keep snapshots and their notifications in order.
    internal fun publish(next: T) {
        if (next == value) return
        value = next
        listeners.forEach { runCatching { it(next) } }
    }
}
