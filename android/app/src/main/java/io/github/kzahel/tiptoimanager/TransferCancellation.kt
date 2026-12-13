package io.github.kzahel.tiptoimanager

/** [message], when set, tells the user what a cancellation left behind (for example a kept phone backup). */
class TransferCancelledException(message: String? = null) : RuntimeException(message)

fun interface CancellationCheck {
    fun checkCancelled()

    /** Register an optional way to unblock I/O while the worker is inside a read. */
    fun onCancel(action: () -> Unit): AutoCloseable = AutoCloseable {}

    companion object {
        val NONE = CancellationCheck {}
    }
}

class TransferCancelToken : CancellationCheck {
    private val lock = Any()
    private val listeners = mutableSetOf<() -> Unit>()
    @Volatile private var cancelled = false

    override fun checkCancelled() {
        if (cancelled) throw TransferCancelledException()
    }

    override fun onCancel(action: () -> Unit): AutoCloseable {
        synchronized(lock) {
            checkCancelled()
            listeners.add(action)
        }
        return AutoCloseable { synchronized(lock) { listeners.remove(action) } }
    }

    fun cancel() {
        val pending = synchronized(lock) {
            if (cancelled) return
            cancelled = true
            listeners.toList().also { listeners.clear() }
        }
        pending.forEach { runCatching(it) }
    }
}
