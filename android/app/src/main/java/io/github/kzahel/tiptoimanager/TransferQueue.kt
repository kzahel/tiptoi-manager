package io.github.kzahel.tiptoimanager

import java.util.concurrent.Executor
import java.util.concurrent.Executors

enum class TransferState { QUEUED, RUNNING, COMPLETED, FAILED, CANCELED }

data class TransferItem(
    val id: Long,
    val action: String,
    val bookKey: String?,
    val filename: String,
    val title: String,
    val target: String?,
    val state: TransferState,
    val stage: String,
    val percent: Int? = null,
    val error: String? = null,
    val audioId: Int? = null,
)

data class TransferQueueSnapshot(
    val active: TransferItem? = null,
    val queued: List<TransferItem> = emptyList(),
    val recent: List<TransferItem> = emptyList(),
) {
    val isBusy: Boolean get() = active != null || queued.isNotEmpty()
}

class TransferTask internal constructor(
    val cancellation: CancellationCheck,
    private val update: ((TransferItem) -> TransferItem) -> Unit,
) {
    internal fun checkingDestination(checkDestination: () -> Unit) =
        TransferTask(object : CancellationCheck by cancellation {
            override fun checkCancelled() {
                cancellation.checkCancelled()
                checkDestination()
            }
        }, update)

    private var lastStage: String? = null
    private var lastProgress = 0L

    internal fun progressBytes(stage: String, bytes: Long, total: Long) {
        val now = System.nanoTime()
        if (stage == lastStage && bytes != 0L && bytes != total && now - lastProgress < 250_000_000L) return
        lastStage = stage
        lastProgress = now
        progress(stage, if (total > 0) (bytes * 100 / total).toInt() else null)
    }

    fun progress(stage: String, percent: Int? = null) {
        update { it.copy(stage = stage, percent = percent?.coerceIn(0, 100)) }
    }

    fun nameFile(filename: String, audioId: Int? = null) {
        update { it.copy(filename = filename, title = filename, audioId = audioId) }
    }
}

/** FIFO queue. Observe snapshots without blocking or waiting for work from a listener. */
class TransferQueue(
    private val executor: Executor = Executors.newSingleThreadExecutor { task ->
        Thread(task, "transfer-queue").apply { isDaemon = true }
    },
    private val onActiveChanged: (running: Boolean, summary: TransferItem?) -> Unit = { _, _ -> },
) {
    private class Work(var item: TransferItem, val run: TransferTask.() -> String) {
        val token = TransferCancelToken()
    }

    private val lock = Any()
    private val waiting = ArrayDeque<Work>()
    private val recent = ArrayDeque<TransferItem>()
    private var nextId = 0L
    private var active: Work? = null
    private var draining = false
    val state = ObservableState(TransferQueueSnapshot())

    fun enqueue(
        action: String, filename: String, title: String, stage: String = "",
        bookKey: String? = null, target: String? = null, audioId: Int? = null, run: TransferTask.() -> String,
    ): Long {
        val (id, start) = synchronized(lock) {
            val id = ++nextId
            waiting.addLast(Work(TransferItem(id, action, bookKey, filename, title, target, TransferState.QUEUED, stage, audioId = audioId), run))
            val start = !draining
            draining = true
            publish()
            id to start
        }
        if (start) executor.execute(::drain)
        return id
    }

    fun cancel(id: Long) {
        val token = synchronized(lock) {
            val queued = waiting.firstOrNull { it.item.id == id }
            if (queued != null) {
                waiting.remove(queued)
                remember(queued.item.copy(state = TransferState.CANCELED))
                publish()
            }
            active?.takeIf { it.item.id == id }?.token
        }
        token?.cancel()
    }

    fun cancelAll() {
        val token = synchronized(lock) {
            waiting.forEach { remember(it.item.copy(state = TransferState.CANCELED)) }
            waiting.clear()
            publish()
            active?.token
        }
        token?.cancel()
    }

    private fun drain() {
        var next = synchronized(lock) { takeNext() }
        while (next != null) {
            val terminal = execute(next)
            next = synchronized(lock) {
                remember(terminal)
                takeNext()
            }
        }
    }

    private fun takeNext(): Work? {
        active = waiting.removeFirstOrNull()?.also { it.item = it.item.copy(state = TransferState.RUNNING) }
        if (active == null) draining = false
        publish()
        return active
    }

    private fun execute(work: Work): TransferItem = try {
        val task = TransferTask(work.token) { transform ->
            synchronized(lock) {
                if (active === work) {
                    work.item = transform(work.item)
                    publish()
                }
            }
        }
        work.token.checkCancelled()
        val stage = work.run(task)
        // A task that returns has committed. A late cancellation cannot undo that.
        work.item.copy(state = TransferState.COMPLETED, stage = stage, percent = null)
    } catch (_: TransferCancelledException) {
        work.item.copy(state = TransferState.CANCELED, percent = null)
    } catch (failure: Throwable) {
        work.item.copy(state = TransferState.FAILED, percent = null, error = failure.message)
    }

    private fun remember(item: TransferItem) {
        recent.addFirst(item)
        if (recent.size > 20) recent.removeLast()
    }

    private fun publish() {
        val previous = state.value
        val next = TransferQueueSnapshot(active?.item, waiting.map { it.item }, recent.toList())
        state.publish(next)
        if (previous.active != next.active || previous.isBusy && !next.isBusy) {
            runCatching { onActiveChanged(next.isBusy, next.active) }
        }
    }
}
