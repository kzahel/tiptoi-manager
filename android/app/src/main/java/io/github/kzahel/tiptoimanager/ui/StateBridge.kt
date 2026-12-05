package io.github.kzahel.tiptoimanager.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import io.github.kzahel.tiptoimanager.ObservableState

/**
 * Observes a store snapshot (`PenSessionStore`, `LibraryStore`, `PhoneStorageStore`,
 * `TransferQueue`) as Compose [State], so only readers of the snapshot recompose.
 *
 * Publishers notify on their own thread; snapshot-state writes are thread-safe and the
 * recomposer applies them on the next frame. Each write re-reads the source under one lock,
 * so a value read during registration can never overwrite a newer published value.
 */
@Composable
fun <T> ObservableState<T>.collectAsComposeState(): State<T> {
    val source = this
    val state = remember(source) { mutableStateOf(source.value) }
    DisposableEffect(source) {
        val lock = Any()
        val sync = { synchronized(lock) { state.value = source.value } }
        val listener: (T) -> Unit = { sync() }
        source.addListener(listener)
        sync()
        onDispose { source.removeListener(listener) }
    }
    return state
}
